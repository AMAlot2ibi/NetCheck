import SwiftUI
import UIKit

// MARK: - أدوات قياس البنق

enum LatencyTarget: String, CaseIterable, Identifiable {
    case cloudflare, awsBahrain, awsUAE, google
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cloudflare: return "Cloudflare (الأقرب)"
        case .awsBahrain: return "AWS البحرين (سيرفرات ألعاب)"
        case .awsUAE: return "AWS الإمارات"
        case .google: return "Google"
        }
    }
    /// كذا عنوان لكل سيرفر: نستخدم أول واحد يرد
    var hosts: [String] {
        switch self {
        case .cloudflare: return ["speed.cloudflare.com", "one.one.one.one"]
        case .awsBahrain: return ["dynamodb.me-south-1.amazonaws.com", "s3.me-south-1.amazonaws.com",
                                  "sts.me-south-1.amazonaws.com", "ec2.me-south-1.amazonaws.com"]
        case .awsUAE: return ["dynamodb.me-central-1.amazonaws.com", "s3.me-central-1.amazonaws.com",
                              "sts.me-central-1.amazonaws.com", "ec2.me-central-1.amazonaws.com"]
        case .google: return ["dns.google", "www.google.com"]
        }
    }
    var host: String { hosts[0] }

    @MainActor private static var working: [String: String] = [:]

    /// أول عنوان يرد (ونحفظه عشان المرات الجاية)
    @MainActor func resolveHost() async -> String? {
        if let h = Self.working[rawValue], await TCPPing.once(host: h, port: 443, timeout: 2) != nil { return h }
        for h in hosts {
            if await TCPPing.once(host: h, port: 443, timeout: 2) != nil {
                Self.working[rawValue] = h
                return h
            }
        }
        return nil
    }
}

extension Array where Element == Double {
    var medianValue: Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
    var jitterValue: Double? {
        guard count > 1 else { return nil }
        let d = zip(self, dropFirst()).map { abs($0 - $1) }
        return d.reduce(0, +) / Double(d.count)
    }
}

// MARK: - ارتفاع البنق وقت التحميل (Bufferbloat)

@MainActor
final class BufferbloatModel: ObservableObject {
    @Published var running = false
    @Published var phase = ""
    @Published var idle: Double?
    @Published var loadedDown: Double?
    @Published var loadedUp: Double?
    @Published var downMbps: Double?
    @Published var upMbps: Double?
    @AppStorage("lastBloatGrade") var lastGrade = ""
    private var task: Task<Void, Never>?

    var grade: String? {
        guard let i = idle else { return nil }
        let worst = Swift.max((loadedDown ?? i) - i, (loadedUp ?? i) - i)
        switch worst {
        case ..<5: return "A+"
        case ..<30: return "A"
        case ..<60: return "B"
        case ..<200: return "C"
        case ..<400: return "D"
        default: return "F"
        }
    }

    func start() {
        guard !running else { task?.cancel(); return }
        task = Task { await run() }
    }

    private func run() async {
        running = true
        defer { running = false; phase = "" }
        idle = nil; loadedDown = nil; loadedUp = nil; downMbps = nil; upMbps = nil
        let host = LatencyTarget.cloudflare.host
        phase = "البنق والنت فاضي..."
        _ = await TCPPing.once(host: host, port: 443)
        var s: [Double] = []
        for _ in 0..<10 {
            if Task.isCancelled { return }
            if let v = await TCPPing.once(host: host, port: 443) { s.append(v) }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        idle = s.medianValue
        phase = "البنق وقت التحميل..."
        let d = await loaded(upload: false, host: host)
        loadedDown = d.0; downMbps = d.1
        if Task.isCancelled { return }
        phase = "البنق وقت الرفع..."
        let u = await loaded(upload: true, host: host)
        loadedUp = u.0; upMbps = u.1
        if let g = grade { lastGrade = g }
    }

    /// يحمّل/يرفع بقوة 8 ثواني ويقيس البنق بنفس الوقت
    private func loaded(upload: Bool, host: String) async -> (Double?, Double?) {
        let counter = TransferCounter()
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: counter, delegateQueue: OperationQueue())
        defer { session.invalidateAndCancel() }
        var payload = Data(count: upload ? 4_000_000 : 0)
        if upload {
            let n = payload.count
            payload.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        }
        let body = payload
        let start: @Sendable (URLSession) -> Void = { s in
            if upload {
                var req = URLRequest(url: cacheBusted(URL(string: "https://speed.cloudflare.com/__up")!))
                req.httpMethod = "POST"
                s.uploadTask(with: req, from: body).resume()
            } else {
                s.dataTask(with: cacheBusted(URL(string: "https://speed.cloudflare.com/__down?bytes=100000000")!)).resume()
            }
        }
        counter.restart = start
        counter.active = true
        for _ in 0..<6 { start(session) }
        let t0 = CFAbsoluteTimeGetCurrent()
        try? await Task.sleep(nanoseconds: 1_500_000_000)   // نخلي الخط يمتلي أول
        var samples: [Double] = []
        while CFAbsoluteTimeGetCurrent() - t0 < 9, !Task.isCancelled {
            if let v = await TCPPing.once(host: host, port: 443, timeout: 3) { samples.append(v) }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        let secs = CFAbsoluteTimeGetCurrent() - t0
        counter.active = false
        counter.restart = nil
        let mbps = Double(counter.bytes) * 8 / secs / 1_000_000
        return (samples.medianValue, mbps > 0 ? mbps : nil)
    }
}

struct BufferbloatCard: View {
    @StateObject private var model = BufferbloatModel()

