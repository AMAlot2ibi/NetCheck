import SwiftUI
import MapKit
import UIKit

// MARK: - البيانات

struct R1Device: Identifiable, Hashable {
    var id: String { mac }
    let mac: String
    let name: String
    let type: String
    let ip: String
}

struct R1Server: Identifiable, Hashable {
    var id: String { ip }
    let ip: String
    var lat: Double?
    var lon: Double?
    var city: String
    var country: String
    var countryCode: String = ""
    var packets: Int
    var pingMs: Double? = nil
    var distanceKm: Double? = nil
    /// تصنيف الـ R1 للسيرفر (مثل bd = محظور بسبب المسافة) والبنق اللي قاسه الـ R1
    var r1Category: String? = nil
    var r1Rtt: Double? = nil

    var bestPing: Double? { pingMs ?? r1Rtt }
    var r1CategoryText: String? {
        switch r1Category {
        case nil, "": return nil
        case "bd": return "الـ R1 حاظره بسبب المسافة"
        default: return "تصنيف الـ R1: \(r1Category!)"
        }
    }

    /// اسم الدولة بالعربي مع العلم
    var countryAR: String {
        guard countryCode.count == 2 else { return country }
        let name = Locale(identifier: "ar").localizedString(forRegionCode: countryCode.uppercased()) ?? country
        let flag = countryCode.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127397 + $0.value) }.map(String.init).joined()
        return "\(flag) \(name)"
    }

    var place: String {
        [countryAR, city].filter { !$0.isEmpty }.joined(separator: " • ")
    }
}

enum ServerDecision: String {
    case block, allow
}

func ipToUInt32(_ ip: String) -> UInt32? {
    let p = ip.split(separator: ".").compactMap { UInt32($0) }
    guard p.count == 4, p.allSatisfy({ $0 < 256 }) else { return nil }
    return p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]
}

// MARK: - التحكم في NetDuma R1 (نسخة 1.03 القديمة)

@MainActor
final class R1Controller: ObservableObject {
    weak var router: RouterController?

