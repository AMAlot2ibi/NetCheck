import SwiftUI
import UIKit
import Network
import Combine
import UserNotifications

// MARK: - أدوات ذكية فوق "دمج الترددات": قائمة يدوية، ملفات تثبيت، مقارنة الأبراج، وضع الألعاب، سجل الإشارة، إنذار الانقطاع

/// خلية يسمعها المودم ونقدر نثبّت عليها
struct CellRef: Identifiable, Hashable {
    let nr: Bool
    let band: String
    let freq: String
    let pci: String
    let rsrp: Double?
    let serving: Bool
    var id: String { "\(nr)-\(freq)-\(pci)" }
    var name: String { (nr ? "n" : "B") + band + " • PCI " + pci }
    var item: LockItem { LockItem(band: band, freq: freq, pci: pci) }
}

struct CellResult: Identifiable {
    let cell: CellRef
    var error: String?
    var ping: Double?
    var jitter: Double?
    var loss: Double = 0
    var down: Double?
    var up: Double?
    var rsrp: Double?
    var id: String { cell.id }
    var pingScore: Double { (ping ?? 9999) + 2 * (jitter ?? 0) + 5 * loss }
}

struct LockProfile: Codable, Identifiable {
    let name: String
    let lte: RouterController.LockSide?
    let nr: RouterController.LockSide?
    var id: String { name }
}

struct SignalPoint: Codable {
    let m: Int          // الدقيقة
    let r4: Double?
    let s4: Double?
    let r5: Double?
    let s5: Double?
}

struct NetEvent: Codable, Identifiable {
    let at: Date
    let up: Bool
    let text: String
    var id: Date { at }
}

/// يعرض الإشعار حتى والتطبيق مفتوح
final class BannerDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BannerDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

@MainActor
final class RouterTools: ObservableObject {
    static let shared = RouterTools()

    private struct SavedLock: Codable { let lte: RouterController.LockSide?; let nr: RouterController.LockSide? }