    private func gradeColor(_ g: String?) -> Color {
        switch g {
        case "A+", "A": return Theme.green
        case "B": return Theme.mint
        case "C": return Theme.orange
        case nil: return Theme.secondaryText
        default: return .red
        }
    }

    var body: some View {
        GlassCard(title: "ارتفاع البنق وقت التحميل", icon: "chart.line.uptrend.xyaxis") {
            HStack(alignment: .center, spacing: 14) {
                Text(model.grade ?? "—")
                    .font(.pulse(size: 46, weight: .heavy, design: .rounded))
                    .foregroundColor(gradeColor(model.grade))
                    .frame(width: 84, height: 84)
                    .glass(cornerRadius: 22, highlighted: model.grade != nil)
                VStack(alignment: .leading, spacing: 6) {
                    row("النت فاضي", model.idle)
                    row("وقت التحميل", model.loadedDown, base: model.idle)
                    row("وقت الرفع", model.loadedUp, base: model.idle)
                }
            }
            if !model.phase.isEmpty {
                HStack(spacing: 8) { ProgressView().tint(Theme.text); Text(model.phase).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            }
            Button(model.running ? "إيقاف" : "ابدأ الفحص") { model.start() }
                .buttonStyle(PrimaryGlassButtonStyle())
            Text("يقيس كم يرتفع البنق إذا أحد في البيت حمّل أو رفع. A أو A+ ممتاز للألعاب. إذا طلع C أو أقل، اللّاق يجيك من التحميل على نفس الخط، والحل تخفيف التحميل وقت اللعب أو تفعيل QoS إذا الراوتر يدعمه.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
    }

    private func row(_ t: String, _ v: Double?, base: Double? = nil) -> some View {
        HStack {
            Text(t).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Spacer()
            Text(v.map { String(format: "%.0f ms", $0) } ?? "—").font(.pulse(size: 15, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
            if let v, let b = base {
                Text(String(format: "+%.0f", Swift.max(0, v - b))).font(.pulse(size: 12, weight: .semibold))
                    .foregroundColor(v - b < 30 ? Theme.green : (v - b < 100 ? Theme.orange : .red))
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}

// MARK: - مراقبة البنق لمدة طويلة

@MainActor
final class PingMonitorModel: ObservableObject {
    @Published var running = false
    @Published var samples: [Double?] = []
    @Published var elapsed = 0
    @Published var error: String?
    @Published var usedHost: String?
    @AppStorage("monitorTarget") var targetRaw = LatencyTarget.awsBahrain.rawValue
    @AppStorage("monitorMinutes") var minutes = 5
    private var task: Task<Void, Never>?

    var target: LatencyTarget { LatencyTarget(rawValue: targetRaw) ?? .awsBahrain }
    var ok: [Double] { samples.compactMap { $0 } }
    var loss: Double { samples.isEmpty ? 0 : Double(samples.filter { $0 == nil }.count) / Double(samples.count) * 100 }
    var spikes: Int {
        guard let m = ok.medianValue else { return 0 }
        return ok.filter { $0 > m + 30 }.count
    }

    func toggle() {
        if running { task?.cancel(); return }
        task = Task { await run() }
    }

    private func run() async {
        running = true
        defer { running = false }
        samples = []
        elapsed = 0
        error = nil
        guard let host = await target.resolveHost() else {
            error = "⚠️ \(target.title) ما رد على أي عنوان من شبكتك. جرب سيرفر ثاني."
            return
        }
        usedHost = host
        let total = minutes * 60
        while elapsed < total && !Task.isCancelled {
            let t0 = Date()
            samples.append(await TCPPing.once(host: host, port: 443, timeout: 2))
            if samples.count > 1200 { samples.removeFirst() }
            let wait = Swift.max(0, 1 - Date().timeIntervalSince(t0))
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            elapsed += 1
        }
    }
}

struct PingMonitorCard: View {
    @StateObject private var model = PingMonitorModel()

    var body: some View {
        GlassCard(title: "مراقبة البنق على سيرفرات الألعاب", icon: "waveform.path.ecg") {
            Picker("", selection: $model.targetRaw) {
                ForEach(LatencyTarget.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.menu)
            .tint(Theme.text)
            .disabled(model.running)
            Picker("", selection: $model.minutes) {
                Text("دقيقة").tag(1)
                Text("5 دقايق").tag(5)
                Text("10 دقايق").tag(10)
            }
            .pickerStyle(.segmented)
            .disabled(model.running)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                tile("المتوسط", model.ok.isEmpty ? nil : String(format: "%.0f", model.ok.reduce(0, +) / Double(model.ok.count)), "ms")
                tile("أقل / أعلى", model.ok.isEmpty ? nil : String(format: "%.0f / %.0f", model.ok.min() ?? 0, model.ok.max() ?? 0), "ms")
                tile("التذبذب", model.ok.jitterValue.map { String(format: "%.1f", $0) }, "ms")
                tile("ضياع", model.samples.isEmpty ? nil : String(format: "%.1f", model.loss), "%")
                tile("قفزات", model.samples.isEmpty ? nil : "\(model.spikes)", "+30ms")
                tile("الوقت", "\(model.elapsed / 60):" + String(format: "%02d", model.elapsed % 60), "/ \(model.minutes)د")
            }
            if !model.ok.isEmpty {
                Sparkline(values: Array(model.ok.suffix(120)))
                    .frame(height: 60)
                    .environment(\.layoutDirection, .leftToRight)
            }
            if let e = model.error { Text(e).font(.pulse(size: 13)).foregroundColor(Theme.orange) }
            if let h = model.usedHost, model.running || !model.samples.isEmpty {
                Text("يقيس على \(h)").font(.pulse(size: 11)).foregroundColor(Theme.secondaryText)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Button(model.running ? "إيقاف" : "ابدأ المراقبة") { model.toggle() }
                .buttonStyle(PrimaryGlassButtonStyle())
            Text("قراءة كل ثانية. القفزات = مرات طلع فيها البنق أعلى من المعتاد بـ 30ms. إذا كثرت القفزات أو الضياع، جرب \"اختبار الترددات للألعاب\" في تبويب البلايستيشن.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
    }

    private func tile(_ t: String, _ v: String?, _ unit: String) -> some View {
        VStack(spacing: 2) {
            Text(t).font(.pulse(size: 11)).foregroundColor(Theme.secondaryText)
            Text(v ?? "—").font(.pulse(size: 16, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .environment(\.layoutDirection, .leftToRight)
            Text(unit).font(.pulse(size: 10)).foregroundColor(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .glass(cornerRadius: 14)
    }
}

// MARK: - السوني من الراوتر + IP ثابت

struct PS5Info: Equatable {
    var ip = ""
    var mac = ""
    var name = ""
    var iface = ""      // Ethernet / Wireless
    var speed = 0       // سرعة الكيبل
    var rssi = 0
    var frequency = ""
}

@MainActor
final class PS5Model: ObservableObject {
    @Published var info: PS5Info?
    @Published var reserved: [[String: String]] = []
    @Published var staticSupported = true
    @Published var status: String?
    @Published var busy = false
    @Published var wifiHosts: [[String: Any]] = []

    static let hostsJS = """
    try {
      const r = await fetch('/api/system/HostInfo', { credentials: 'include', cache: 'no-store' });
      const t = (await r.text()).trim();
      if (t.startsWith('[')) return t;
      const c = new DOMParser().parseFromString(t, 'text/xml').querySelector('error code')?.textContent;
      if (c === '100003' || c === '125002') return 'ERR_LOGIN';
    } catch (e) {}
    try {
      const r = await fetch('/api/lan/HostInfo', { credentials: 'include', cache: 'no-store' });
      const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
      const c = doc.querySelector('error code')?.textContent;
      if (c === '100003' || c === '125002') return 'ERR_LOGIN';
      const out = Array.from(doc.querySelectorAll('Host')).map(h => {
        const o = {}; Array.from(h.children).forEach(x => o[x.tagName] = x.textContent); return o;
      });
      return JSON.stringify(out);
    } catch (e) { return 'ERR_NOAPI'; }
    """

    static let staticReadJS = """
    try {
      const r = await fetch('/api/dhcp/static-addr-info', { credentials: 'include', cache: 'no-store' });
      const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
      const c = doc.querySelector('error code')?.textContent;
      if (c) return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c;
      if (!doc.querySelector('response')) return 'ERR_NOAPI';
      return JSON.stringify(Array.from(doc.querySelectorAll('Hosts > Host')).map(h => {
        const o = {}; Array.from(h.children).forEach(x => o[x.tagName] = (x.textContent || '').trim()); return o;
      }));
    } catch (e) { return 'ERR_NOAPI'; }
    """

    static let staticWriteJS = """
    const sd = parse(await get('/api/dhcp/static-addr-info'));
    const sc = sd.querySelector('error code')?.textContent;
    if (sc) return (sc === '100003' || sc === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + sc;
    const g = (h, t) => (h.querySelector(t)?.textContent || '').trim();
    const list = Array.from(sd.querySelectorAll('Hosts > Host'))
      .filter(h => g(h, 'HostHw').toLowerCase() !== MAC.toLowerCase() && g(h, 'HostIp') !== IP)
      .map(h => ({ mac: g(h, 'HostHw'), ip: g(h, 'HostIp'), en: g(h, 'HostEnabled') || '1' }));
    if (ADD) list.push({ mac: MAC, ip: IP, en: '1' });
    const body = '<?xml version="1.0" encoding="UTF-8"?><request><Hosts>' + list.map((h, i) =>
      `<Host><HostIndex>${i + 1}</HostIndex><HostHw>${h.mac}</HostHw><HostIp>${h.ip}</HostIp><HostEnabled>${h.en}</HostEnabled></Host>`).join('') + '</Hosts></request>';
    return await post('/api/dhcp/static-addr-info', body);
    """

    func load(router: RouterController) async {
        busy = true
        defer { busy = false }
        status = nil
        let json = await router.withSession { await router.runJS(Self.hostsJS, args: [:]) }
        if let data = json.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            func str(_ d: [String: Any], _ keys: [String]) -> String {
                for k in keys { if let v = d[k] { let s = "\(v)"; if !s.isEmpty && s != "<null>" { return s } } }
                return ""
            }
            wifiHosts = arr.filter { str($0, ["InterfaceType"]).lowercased().contains("wireless") || ($0["WlanActive"] as? Bool) == true }
            let ps = arr.first { d in
                let tag = (str(d, ["VendorClassID"]) + " " + str(d, ["HostName", "ActualName"])).lowercased()
                return tag.contains("ps5") || tag.contains("playstation") || tag.contains("ps4")
            }
            if let d = ps {
                info = PS5Info(ip: str(d, ["IPAddress", "IpAddress"]).components(separatedBy: ";").first ?? "",
                               mac: str(d, ["MACAddress", "MacAddress"]),
                               name: str(d, ["ActualName", "HostName", "VendorClassID"]),
                               iface: str(d, ["InterfaceType"]),
                               speed: Int(str(d, ["EthernetSpeed"])) ?? 0,
                               rssi: { let v = Int(str(d, ["rssi"])) ?? 0; return v > 0 ? -v : v }(),
                               frequency: str(d, ["Frequency"]))
                if let ip = info?.ip, !ip.isEmpty { UserDefaults.standard.set(ip, forKey: "psIP") }
            } else {
                status = "ما لقيت البلايستيشن في أجهزة الراوتر. تأكد إنه شغال ومتصل."
            }
        } else if json == "ERR_LOGIN" {
            status = "⚠️ سجّل دخول للراوتر أول (تبويب الراوتر ← اتصال)."
        } else {
            status = "⚠️ ما قدرت أقرأ أجهزة الراوتر."
        }
        let s = await router.runJS(Self.staticReadJS, args: [:])
        if let data = s.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            reserved = arr
            staticSupported = true
        } else {
            reserved = []
            staticSupported = !s.hasPrefix("ERR_NOAPI") && !s.hasPrefix("ERR_READ")
        }
    }

    var isReserved: Bool {
        guard let i = info else { return false }
        return reserved.contains { ($0["HostHw"] ?? "").lowercased() == i.mac.lowercased() && ($0["HostIp"] ?? "") == i.ip }
    }

    func reserve(router: RouterController, ip: String, add: Bool = true) async {
        guard let i = info, !i.mac.isEmpty else { return }
        busy = true
        defer { busy = false }
        status = add ? "أحجز \(ip) للسوني..." : "أشيل الحجز..."
        let r = await router.withSession {
            await router.runJS(RouterController.tokenJS + Self.staticWriteJS, args: ["MAC": i.mac, "IP": ip, "ADD": add])
        }
        await load(router: router)
        let ok = add ? reserved.contains { ($0["HostHw"] ?? "").lowercased() == i.mac.lowercased() && $0["HostIp"] == ip }
                     : !reserved.contains { ($0["HostHw"] ?? "").lowercased() == i.mac.lowercased() }
        if ok { status = add ? "✅ انحجز \(ip) للسوني. ما راح يتغير بعد إعادة التشغيل." : "✅ انشال الحجز." }
        else { status = "⚠️ الراوتر ما حفظ الحجز (\(r.prefix(40))). سجّل لي الحجز من صفحة الراوتر (DHCP ← IP ثابت)." }
    }
}

struct PS5StaticIPCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject var model: PS5Model
    @State private var ip = ""

    var body: some View {
        GlassCard(title: "IP ثابت للسوني", icon: "pin.fill") {
            if let i = model.info {
                InfoRow(label: "الجهاز", value: i.name.isEmpty ? "PS5" : i.name, mono: false)
                InfoRow(label: "IP الحالي", value: i.ip)
                InfoRow(label: "MAC", value: i.mac)
                InfoRow(label: "الاتصال", value: i.iface.lowercased().contains("ether") ? "كيبل \(i.speed > 0 ? "\(i.speed) Mbps" : "")" : "واي فاي \(i.frequency) \(i.rssi != 0 ? "(\(i.rssi) dBm)" : "")", mono: false)
                if model.isReserved {
                    Label("محجوز: \(i.ip) ثابت للسوني", systemImage: "checkmark.seal.fill")
                        .font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.green)
                    Button("شيل الحجز") { Task { await model.reserve(router: router, ip: i.ip, add: false) } }
                        .buttonStyle(SecondaryGlassButtonStyle())
                } else if model.staticSupported {
                    FieldLabel("الـ IP اللي تبيه ثابت")
                    GlassField(placeholder: i.ip, text: $ip)
                    Button("احجزه للسوني") { Task { await model.reserve(router: router, ip: ip.isEmpty ? i.ip : ip) } }
                        .buttonStyle(PrimaryGlassButtonStyle())
                        .disabled(model.busy)
                } else {
                    Text("راوترك ما يعرض حجز الـ IP عن طريق هالواجهة. سجّل لي الحجز من صفحة الراوتر وأربطه.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.orange)
                }
            } else {
                Text("أدور البلايستيشن في أجهزة الراوتر...").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            }
            if let s = model.status { Text(s).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            Button { Task { await model.load(router: router) } } label: { Label("حدّث", systemImage: "arrow.clockwise") }
                .buttonStyle(SecondaryGlassButtonStyle())
                .disabled(model.busy)
            Text("الـ IP الثابت يخلي البورتات والـ DMZ شغالة دايم حتى لو طفيت الراوتر أو السوني.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
    }
}

// MARK: - ثبات السوني (فحص شامل)

// MARK: - اختبار الترددات للألعاب

struct BandCombo: Identifiable, Hashable {
    let lte: [Int]
    let nr: [Int]
    let auto: Bool
    var id: String { auto ? "auto" : "\(lte)-\(nr)" }
    var title: String {
        if auto { return "تلقائي (كل الباندات)" }
        return (lte.map { "B\($0)" } + nr.map { "n\($0)" }).joined(separator: " + ")
    }
}

struct ComboResult: Identifiable {
    let combo: BandCombo
    var avg: Double?
    var jitter: Double?
    var loss: Double
    var id: String { combo.id }
    var score: Double { (avg ?? 999) + 2 * (jitter ?? 50) + loss * 10 }
}

@MainActor
final class BandGameTestModel: ObservableObject {
    @Published var running = false
    @Published var step = ""
    @Published var results: [ComboResult] = []
    @Published var chosen: Set<String> = []
    private var task: Task<Void, Never>?
    private var original: (RouterController.LockSide?, RouterController.LockSide?)

    func combos(router: RouterController) -> [BandCombo] {
        let entries = BandEntry.parse(router.signal["band"] ?? "")
        let activeLTE = Array(Set(entries.filter { !$0.nr }.compactMap { Int($0.number) })).sorted()
        let activeNR = Array(Set(entries.filter(\.nr).compactMap { Int($0.number) } + router.nrSecCells.compactMap { Int($0.number) })).sorted()
        let supported = Set(router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands)
        var lteOpts: [[Int]] = []
        for o in [activeLTE, [1], [3], [1, 3]] where !o.isEmpty && Set(o).isSubset(of: supported) && !lteOpts.contains(o) { lteOpts.append(o) }
        var nrOpts: [[Int]] = []
        for o in [activeNR, [78], [77]] where !o.isEmpty && !nrOpts.contains(o) { nrOpts.append(o) }
        var out = [BandCombo(lte: [], nr: [], auto: true)]
        for l in lteOpts { for n in nrOpts { out.append(BandCombo(lte: l, nr: n, auto: false)) } }
        return Array(out.prefix(9))
    }

    func toggle(router: RouterController, target: LatencyTarget) {
        if running { task?.cancel(); return }
        let list = combos(router: router).filter { chosen.contains($0.id) }
        guard !list.isEmpty else { return }
        task = Task { await run(router: router, combos: list, target: target) }
    }

    private func wait(host: String, seconds: Int) async -> Bool {
        for _ in 0..<seconds * 2 {
            if Task.isCancelled { return false }
            if await TCPPing.once(host: host, port: 443, timeout: 1) != nil { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    private func run(router: RouterController, combos: [BandCombo], target: LatencyTarget) async {
        running = true
        results = []
        if router.lockLTE == nil { await router.loadLockFreq() }
        original = (router.lockLTE, router.lockNR)
        step = "أدور عنوان يرد لـ \(target.title)..."
        guard let host = await target.resolveHost() else {
            step = ""
            router.lockStatus = "⚠️ \(target.title) ما يرد من شبكتك، اختر سيرفر ثاني."
            running = false
            return
        }
        let allLTE = router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands
        for (n, c) in combos.enumerated() {
            if Task.isCancelled { break }
            step = "(\(n + 1)/\(combos.count)) أثبّت \(c.title)..."
            if c.auto {
                await router.applyLock(lte: .init(mode: "3", bands: allLTE), nr: .init(mode: "3", bands: RouterBands.nrCommon))
            } else {
                await router.applyLock(lte: .init(mode: "3", bands: c.lte), nr: .init(mode: "3", bands: c.nr))
            }
            step = "(\(n + 1)/\(combos.count)) أنتظر الاتصال يرجع..."
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard await wait(host: host, seconds: 40) else {
                results.append(ComboResult(combo: c, avg: nil, jitter: nil, loss: 100))
                continue
            }
            step = "(\(n + 1)/\(combos.count)) أقيس البنق على \(c.title)..."
            var s: [Double?] = []
            for _ in 0..<50 {
                if Task.isCancelled { break }
                s.append(await TCPPing.once(host: host, port: 443, timeout: 2))
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            let ok = s.compactMap { $0 }
            results.append(ComboResult(combo: c, avg: ok.isEmpty ? nil : ok.reduce(0, +) / Double(ok.count),
                                       jitter: ok.jitterValue, loss: s.isEmpty ? 100 : Double(s.filter { $0 == nil }.count) / Double(s.count) * 100))
        }
        // نرجّع الراوتر مثل ما كان
        step = "أرجّع إعدادات الراوتر مثل ما كانت..."
        await router.applyLock(lte: original.0, nr: original.1)
        step = ""
        running = false
    }

    var best: ComboResult? { results.filter { $0.avg != nil }.min { $0.score < $1.score } }

    func applyBest(router: RouterController) async {
        guard let b = best else { return }
        if b.combo.auto {
            let allLTE = router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands
            await router.applyLock(lte: .init(mode: "3", bands: allLTE), nr: .init(mode: "3", bands: RouterBands.nrCommon))
        } else {
            await router.applyLock(lte: .init(mode: "3", bands: b.combo.lte), nr: .init(mode: "3", bands: b.combo.nr))
        }
    }
}

struct BandGameTestCard: View {
    @EnvironmentObject var router: RouterController
    @StateObject private var model = BandGameTestModel()
    @AppStorage("bandTestTarget") private var targetRaw = LatencyTarget.awsBahrain.rawValue
    @State private var confirm = false

    private var target: LatencyTarget { LatencyTarget(rawValue: targetRaw) ?? .awsBahrain }

    var body: some View {
        let combos = model.combos(router: router)
        GlassCard(title: "اختبار الترددات للألعاب", icon: "square.3.layers.3d") {
            Text("يثبّت الراوتر على كل تركيبة، ويقيس البنق والتذبذب 20 ثانية، وبعدين يرجّع الراوتر مثل ما كان ويقول لك الأثبت.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Picker("", selection: $targetRaw) {
                ForEach(LatencyTarget.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.menu).tint(Theme.text)
            .disabled(model.running)
            ForEach(combos) { c in
                let on = model.chosen.contains(c.id)
                Button {
                    if on { model.chosen.remove(c.id) } else { model.chosen.insert(c.id) }
                } label: {
                    HStack {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundColor(on ? Theme.mint : Theme.secondaryText)
                        Text(c.title).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                        Spacer()
                        if let r = model.results.first(where: { $0.id == c.id }) {
                            Text(r.avg.map { String(format: "%.0fms ±%.0f", $0, r.jitter ?? 0) } ?? "ما اتصل")
                                .font(.pulse(size: 13, weight: .semibold, design: .rounded))
                                .foregroundColor(model.best?.id == c.id ? Theme.green : Theme.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    .padding(10)
                    .glass(cornerRadius: 14, highlighted: model.best?.id == c.id)
                }
                .buttonStyle(.plain)
                .disabled(model.running)
            }
            if !model.step.isEmpty {
                HStack(spacing: 8) { ProgressView().tint(Theme.text); Text(model.step).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            }
            Button(model.running ? "إيقاف (ويرجّع الإعدادات)" : "ابدأ الاختبار (\(model.chosen.count) تركيبة)") {
                if model.running { model.toggle(router: router, target: target) } else { confirm = true }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(!model.running && (model.chosen.isEmpty || !router.connected))
            if !router.connected {
                Text("اتصل بالراوتر أول من تبويب الراوتر.").font(.pulse(size: 13)).foregroundColor(Theme.orange)
            }
            if let b = model.best, !model.running {
                Text("الأثبت: \(b.combo.title)").font(.pulse(size: 16, weight: .bold)).foregroundColor(Theme.green)
                Button("ثبّت \(b.combo.title) في الراوتر") { Task { await model.applyBest(router: router) } }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
            if let st = router.lockStatus, !model.running { Text(st).font(.pulse(size: 13)).foregroundColor(Theme.text) }
        }
        .onAppear {
            if model.chosen.isEmpty { model.chosen = Set(combos.prefix(4).map(\.id)) }
        }
        .confirmationDialog("الاختبار يقطع النت ثواني مع كل تركيبة. تكمل؟", isPresented: $confirm, titleVisibility: .visible) {
            Button("ابدأ") { model.toggle(router: router, target: target) }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("يأخذ تقريبًا دقيقة لكل تركيبة. لا تلعب وقت الاختبار.")
        }
    }
}

// MARK: - الواي فاي

@MainActor
final class WiFiModel: ObservableObject {
    struct SSID: Identifiable { let id: String; let name: String; let enabled: Bool; let band: String; let channel: String; let width: String; let mode: String }
    @Published var dbho: Bool?
    @Published var ssids: [SSID] = []
    @Published var hosts: [[String: Any]] = []
    @Published var status: String?
    @Published var busy = false

    static let readJS = """
    const p = (t) => new DOMParser().parseFromString(t, 'text/xml');
    const get = async (u) => (await fetch(u, { credentials: 'include', cache: 'no-store' })).text();
    try {
      const b = p(await get('/api/wlan/multi-basic-settings'));
      const c = b.querySelector('error code')?.textContent;
      if (c) return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c;
      const s = p(await get('/api/wlan/multi-security-settings-ex'));
      const sec = {};
      s.querySelectorAll('ssid').forEach(x => { sec[x.querySelector('ID')?.textContent || ''] = {
        ch: x.querySelector('WifiChannel')?.textContent || '', w: x.querySelector('wifibandwidth')?.textContent || '',
        mode: x.querySelector('WifiMode')?.textContent || '' }; });
      const ssids = Array.from(b.querySelectorAll('Ssids > Ssid')).map(x => {
        const id = x.querySelector('ID')?.textContent || '';
        return { id, name: x.querySelector('WifiSsid')?.textContent || '', en: x.querySelector('WifiEnable')?.textContent || '0',
                 guest: x.querySelector('wifiisguestnetwork')?.textContent || '0', ...(sec[id] || {}) };
      });
      return JSON.stringify({ dbho: b.querySelector('DbhoEnable')?.textContent || '', ssids });
    } catch (e) { return 'ERR_NOAPI'; }
    """

    static let setDbhoJS = """
    const r = await fetch('/api/wlan/wlandbho', { method: 'POST', credentials: 'include',
      headers: { 'Content-Type': 'application/json;charset=UTF-8', '__RequestVerificationToken': token || '' },
      body: JSON.stringify({ DbhoEnable: ON }) });
    const t = await r.text();
    return t;
    """

    func load(router: RouterController) async {
        busy = true
        defer { busy = false }
        let json = await router.withSession { await router.runJS(Self.readJS, args: [:]) }
        guard let data = json.data(using: .utf8), let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            status = json == "ERR_LOGIN" ? "⚠️ سجّل دخول للراوتر أول." : "⚠️ ما قدرت أقرأ إعدادات الواي فاي (\(json.prefix(30)))."
            return
        }
        status = nil
        dbho = (d["dbho"] as? String).map { $0 == "1" || $0 == "true" }
        let arr = d["ssids"] as? [[String: String]] ?? []
        ssids = arr.filter { $0["guest"] != "1" }.map { s in
            let id = s["id"] ?? ""
            let band = id.contains("Radio.2") ? "5GHz" : "2.4GHz"
            let ch = s["ch"] ?? ""
            let w = s["w"] ?? ""
            return SSID(id: id, name: s["name"] ?? "", enabled: s["en"] == "1", band: band,
                        channel: ch == "0" || ch.isEmpty ? "تلقائي" : ch, width: w == "0" || w.isEmpty ? "تلقائي" : "\(w)MHz",
                        mode: s["mode"] ?? "")
        }
        let hj = await router.runJS(PS5Model.hostsJS, args: [:])
        if let hd = hj.data(using: .utf8), let ha = try? JSONSerialization.jsonObject(with: hd) as? [[String: Any]] {
            hosts = ha.filter { ("\($0["InterfaceType"] ?? "")").lowercased().contains("wireless") && ($0["Active"] as? Bool ?? true) }
        }
        await loadBlocked(router: router)
    }

    // MARK: الحظر (تصفية MAC على وضع قائمة الحظر)

    struct BlockedMac: Identifiable { let mac: String; let name: String; var id: String { mac.lowercased() } }
    @Published var blocked: [BlockedMac] = []
    @Published var filterMode: String?          // 0 مقفل، 1 قائمة سماح، 2 قائمة حظر
    @Published var filterSupported = true

    static let macReadJS = """
    try {
      const r = await fetch('/api/wlan/multi-macfilter-settings', { credentials: 'include', cache: 'no-store' });
      const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
      const c = doc.querySelector('error code')?.textContent;
      if (c) return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c;
      const ssid = doc.querySelector('Ssid');
      if (!ssid) return 'ERR_NOAPI';
      const macs = [];
      for (let i = 0; i < 32; i++) {
        const m = (ssid.querySelector('WifiMacFilterMac' + i)?.textContent || '').trim();
        if (m) macs.push({ mac: m, name: (ssid.querySelector('wifihostname' + i)?.textContent || '').trim() });
      }
      return JSON.stringify({ status: (ssid.querySelector('WifiMacFilterStatus')?.textContent || '0').trim(), macs });
    } catch (e) { return 'ERR_NOAPI'; }
    """

    static let macWriteJS = """
    const doc = parse(await get('/api/wlan/multi-macfilter-settings'));
    const c = doc.querySelector('error code')?.textContent;
    if (c) return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c;
    const resp = doc.querySelector('response');
    const ssids = Array.from(doc.querySelectorAll('Ssid'));
    if (!resp || !ssids.length) return 'ERR_NOAPI';
    for (const s of ssids) {
      const st = s.querySelector('WifiMacFilterStatus');
      if (ADD && st && st.textContent.trim() === '1') return 'ERR_WHITELIST';
      const slots = [];
      for (let i = 0; i < 32; i++) { const el = s.querySelector('WifiMacFilterMac' + i); if (el) slots.push([el, s.querySelector('wifihostname' + i)]); }
      for (const [el, hn] of slots) if (el.textContent.trim().toLowerCase() === MAC.toLowerCase()) { el.textContent = ''; if (hn) hn.textContent = ''; }
      if (ADD) {
        const free = slots.find(([el]) => !el.textContent.trim());
        if (!free) return 'ERR_FULL';
        free[0].textContent = MAC;
        if (free[1]) free[1].textContent = NAME;
        if (st) st.textContent = '2';
      }
    }
    const ser = new XMLSerializer();
    const body = '<?xml version="1.0" encoding="UTF-8"?><request>' + Array.from(resp.children).map(x => ser.serializeToString(x)).join('') + '</request>';
    return await post('/api/wlan/multi-macfilter-settings', body.replace(/ xmlns="[^"]*"/g, ''));
    """

    func loadBlocked(router: RouterController) async {
        let j = await router.withSession { await router.runJS(Self.macReadJS, args: [:]) }
        guard let d = j.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            filterSupported = !(j.hasPrefix("ERR_NOAPI") || j.hasPrefix("ERR_READ"))
            blocked = []
            return
        }
        filterSupported = true
        filterMode = o["status"] as? String
        let macs = o["macs"] as? [[String: String]] ?? []
        blocked = filterMode == "2" ? macs.map { BlockedMac(mac: $0["mac"] ?? "", name: $0["name"] ?? "") } : []
    }

    func setBlocked(mac: String, name: String, block: Bool, router: RouterController) async {
        busy = true
        status = block ? "نحظر \(name)..." : "نشيل الحظر..."
        let r = await router.withSession {
            await router.runJS(RouterController.tokenJS + Self.macWriteJS, args: ["MAC": mac, "NAME": String(name.prefix(30)), "ADD": block])
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        busy = false
        await load(router: router)
        let there = blocked.contains { $0.mac.lowercased() == mac.lowercased() }
        switch r {
        case "ERR_WHITELIST": status = "⚠️ تصفية MAC على وضع «قائمة السماح». غيّرها لـ «قائمة الحظر» من صفحة الراوتر وجرّب."
        case "ERR_FULL": status = "⚠️ قائمة الحظر في الراوتر مليانة. شيل جهاز منها أول."
        default:
            if block == there { status = block ? "✅ انحظر \(name) وانطرد من الواي فاي." : "✅ انشال الحظر. يقدر يتصل من جديد." }
            else { status = "⚠️ الراوتر ما حفظ التغيير (\(r.prefix(40))). سوّه من صفحة الراوتر (الحماية ← تصفية عناوين MAC)." }
        }
    }

    func setDbho(_ on: Bool, router: RouterController) async {
        busy = true
        status = on ? "أشغّل الدمج..." : "أطفي الدمج..."
        _ = await router.withSession { await router.runJS(RouterController.tokenJS + Self.setDbhoJS, args: ["ON": on]) }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        busy = false
        await load(router: router)
        status = dbho == on ? (on ? "✅ تشغّل الدمج." : "✅ انطفى الدمج: الحين عندك شبكة 2.4 وشبكة 5GHz منفصلة. وصّل الأجهزة على اللي تبي.")
                            : "⚠️ الراوتر ما غيّر الإعداد. غيّره من صفحة الراوتر (الواي فاي ← Wi-Fi الذكي/دمج الترددات) وسجّل لي."
    }
}

struct WiFiView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var model = WiFiModel()
    @State private var confirm: Bool?
    @State private var blockAsk: (mac: String, name: String)?

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "الواي فاي", subtitle: "شبكاتك والأجهزة المتصلة") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }.buttonStyle(SecondaryGlassButtonStyle())
                }
                if let s = model.status { Text(s).font(.pulse(size: 13)).foregroundColor(Theme.text) }

                GlassCard(title: "دمج 2.4 و 5GHz", icon: "arrow.triangle.merge") {
                    HStack {
                        Text(model.dbho == nil ? "—" : (model.dbho! ? "مشغّل (شبكة وحدة)" : "مطفي (شبكتين)"))
                            .font(.pulse(size: 16, weight: .semibold)).foregroundColor(Theme.text)
                        Spacer()
                        if let d = model.dbho {
                            Button(d ? "طفّه" : "شغّله") { confirm = !d }
                                .buttonStyle(SecondaryGlassButtonStyle())
                                .disabled(model.busy)
                        }
                    }
                    Text("لما الدمج شغّال، الراوتر ينقل الأجهزة بين 2.4 و 5GHz بنفسه، وهالتنقل ممكن يسبب قفزات بنق. للألعاب على الواي فاي طفّه، ووصّل جهاز اللعب على شبكة 5GHz.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }

                GlassCard(title: "الشبكات", icon: "wifi") {
                    if model.ssids.isEmpty { Text("—").foregroundColor(Theme.secondaryText) }
                    ForEach(model.ssids) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(s.name).font(.pulse(size: 15, weight: .semibold)).foregroundColor(s.enabled ? Theme.text : Theme.secondaryText)
                                Spacer()
                                Pill(text: s.band, fg: s.band == "5GHz" ? Theme.purple : Theme.mint, bg: (s.band == "5GHz" ? Theme.purple : Theme.mint).opacity(0.2))
                                if !s.enabled { Pill(text: "مطفية", fg: Theme.secondaryText, bg: Color.white.opacity(0.1)) }
                            }
                            Text("القناة \(s.channel) • العرض \(s.width) • \(s.mode)").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                        }
                        .padding(10)
                        .glass(cornerRadius: 14)
                    }
                }

                GlassCard(title: "الأجهزة على الواي فاي (\(model.hosts.count))", icon: "iphone.radiowaves.left.and.right") {
                    ForEach(Array(model.hosts.enumerated()), id: \.offset) { _, h in
                        let name = "\(h["ActualName"] ?? "")".isEmpty ? "\(h["HostName"] ?? "جهاز")" : "\(h["ActualName"] ?? "")"
                        let rssiRaw = Int("\(h["rssi"] ?? "0")") ?? 0
                        let rssi = rssiRaw > 0 ? -rssiRaw : rssiRaw   // بعض الراوترات ترسلها بدون سالب
                        let mac = "\(h["MACAddress"] ?? h["MacAddress"] ?? "")"
                        let me = "\(h["IPAddress"] ?? "")".components(separatedBy: ";").first == NetUtils.wifiIPv4()
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name.isEmpty ? "جهاز" : name).font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                                Text("\(h["IPAddress"] ?? "") • \(h["Frequency"] ?? "")").font(.pulse(size: 11)).foregroundColor(Theme.secondaryText)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer()
                            if rssi != 0 {
                                let q = quality(Double(rssi), excellent: -55, good: -67, fair: -75)
                                Text("\(rssi) dBm").font(.pulse(size: 13, weight: .bold)).foregroundColor(q?.color ?? Theme.text)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            if me {
                                Text("جوالك").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                            } else if !mac.isEmpty {
                                Button("احظر") { blockAsk = (mac, name.isEmpty ? "جهاز" : name) }
                                    .buttonStyle(SecondaryGlassButtonStyle()).disabled(model.busy)
                            }
                        }
                    }
                    if model.hosts.isEmpty { Text("ما فيه أجهزة أو ما قدرت أقرأها.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText) }
                }

                GlassCard(title: "المحظورين (\(model.blocked.count))", icon: "hand.raised") {
                    if !model.filterSupported {
                        Text("راوترك ما يسمح بالحظر من التطبيق. احظر من صفحة الراوتر (الحماية ← تصفية عناوين MAC).").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    } else if model.filterMode == "1" {
                        Text("تصفية MAC في الراوتر على وضع «قائمة السماح». الحظر من هنا يحتاج وضع «قائمة الحظر»، غيّره من صفحة الراوتر.").font(.pulse(size: 13)).foregroundColor(Theme.orange)
                    } else if model.blocked.isEmpty {
                        Text("ما فيه أجهزة محظورة.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                    ForEach(model.blocked) { b in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.name.isEmpty ? "جهاز" : b.name).font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                                Text(b.mac).font(.pulse(size: 11, design: .monospaced)).foregroundColor(Theme.secondaryText)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer()
                            Button("شيل الحظر") { Task { await model.setBlocked(mac: b.mac, name: b.name, block: false, router: router) } }
                                .buttonStyle(SecondaryGlassButtonStyle()).disabled(model.busy)
                        }
                    }
                    Text("الجهاز المحظور ينطرد على طول وما يقدر يتصل بالواي فاي لين تشيل الحظر.").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                }

                Button { Task { await model.load(router: router) } } label: { Label("حدّث", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task { await model.load(router: router) }
        .confirmationDialog(confirm == true ? "تشغّل دمج الترددات؟" : "تطفي دمج الترددات؟",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirm == true ? "شغّله" : "طفّه") { if let c = confirm { Task { await model.setDbho(c, router: router) } } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("الواي فاي بينقطع ثواني والأجهزة ترجع تتصل.")
        }
        .confirmationDialog("تحظر «\(blockAsk?.name ?? "")»؟", isPresented: Binding(get: { blockAsk != nil }, set: { if !$0 { blockAsk = nil } }), titleVisibility: .visible) {
            Button("احظره واطرده", role: .destructive) { if let b = blockAsk { Task { await model.setBlocked(mac: b.mac, name: b.name, block: true, router: router) } } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("ينطرد من الواي فاي على طول، وتقدر تشيل الحظر من قائمة المحظورين. الواي فاي ممكن يقطع ثواني على باقي الأجهزة.")
        }
    }
}
