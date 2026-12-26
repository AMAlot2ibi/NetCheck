import SwiftUI
import UIKit

// MARK: - فحص البلايستيشن بند بند مع تقييم S / A / B / C / D

enum NetGrade: Int, Comparable {
    case d = 0, c, b, a, s
    static func < (l: NetGrade, r: NetGrade) -> Bool { l.rawValue < r.rawValue }
    var title: String { ["D", "C", "B", "A", "S"][rawValue] }
    var color: Color { [Theme.bad, Theme.orange, Theme.orange, Theme.green, Theme.purple][rawValue] }
    var note: String {
        ["ضعيف للألعاب أونلاين", "مقبول، بتحس باللاق أحياناً", "كويس، ممكن قفزات بسيطة", "ممتاز للألعاب", "ممتاز جداً للألعاب"][rawValue]
    }

    static func ping(_ ms: Double) -> NetGrade { ms < 20 ? .s : ms < 40 ? .a : ms < 60 ? .b : ms < 100 ? .c : .d }
    static func down(_ m: Double) -> NetGrade { m >= 300 ? .s : m >= 100 ? .a : m >= 50 ? .b : m >= 15 ? .c : .d }
    static func up(_ m: Double) -> NetGrade { m >= 50 ? .s : m >= 20 ? .a : m >= 10 ? .b : m >= 5 ? .c : .d }
    static func bloat(_ extra: Double) -> NetGrade { extra <= 10 ? .s : extra <= 30 ? .a : extra <= 60 ? .b : extra <= 100 ? .c : .d }
}

/// قراءات البنق اللي تنجمع وقت التحميل
final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var v: [Double] = []
    func add(_ x: Double) { lock.lock(); v.append(x); lock.unlock() }
    var values: [Double] { lock.lock(); defer { lock.unlock() }; return v }
}

enum PSRowState {
    case wait, run
    case done(ok: Bool?, detail: String, grade: NetGrade?)   // ok: nil = تنبيه
}

struct PSRow: Identifiable {
    let id: Int
    var title: String
    var state: PSRowState = .wait
}

@MainActor
final class PSCheckModel: ObservableObject {
    @Published var rows: [PSRow] = []
    @Published var running = false
    @Published var overall: NetGrade?
    @Published var overallNote = ""
    @Published var message = ""
    private var task: Task<Void, Never>?

    static let titles = ["الاتصال", "IP ثابت", "NAT", "البنق (سيرفرات PSN)", "التنزيل (سيرفر تحميل PlayStation)", "الرفع", "البنق وقت التحميل", "الراوتر"]
    /// سيرفرات حساب PSN (نقيس البنق عليها)
    static let psnHosts = ["ca.account.sony.com", "my.account.sony.com", "auth.api.sonyentertainmentnetwork.com"]
    /// قوائم تحديثات النظام: نطلع منها رابط ملف كبير على سيرفرات تحميل PlayStation
    static let updateLists = ["https://fus01.ps5.update.playstation.net/update/ps5/official/tJMRE80IbXnE9YuG0jzTXgKEjIMoabr6/list/us/updatelist.xml",
                              "https://fus01.ps4.update.playstation.net/update/ps4/list/us/ps4-updatelist.xml"]

    init() { reset() }

    func reset() { rows = Self.titles.enumerated().map { PSRow(id: $0.offset, title: $0.element) } }

    private func set(_ i: Int, _ s: PSRowState) { rows[i].state = s }

    func start(ps: PS5Model, router: RouterController) {
        guard !running else { return }
        task = Task { await run(ps: ps, router: router) }
    }

    func stop() { task?.cancel() }