    @Published var status: String?
    @Published var busy = false
    @Published var devices: [R1Device] = []
    @Published var consoleMAC: String? = UserDefaults.standard.string(forKey: "r1ConsoleMAC") {
        didSet { UserDefaults.standard.set(consoleMAC, forKey: "r1ConsoleMAC") }
    }
    @Published var servers: [R1Server] = []
    @Published var decisions: [String: String] = (UserDefaults.standard.dictionary(forKey: "r1Decisions") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(decisions, forKey: "r1Decisions") }
    }
    @Published var decisionPlaces: [String: String] = (UserDefaults.standard.dictionary(forKey: "r1DecisionPlaces") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(decisionPlaces, forKey: "r1DecisionPlaces") }
    }
    @Published var live = false
    /// 0 = الأقل بنق، 1 = الأقرب مسافة
    @Published var sortMode = UserDefaults.standard.integer(forKey: "r1Sort") {
        didSet { UserDefaults.standard.set(sortMode, forKey: "r1Sort"); servers = sorted(servers) }
    }

    func sorted(_ list: [R1Server]) -> [R1Server] {
        list.sorted { a, b in
            let pa = a.bestPing ?? .infinity, pb = b.bestPing ?? .infinity
            let da = a.distanceKm ?? .infinity, db = b.distanceKm ?? .infinity
            if sortMode == 1 { return da != db ? da < db : pa < pb }
            return pa != pb ? pa < pb : da < db
        }
    }

    /// بنق سريع من الجوال (ICMP) لكل سيرفر: أفضل نتيجة من 3 محاولات
    /// شغل يوقف (مثل البنق) نخليه على خيوط منفصلة عشان ما يعلّق باقي التطبيق
    static func runBlocking<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: work()) }
        }
    }

    private static func quickPing(_ ip: String) async -> Double? {
        await runBlocking { () -> Double? in
            var best: Double?
            for i in 0..<2 {
                let t0 = CFAbsoluteTimeGetCurrent()
                if case .ok = ICMPPing.ping(host: ip, payload: 32, seq: UInt16(truncatingIfNeeded: 9000 + i)) {
                    let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                    best = min(best ?? ms, ms)
                }
            }
            return best
        }
    }

    private var refreshing = false
    /// أقصى عدد سيرفرات نعرضها ونقيسها (عشان ما يثقل التطبيق)
    static let maxServers = 30

    // البنق المباشر عن طريق الـ R1
    @Published var pingSamples: [Double] = []
    @Published var pingLost = 0
    @Published var pingRunning = false
    @Published var pingError: String?
    @Published var pingSource: String?
    private var r1Rejected = false
    private var lastPingMessage = Date()

    private var geoCache: [String: (Double, Double, String, String, String)] = [:]
    private var liveTask: Task<Void, Never>?

    var isR1: Bool { router?.profile == .netdumaR1 }
    var host: String { router?.routerIP ?? "192.168.88.1" }

    var consoleIP: String? {
        devices.first { $0.mac.lowercased() == consoleMAC?.lowercased() }?.ip
    }

    func decision(_ ip: String) -> ServerDecision? { decisions[ip].flatMap(ServerDecision.init(rawValue:)) }

    // MARK: أوامر الراوتر

    static let postJS = """
    try {
      const r = await fetch(PATH, { method: 'POST', credentials: 'include',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', 'X-Requested-With': 'XMLHttpRequest' },
        body: BODY });
      const t = await r.text();
      return r.status === 200 ? 'OK:' + t : 'ERR_HTTP ' + r.status;
    } catch (e) { return 'ERR_FETCH ' + e; }
    """

    static let getJS = """
    try {
      const r = await fetch(PATH, { credentials: 'include', cache: 'no-store' });
      const t = await r.text();
      return r.status === 200 ? 'OK:' + t : 'ERR_HTTP ' + r.status;
    } catch (e) { return 'ERR_FETCH ' + e; }
    """

    private func ready() async -> RouterController? {
        guard let router else { return nil }
        guard isR1 else {
            status = "⚠️ اختر NetDuma R1 من بيانات الراوتر (تبويب الراوتر) واضغط اتصال."
            return nil
        }
        await router.ensurePageLoaded()
        return router
    }

    @discardableResult
    private func post(_ path: String, _ body: String) async -> Bool {
        guard let router = await ready() else { return false }
        let r = await router.runJS(Self.postJS, args: ["PATH": path, "BODY": body])
        if r.hasPrefix("OK") { return true }
        status = "⚠️ الـ R1 ما نفّذ الأمر (\(r.prefix(60))). تأكد إنك متصل بواي فاي الـ R1 ومسجل دخول."
        return false
    }

    private func get(_ path: String) async -> String? {
        guard let router = await ready() else { return nil }
        let r = await router.runJS(Self.getJS, args: ["PATH": path])
        guard r.hasPrefix("OK:") else {
            status = "⚠️ ما قدرت أقرأ من الـ R1 (\(r.prefix(60)))."
            return nil
        }
        return String(r.dropFirst(3))
    }

    func setFilter(_ on: Bool) async {
        if await post("/cgi-bin/toggle_consel.sh", "id=1&enabled=\(on)") {
            status = on ? "✅ الفلتر شغّال" : "الفلتر موقف"
        }
    }

    func setStrict(_ on: Bool) async {
        if await post("/cgi-bin/toggle_strict_mode.sh", "strict_mode=\(on)") {
            status = on ? "✅ Strict Mode شغّال" : "⚠️ Strict Mode موقف: سيرفرات برا الدائرة ممكن تنسمح"
        }
    }

    func setRadius(_ km: Int) async {
        if await post("/cgi-bin/update_distance.sh", "limit=\(km)") { status = "✅ الدائرة صارت \(km) كم" }
    }

    func setPingAssist(_ ms: Int) async {
        if await post("/cgi-bin/update_pingass.sh", "limit=\(ms)") { status = "✅ Ping Assist = \(ms) ms" }
    }

    func setHome(lat: Double, lon: Double) async {
        if await post("/cgi-bin/sethome.sh", "lat=\(lat)&lng=\(lon)") { status = "✅ تحدد موقعك في الـ R1" }
    }

    func flushBans() async {
        if await post("/cgi-bin/flushban.sh", "") { status = "✅ انمسحت قائمة الحظر المؤقت" }
    }

    func setThresholds(deny: Int, allow: Int) async {
        UserDefaults.standard.set(deny, forKey: "r1Black")
        UserDefaults.standard.set(allow, forKey: "r1White")
        if await post("/cgi-bin/update_blackwhite.sh", "black=\(deny)&white=\(allow)") {
            status = "✅ حد الحظر \(deny)% • حد السماح \(allow)%"
        }
    }

    // MARK: حظر / سماح لكل سيرفر (عن طريق نسبة الجودة)

    func block(_ s: R1Server) async {
        guard let n = ipToUInt32(s.ip) else { return }
        // لازم حد الحظر يكون فوق الصفر عشان جودة 0% تنحظر
        let deny = UserDefaults.standard.object(forKey: "r1Black") as? Int ?? 0
        let allow = UserDefaults.standard.object(forKey: "r1White") as? Int ?? 80
        if deny < 5 { await setThresholds(deny: 10, allow: max(allow, 20)) }
        let body = "ip=\(n)&handle=&quality=0&lat=\(Int((s.lat ?? 0).rounded()))&lng=\(Int((s.lon ?? 0).rounded()))"
        if await post("/cgi-bin/update_host.sh", body) {
            decisions[s.ip] = ServerDecision.block.rawValue
            decisionPlaces[s.ip] = s.place
            status = "🚫 حظرت \(s.ip). الـ R1 ما بيدخلك عليه."
        }
    }

    func allow(_ s: R1Server) async {
        guard let n = ipToUInt32(s.ip) else { return }
        let deny = UserDefaults.standard.object(forKey: "r1Black") as? Int ?? 10
        let allow = UserDefaults.standard.object(forKey: "r1White") as? Int ?? 80
        if allow > 95 { await setThresholds(deny: deny, allow: 90) }
        let body = "ip=\(n)&handle=&quality=100&lat=\(Int((s.lat ?? 0).rounded()))&lng=\(Int((s.lon ?? 0).rounded()))"
        if await post("/cgi-bin/update_host.sh", body) {
            decisions[s.ip] = ServerDecision.allow.rawValue
            decisionPlaces[s.ip] = s.place
            status = "✅ سمحت لـ \(s.ip)."
        }
    }

    func reset(ip: String) async {
        guard let n = ipToUInt32(ip) else { return }
        if await post("/cgi-bin/reset_host.sh", "ip=\(n)") {
            decisions[ip] = nil
            decisionPlaces[ip] = nil
            status = "↩️ رجّعت \(ip) لوضعه العادي."
        }
    }

    // MARK: الاختصار: مسافة + بنق أقصى بضغطة وحدة

    @Published var presetKm: Int? = UserDefaults.standard.object(forKey: "r1PresetKm") as? Int {
        didSet { UserDefaults.standard.set(presetKm, forKey: "r1PresetKm") }
    }
    let presetMaxPing = 30.0
    private var autoDecided: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "r1AutoDecided") ?? []) {
        didSet { UserDefaults.standard.set(Array(autoDecided), forKey: "r1AutoDecided") }
    }

    func applyPreset(km: Int) async {
        guard isR1 else { status = "⚠️ اختر NetDuma R1 واضغط اتصال أول."; return }
        busy = true
        let d = UserDefaults.standard
        let lat = d.object(forKey: "homeLat") as? Double ?? 24.7136
        let lon = d.object(forKey: "homeLon") as? Double ?? 46.6753
        status = "جاري تطبيق \(km) كم • بنق ≤ \(Int(presetMaxPing))..."
        await setHome(lat: lat, lon: lon)
        await setRadius(km)
        await setFilter(true)
        await setStrict(true)
        await setPingAssist(0)
        d.set(Double(km), forKey: "r1RadiusKm")
        d.set(true, forKey: "r1Filter")
        d.set(true, forKey: "r1Strict")
        d.set(0.0, forKey: "r1PingAssist")
        presetKm = km
        busy = false
        await refreshServers()
        await fixAllLocations()
        let result = await enforcePreset()
        await flushBans()
        status = "✅ \(km) كم • بنق ≤ \(Int(presetMaxPing)): سمحت لـ \(result.0) وحظرت \(result.1). شغّل التحديث المباشر وأنت تبحث عن قيم."
    }

    func stopPreset() {
        presetKm = nil
        status = "الاختصار موقف (الإعدادات الحالية باقية في الـ R1)."
    }

    /// يطبّق قاعدة البنق على السيرفرات اللي ما قررت فيها بنفسك
    @discardableResult
    func enforcePreset() async -> (Int, Int) {
        guard let km = presetKm else { return (0, 0) }
        var allowed = 0, blocked = 0
        for s in servers {
            let manual = decision(s.ip) != nil && !autoDecided.contains(s.ip)
            guard !manual, let p = s.bestPing else { continue }
            if p <= presetMaxPing, (s.distanceKm ?? .infinity) <= Double(km) {
                if decision(s.ip) != .allow { await allow(s); autoDecided.insert(s.ip) }
                allowed += 1
            } else if p > presetMaxPing {
                if decision(s.ip) != .block { await block(s); autoDecided.insert(s.ip) }
                blocked += 1
            }
        }
        return (allowed, blocked)
    }

    // MARK: تصحيح مواقع السيرفرات (الـ R1 يحط بعض سيرفرات الخليج في أمريكا)

    func r1Location(_ ip: String) async -> (Double, Double)? {
        guard let t = await get("/cgi-bin/geoip.sh?ip=\(ip)"),
              let j = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any],
              let lat = (j["lat"] as? NSNumber)?.doubleValue, let lng = (j["lng"] as? NSNumber)?.doubleValue else { return nil }
        return (lat, lng)
    }

    @discardableResult
    func fixLocation(_ s: R1Server) async -> Bool {
        guard let n = ipToUInt32(s.ip), let lat = s.lat, let lon = s.lon else { return false }
        let deny = UserDefaults.standard.object(forKey: "r1Black") as? Int ?? 10
        let allow = UserDefaults.standard.object(forKey: "r1White") as? Int ?? 80
        let quality: Int
        switch decision(s.ip) {
        case .block: quality = 0
        case .allow: quality = 100
        case nil: quality = (deny + allow) / 2
        }
        return await post("/cgi-bin/update_host.sh",
                          "ip=\(n)&handle=&quality=\(quality)&lat=\(Int(lat.rounded()))&lng=\(Int(lon.rounded()))")
    }

    func fixAllLocations() async {
        busy = true
        defer { busy = false }
        var fixed: [String] = []
        for s in servers {
            guard let lat = s.lat, let lon = s.lon, let r1 = await r1Location(s.ip) else { continue }
            let km = CLLocation(latitude: lat, longitude: lon).distance(from: CLLocation(latitude: r1.0, longitude: r1.1)) / 1000
            if km > 500, await fixLocation(s) { fixed.append(s.ip) }
        }
        status = fixed.isEmpty ? "✅ مواقع السيرفرات عند الـ R1 مضبوطة." : "✅ صحّحت موقع \(fixed.count) سيرفر في الـ R1. اضغط \"مسح الحظر المؤقت\" عشان ينحسبون من جديد."
    }

    // MARK: الأجهزة والسيرفرات

    func refreshDevices() async {
        guard let devText = await get("/cgi-bin/devices.sh"),
              let neighText = await get("/cgi-bin/neighbours.sh") else { return }
        let devs = (try? JSONSerialization.jsonObject(with: Data(devText.utf8))) as? [[String: Any]] ?? []
        let neigh = (try? JSONSerialization.jsonObject(with: Data(neighText.utf8))) as? [[String: Any]] ?? []
        var ipByMac: [String: String] = [:]
        for n in neigh {
            if let m = n["mac"] as? String, let ip = n["ip"] as? String { ipByMac[m.lowercased()] = ip }
        }
        devices = devs.compactMap { d in
            guard let mac = d["mac"] as? String else { return nil }
            let name = [d["uhostname"], d["dhostname"], d["ghostname"]]
                .compactMap { $0 as? String }.first { !$0.isEmpty } ?? mac
            let type = (d["utype"] as? String) ?? (d["gtype"] as? String) ?? ""
            return R1Device(mac: mac, name: name, type: type, ip: ipByMac[mac.lowercased()] ?? "")
        }
        if consoleMAC == nil || !devices.contains(where: { $0.mac.lowercased() == consoleMAC?.lowercased() }) {
            consoleMAC = (devices.first { $0.type.contains("console") } ?? devices.first)?.mac
        }
    }

    /// يقرأ اتصالات الجهاز من الـ R1 ويطلع سيرفرات اللعبة (UDP لعناوين عامة)
    static func gameServers(from text: String, deviceIP: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for line in text.split(separator: "\n") where line.contains("src=\(deviceIP) ") {
            let parts = line.split(separator: " ")
            guard parts.count > 5, parts[2] == "udp" else { continue }
            var dst: String?
            var dport: Int?
            var packets = 0
            for p in parts {
                if dst == nil, p.hasPrefix("dst=") { dst = String(p.dropFirst(4)) }
                else if dport == nil, p.hasPrefix("dport=") { dport = Int(p.dropFirst(6)) }
                else if packets == 0, p.hasPrefix("packets=") { packets = Int(p.dropFirst(8)) ?? 0 }
            }
            guard let d = dst, let dp = dport, !NetUtils.isPrivateIPv4(d),
                  ![53, 67, 80, 123, 443, 1900, 5353].contains(dp) else { continue }
            out[d, default: 0] += max(packets, 1)
        }
        return out
    }

    func refreshServers() async {
        guard !refreshing else { return }
        refreshing = true
        busy = true
        defer { busy = false; refreshing = false }
        if devices.isEmpty { await refreshDevices() }
        guard let ip = consoleIP, !ip.isEmpty else {
            if status == nil { status = "⚠️ ما لقيت البلايستيشن في أجهزة الـ R1. اختره من القائمة." }
            return
        }
        // صفحة الـ R1 تطلبها بمسار نسبي، فنجرب أكثر من مكان
        var text: String?
        if let router = await ready() {
            for path in ["query.sh", "/query.sh", "/html/query.sh", "/cgi-bin/query.sh"] where text == nil {
                let r = await router.runJS(Self.getJS, args: ["PATH": path])
                if r.hasPrefix("OK:"), r.contains("ipv4") { text = String(r.dropFirst(3)) }
            }
        }
        guard let text else {
            status = "⚠️ ما قدرت أقرأ اتصالات الـ R1. افتح صفحة الراوتر مرة وحدة (Host Filtering) وجرب."
            return
        }
        let current = Self.gameServers(from: text, deviceIP: ip)
        // قائمة الـ R1 للسيرفرات اللي شافها (فيها البنق والتصنيف، مثل المحظورة بالمسافة)
        var r1Info: [String: (String, Double?)] = [:]
        if let catText = await get("/cgi-bin/get_host_category.sh?t=\(Int(Date().timeIntervalSince1970))"),
           let arr = (try? JSONSerialization.jsonObject(with: Data(catText.utf8))) as? [[String: Any]] {
            for h in arr {
                guard let n = (h["ip"] as? NSNumber)?.int64Value else { continue }
                let u = UInt32(truncatingIfNeeded: n)
                let addr = "\(u >> 24).\((u >> 16) & 255).\((u >> 8) & 255).\(u & 255)"
                r1Info[addr] = (h["category"] as? String ?? "", (h["rtt"] as? NSNumber)?.doubleValue)
            }
        }
        // الاتصالات الحالية أول، بعدها سيرفرات الـ R1 الأقل بنق، بحد أقصى 30
        var addrs = current.keys.sorted { (current[$0] ?? 0) > (current[$1] ?? 0) }
        let extra = r1Info.keys.filter { current[$0] == nil }
            .sorted { (r1Info[$0]?.1 ?? .infinity) < (r1Info[$1]?.1 ?? .infinity) }
        addrs += extra
        addrs = Array(addrs.prefix(Self.maxServers))

        let homeLat = UserDefaults.standard.object(forKey: "homeLat") as? Double ?? 24.7136
        let homeLon = UserDefaults.standard.object(forKey: "homeLon") as? Double ?? 46.6753
        let homeLoc = CLLocation(latitude: homeLat, longitude: homeLon)

        // بنق من الجوال بس للسيرفرات اللي ما عندها بنق من الـ R1، وعلى دفعات صغيرة
        var pings: [String: Double] = [:]
        let needPing = addrs.filter { r1Info[$0]?.1 == nil }
        var start = 0
        while start < needPing.count {
            let batch = Array(needPing[start..<min(start + 6, needPing.count)])
            start += 6
            await withTaskGroup(of: (String, Double?).self) { group in
                for a in batch { group.addTask { (a, await Self.quickPing(a)) } }
                for await (a, ms) in group { if let ms { pings[a] = ms } }
            }
        }

        // المواقع على دفعات متوازية (ومحفوظة عشان ما نعيد السؤال)
        var geos: [String: (Double, Double, String, String, String)] = [:]
        start = 0
        while start < addrs.count {
            let batch = Array(addrs[start..<min(start + 8, addrs.count)])
            start += 8
            await withTaskGroup(of: (String, (Double, Double, String, String, String)?).self) { group in
                for a in batch { group.addTask { (a, await self.geo(a)) } }
                for await (a, g) in group { if let g { geos[a] = g } }
            }
        }

        var list: [R1Server] = []
        for addr in addrs {
            let g = geos[addr]
            var s = R1Server(ip: addr, lat: g?.0, lon: g?.1, city: g?.2 ?? "", country: g?.3 ?? "",
                             countryCode: g?.4 ?? "", packets: current[addr] ?? 0)
            s.pingMs = pings[addr]
            s.r1Category = r1Info[addr]?.0
            s.r1Rtt = r1Info[addr]?.1
            if let lat = s.lat, let lon = s.lon {
                s.distanceKm = homeLoc.distance(from: CLLocation(latitude: lat, longitude: lon)) / 1000
            }
            list.append(s)
        }
        servers = sorted(list)
        if servers.isEmpty { status = "ما فيه سيرفرات لعبة الحين. ادخل اللوبي أو ابحث عن قيم وحدّث." }
    }

    func setLive(_ on: Bool) {
        live = on
        liveTask?.cancel()
        guard on else { return }
        liveTask = Task {
            while !Task.isCancelled {
                await refreshServers()
                if presetKm != nil { await enforcePreset() }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    func stopAll() {
        liveTask?.cancel()
        live = false
    }

    private func geo(_ ip: String) async -> (Double, Double, String, String, String)? {
        if let c = geoCache[ip] { return c }
        #if STORE
        return nil   // نسخة المتجر: بدون خدمات موقع خارجية غير مرخّصة تجاريًا
        #endif
        guard let url = URL(string: "https://ipwho.is/\(ip)"),
              let r = try? await URLSession.shared.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any],
              let lat = j["latitude"] as? Double, let lon = j["longitude"] as? Double else { return nil }
        let v = (lat, lon, j["city"] as? String ?? "", j["country"] as? String ?? "", j["country_code"] as? String ?? "")
        geoCache[ip] = v
        return v
    }

    // MARK: بنق مباشر (نفس طريقة صفحة الـ R1: منفذ 8082)

    // نفتح الاتصال من داخل صفحة الـ R1 نفسها (نفس طريقة الصفحة)، والنتائج توصل للتطبيق
    static let pingStartJS = """
    try {
      if (window.__ncPing && !window.__ncShared) { try { window.__ncPing.send('end'); window.__ncPing.close(); } catch (e) {} }
      const post = (m) => { try { window.webkit.messageHandlers.r1ping.postMessage(String(m)); } catch (e) {} };
      // إذا صفحة الـ R1 فاتحة اتصال البنق، نستخدم نفس الاتصال
      const page = window.__nc8082;
      if (page && page.readyState === 1) {
        window.__ncShared = true;
        window.__ncPing = page;
        window.__ncListener = (e) => post(e.data);
        page.addEventListener('message', window.__ncListener);
        page.send(MAC); page.send(IP);
        return 'OK';
      }
      window.__ncShared = false;
      const ws = PROTO ? new WebSocket(URL, PROTO) : new WebSocket(URL);
      window.__ncPing = ws;
      ws.onopen = () => { try { ws.send(MAC); ws.send(IP); } catch (e) { post('__error'); } };
      ws.onmessage = (e) => { post(e.data); try { ws.send('again'); } catch (x) {} };
      ws.onerror = () => post('__error');
      ws.onclose = () => post('__closed');
      return 'OK';
    } catch (e) { return 'ERR ' + e; }
    """

    static let pingNudgeJS = """
    try { if (window.__ncPing && !window.__ncShared && window.__ncPing.readyState === 1) window.__ncPing.send('again'); } catch (e) {}
    return 'OK';
    """

    static let pingStopJS = """
    try {
      if (window.__ncShared && window.__ncPing) {
        window.__ncPing.removeEventListener('message', window.__ncListener);
      } else if (window.__ncPing) {
        try { window.__ncPing.send('end'); } catch (e) {}
        window.__ncPing.close();
      }
      window.__ncPing = null; window.__ncShared = false;
    } catch (e) {}
    return 'OK';
    """

    func startPing(_ ip: String) async {
        guard let router = await ready() else { pingError = "اختر NetDuma R1 واضغط اتصال أول."; return }
        if devices.isEmpty { await refreshDevices() }
        guard let mac = consoleMAC else {
            pingError = "ما لقيت البلايستيشن في أجهزة الـ R1."
            return
        }
        pingSamples = []
        pingLost = 0
        pingError = nil
        pingRunning = true

        // نحتاج "كلمة التعريف" حقت صفحة الـ R1: إذا ما عندنا، نفتح صفحة Host Filtering ثواني عشان نلقطها
        if UserDefaults.standard.object(forKey: "r1WSProto") == nil {
            pingError = "أجهّز اتصال البنق مع الـ R1..."
            let href = await router.runJS("""
            const a = Array.from(document.querySelectorAll('a')).find(x => /host\\s*filter/i.test(x.textContent || ''));
            return a ? a.href : 'NONE';
            """, args: [:])
            if href != "NONE", let url = URL(string: href) {
                router.webView.load(URLRequest(url: url))
                for _ in 0..<20 where UserDefaults.standard.object(forKey: "r1WSProto") == nil {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            pingError = nil
        }
        let proto = UserDefaults.standard.string(forKey: "r1WSProto") ?? ""

        r1Rejected = false
        pingSource = "الـ R1"
        router.onR1Ping = { [weak self] s in self?.handlePing(s) }
        let r = await router.runJS(Self.pingStartJS, args: ["URL": "ws://\(host):8082", "MAC": mac, "IP": ip, "PROTO": proto])
        var useFallback = r != "OK"
        let started = Date()
        lastPingMessage = Date()

        while !Task.isCancelled && pingSamples.count + pingLost < 600 {
            if !useFallback {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                // ما اشتغل عن طريق الـ R1 خلال 6 ثواني؟ نقيس من الجوال مباشرة
                if r1Rejected || (pingSamples.isEmpty && Date().timeIntervalSince(started) > 6) {
                    useFallback = true
                    router.onR1Ping = nil
                    _ = await router.runJS(Self.pingStopJS, args: [:])
                    pingLost = 0
                    continue
                }
                if Date().timeIntervalSince(lastPingMessage) > 4 {
                    pingLost += 1
                    lastPingMessage = Date()
                    _ = await router.runJS(Self.pingNudgeJS, args: [:])
                }
            } else {
                pingSource = "جوالك (ICMP)"
                pingError = nil
                if let v = await Self.icmpOnce(ip) { pingSamples.append(v) } else { pingLost += 1 }
                if pingSamples.count > 120 { pingSamples.removeFirst() }
                if pingSamples.isEmpty && pingLost >= 5 {
                    pingError = "السيرفر ما يرد على البنق المباشر (بعض سيرفرات الألعاب تحجبه)."
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        router.onR1Ping = nil
        if !useFallback { _ = await router.runJS(Self.pingStopJS, args: [:]) }
        pingRunning = false
    }

    private static func icmpOnce(_ ip: String) async -> Double? {
        await runBlocking { () -> Double? in
            let t0 = CFAbsoluteTimeGetCurrent()
            if case .ok = ICMPPing.ping(host: ip, payload: 32, seq: UInt16.random(in: 1...60000)) {
                return (CFAbsoluteTimeGetCurrent() - t0) * 1000
            }
            return nil
        }
    }

    private func handlePing(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t == "__error" {
            UserDefaults.standard.removeObject(forKey: "r1WSProto")
            r1Rejected = true
            return
        }
        if t == "__closed" { return }
        lastPingMessage = Date()
        if let v = Double(t) {
            pingSamples.append(v)
            if pingSamples.count > 120 { pingSamples.removeFirst() }
            pingError = nil
        }
    }
}

// MARK: - الخريطة

final class R1Line: MKPolyline {
    var isBlocked = false
}

final class R1ServerAnnotation: MKPointAnnotation {
    var ip = ""
    var color: UIColor = .systemOrange
}

struct R1MapView: UIViewRepresentable {
    let home: CLLocationCoordinate2D
    let radiusKm: Double
    let servers: [R1Server]
    let decisions: [String: String]
    let onSetHome: (CLLocationCoordinate2D) -> Void
    let onSelect: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSetHome: onSetHome, onSelect: onSelect) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        // خريطة هادية: بدون تضاريس ولا محلات، تبين أسماء الدول بس
        if #available(iOS 16.0, *) {
            let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            cfg.pointOfInterestFilter = .excludingAll
            cfg.showsTraffic = false
            map.preferredConfiguration = cfg
        } else {
            map.mapType = .mutedStandard
            map.pointOfInterestFilter = .excludingAll
        }
        map.showsBuildings = false
        map.showsCompass = false
        map.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator,
                                                              action: #selector(Coordinator.longPress(_:))))
        map.setRegion(MKCoordinateRegion(center: home, latitudinalMeters: radiusKm * 2600,
                                         longitudinalMeters: radiusKm * 2600), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSetHome = onSetHome
        context.coordinator.onSelect = onSelect
        // نعيد الرسم بس إذا تغيّر شي (عشان ما تعلق الخريطة)
        let signature = "\(home.latitude),\(home.longitude),\(radiusKm)|" +
            servers.map { "\($0.ip):\(decisions[$0.ip] ?? "")" }.joined(separator: ",")
        guard signature != context.coordinator.lastSignature else { return }
        context.coordinator.lastSignature = signature
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        map.addOverlay(MKCircle(center: home, radius: radiusKm * 1000))

        let homePin = MKPointAnnotation()
        homePin.coordinate = home
        homePin.title = "موقعك"
        map.addAnnotation(homePin)

        let homeLoc = CLLocation(latitude: home.latitude, longitude: home.longitude)
        var coords: [CLLocationCoordinate2D] = [home]
        for s in servers {
            guard let lat = s.lat, let lon = s.lon else { continue }
            let a = R1ServerAnnotation()
            a.ip = s.ip
            a.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            coords.append(a.coordinate)
            a.title = s.city.isEmpty ? s.countryAR : "\(s.countryAR)\n\(s.city)"
            a.subtitle = s.ip
            if coords.count <= 13 {
                let line = R1Line(coordinates: [home, a.coordinate], count: 2)
                line.isBlocked = decisions[s.ip] == ServerDecision.block.rawValue
                map.addOverlay(line)
            }
            let inside = homeLoc.distance(from: CLLocation(latitude: lat, longitude: lon)) / 1000 <= radiusKm
            switch decisions[s.ip] {
            case ServerDecision.block.rawValue: a.color = .systemRed
            case ServerDecision.allow.rawValue: a.color = UIColor(red: 0.24, green: 0.88, blue: 0.56, alpha: 1)
            default: a.color = inside ? UIColor(red: 0.37, green: 0.91, blue: 1.0, alpha: 1) : .systemOrange
            }
            map.addAnnotation(a)
        }

        // لما تتغير السيرفرات، نحرك الخريطة عشان تبينها كلها مع موقعك
        let ids = servers.map(\.ip).sorted().joined(separator: ",")
        if ids != context.coordinator.lastIDs, coords.count > 1 {
            context.coordinator.lastIDs = ids
            var rect = MKMapRect.null
            for c in coords {
                let p = MKMapPoint(c)
                rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1))
            }
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 70, left: 50, bottom: 50, right: 50), animated: true)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var lastIDs = ""
        var lastSignature = ""
        var onSetHome: (CLLocationCoordinate2D) -> Void
        var onSelect: (String) -> Void
        init(onSetHome: @escaping (CLLocationCoordinate2D) -> Void, onSelect: @escaping (String) -> Void) {
            self.onSetHome = onSetHome
            self.onSelect = onSelect
        }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map = g.view as? MKMapView else { return }
            onSetHome(map.convert(g.location(in: map), toCoordinateFrom: map))
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let line = overlay as? R1Line {
                let r = MKPolylineRenderer(polyline: line)
                r.strokeColor = line.isBlocked ? UIColor.systemRed.withAlphaComponent(0.6)
                                               : UIColor(red: 0.37, green: 0.91, blue: 1.0, alpha: 0.55)
                r.lineWidth = 1.5
                r.lineDashPattern = [4, 4]
                return r
            }
            guard let c = overlay as? MKCircle else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKCircleRenderer(circle: c)
            r.fillColor = UIColor(red: 0.37, green: 0.91, blue: 1.0, alpha: 0.13)
            r.strokeColor = UIColor(red: 0.37, green: 0.91, blue: 1.0, alpha: 0.9)
            r.lineWidth = 2
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let v = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
            v.displayPriority = .required
            if let s = annotation as? R1ServerAnnotation {
                v.markerTintColor = s.color
                v.glyphImage = UIImage(systemName: "server.rack") ?? UIImage(systemName: "circle.fill")
                v.canShowCallout = false
                v.titleVisibility = .visible
                v.subtitleVisibility = .hidden
                v.transform = CGAffineTransform(scaleX: 1.25, y: 1.25)
            } else {
                v.markerTintColor = UIColor(red: 0.54, green: 0.17, blue: 0.89, alpha: 1)
                v.glyphImage = UIImage(systemName: "house.fill")
                v.canShowCallout = true
            }
            return v
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let s = view.annotation as? R1ServerAnnotation {
                onSelect(s.ip)
                mapView.deselectAnnotation(s, animated: false)
            }
        }
    }
}