    private static func load<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }
    private static func save<T: Encodable>(_ key: String, _ value: T?) {
        if let value, let d = try? JSONEncoder().encode(value) { UserDefaults.standard.set(d, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }

    // MARK: القائمة اليدوية

    @Published var manLTE: [LockItem] = []
    @Published var manNR: [LockItem] = []
    @Published var manMessage = ""
    private var manFilled = false

    func fillManual(_ router: RouterController, force: Bool = false) {
        guard force || (!manFilled && router.lockLTE != nil) else { return }
        manFilled = true
        manLTE = router.lockLTE.flatMap { $0.isCell ? $0.items : nil } ?? []
        manNR = router.lockNR.flatMap { $0.isCell ? $0.items : nil } ?? []
    }

    func addManual(nr: Bool, _ item: LockItem) -> String? {
        let list = nr ? manNR : manLTE
        if list.contains(where: { $0.freq == item.freq && $0.pci == item.pci }) { return "موجود في القائمة." }
        if list.count >= 4 { return "القائمة تاخذ 4 كحد أقصى لكل شبكة." }
        if nr { manNR.append(item) } else { manLTE.append(item) }
        return nil
    }

    private func manualSide(_ list: [LockItem], current: RouterController.LockSide?, nr: Bool, router: RouterController) -> RouterController.LockSide? {
        if !list.isEmpty {
            let mode = list.allSatisfy { !$0.pci.isEmpty } ? "2" : "1"
            return RouterController.LockSide(mode: mode, bands: list.compactMap { Int($0.band) }, items: list)
        }
        guard let current, current.isCell else { return current }
        if !current.all.isEmpty { return RouterController.LockSide(mode: "3", bands: current.all) }
        return RouterController.LockSide(mode: "3", bands: nr ? RouterBands.nrCommon : router.allLTEBands)
    }

    /// nil = القائمة جاهزة للحفظ، وإلا سبب المنع
    func manualProblem(_ router: RouterController) -> String? {
        for (list, t) in [(manLTE, "4G"), (manNR, "5G")] {
            let withPCI = list.filter { !$0.pci.isEmpty }.count
            if withPCI > 0 && withPCI < list.count { return "قائمة \(t): خلّ الخلية محددة للكل أو تلقائي للكل. الراوتر ما يخلط بينهم." }
        }
        let locked = (router.lockLTE?.isCell ?? false) || (router.lockNR?.isCell ?? false)
        if manLTE.isEmpty && manNR.isEmpty && !locked { return "القائمة فاضية. أضف تردد أول." }
        return nil
    }

    func manualSummary(_ router: RouterController) -> String {
        func line(_ list: [LockItem], _ cur: RouterController.LockSide?, _ nr: Bool) -> String {
            if list.isEmpty && !(cur?.isCell ?? false) { return "بدون تغيير" }
            return manualSide(list, current: cur, nr: nr, router: router)?.text(nr: nr) ?? "—"
        }
        return "4G: \(line(manLTE, router.lockLTE, false))\n5G: \(line(manNR, router.lockNR, true))"
    }

    func saveManual(_ router: RouterController) async {
        manMessage = "نحفظ..."
        let r = await router.applyLockChecked(lte: manualSide(manLTE, current: router.lockLTE, nr: false, router: router),
                                              nr: manualSide(manNR, current: router.lockNR, nr: true, router: router))
        if r.ok { fillManual(router, force: true) }
        manMessage = r.text
    }

    // MARK: ملفات التثبيت

    @Published var profiles: [LockProfile] = RouterTools.load("lockProfiles", [LockProfile].self) ?? [] {
        didSet { Self.save("lockProfiles", profiles) }
    }
    @Published var profileMessage = ""

    func saveProfile(_ name: String, _ router: RouterController) {
        guard router.lockLTE != nil || router.lockNR != nil else { profileMessage = "ما قرينا التثبيت من الراوتر."; return }
        guard !busy else { profileMessage = "وقّف المقارنة أو وضع الألعاب أول."; return }
        profiles.removeAll { $0.name == name }
        profiles.append(LockProfile(name: name, lte: router.lockLTE, nr: router.lockNR))
        profileMessage = "انحفظ «\(name)»."
    }

    func apply(_ p: LockProfile, _ router: RouterController) async {
        guard !busy else { profileMessage = "وقّف المقارنة أو وضع الألعاب أول."; return }
        profileMessage = "نطبّق..."
        let r = await router.applyLockChecked(lte: p.lte, nr: p.nr)
        if r.ok { fillManual(router, force: true) }
        profileMessage = r.text
    }

    // MARK: تجربة الخلايا

    @Published var testing = false       // مقارنة أو تجربة وضع الألعاب
    @Published var gaming = false
    @Published var step = ""             // خطوة المقارنة
    @Published var gameStep = ""
    @Published var results: [CellResult] = []
    @Published var chosen: Set<String> = []
    @Published var pendingRestore = RouterTools.load("lockRestore", SavedLock.self) != nil
    private var task: Task<Void, Never>?
    private var gameTask: Task<Void, Never>?
    var busy: Bool { testing || gaming }

    func cells(_ router: RouterController) -> [CellRef] {
        var seen = Set<String>()
        return router.heardChannels.flatMap { ch in
            ch.cells.map { c in
                CellRef(nr: ch.nr, band: ch.band, freq: ch.channel, pci: c["pci"] ?? "", rsrp: signalValue(c["rsrp"]), serving: c["serving"] == "1")
            }
        }
        .filter { Int($0.pci) != nil && (Int($0.band) ?? 0) > 0 && Int($0.freq) != nil && seen.insert($0.id).inserted }
    }

    private func onCell(_ c: CellRef, _ router: RouterController) -> Bool {
        func digits(_ s: String?) -> String { (s ?? "").filter(\.isNumber) }
        if c.nr {
            return digits(router.value(["nrpci", "nr_pci", "scc_pci"])) == c.pci
                || router.nrSecCells.contains { $0.arfcn == c.freq && $0.pci == c.pci }
        }
        return digits(router.value(["pci", "lte_pci"])) == c.pci
    }

    private func testServer() async -> SpeedServer {
        #if STORE
        return .cloudflare
        #else
        if case .found(let s) = await OoklaDirectory.nearest() { return s }
        return .cloudflare
        #endif
    }

    private func pings(host: String, port: UInt16, count: Int) async -> [Double?] {
        var out: [Double?] = []
        for _ in 0..<count {
            if Task.isCancelled { break }
            out.append(await TCPPing.once(host: host, port: port, timeout: 2, wifiOnly: true))
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return out
    }

    /// سرعة على الواي فاي بس (ما ننتقل لبيانات الجوال لو الراوتر مقطوع)
    private func transfer(upload: Bool, seconds: Double, server: SpeedServer) async -> Double? {
        let counter = TransferCounter()
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.httpMaximumConnectionsPerHost = 4
        config.httpAdditionalHeaders = ["User-Agent": OoklaDirectory.browserUA]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: counter, delegateQueue: OperationQueue())
        defer { session.invalidateAndCancel() }
        let payload = Data((0..<(upload ? 1_000_000 : 0)).map { _ in UInt8.random(in: 0...255) })
        let downURL = server.downloadURL, upURL = server.uploadURL
        let begin: @Sendable (URLSession) -> Void = { s in
            if upload {
                var req = URLRequest(url: cacheBusted(upURL))
                req.httpMethod = "POST"
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                s.uploadTask(with: req, from: payload).resume()
            } else {
                s.dataTask(with: cacheBusted(downURL)).resume()
            }
        }
        counter.restart = begin
        counter.active = true
        for _ in 0..<4 { begin(session) }
        try? await Task.sleep(nanoseconds: 1_500_000_000)      // تسخين
        let b0 = counter.bytes, t0 = CFAbsoluteTimeGetCurrent()
        try? await Task.sleep(nanoseconds: UInt64((seconds - 1.5) * 1_000_000_000))
        let dt = CFAbsoluteTimeGetCurrent() - t0
        counter.active = false
        counter.restart = nil
        let b = counter.bytes - b0
        return Task.isCancelled || b <= 0 || dt < 0.5 ? nil : Double(b) * 8 / dt / 1_000_000
    }

    /// يثبّت، ينتظر النت، يتأكد إنه على نفس الخلية، ويقيس
    private func test(_ c: CellRef, original: SavedLock, server: SpeedServer, quick: Bool, router: RouterController, say: (String) -> Void) async -> CellResult? {
        var res = CellResult(cell: c)
        let side = RouterController.LockSide(mode: "2", bands: [Int(c.band) ?? 0], items: [c.item])
        say("نثبّت...")
        let a = await router.applyLockChecked(lte: c.nr ? original.lte : side, nr: c.nr ? side : original.nr)
        if !a.ok || a.partial { res.error = a.ok ? "الراوتر ما ثبّت على هالخلية" : a.text; return res }
        say("ننتظر النت يرجع...")
        let end = Date().addingTimeInterval(45)
        var good = 0
        while Date() < end && good < 3 {
            if Task.isCancelled { return nil }
            await router.refreshSignal()
            if c.nr { await router.probeCellInfo() }
            let v = await TCPPing.once(host: server.pingHost, port: server.pingPort, timeout: 2, wifiOnly: true)
            good = v != nil && onCell(c, router) ? good + 1 : 0
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        if Task.isCancelled { return nil }
        if good < 3 { res.error = "ما اتصل عليها خلال 45 ثانية"; return res }
        say("نقيس البنق...")
        let ps = await pings(host: server.pingHost, port: server.pingPort, count: 15)
        let ok = ps.compactMap { $0 }
        res.ping = ok.medianValue
        res.jitter = ok.jitterValue
        res.loss = ps.isEmpty ? 100 : Double(ps.count - ok.count) / Double(ps.count) * 100
        res.rsrp = signalValue(c.nr ? router.value(["nrrsrp", "nr_rsrp"]) : router.value(["rsrp", "lte_rsrp"]))
        if !quick {
            say("نقيس التنزيل...")
            res.down = await transfer(upload: false, seconds: 6, server: server)
            if Task.isCancelled { return nil }
            say("نقيس الرفع...")
            res.up = await transfer(upload: true, seconds: 5, server: server)
        }
        return Task.isCancelled ? nil : res
    }

    private func beginTest(_ router: RouterController) async -> SavedLock? {
        if router.lockLTE == nil { await router.loadLockFreq() }
        guard router.lockLTE != nil || router.lockNR != nil else { return nil }
        let s = SavedLock(lte: router.lockLTE, nr: router.lockNR)
        Self.save("lockRestore", s)
        return s
    }

    /// نرجّع التثبيت الأصلي. نشغلها في مهمة مستقلة عشان الإيقاف ما يقطعها
    private func restore(_ s: SavedLock, _ router: RouterController) async -> RouterController.LockResult {
        await Task { @MainActor () -> RouterController.LockResult in
            var r = RouterController.LockResult(ok: false, partial: false, text: "")
            for _ in 0..<3 {
                r = await router.applyLockChecked(lte: s.lte, nr: s.nr)
                if r.ok { Self.save("lockRestore", nil as SavedLock?); break }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
            self.fillManual(router, force: true)
            return r
        }.value
    }

    func restoreSaved(_ router: RouterController) async {
        guard let s = Self.load("lockRestore", SavedLock.self) else { pendingRestore = false; return }
        step = "نرجّع تثبيتك..."
        let r = await restore(s, router)
        step = r.ok ? "رجّعنا تثبيتك السابق." : r.text
        pendingRestore = !r.ok
    }

    func dropSaved() { Self.save("lockRestore", nil as SavedLock?); pendingRestore = false }

    static let wifiHint = "وصّل الجوال على واي فاي الراوتر أول، عشان القياس يصير عليه مو على بيانات الجوال."

    func compare(_ list: [CellRef], _ router: RouterController) {
        guard !busy, !list.isEmpty else { return }
        guard NetUtils.wifiIPv4() != nil else { step = Self.wifiHint; return }
        testing = true
        results = []
        updateIdle()
        task = Task {
            guard let orig = await beginTest(router) else {
                step = "ما قرينا التثبيت من الراوتر."; testing = false; updateIdle(); return
            }
            step = "نختار سيرفر القياس..."
            let server = await testServer()
            for (i, c) in list.enumerated() {
                if Task.isCancelled { break }
                let r = await test(c, original: orig, server: server, quick: false, router: router) { [weak self] t in
                    self?.step = "\(i + 1) من \(list.count) (\(c.name)): \(t)"
                }
                if let r { results.append(r) }
            }
            let stopped = Task.isCancelled
            step = "نرجّع تثبيتك..."
            let b = await restore(orig, router)
            step = b.ok ? (stopped ? "وقفنا، ورجّعنا تثبيتك السابق." : "خلصنا، ورجّعنا تثبيتك السابق.") : "ما قدرنا نرجّع تثبيتك (\(b.text)). جرّب زر «رجّعه»."
            pendingRestore = !b.ok
            testing = false
            updateIdle()
        }
    }

    func stopTest() { task?.cancel(); step = step.isEmpty ? "" : "نوقف..." }

    func pick(_ c: CellRef, _ router: RouterController) async {
        guard !busy else { step = "وقّف وضع الألعاب أول."; return }
        step = "نثبّت..."
        let side = RouterController.LockSide(mode: "2", bands: [Int(c.band) ?? 0], items: [c.item])
        let r = await router.applyLockChecked(lte: c.nr ? router.lockLTE : side, nr: c.nr ? side : router.lockNR)
        if r.ok { fillManual(router, force: true) }
        step = r.text
    }

    var fastest: CellResult? { results.filter { $0.down != nil }.max { ($0.down ?? 0) < ($1.down ?? 0) } }
    var lowest: CellResult? { results.filter { $0.ping != nil }.min { $0.pingScore < $1.pingScore } }

    // MARK: وضع الألعاب

    @Published var gameSamples: [Double?] = []
    private var gameOriginal: SavedLock?

    func startGame(_ router: RouterController, target: LatencyTarget) {
        guard !busy else { return }
        guard NetUtils.wifiIPv4() != nil else { gameStep = Self.wifiHint; return }
        let list = Array(cells(router).filter { !$0.nr }
            .sorted { ($0.serving ? 1 : 0, $0.rsrp ?? -200) > ($1.serving ? 1 : 0, $1.rsrp ?? -200) }.prefix(4))
        guard !list.isEmpty else { gameStep = "المودم ما عطانا خلايا 4G نجرّبها."; return }
        testing = true
        updateIdle()
        task = Task {
            guard let orig = await beginTest(router) else {
                gameStep = "ما قرينا التثبيت من الراوتر."; testing = false; updateIdle(); return
            }
            let server = await testServer()
            var out: [CellResult] = []
            for (i, c) in list.enumerated() {
                if Task.isCancelled { break }
                let r = await test(c, original: orig, server: server, quick: true, router: router) { [weak self] t in
                    self?.gameStep = "\(i + 1) من \(list.count) (\(c.name)): \(t)"
                }
                if let r { out.append(r) }
            }
            let stopped = Task.isCancelled
            if !stopped, let best = out.filter({ $0.ping != nil }).min(by: { $0.pingScore < $1.pingScore }) {
                gameStep = "نثبّت الأفضل..."
                let side = RouterController.LockSide(mode: "2", bands: [Int(best.cell.band) ?? 0], items: [best.cell.item])
                let a = await router.applyLockChecked(lte: side, nr: orig.nr)
                if a.ok && !a.partial {
                    fillManual(router, force: true)
                    gameOriginal = orig
                    gaming = true
                    testing = false
                    gameStep = "مثبّت على \(best.cell.name): بنق \(Int(best.ping ?? 0)) وتذبذب \(Int(best.jitter ?? 0)) ms وقت التجربة."
                    startGamePing(target)
                    return
                }
            }
            gameStep = "نرجّع تثبيتك..."
            let b = await restore(orig, router)
            gameStep = (stopped ? "وقفنا. " : "ما لقينا خلية نثبّت عليها. ") + (b.ok ? "رجّعنا تثبيتك السابق." : b.text)
            pendingRestore = !b.ok
            testing = false
            updateIdle()
        }
    }

    func startGamePing(_ target: LatencyTarget) {
        gameTask?.cancel()
        gameSamples = []
        gameTask = Task {
            var host: String?
            while !Task.isCancelled && gaming {
                if host == nil { host = await target.resolveHost() }
                let v: Double?
                if let host { v = await TCPPing.once(host: host, port: 443, timeout: 2, wifiOnly: true) } else { v = nil }
                if Task.isCancelled { return }
                gameSamples.append(v)
                if gameSamples.count > 120 { gameSamples.removeFirst() }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stopGame(_ router: RouterController) {
        guard gaming, let orig = gameOriginal else { return }
        gameTask?.cancel()
        gaming = false
        testing = true      // نقفل باقي الأدوات لين يرجع التثبيت
        gameStep = "نرجّع تثبيتك..."
        Task {
            let b = await restore(orig, router)
            gameStep = b.ok ? "وقف، ورجّعنا تثبيتك السابق." : b.text
            pendingRestore = !b.ok
            gameOriginal = nil
            gameSamples = []
            testing = false
            updateIdle()
        }
    }

    // MARK: سجل الإشارة

    @Published var log: [SignalPoint] = RouterTools.load("signalLog", [SignalPoint].self) ?? []
    private var bucket: [(Double?, Double?, Double?, Double?)] = []
    private var bucketMinute = 0
    private var watch: AnyCancellable?
    private var recorder: Task<Void, Never>?
    private var lastSignal = Date.distantPast

    /// يبدأ التسجيل أول ما تنفتح شاشة الإشارة، ويكمل قراءة وحدة كل نص دقيقة طول ما التطبيق مفتوح
    func attach(_ router: RouterController) {
        fillManual(router)
        guard watch == nil else { return }
        UNUserNotificationCenter.current().delegate = BannerDelegate.shared
        watch = router.$signal.dropFirst().sink { [weak self] s in self?.record(s) }
        recorder = Task { [weak self, weak router] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, let router else { return }
                if UIApplication.shared.applicationState == .active, router.connected, !self.testing,
                   Date().timeIntervalSince(self.lastSignal) > 30 { await router.refreshSignal() }
                self.fillManual(router)
            }
        }
        if alertOn { startAlerts() }
    }

    private func record(_ s: [String: String]) {
        guard !s.isEmpty else { return }
        lastSignal = Date()
        let m = Int(Date().timeIntervalSince1970 / 60)
        if m != bucketMinute { flush(); bucketMinute = m }
        bucket.append((signalValue(s["rsrp"]), signalValue(s["sinr"]), signalValue(s["nrrsrp"]), signalValue(s["nrsinr"])))
    }

    private func flush() {
        guard !bucket.isEmpty else { return }
        func mean(_ v: [Double?]) -> Double? {
            let x = v.compactMap { $0 }
            return x.isEmpty ? nil : (x.reduce(0, +) / Double(x.count) * 10).rounded() / 10
        }
        let p = SignalPoint(m: bucketMinute, r4: mean(bucket.map { $0.0 }), s4: mean(bucket.map { $0.1 }),
                            r5: mean(bucket.map { $0.2 }), s5: mean(bucket.map { $0.3 }))
        bucket = []
        log = log.filter { $0.m > p.m - 1440 && $0.m < p.m } + [p]
        Self.save("signalLog", log)
    }

    func clearLog() { log = []; bucket = []; Self.save("signalLog", nil as [SignalPoint]?) }

    // MARK: إنذار الانقطاع

    @Published var alertOn = UserDefaults.standard.bool(forKey: "alertOn")
    @Published var alertMessage = ""
    @Published var events: [NetEvent] = RouterTools.load("netEvents", [NetEvent].self) ?? []
    var alertLimit: Int { let v = UserDefaults.standard.integer(forKey: "alertMs"); return v == 0 ? 120 : v }
    private var alertTask: Task<Void, Never>?

    func setAlerts(_ on: Bool) {
        alertOn = on
        UserDefaults.standard.set(on, forKey: "alertOn")
        guard on else { alertTask?.cancel(); alertTask = nil; alertMessage = "الإنذار مقفل."; updateIdle(); return }
        Task {
            let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            alertMessage = ok ? "الإنذار شغال." : "الإشعارات مقفلة لبِنقة. الإنذار بيتسجل هنا بس، لين تفتحها من إعدادات الآيفون."
        }
        startAlerts()
    }

    private func event(_ text: String, up: Bool) {
        events.insert(NetEvent(at: Date(), up: up, text: text), at: 0)
        if events.count > 50 { events.removeLast(events.count - 50) }
        Self.save("netEvents", events)
        let c = UNMutableNotificationContent()
        c.title = "بِنقة"
        c.body = text
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    private func startAlerts() {
        alertTask?.cancel()
        updateIdle()
        alertTask = Task {
            var fails = 0
            var downAt = Date()
            var recent: [Double] = []
            var lastHigh = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { return }
                // وقت التجارب النت يقطع بقصد. وبدون واي فاي ما نقدر نحكم على الراوتر
                if testing || NetUtils.wifiIPv4() == nil || UIApplication.shared.applicationState == .background {
                    fails = 0; recent = []
                    if !testing && NetUtils.wifiIPv4() == nil { alertMessage = "الجوال مو على الواي فاي. الإنذار ينتظر." }
                    continue
                }
                var v = await TCPPing.once(host: "one.one.one.one", port: 443, timeout: 2, wifiOnly: true)
                if v == nil { v = await TCPPing.once(host: "dns.google", port: 443, timeout: 2, wifiOnly: true) }
                if testing || Task.isCancelled { continue }
                guard let ms = v else {
                    fails += 1
                    if fails == 1 { downAt = Date() }
                    if fails == 3 { event("النت مقطوع.", up: false) }
                    alertMessage = fails >= 3 ? "النت مقطوع." : "ما وصل رد، نتأكد..."
                    continue
                }
                if fails >= 3 { event("رجع النت بعد \(max(1, Int(Date().timeIntervalSince(downAt)))) ثانية.", up: true); recent = [] }
                fails = 0
                recent.append(ms)
                if recent.count > 6 { recent.removeFirst() }
                alertMessage = "شغال • البنق \(Int(ms)) ms"
                if recent.count == 6, let md = recent.medianValue, md > Double(alertLimit), Date().timeIntervalSince(lastHigh) > 600 {
                    lastHigh = Date()
                    event("البنق مرتفع: \(Int(md)) ms.", up: false)
                }
            }
        }
    }

    /// الآيفون يوقف التطبيق إذا انقفلت الشاشة، فنخليها شغالة وقت التجارب والإنذار
    private func updateIdle() { UIApplication.shared.isIdleTimerDisabled = busy || alertOn }
}

// MARK: - بطاقة "تثبيت يدوي" (تحت القنوات في دمج الترددات)

enum ChannelRanges {
    static let lte: [(Int, ClosedRange<Int>)] = [(1, 0...599), (3, 1200...1949), (7, 2750...3449), (8, 3450...3799), (20, 6150...6449), (28, 9210...9659),
                                                 (38, 37750...38249), (40, 38650...39649), (41, 39650...41589), (42, 41590...43589)]
    static let nr: [(Int, ClosedRange<Int>)] = [(28, 151600...160600), (3, 361000...376000), (1, 422000...434000), (41, 499200...537999),
                                                (78, 620000...653333), (77, 653334...680000), (79, 693334...733333)]
    static func guess(nr isNR: Bool, _ freq: String) -> String {
        guard let f = Int(freq), let hit = (isNR ? nr : lte).first(where: { $0.1.contains(f) }) else { return "" }
        return String(hit.0)
    }
    static func fits(nr isNR: Bool, band: Int, freq: Int) -> Bool {
        if isNR && band == 77 { return (620000...680000).contains(freq) }
        guard let r = (isNR ? nr : lte).first(where: { $0.0 == band }) else { return true }
        return r.1.contains(freq)
    }
}

struct ManualLockCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject private var tools = RouterTools.shared
    @State private var nr = true
    @State private var freq = ""
    @State private var band = ""
    @State private var pci = ""
    @State private var autoPCI = false
    @State private var confirm = false
    @State private var saving = false

    var body: some View {
        GlassCard(title: "تثبيت يدوي", icon: "slider.horizontal.3", highlighted: true) {
            Text("أضف التردد والخلية. الأول أساسي، والباقي ثانوي للدمج.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            VStack(alignment: .leading, spacing: 4) {
                FieldLabel("المثبّت في الراوتر")
                Text("4G: " + (router.lockLTE?.text(nr: false) ?? "—")).font(.pulse(size: 14)).foregroundColor(Theme.text)
                Text("5G: " + (router.lockNR?.text(nr: true) ?? "—")).font(.pulse(size: 14)).foregroundColor(Theme.text)
            }
            Picker("", selection: $nr) {
                Text("5G").tag(true)
                Text("4G").tag(false)
            }
            .pickerStyle(.segmented)
            .onChange(of: nr) { _ in freq = ""; band = ""; pci = ""; tools.manMessage = "" }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("التردد (القناة)")
                    GlassField(placeholder: nr ? "650000" : "300", text: $freq, keyboard: .numberPad)
                }
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("الباند")
                    GlassField(placeholder: "تلقائي", text: $band, keyboard: .numberPad)
                }
                .frame(width: 100)
            }
            .onChange(of: freq) { f in
                let g = ChannelRanges.guess(nr: nr, f)
                if !g.isEmpty { band = g }
            }
            Toggle(isOn: $autoPCI) { Text("PCI تلقائي").font(.pulse(size: 15)).foregroundColor(Theme.text) }.tint(Theme.accent)
            if !autoPCI {
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("الخلية (PCI)")
                    GlassField(placeholder: nr ? "0 - 1007" : "0 - 503", text: $pci, keyboard: .numberPad)
                }
            }
            Button { add() } label: { Label("أضف", systemImage: "plus").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryGlassButtonStyle())
            if !tools.manMessage.isEmpty { Text(tools.manMessage).font(.pulse(size: 13)).foregroundColor(Theme.orange) }

            list("قائمة 5G", $tools.manNR, nr: true)
            list("قائمة 4G", $tools.manLTE, nr: false)

            Button {
                hideKeyboard()
                if let p = tools.manualProblem(router) { tools.manMessage = p } else { confirm = true }
            } label: {
                HStack(spacing: 6) {
                    if saving { ProgressView().tint(Theme.accent) }
                    Text("احفظ في الراوتر")
                }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(saving || tools.busy)
            Button("امسح القائمة") { tools.manLTE = []; tools.manNR = []; tools.manMessage = "" }
                .buttonStyle(SecondaryGlassButtonStyle())
        }
        .confirmationDialog("تحفظ في الراوتر؟ النت ينقطع ثواني.", isPresented: $confirm, titleVisibility: .visible) {
            Button("احفظ") { Task { saving = true; await tools.saveManual(router); saving = false } }
            Button("إلغاء", role: .cancel) {}
        } message: { Text(tools.manualSummary(router)) }
    }

    private func add() {
        hideKeyboard()
        guard let f = Int(freq) else { tools.manMessage = "اكتب رقم القناة، أرقام بس."; return }
        guard let b = Int(band) else { tools.manMessage = "ما عرفنا الباند من هالقناة. اكتبه يدوي."; return }
        guard ChannelRanges.fits(nr: nr, band: b, freq: f) else {
            tools.manMessage = "القناة \(f) مو من مدى \(nr ? "n" : "B")\(b). تأكد من الرقم أو الشبكة."; return
        }
        if !autoPCI {
            guard let p = Int(pci), p >= 0, p <= (nr ? 1007 : 503) else {
                tools.manMessage = "اكتب PCI من 0 إلى \(nr ? 1007 : 503)، أو فعّل «PCI تلقائي»."; return
            }
        }
        if let e = tools.addManual(nr: nr, LockItem(band: String(b), freq: String(f), pci: autoPCI ? "" : String(Int(pci) ?? 0))) { tools.manMessage = e; return }
        freq = ""; band = ""; pci = ""; tools.manMessage = ""
    }

    @ViewBuilder
    private func list(_ title: String, _ items: Binding<[LockItem]>, nr isNR: Bool) -> some View {
        Text(title).font(.pulse(size: 14, weight: .semibold)).foregroundColor(isNR ? Theme.purple : Theme.accent)
        if items.wrappedValue.isEmpty {
            let locked = (isNR ? router.lockNR : router.lockLTE)?.isCell ?? false
            Text(locked ? "فاضية. الحفظ يفك تثبيت التردد الموجود في هالشبكة." : "فاضية. الحفظ ما يغيّر هالشبكة.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
        ForEach(Array(items.wrappedValue.enumerated()), id: \.element) { i, it in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Pill(text: i == 0 ? "أساسي" : "ثانوي", fg: i == 0 ? Theme.accent : Theme.secondaryText,
                             bg: (i == 0 ? Theme.accent : Color.white).opacity(0.14))
                        Text((isNR ? "N" : "B") + it.band).font(.pulse(size: 16, weight: .bold)).foregroundColor(Theme.text)
                    }
                    Text("قناة \(it.freq) • " + (it.pci.isEmpty ? "PCI تلقائي" : "PCI \(it.pci)"))
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                if i > 0 {
                    Button("اجعله أساسي") {
                        var l = items.wrappedValue
                        l.insert(l.remove(at: i), at: 0)
                        items.wrappedValue = l
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
                Button { items.wrappedValue.remove(at: i) } label: { Image(systemName: "trash").foregroundColor(Theme.bad) }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .accessibilityLabel("احذف قناة \(it.freq)")
            }
            .padding(10)
            .glass(cornerRadius: 14)
        }
    }
}

// MARK: - تبويب "أدوات ذكية"

struct ToolsTab: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject private var tools = RouterTools.shared
    let close: () -> Void

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "أدوات ذكية", subtitle: router.operatorName) {
                Button("تم", action: close).buttonStyle(SecondaryGlassButtonStyle())
            }
            if tools.pendingRestore && !tools.busy {
                GlassCard(title: "تثبيتك السابق ما رجع", icon: "exclamationmark.triangle", highlighted: true) {
                    Text("التطبيق انقفل قبل ما تنتهي التجربة، أو الراوتر ما رد.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    Button("رجّعه") { Task { await tools.restoreSaved(router) } }.buttonStyle(PrimaryGlassButtonStyle())
                    Button("خلّه على الحالي") { tools.dropSaved() }.buttonStyle(SecondaryGlassButtonStyle())
                }
            }
            ProfilesCard()
            GameModeCard()
            CompareCard()
            SignalLogCard()
            AlertsCard()
            PortCheckCard()
            Color.clear.frame(height: 80)
        }
    }
}