    private func run(ps: PS5Model, router: RouterController) async {
        running = true
        overall = nil
        overallNote = ""
        message = ""
        reset()
        UIApplication.shared.isIdleTimerDisabled = true
        defer { running = false; UIApplication.shared.isIdleTimerDisabled = RouterTools.shared.alertOn }
        var grades: [(String, NetGrade)] = []

        // ١) الاتصال
        set(0, .run)
        await ps.load(router: router)
        if let i = ps.info {
            let wired = i.iface.lowercased().contains("ether")
            set(0, .done(ok: wired ? true : nil, detail: wired ? "كيبل \(i.speed > 0 ? "\(i.speed) Mbps" : "") — أفضل شي" : "واي فاي \(i.frequency) — الكيبل أثبت للبنق", grade: nil))
        } else {
            set(0, .done(ok: false, detail: ps.status ?? "ما لقينا البلايستيشن", grade: nil))
        }
        // ٢) IP ثابت
        set(1, .run)
        set(1, ps.info == nil ? .done(ok: nil, detail: "ما نقدر نحكم بدون البلايستيشن", grade: nil)
                              : .done(ok: ps.isReserved ? true : nil, detail: ps.isReserved ? "محجوز \(ps.info?.ip ?? "")" : "مو محجوز — احجزه تحت", grade: nil))
        // ٣) NAT
        set(2, .run)
        await router.loadPorts()
        let dmzOn = router.dmz["DmzStatus"] == "1", upnp = router.upnp["UpnpStatus"], ports = !router.forwards.isEmpty
        set(2, upnp == nil && !dmzOn && !ports ? .done(ok: nil, detail: "ما قدرنا نقرا إعدادات الراوتر", grade: nil)
                                              : .done(ok: dmzOn || ports || upnp == "1" ? true : false,
                                                      detail: dmzOn ? "DMZ مفعّل للسوني" : (ports ? "البورتات مفتوحة (\(router.forwards.count))" : (upnp == "1" ? "UPnP مفعّل" : "UPnP مقفل وما فيه بورتات")), grade: nil))
        if Task.isCancelled { return stopped() }

        guard NetUtils.wifiIPv4() != nil else {
            for i in 3...6 { set(i, .done(ok: nil, detail: "وصّل الجوال على واي فاي الراوتر عشان نقيس", grade: nil)) }
            finishRouter(router)
            message = "البنق والتنزيل والرفع يحتاجون الجوال على واي فاي الراوتر."
            return
        }

        // ٤) البنق على سيرفرات PSN
        set(3, .run)
        var host: String?
        for h in Self.psnHosts where host == nil {
            if await TCPPing.once(host: h, port: 443, timeout: 2, wifiOnly: true) != nil { host = h }
        }
        var idle: [Double] = []
        if let host {
            for _ in 0..<15 {
                if Task.isCancelled { return stopped() }
                if let v = await TCPPing.once(host: host, port: 443, timeout: 2, wifiOnly: true) { idle.append(v) }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        let idleMed = idle.medianValue
        if let m = idleMed {
            let g = NetGrade.ping(m)
            grades.append(("البنق", g))
            set(3, .done(ok: true, detail: "\(Int(m)) ms • تذبذب \(Int(idle.jitterValue ?? 0))", grade: g))
        } else {
            set(3, .done(ok: false, detail: "سيرفرات PSN ما ردت", grade: nil))
        }

        // ٥) التنزيل من سيرفر تحميل PlayStation (ونقيس البنق معه)
        set(4, .run)
        var downURL: URL? = await Self.psnFile()
        if downURL == nil {
            rows[4].title = "التنزيل (سيرفر بديل)"
            downURL = Self.fallbackServer().downloadURL
        }
        let box = SampleBox()
        let down = await Self.transfer(url: downURL!, upload: false, seconds: 8) { [host] in
            guard let host else { return }
            if let v = await TCPPing.once(host: host, port: 443, timeout: 2, wifiOnly: true) { box.add(v) }
        }
        let loaded = box.values
        if Task.isCancelled { return stopped() }
        if let d = down {
            let g = NetGrade.down(d)
            grades.append(("التنزيل", g))
            set(4, .done(ok: true, detail: "\(Int(d)) Mbps", grade: g))
        } else {
            set(4, .done(ok: false, detail: "ما قدرنا نقيس التنزيل", grade: nil))
        }

        // ٦) الرفع (سوني ما عندها سيرفر رفع عام: أقرب سيرفر Speedtest)
        set(5, .run)
        let upServer = await Self.uploadServer()
        let up = await Self.transfer(url: upServer.uploadURL, upload: true, seconds: 8, during: nil)
        if Task.isCancelled { return stopped() }
        if let u = up {
            let g = NetGrade.up(u)
            grades.append(("الرفع", g))
            set(5, .done(ok: true, detail: "\(Int(u)) Mbps", grade: g))
        } else {
            set(5, .done(ok: false, detail: "ما قدرنا نقيس الرفع", grade: nil))
        }

        // ٧) البنق وقت التحميل
        set(6, .run)
        if let i = idleMed, let l = loaded.medianValue {
            let extra = max(0, l - i)
            let g = NetGrade.bloat(extra)
            grades.append(("البنق وقت التحميل", g))
            set(6, .done(ok: true, detail: "\(Int(l)) ms (+\(Int(extra)))", grade: g))
        } else {
            set(6, .done(ok: nil, detail: "ما قدرنا نقيسه", grade: nil))
        }

        // ٨) الراوتر
        finishRouter(router)

        // الفئة الكلية: المتوسط، وما تطلع أعلى من أضعف بند بأكثر من درجة
        if let worst = grades.min(by: { $0.1 < $1.1 }) {
            let avg = Double(grades.map { $0.1.rawValue }.reduce(0, +)) / Double(grades.count)
            let g = NetGrade(rawValue: min(Int(avg.rounded()), worst.1.rawValue + 1)) ?? worst.1
            overall = g
            overallNote = "أضعف بند: \(worst.0) (فئة \(worst.1.title))"
        }
    }

    private func finishRouter(_ router: RouterController) {
        set(7, .done(ok: router.connected ? true : nil, detail: router.connected ? "متصل" : "اتصل من تبويب الراوتر", grade: nil))
    }

    private func stopped() {
        for i in rows.indices { if case .run = rows[i].state { rows[i].state = .done(ok: nil, detail: "انوقف", grade: nil) } }
        message = "وقفنا الفحص."
    }

    // MARK: السيرفرات والقياس

    /// رابط ملف تحديث نظام كبير على سيرفرات PlayStation
    static func psnFile() async -> URL? {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.timeoutIntervalForRequest = 6
        let s = URLSession(configuration: config)
        defer { s.invalidateAndCancel() }
        for list in updateLists {
            guard let u = URL(string: list), let (d, _) = try? await s.data(from: u), let t = String(data: d, encoding: .utf8),
                  let r = t.range(of: #"https?://[^"'<>\s]+\.PUP"#, options: [.regularExpression, .caseInsensitive]) else { continue }
            return URL(string: String(t[r]))
        }
        return nil
    }

    static func fallbackServer() -> SpeedServer { .cloudflare }

    static func uploadServer() async -> SpeedServer {
        #if STORE
        return .cloudflare
        #else
        if case .found(let s) = await OoklaDirectory.nearest() { return s }
        return .cloudflare
        #endif
    }

    /// يقيس السرعة على الواي فاي بس. during: يشتغل كل ثلث ثانية وقت القياس (لقياس البنق تحت الضغط)
    static func transfer(url: URL, upload: Bool, seconds: Double, during: (@Sendable () async -> Void)?) async -> Double? {
        let counter = TransferCounter()
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.httpMaximumConnectionsPerHost = 6
        config.httpAdditionalHeaders = ["User-Agent": OoklaDirectory.browserUA]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: counter, delegateQueue: OperationQueue())
        defer { session.invalidateAndCancel() }
        let payload = Data((0..<(upload ? 2_000_000 : 0)).map { _ in UInt8.random(in: 0...255) })
        let psn = url.pathExtension.uppercased() == "PUP"
        let begin: @Sendable (URLSession) -> Void = { s in
            if upload {
                var req = URLRequest(url: cacheBusted(url))
                req.httpMethod = "POST"
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                s.uploadTask(with: req, from: payload).resume()
            } else if psn {
                // ملف التحديث حجمه جيجات: كل اتصال ياخذ جزء مختلف منه
                var req = URLRequest(url: url)
                let off = Int64.random(in: 0...200) * 2_000_000
                req.setValue("bytes=\(off)-\(off + 300_000_000)", forHTTPHeaderField: "Range")
                s.dataTask(with: req).resume()
            } else {
                s.dataTask(with: cacheBusted(url)).resume()
            }
        }
        counter.restart = begin
        counter.active = true
        for _ in 0..<6 { begin(session) }
        let pinger = Task { while !Task.isCancelled { await during?(); try? await Task.sleep(nanoseconds: 330_000_000) } }
        defer { pinger.cancel() }
        try? await Task.sleep(nanoseconds: 1_500_000_000)      // تسخين
        let b0 = counter.bytes, t0 = CFAbsoluteTimeGetCurrent()
        try? await Task.sleep(nanoseconds: UInt64((seconds - 1.5) * 1_000_000_000))
        let dt = CFAbsoluteTimeGetCurrent() - t0
        counter.active = false
        counter.restart = nil
        let b = counter.bytes - b0
        return Task.isCancelled || b <= 0 || dt < 0.5 ? nil : Double(b) * 8 / dt / 1_000_000
    }
}

// MARK: - البطاقة

struct PS5StabilityCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject var ps: PS5Model
    @StateObject private var check = PSCheckModel()

    var body: some View {
        GlassCard(title: "ثبات السوني", icon: "gamecontroller.fill", highlighted: true) {
            ForEach(check.rows) { r in row(r) }
            if !check.message.isEmpty { Text(check.message).font(.pulse(size: 13)).foregroundColor(Theme.orange) }
            if let g = check.overall {
                HStack(spacing: 14) {
                    Text(g.title).font(.pulse(size: 46, weight: .light)).foregroundColor(g.color)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(g.note).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                        Text(check.overallNote).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .glass(cornerRadius: 14, highlighted: true)
                Text("الفحص من جوالك مو من البلايستيشن. إذا جوالك على واي فاي والسوني على كيبل، أرقام السوني غالباً أفضل.")
                    .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
            if check.running {
                Button("وقّف الفحص") { check.stop() }.buttonStyle(SecondaryGlassButtonStyle())
            } else {
                Button("افحص") { check.start(ps: ps, router: router) }.buttonStyle(PrimaryGlassButtonStyle())
            }
        }
    }

    @ViewBuilder
    private func row(_ r: PSRow) -> some View {
        HStack(spacing: 10) {
            switch r.state {
            case .wait:
                Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5).frame(width: 20, height: 20)
                Text(r.title).font(.pulse(size: 15)).foregroundColor(Theme.secondaryText)
                Spacer()
                Text(check.running ? "ينتظر" : "").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            case .run:
                ProgressView().tint(Theme.accent).frame(width: 20, height: 20)
                Text(r.title).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                Spacer()
                Text("نفحص...").font(.pulse(size: 13)).foregroundColor(Theme.accent)
            case .done(let ok, let detail, let grade):
                Image(systemName: ok == true ? "checkmark.circle.fill" : (ok == false ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"))
                    .foregroundColor(ok == true ? Theme.green : (ok == false ? Theme.bad : Theme.orange)).font(.pulse(size: 20))
                Text(r.title).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                Spacer()
                Text(detail).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText).multilineTextAlignment(.trailing)
                if let g = grade {
                    Text(g.title).font(.pulse(size: 13, weight: .bold)).foregroundColor(g.color)
                        .frame(minWidth: 26).padding(.vertical, 2).background(g.color.opacity(0.18)).cornerRadius(6)
                }
            }
        }
        .frame(minHeight: 32)
    }
}