// MARK: - لوحة NetDuma R1

struct R1Panel: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject var r1: R1Controller
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("homeLat") private var homeLat = 24.7136
    @AppStorage("homeLon") private var homeLon = 46.6753
    @AppStorage("r1RadiusKm") private var radiusKm = 1500.0
    @AppStorage("r1PingAssist") private var pingAssist = 0.0
    @AppStorage("r1Filter") private var filterOn = true
    @AppStorage("r1Strict") private var strictOn = true
    @AppStorage("r1Black") private var denyLimit = 10
    @AppStorage("r1White") private var allowLimit = 80
    @State private var selected: R1Server?
    @State private var homeChanged = false

    private var home: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: homeLat, longitude: homeLon) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !r1.isR1 {
                GlassCard(title: "NetDuma R1 مو متصل", icon: "exclamationmark.triangle.fill", highlighted: true) {
                    Text("اختر NetDuma R1 من \"بيانات الراوتر\" في تبويب الراوتر، واضغط اتصال، وخل جوالك على واي فاي الـ R1.")
                        .font(.system(size: 14)).foregroundColor(.white)
                    Button("اختر NetDuma R1") { router.switchProfile(.netdumaR1) }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }
            }

            if let s = r1.status {
                Text(s).font(.footnote).foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .glass(cornerRadius: 16)
            }

            if r1.isR1 { R1DoctorCard() }

            R1MapView(home: home, radiusKm: radiusKm, servers: r1.servers, decisions: r1.decisions,
                      onSetHome: { c in
                          homeLat = c.latitude
                          homeLon = c.longitude
                          homeChanged = true
                      },
                      onSelect: { ip in selected = r1.servers.first { $0.ip == ip } })
                .frame(height: hSize == .regular ? 520 : 360)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))

            if homeChanged {
                Button("أرسل موقعي الجديد للـ R1") {
                    Task { await r1.setHome(lat: homeLat, lon: homeLon); homeChanged = false }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
            }

            presetCard
            filterCard
            serversCard
            decisionsCard
            thresholdsCard
        }
        .sheet(item: $selected) { s in
            R1ServerDetail(server: s, r1: r1)
        }
    }

    private var presetCard: some View {
        GlassCard(title: "اختصار", icon: "bolt.circle.fill", highlighted: r1.presetKm != nil) {
            HStack(spacing: 10) {
                ForEach([1000, 1500], id: \.self) { km in
                    Button {
                        Task {
                            await r1.applyPreset(km: km)
                            radiusKm = Double(km)
                            filterOn = true
                            strictOn = true
                            pingAssist = 0
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text("\(km) كم").font(.system(size: 22, weight: .bold, design: .rounded))
                            Text("بنق ≤ 30ms").font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 76)
                        .glass(cornerRadius: 18, highlighted: r1.presetKm == km)
                    }
                    .buttonStyle(.plain)
                    .disabled(r1.busy)
                }
            }
            if r1.busy { ProgressView().tint(.white).frame(maxWidth: .infinity) }
            if let km = r1.presetKm {
                HStack {
                    Text("شغّال: \(km) كم • بنق ≤ 30ms").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.green)
                    Spacer()
                    Button("إيقاف") { r1.stopPreset() }.buttonStyle(SecondaryGlassButtonStyle())
                }
            }
            Text("بضغطة: يضبط موقعك والدائرة والفلتر وStrict، ويصحّح مواقع السيرفرات، ويسمح للي داخل المسافة وبنقه 30 أو أقل، ويحظر اللي فوق 30. شغّل \"التحديث المباشر\" وأنت تبحث عن قيم عشان يطبّقها على السيرفرات الجديدة. قراراتك اليدوية ما يغيّرها.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
    }

    private var filterCard: some View {
        GlassCard(title: "Geo-Filter", icon: "scope") {
            HStack {
                Text("حجم الدائرة").font(.system(size: 14)).foregroundColor(Theme.secondaryText)
                Spacer()
                Text("\(Int(radiusKm)) كم").font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(.white)
            }
            Slider(value: $radiusKm, in: 200...14000, step: 50, onEditingChanged: { editing in
                if !editing { Task { await r1.setRadius(Int(radiusKm)) } }
            })
            .tint(Theme.cyan)

            Toggle(isOn: Binding(get: { filterOn }, set: { v in filterOn = v; Task { await r1.setFilter(v) } })) {
                Text("الفلتر للبلايستيشن").font(.system(size: 15)).foregroundColor(.white)
            }
            .tint(Theme.cyan)
            Toggle(isOn: Binding(get: { strictOn }, set: { v in strictOn = v; Task { await r1.setStrict(v) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strict Mode").font(.system(size: 15)).foregroundColor(.white)
                    Text("لازم يكون شغّال في Call of Duty عشان يمنع السيرفرات برا الدائرة")
                        .font(.system(size: 11)).foregroundColor(Theme.secondaryText)
                }
            }
            .tint(Theme.cyan)

            HStack {
                Text("Ping Assist").font(.system(size: 14)).foregroundColor(Theme.secondaryText)
                Spacer()
                Text("\(Int(pingAssist)) ms").font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(.white)
            }
            Slider(value: $pingAssist, in: 0...200, step: 1, onEditingChanged: { editing in
                if !editing { Task { await r1.setPingAssist(Int(pingAssist)) } }
            })
            .tint(Theme.purple)
            Text("Ping Assist يسمح بسيرفرات برا الدائرة إذا بنقها أقل من هالرقم. 0 = يطفيه.")
                .font(.footnote).foregroundColor(Theme.secondaryText)

            HStack(spacing: 8) {
                Button("مسح الحظر المؤقت") { Task { await r1.flushBans() } }
                    .buttonStyle(SecondaryGlassButtonStyle())
                Button("أرسل موقعي") { Task { await r1.setHome(lat: homeLat, lon: homeLon) } }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
            Text("اضغط مطوّل على الخريطة عشان تغيّر موقعك.").font(.footnote).foregroundColor(Theme.secondaryText)
        }
    }

    private var serversCard: some View {
        GlassCard(title: "سيرفرات اللعبة الحين", icon: "server.rack") {
            HStack(spacing: 8) {
                if !r1.devices.isEmpty {
                    Menu {
                        ForEach(r1.devices) { d in
                            Button("\(d.name) • \(d.ip)") { r1.consoleMAC = d.mac }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "gamecontroller.fill")
                            Text(r1.devices.first { $0.mac == r1.consoleMAC }?.name ?? "اختر الجهاز")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .glassCapsule()
                    }
                }
                Button {
                    Task { await r1.refreshServers() }
                } label: {
                    HStack(spacing: 6) {
                        if r1.busy { ProgressView().tint(.white) }
                        Image(systemName: "arrow.clockwise")
                        Text("تحديث")
                    }
                }
                .buttonStyle(SecondaryGlassButtonStyle())
            }
            Button {
                Task { await r1.fixAllLocations() }
            } label: {
                Label("صحّح مواقع السيرفرات في الـ R1", systemImage: "mappin.and.ellipse")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryGlassButtonStyle())
            .disabled(r1.servers.isEmpty || r1.busy)
            Toggle(isOn: Binding(get: { r1.live }, set: { r1.setLive($0) })) {
                Text("تحديث مباشر كل 4 ثواني").font(.system(size: 14)).foregroundColor(.white)
            }
            .tint(Theme.cyan)

            HStack(spacing: 8) {
                ForEach(0..<2, id: \.self) { i in
                    Button { r1.sortMode = i } label: {
                        Label(i == 0 ? "الأقل بنق" : "الأقرب مسافة", systemImage: i == 0 ? "bolt.fill" : "location.fill")
                            .font(.system(size: 13, weight: r1.sortMode == i ? .bold : .regular))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .glass(cornerRadius: 12, highlighted: r1.sortMode == i)
                    }
                    .buttonStyle(.plain)
                }
            }

            if r1.servers.isEmpty {
                Text("ادخل اللوبي أو ابحث عن قيم، بعدين اضغط تحديث. السيرفرات تطلع هنا وعلى الخريطة، واضغط على أي واحد عشان تفحصه أو تحظره.")
                    .font(.system(size: 13)).foregroundColor(Theme.secondaryText)
            }
            ForEach(Array(r1.servers.enumerated()), id: \.element.id) { index, s in
                Button { selected = s } label: {
                    serverRow(ip: s.ip, place: s.r1Category == "bd" ? s.place + " • محظور بالمسافة" : s.place,
                              decision: r1.decision(s.ip), rank: index + 1, ping: s.bestPing, km: s.distanceKm)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var decisionsCard: some View {
        GlassCard(title: "قراراتك المحفوظة", icon: "list.bullet.rectangle") {
            if r1.decisions.isEmpty {
                Text("لما تحظر أو تسمح لسيرفر، يتحفظ هنا.").font(.system(size: 13)).foregroundColor(Theme.secondaryText)
            }
            ForEach(r1.decisions.keys.sorted(), id: \.self) { ip in
                HStack {
                    serverRow(ip: ip, place: r1.decisionPlaces[ip] ?? "", decision: r1.decision(ip))
                    Button { Task { await r1.reset(ip: ip) } } label: {
                        Image(systemName: "arrow.uturn.backward").foregroundColor(.white).frame(width: 40, height: 40).glassCapsule()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("رجّعه عادي")
                }
            }
        }
    }

    private var thresholdsCard: some View {
        GlassCard(title: "Deny & Allow", icon: "slider.horizontal.below.rectangle") {
            HStack {
                Text("حد الحظر (أحمر)").font(.system(size: 14)).foregroundColor(Theme.secondaryText)
                Spacer()
                Text("\(denyLimit)%").foregroundColor(.red).font(.system(size: 15, weight: .semibold))
            }
            Slider(value: Binding(get: { Double(denyLimit) }, set: { denyLimit = Int($0) }), in: 0...100, step: 1,
                   onEditingChanged: { e in if !e { Task { await r1.setThresholds(deny: denyLimit, allow: max(allowLimit, denyLimit)) } } })
                .tint(.red)
            HStack {
                Text("حد السماح (أخضر)").font(.system(size: 14)).foregroundColor(Theme.secondaryText)
                Spacer()
                Text("\(allowLimit)%").foregroundColor(Theme.green).font(.system(size: 15, weight: .semibold))
            }
            Slider(value: Binding(get: { Double(allowLimit) }, set: { allowLimit = Int($0) }), in: 0...100, step: 1,
                   onEditingChanged: { e in if !e { Task { await r1.setThresholds(deny: min(denyLimit, allowLimit), allow: allowLimit) } } })
                .tint(Theme.green)
            Text("السيرفر اللي جودته تحت الحد الأحمر ينحظر، وفوق الأخضر ينسمح دايم. الحظر في التطبيق يحط الجودة 0% والسماح 100%.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
    }

    private func serverRow(ip: String, place: String, decision: ServerDecision?,
                           rank: Int? = nil, ping: Double? = nil, km: Double? = nil) -> some View {
        HStack(spacing: 10) {
            if let rank {
                Text("\(rank)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(decision == .block ? Color.red.opacity(0.7) : (decision == .allow ? Theme.green.opacity(0.6) : Color.white.opacity(rank == 1 ? 0.3 : 0.12))))
            } else {
                Circle()
                    .fill(decision == .block ? Color.red : (decision == .allow ? Theme.green : Theme.cyan))
                    .frame(width: 10, height: 10)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(ip).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundColor(.white)
                    .environment(\.layoutDirection, .leftToRight)
                if !place.isEmpty { Text(place).font(.system(size: 12)).foregroundColor(Theme.secondaryText) }
            }
            Spacer()
            if ping != nil || km != nil {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ping.map { String(format: "%.0f ms", $0) } ?? "— ms")
                        .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundColor(ping.map { $0 < 50 ? Theme.green : ($0 < 100 ? Theme.orange : .red) } ?? Theme.secondaryText)
                    Text(km.map { "\(Int($0)) كم" } ?? "—")
                        .font(.system(size: 11)).foregroundColor(Theme.secondaryText)
                }
            }
            if let d = decision {
                Text(d == .block ? "محظور" : "مسموح")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(d == .block ? .red : Theme.green)
            }
        }
        .padding(10)
        .glass(cornerRadius: 14)
    }
}

// MARK: - تفاصيل السيرفر: بنق واستقرار + حظر / سماح

struct R1ServerDetail: View {
    let server: R1Server
    @ObservedObject var r1: R1Controller
    @Environment(\.presentationMode) private var presentationMode
    @AppStorage("homeLat") private var homeLat = 24.7136
    @AppStorage("homeLon") private var homeLon = 46.6753
    @State private var pingTask: Task<Void, Never>?
    @State private var r1Loc: (Double, Double)?

    private var locationWarning: String? {
        guard let loc = r1Loc, let lat = server.lat, let lon = server.lon else { return nil }
        let km = CLLocation(latitude: lat, longitude: lon).distance(from: CLLocation(latitude: loc.0, longitude: loc.1)) / 1000
        return km > 500 ? "الـ R1 حاط هالسيرفر في مكان غلط (يبعد \(Int(km)) كم عن مكانه الحقيقي)، فممكن يحظره وهو قريب منك." : nil
    }

    private var samples: [Double] { r1.pingSamples }
    private var avg: Double? { samples.isEmpty ? nil : samples.reduce(0, +) / Double(samples.count) }
    private var jitter: Double? {
        let d = zip(samples, samples.dropFirst()).map { abs($0 - $1) }
        return d.isEmpty ? nil : d.reduce(0, +) / Double(d.count)
    }
    private var loss: Double {
        let total = samples.count + r1.pingLost
        return total == 0 ? 0 : Double(r1.pingLost) / Double(total) * 100
    }
    private var distanceKm: Int? {
        guard let lat = server.lat, let lon = server.lon else { return nil }
        return Int(CLLocation(latitude: homeLat, longitude: homeLon).distance(from: CLLocation(latitude: lat, longitude: lon)) / 1000)
    }
    private var verdict: (String, Color) {
        guard let a = avg, let j = jitter, samples.count >= 5 else { return ("يقيس...", Theme.secondaryText) }
        if loss > 3 || j > 15 { return ("غير مستقر", .red) }
        if a < 50 && j < 6 { return ("ممتاز ومستقر", Theme.green) }
        if a < 90 && j < 10 { return ("جيد", Theme.mint) }
        return ("بعيد / بنق عالي", Theme.orange)
    }

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: server.ip, subtitle: server.place.isEmpty ? "سيرفر لعبة" : server.place) {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }

                GlassCard(title: "البنق المباشر (من الـ R1)", icon: "waveform.path.ecg", highlighted: true) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(samples.last.map { String(format: "%.0f", $0) } ?? "—")
                            .font(.system(size: 52, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundColor(.white).numericTransition()
                        Text("ms").foregroundColor(Theme.secondaryText)
                        Spacer()
                        Text(verdict.0).font(.system(size: 15, weight: .bold)).foregroundColor(verdict.1)
                    }
                    Sparkline(values: samples)
                        .frame(height: 70)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        MetricTile(title: "المعدل", value: avg.map { String(format: "%.0f", $0) }, unit: "ms", icon: "gauge", tint: Theme.cyan)
                        MetricTile(title: "التذبذب", value: jitter.map { String(format: "%.1f", $0) }, unit: "ms", icon: "waveform.path", tint: Theme.mint)
                        MetricTile(title: "أقل / أعلى", value: samples.isEmpty ? nil : String(format: "%.0f/%.0f", samples.min()!, samples.max()!), unit: "ms", icon: "arrow.up.arrow.down", tint: Theme.purple)
                        MetricTile(title: "الضياع", value: String(format: "%.0f", loss), unit: "%", icon: "exclamationmark.triangle", tint: Theme.orange)
                    }
                    if let src = r1.pingSource, r1.pingRunning || !samples.isEmpty {
                        Text("مصدر القياس: \(src)").font(.footnote).foregroundColor(Theme.secondaryText)
                    }
                    if let e = r1.pingError { Text(e).font(.footnote).foregroundColor(Theme.orange) }
                    Button(r1.pingRunning ? "إيقاف القياس" : "ابدأ القياس") {
                        if r1.pingRunning { pingTask?.cancel() } else { startPing() }
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }

                GlassCard(title: "معلومات", icon: "info.circle") {
                    InfoRow(label: "الموقع", value: server.place.isEmpty ? "—" : server.place, mono: false)
                    InfoRow(label: "المسافة عنك", value: distanceKm.map { "\($0) كم" } ?? "—", mono: false)
                    InfoRow(label: "الحالة", value: r1.decision(server.ip) == .block ? "محظور" : (r1.decision(server.ip) == .allow ? "مسموح" : "عادي"), mono: false)
                    if let c = server.r1CategoryText {
                        Text(c).font(.footnote).foregroundColor(Theme.orange)
                    }
                    InfoRow(label: "موقعه عند الـ R1", value: r1Loc.map { String(format: "%.0f، %.0f", $0.0, $0.1) } ?? "—", mono: false)
                    if let w = locationWarning {
                        Text(w).font(.footnote).foregroundColor(Theme.orange)
                        Button("صحّح موقعه في الـ R1") {
                            Task {
                                if await r1.fixLocation(server) {
                                    r1Loc = await r1.r1Location(server.ip)
                                    r1.status = "✅ صحّحت موقع \(server.ip) في الـ R1."
                                }
                            }
                        }
                        .buttonStyle(SecondaryGlassButtonStyle())
                    }
                }
                .task { r1Loc = await r1.r1Location(server.ip) }

                HStack(spacing: 10) {
                    Button {
                        Task { await r1.block(server) }
                    } label: {
                        Label("حظر نهائي", systemImage: "nosign")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Capsule().fill(Color.red.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    Button {
                        Task { await r1.allow(server) }
                    } label: {
                        Label("سماح", systemImage: "checkmark.seal.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Capsule().fill(Theme.green.opacity(0.75)))
                    }
                    .buttonStyle(.plain)
                }
                if r1.decision(server.ip) != nil {
                    Button("رجّعه عادي (Reset)") { Task { await r1.reset(ip: server.ip) } }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }
                if let s = r1.status {
                    Text(s).font(.footnote).foregroundColor(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { startPing() }
        .onDisappear { pingTask?.cancel() }
    }

    private func startPing() {
        pingTask?.cancel()
        pingTask = Task { await r1.startPing(server.ip) }
    }
}

struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let pts = Array(values.suffix(60))
            let maxV = max(pts.max() ?? 1, 1)
            let minV = min(pts.min() ?? 0, maxV - 1)
            Path { p in
                for (i, v) in pts.enumerated() {
                    let x = pts.count > 1 ? geo.size.width * CGFloat(i) / CGFloat(pts.count - 1) : 0
                    let y = geo.size.height * (1 - CGFloat((v - minV) / (maxV - minV)))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(LinearGradient(colors: [Theme.cyan, Theme.purple], startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