struct ProfilesCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject private var tools = RouterTools.shared
    @State private var name = ""
    @State private var use: LockProfile?

    var body: some View {
        GlassCard(title: "ملفات التثبيت", icon: "folder") {
            Text("احفظ التثبيت الحالي باسم، وبدّل بينها بضغطة.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            TextField("", text: $name, prompt: Text("مثال: ألعاب").foregroundColor(Color.white.opacity(0.45)))
                .font(.pulse(size: 16)).foregroundColor(Theme.text)
                .padding(.horizontal, 14).frame(minHeight: 46).glass(cornerRadius: 14)
            Button("احفظ الحالي") {
                hideKeyboard()
                let n = name.trimmingCharacters(in: .whitespaces)
                if n.isEmpty { tools.profileMessage = "اكتب اسم للملف."; return }
                tools.saveProfile(n, router)
                name = ""
            }
            .buttonStyle(SecondaryGlassButtonStyle())
            ForEach(tools.profiles) { p in
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.name).font(.pulse(size: 16, weight: .semibold)).foregroundColor(Theme.text)
                    Text("4G: \(p.lte?.text(nr: false) ?? "—")\n5G: \(p.nr?.text(nr: true) ?? "—")")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    HStack(spacing: 8) {
                        Button("طبّق") { use = p }.buttonStyle(SecondaryGlassButtonStyle())
                        Button("حذف") { tools.profiles.removeAll { $0.name == p.name } }.buttonStyle(SecondaryGlassButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .glass(cornerRadius: 14)
            }
            if !tools.profileMessage.isEmpty { Text(tools.profileMessage).font(.pulse(size: 13)).foregroundColor(Theme.text) }
        }
        .confirmationDialog("تطبّق «\(use?.name ?? "")»؟ النت ينقطع ثواني.", isPresented: Binding(get: { use != nil }, set: { if !$0 { use = nil } }), titleVisibility: .visible) {
            Button("طبّق") { if let p = use { Task { await tools.apply(p, router) } } }
            Button("إلغاء", role: .cancel) {}
        }
    }
}

struct GameModeCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject private var tools = RouterTools.shared
    @AppStorage("gameModeTarget") private var targetRaw = LatencyTarget.awsUAE.rawValue
    @State private var confirm = false
    private var target: LatencyTarget { LatencyTarget(rawValue: targetRaw) ?? .awsUAE }

    var body: some View {
        let ok = tools.gameSamples.compactMap { $0 }
        GlassCard(title: "وضع الألعاب", icon: "gamecontroller", highlighted: tools.gaming) {
            Text("يجرّب خلايا 4G القريبة بالبنق بس، يثبّت الأقل والأثبت، ويراقب البنق. الإيقاف يرجّع تثبيتك السابق.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Picker("", selection: $targetRaw) { ForEach(LatencyTarget.allCases) { Text($0.title).tag($0.rawValue) } }
                .pickerStyle(.menu).tint(Theme.text)
                .onChange(of: targetRaw) { v in if tools.gaming { tools.startGamePing(LatencyTarget(rawValue: v) ?? .awsUAE) } }
            if tools.gaming {
                HStack(spacing: 8) {
                    MetricTile(title: "البنق", value: (tools.gameSamples.last ?? nil).map { "\(Int($0))" }, unit: "ms", icon: "bolt", tint: Theme.accent)
                    MetricTile(title: "التذبذب", value: ok.jitterValue.map { "\(Int($0))" }, unit: "ms", icon: "waveform", tint: Theme.accent)
                }
                MetricTile(title: "الفقد", value: tools.gameSamples.isEmpty ? nil : String(format: "%.1f", Double(tools.gameSamples.count - ok.count) / Double(tools.gameSamples.count) * 100),
                           unit: "%", icon: "xmark.circle", tint: Theme.accent)
                if ok.count > 1 { Sparkline(values: ok).frame(height: 60).environment(\.layoutDirection, .leftToRight) }
            }
            if !tools.gameStep.isEmpty { Text(tools.gameStep).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            if tools.gaming {
                Button("أوقف وضع الألعاب") { tools.stopGame(router) }.buttonStyle(PrimaryGlassButtonStyle())
            } else {
                Button("شغّل وضع الألعاب") { confirm = true }.buttonStyle(PrimaryGlassButtonStyle()).disabled(tools.testing)
                if tools.testing { Button("وقّف التجربة") { tools.stopTest() }.buttonStyle(SecondaryGlassButtonStyle()) }
            }
        }
        .confirmationDialog("نجرّب لين 4 خلايا ونثبّت الأفضل؟", isPresented: $confirm, titleVisibility: .visible) {
            Button("ابدأ") { tools.startGame(router, target: target) }
            Button("إلغاء", role: .cancel) {}
        } message: { Text("لا تشغّله وإنت داخل مباراة: النت يقطع لين يخلص (من دقيقة إلى 4 دقايق). خلّ التطبيق مفتوح.") }
    }
}

struct CompareCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject private var tools = RouterTools.shared
    @State private var list: [CellRef] = []
    @State private var confirm = false
    @State private var pickCell: CellRef?

    var body: some View {
        GlassCard(title: "مقارنة الأبراج", icon: "chart.bar") {
            Text("يثبّت على كل خلية تختارها، يقيس سرعتها وبنقها، ثم يرجّع تثبيتك. كل خلية حوالي دقيقة والنت يقطع بينها، والقياس يستهلك من باقتك (على 5G ممكن مئات الميقابايت للخلية).")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            if list.isEmpty { Text("ننتظر قراءة الخلايا من المودم...").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText) }
            ForEach(list) { c in
                let on = tools.chosen.contains(c.id)
                Button { if on { tools.chosen.remove(c.id) } else { tools.chosen.insert(c.id) } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.pulse(size: 22)).foregroundColor(on ? Theme.accent : Theme.secondaryText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text).environment(\.layoutDirection, .leftToRight)
                            Text("قناة \(c.freq)" + (c.serving ? " • عليها الحين" : "")).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                        }
                        Spacer()
                        Pill(text: c.nr ? "5G" : "4G", fg: c.nr ? Theme.purple : Theme.accent, bg: (c.nr ? Theme.purple : Theme.accent).opacity(0.18))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(tools.testing)
            }
            if !tools.step.isEmpty {
                HStack(spacing: 8) {
                    if tools.testing { ProgressView().tint(Theme.text) }
                    Text(tools.step).font(.pulse(size: 13)).foregroundColor(Theme.text)
                }
            }
            if tools.testing {
                Button("وقّف وارجع لتثبيتي") { tools.stopTest() }.buttonStyle(SecondaryGlassButtonStyle())
            } else {
                Button("ابدأ المقارنة") { confirm = true }.buttonStyle(PrimaryGlassButtonStyle())
                    .disabled(tools.busy || !list.contains { tools.chosen.contains($0.id) })
            }
            ForEach(tools.results) { r in resultRow(r) }
        }
        .onAppear(perform: refresh)
        .onReceive(router.$cellExtra) { _ in refresh() }
        .confirmationDialog("نبدأ المقارنة؟", isPresented: $confirm, titleVisibility: .visible) {
            Button("ابدأ") { tools.compare(list.filter { tools.chosen.contains($0.id) }, router) }
            Button("إلغاء", role: .cancel) {}
        } message: { Text("النت يقطع بين الخلايا. خلّ التطبيق مفتوح لين يخلص.") }
        .confirmationDialog("تثبّت على \(pickCell?.name ?? "")؟", isPresented: Binding(get: { pickCell != nil }, set: { if !$0 { pickCell = nil } }), titleVisibility: .visible) {
            Button("ثبّت") { if let c = pickCell { Task { await tools.pick(c, router) } } }
            Button("إلغاء", role: .cancel) {}
        }
    }

    private func refresh() {
        guard !tools.testing else { return }
        let c = Array(tools.cells(router).prefix(12))
        guard !c.isEmpty else { return }
        if list.isEmpty && tools.chosen.isEmpty { tools.chosen = Set(c.prefix(4).map(\.id)) }
        list = c
    }

    private func value(_ v: Double?, _ unit: String) -> String { v.map { "\(Int($0.rounded())) \(unit)" } ?? "—" }

    private func resultRow(_ r: CellResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(r.cell.name).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text).environment(\.layoutDirection, .leftToRight)
                Spacer(minLength: 0)
                if !tools.testing && tools.fastest?.id == r.id { Pill(text: "الأسرع", fg: Theme.green, bg: Theme.green.opacity(0.18)) }
                if !tools.testing && tools.lowest?.id == r.id { Pill(text: "أقل بنق", fg: Theme.accent, bg: Theme.accent.opacity(0.18)) }
            }
            if let e = r.error {
                Text(e).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            } else {
                InfoRow(label: "تنزيل / رفع", value: "\(value(r.down, "")) / \(value(r.up, "Mbps"))")
                InfoRow(label: "بنق / تذبذب", value: "\(value(r.ping, "")) / \(value(r.jitter, "ms"))")
                InfoRow(label: "RSRP", value: value(r.rsrp, "dBm"))
                if !tools.busy { Button("ثبّت عليها") { pickCell = r.cell }.buttonStyle(SecondaryGlassButtonStyle()) }
            }
        }
        .padding(12)
        .glass(cornerRadius: 14)
    }
}

// MARK: سجل الإشارة

struct SignalLogCard: View {
    @ObservedObject private var tools = RouterTools.shared
    @State private var sinr = false
    @State private var confirmClear = false
    private let c4 = Color(hex: 0xB98534), c5 = Color(hex: 0x8F78D8)

    private struct Hour: Identifiable { let id: Int; let a: Double?; let b: Double?; let n: Int }

    private func v4(_ p: SignalPoint) -> Double? { sinr ? p.s4 : p.r4 }
    private func v5(_ p: SignalPoint) -> Double? { sinr ? p.s5 : p.r5 }

    private func clock(_ minute: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(minute) * 60))
    }

    private var hours: [Hour] {
        func mean(_ x: [Double]) -> Double? { x.isEmpty ? nil : x.reduce(0, +) / Double(x.count) }
        return Dictionary(grouping: tools.log) { $0.m / 60 }.sorted { $0.key < $1.key }
            .map { Hour(id: $0.key, a: mean($0.value.compactMap(v4)), b: mean($0.value.compactMap(v5)), n: $0.value.count) }
    }

    var body: some View {
        let unit = sinr ? "dB" : "dBm"
        GlassCard(title: "سجل الإشارة", icon: "chart.xyaxis.line") {
            Text("قراءة كل دقيقة لآخر 24 ساعة. تتسجل طول ما التطبيق مفتوح قدامك ومتصل بالراوتر.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Picker("", selection: $sinr) {
                Text("القوة RSRP").tag(false)
                Text("النقاوة SINR").tag(true)
            }
            .pickerStyle(.segmented)
            HStack(spacing: 14) { key("4G", c4); key("5G", c5) }
            if tools.log.count < 2 {
                Text("يبدأ الرسم بعد دقيقتين من التسجيل.").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                chart
                let h = hours
                let full = h.filter { $0.n >= 20 && $0.a != nil }.sorted { ($0.a ?? 0) < ($1.a ?? 0) }
                if full.count >= 2, let w = full.first, let b = full.last {
                    Text("أضعف ساعة لـ 4G: \(clock(w.id * 60)) (\(Int(w.a ?? 0)) \(unit))، وأفضلها \(clock(b.id * 60)) (\(Int(b.a ?? 0)) \(unit)).")
                        .font(.pulse(size: 13)).foregroundColor(Theme.text)
                }
                DisclosureGroup("جدول بالساعة") {
                    ForEach(h) { x in
                        HStack {
                            Text(clock(x.id * 60)).frame(maxWidth: .infinity, alignment: .leading)
                            Text("4G " + (x.a.map { "\(Int($0))" } ?? "—")).frame(maxWidth: .infinity)
                            Text("5G " + (x.b.map { "\(Int($0))" } ?? "—")).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(.pulse(size: 13)).foregroundColor(Theme.text).padding(.vertical, 4)
                        .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .font(.pulse(size: 14)).foregroundColor(Theme.text).accentColor(Theme.accent)
                Button("امسح السجل") { confirmClear = true }.buttonStyle(SecondaryGlassButtonStyle())
            }
        }
        .confirmationDialog("تمسح سجل الإشارة؟", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("امسح", role: .destructive) { tools.clearLog() }
            Button("إلغاء", role: .cancel) {}
        }
    }

    private func key(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(c).frame(width: 16, height: 3)
            Text(t).font(.pulse(size: 13)).foregroundColor(Theme.text)
        }
    }

    private var chart: some View {
        let log = tools.log
        let vals = log.compactMap(v4) + log.compactMap(v5)
        let lo = (((vals.min() ?? -110) - 2) / 10).rounded(.down) * 10
        let hi = (((vals.max() ?? -70) + 2) / 10).rounded(.up) * 10
        let x0 = log.first?.m ?? 0, x1 = max(log.last?.m ?? 1, x0 + 1)
        let step: Double = hi - lo > 40 ? 20 : 10
        return VStack(spacing: 4) {
            Canvas { ctx, size in
                let left: CGFloat = 38
                func y(_ v: Double) -> CGFloat { 6 + CGFloat((hi - v) / (hi - lo)) * (size.height - 12) }
                func x(_ m: Int) -> CGFloat { left + CGFloat(m - x0) / CGFloat(x1 - x0) * (size.width - left - 4) }
                var g = lo
                while g <= hi {
                    var p = Path()
                    p.move(to: CGPoint(x: left, y: y(g)))
                    p.addLine(to: CGPoint(x: size.width, y: y(g)))
                    ctx.stroke(p, with: .color(Theme.line), lineWidth: 1)
                    ctx.draw(Text("\(Int(g))").font(.pulse(size: 11)).foregroundColor(Theme.secondaryText), at: CGPoint(x: left - 6, y: y(g)), anchor: .trailing)
                    g += step
                }
                func line(_ get: (SignalPoint) -> Double?, _ color: Color) {
                    var p = Path()
                    var last: Int?
                    for pt in log {
                        guard let v = get(pt) else { last = nil; continue }
                        let c = CGPoint(x: x(pt.m), y: y(v))
                        // فجوة = وقت ما كان التطبيق يسجل
                        if let l = last, pt.m - l <= 3 { p.addLine(to: c) } else { p.move(to: c); p.addLine(to: CGPoint(x: c.x + 0.5, y: c.y)) }
                        last = pt.m
                    }
                    ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                line(v4, c4)
                line(v5, c5)
            }
            .frame(height: 180)
            HStack { Text(clock(x0)); Spacer(); Text(clock((x0 + x1) / 2)); Spacer(); Text(clock(x1)) }
                .font(.pulse(size: 11)).foregroundColor(Theme.secondaryText).padding(.leading, 38)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("رسم \(sinr ? "SINR" : "RSRP") من \(clock(x0)) إلى \(clock(x1))، والأرقام في جدول بالساعة")
    }
}

// MARK: إنذار الانقطاع

struct AlertsCard: View {
    @ObservedObject private var tools = RouterTools.shared
    @AppStorage("alertMs") private var limit = 120

    var body: some View {
        GlassCard(title: "إنذار الانقطاع", icon: "bell") {
            Text("إشعار إذا قطع النت أو ارتفع البنق. الآيفون يوقف التطبيق بالخلفية، فالإنذار يشتغل والتطبيق مفتوح بس، ونخلي الشاشة ما تنطفي.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Toggle(isOn: Binding(get: { tools.alertOn }, set: { tools.setAlerts($0) })) {
                Text("شغّل الإنذار").font(.pulse(size: 15)).foregroundColor(Theme.text)
            }
            .tint(Theme.accent)
            Stepper(value: $limit, in: 40...500, step: 20) {
                Text("نبهني إذا البنق فوق \(limit) ms").font(.pulse(size: 15)).foregroundColor(Theme.text)
            }
            if !tools.alertMessage.isEmpty { Text(tools.alertMessage).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            ForEach(tools.events.prefix(6)) { e in
                HStack(spacing: 8) {
                    Image(systemName: e.up ? "checkmark.circle" : "exclamationmark.circle").foregroundColor(e.up ? Theme.green : Theme.bad)
                    Text(e.text).font(.pulse(size: 13)).foregroundColor(Theme.text)
                    Spacer(minLength: 0)
                    Text(e.at, style: .time).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                }
            }
        }
    }
}

// MARK: فحص البورتات حسب الجهاز

enum PortState {
    case open, closed, silent, offline
    var title: String {
        switch self {
        case .open: return "مفتوح"
        case .closed: return "مقفول"
        case .silent: return "ما رد"
        case .offline: return "ما يوصل"
        }
    }

    /// اتصال TCP حقيقي بالجهاز: قبله = مفتوح، رفضه = مقفول، سكت = جدار حماية
    static func probe(host: String, port: UInt16) async -> PortState {
        await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let queue = DispatchQueue(label: "pingah.port.\(port)")
            var done = false
            func finish(_ s: PortState) {
                guard !done else { return }
                done = true
                conn.cancel()
                cont.resume(returning: s)
            }
            func state(_ e: NWError) -> PortState {
                if case .posix(let c) = e {
                    if c == .ECONNREFUSED { return .closed }
                    if [.EHOSTUNREACH, .EHOSTDOWN, .ENETUNREACH, .ENETDOWN].contains(c) { return .offline }
                }
                return .silent
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready: finish(.open)
                case .waiting(let e), .failed(let e): finish(state(e))
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2.5) { finish(.silent) }
        }
    }
}

struct PortCheckCard: View {
    @EnvironmentObject var router: RouterController
    @State private var ip = ""
    @State private var ports = "80, 443, 445, 3389, 5000, 8080, 8443, 32400"
    @State private var rows: [(Int, PortState, String)] = []
    @State private var message = ""
    @State private var running = false

    private let sets: [(String, String)] = [("شائعة", "80, 443, 445, 3389, 5000, 8080, 8443, 32400"), ("بلايستيشن", "1935, 3074, 3478-3480, 9295"),
                                            ("كاميرات", "80, 554, 8000, 8080, 37777"), ("كمبيوتر", "445, 3074, 3389, 25565, 27015")]

    var body: some View {
        GlassCard(title: "فحص البورتات حسب الجهاز", icon: "network") {
            Text("اختر جهاز مربوط بالراوتر ونشوف: البورت شغال عليه؟ وموجّه له في الراوتر؟")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            HStack(spacing: 8) {
                Menu {
                    ForEach(router.devices) { d in Button("\(d.name.isEmpty ? "جهاز" : d.name) • \(d.ip)") { ip = d.ip } }
                } label: {
                    Text(router.devices.isEmpty ? "ما فيه أجهزة" : "اختر جهاز").font(.pulse(size: 15, weight: .medium)).foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 44).glassCapsule()
                }
                Button { Task { await router.loadDevices() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(SecondaryGlassButtonStyle()).accessibilityLabel("حدّث الأجهزة")
            }
            FieldLabel("IP الجهاز")
            GlassField(placeholder: "192.168.8.20", text: $ip)
            FieldLabel("البورتات")
            GlassField(placeholder: "80, 3478-3480", text: $ports)
            HStack(spacing: 6) {
                ForEach(sets, id: \.0) { s in
                    Button(s.0) { ports = s.1 }
                        .font(.pulse(size: 13)).foregroundColor(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 40).glass(cornerRadius: 12, highlighted: ports == s.1).buttonStyle(.plain)
                }
            }
            Button { Task { await run() } } label: {
                HStack(spacing: 6) { if running { ProgressView().tint(Theme.accent) }; Text("افحص") }
            }
            .buttonStyle(PrimaryGlassButtonStyle()).disabled(running)
            if !message.isEmpty { Text(message).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            ForEach(rows, id: \.0) { r in
                HStack {
                    Text(verbatim: "\(r.0)").font(.pulse(size: 15, design: .monospaced)).foregroundColor(Theme.text)
                    Pill(text: r.1.title, fg: r.1 == .open ? Theme.green : Theme.secondaryText, bg: (r.1 == .open ? Theme.green : Color.white).opacity(0.14))
                    Spacer()
                    Text("التوجيه: \(r.2)").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
                .frame(minHeight: 34)
            }
            Text("الفحص على TCP. بورتات UDP ما ترد، فنعرض توجيهها في الراوتر بس. «مقفول» = ما فيه برنامج يسمع عليه الحين. الفحص من الإنترنت موجود في الموقع.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
        .task { if router.devices.isEmpty { await router.loadDevices() } }
    }

    private func parse() -> [Int]? {
        var out = Set<Int>()
        for part in ports.split(whereSeparator: { ",، \n".contains($0) }) {
            let ab = part.split(separator: "-").compactMap { Int($0) }
            guard let a = ab.first, let b = ab.last, ab.count <= 2, a >= 1, b <= 65535, a <= b, b - a <= 40 else {
                message = "«\(part)» مو بورت صحيح."; return nil
            }
            out.formUnion(a...b)
        }
        if out.isEmpty { message = "اكتب بورت واحد على الأقل."; return nil }
        if out.count > 40 { message = "الحد 40 بورت بالمرة."; return nil }
        return out.sorted()
    }

    private func forwarded(_ port: Int, _ target: String) -> String {
        if router.dmz["DmzStatus"] == "1" && router.dmz["DmzIPAddress"] == target { return "DMZ" }
        var tcp = false, udp = false
        for f in router.forwards where f.enabled && f.ip == target && f.kind == "vs" {
            let r = f.lan.split(separator: "-").compactMap { Int($0) }
            let w = f.wan.split(separator: "-").compactMap { Int($0) }
            guard let a = r.first else { continue }
            let span = max((r.last ?? a) - a, (w.last ?? 0) - (w.first ?? 0))
            guard port >= a && port <= a + span else { continue }
            if f.proto != "UDP" { tcp = true }
            if f.proto != "TCP" { udp = true }
        }
        return tcp && udp ? "TCP+UDP" : tcp ? "TCP" : udp ? "UDP" : "لا"
    }

    private func run() async {
        hideKeyboard()
        let target = ip.trimmingCharacters(in: .whitespaces)
        guard NetUtils.isPrivateIPv4(target) else { message = "اختر جهاز، أو اكتب IP من شبكتك (مثل 192.168.8.20)."; return }
        guard NetUtils.wifiIPv4() != nil else { message = "وصّل الجوال على واي فاي الراوتر أول."; return }
        guard let list = parse() else { return }
        running = true
        defer { running = false }
        rows = []
        message = "نفحص..."
        await router.loadPorts()
        var res: [Int: PortState] = [:]
        for start in stride(from: 0, to: list.count, by: 10) {
            await withTaskGroup(of: (Int, PortState).self) { g in
                for p in list[start..<min(start + 10, list.count)] { g.addTask { (p, await PortState.probe(host: target, port: UInt16(p))) } }
                for await (p, s) in g { res[p] = s }
            }
        }
        rows = list.map { ($0, res[$0] ?? .silent, forwarded($0, target)) }
        let answered = rows.contains { $0.1 == .open || $0.1 == .closed }
        message = answered ? "المفتوح على الجهاز: \(rows.filter { $0.1 == .open }.count) من \(rows.count)."
            : "الجهاز ما رد على ولا بورت. يا إنه طافي، أو جدار حمايته يتجاهل الفحص."
        // عنوان الراوتر من جهة الشركة: لو خاص فالبورتات ما تنفتح من الإنترنت أبداً
        if case .ok(let d) = await router.apiGet("/api/device/information"), let wan = d["WanIPAddress"], NetUtils.isPrivateIPv4(wan) {
            message += " وانتبه: الشركة حاطتك خلف عنوان مشترك (CGNAT)، فما ينفتح لك بورت من الإنترنت إلا إذا طلبت IP عام."
        }
    }
}
