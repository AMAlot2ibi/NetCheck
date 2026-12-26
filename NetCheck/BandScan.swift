import SwiftUI
import UIKit

// MARK: - فحص كل الباندات: يجرّب كل باند لحاله ويفسّر ليش اشتغل أو ما اشتغل

enum ScanStatus: String, Codable {
    case working, partial, off, unsupported, skipped
}

struct BandScanResult: Codable, Identifiable {
    let nr: Bool
    let band: Int
    var status: ScanStatus
    var reason: String
    var rsrp: Double?
    var sinr: Double?
    var channel: String?
    var mhz: Double?
    var nrAdded: [Int] = []       // 4G: باندات 5G اللي أضافها البرج معه
    var anchor: Int?              // 5G: مرساة 4G وقت التجربة
    var fixLTE: [Int]?            // اقتراح يصلّح المشكلة
    var fixNR: [Int]?
    var id: String { (nr ? "n" : "b") + "\(band)" }
    var label: String { (nr ? "N" : "B") + "\(band)" }
}

struct BandScanReport: Codable {
    let date: Date
    var lte: [BandScanResult]
    var nr: [BandScanResult]
    var bestLTE: [Int]?
    var bestNR: [Int]?
    var bestText: String?
}

@MainActor
final class BandScanner: ObservableObject {
    static let shared = BandScanner()

    @Published var running = false
    @Published var step = ""
    @Published var progress: Double = 0
    @Published var message = ""
    @Published var report: BandScanReport? = {
        guard let d = UserDefaults.standard.data(forKey: "bandScanReport") else { return nil }
        return try? JSONDecoder().decode(BandScanReport.self, from: d)
    }() {
        didSet { if let r = report, let d = try? JSONEncoder().encode(r) { UserDefaults.standard.set(d, forKey: "bandScanReport") } }
    }
    private var task: Task<Void, Never>?

    /// نفس شكل التثبيت المحفوظ في أدوات ذكية، عشان زر «رجّعه» يشتغل لو انقفل التطبيق وسط الفحص
    private struct Saved: Codable { let lte: RouterController.LockSide?; let nr: RouterController.LockSide? }

    static let lteCandidates = [1, 3, 8, 20, 28, 38, 40, 41]
    static let nrCandidates = [78, 77, 41, 28, 1, 3]
    static let overlap = 620_000...653_333   // n77 وn78 يتشاركون هالمدى

    func start(_ router: RouterController) {
        guard !running, !RouterTools.shared.busy else { return }
        running = true
        message = ""
        progress = 0
        RouterTools.shared.testing = true
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { await run(router) }
    }

    func stop() { task?.cancel(); step = "نوقف ونرجّع تثبيتك..." }

    // MARK: قراءة الحالة الحالية

    private struct Snap {
        var lte: [Int] = []
        var nr: [(band: Int, channel: String, mhz: Double?, rsrp: Double?, sinr: Double?)] = []
        var rsrp: Double?
        var sinr: Double?
        var lteChannel: String?
        var lteMHz: Double?
    }

    private func read(_ router: RouterController, cells: Bool) async -> Snap {
        await router.refreshSignal()
        if cells { await router.probeCellInfo() }
        var s = Snap()
        guard let snap = router.radioSnapshot() else {
            if let b = router.signal["band"], let n = Int(b.filter(\.isNumber)), !b.contains("@") { s.lte = [n] }
            s.rsrp = signalValue(router.value(["rsrp", "lte_rsrp"]))
            s.sinr = signalValue(router.value(["sinr", "lte_sinr"]))
            return s
        }
        for c in snap.carriers {
            guard let n = Int(c.band) else { continue }
            if c.nr { s.nr.append((n, c.channel, c.mhz, c.rsrp, c.sinr)) }
            else {
                if s.lte.isEmpty { s.rsrp = c.rsrp; s.sinr = c.sinr; s.lteChannel = c.channel; s.lteMHz = c.mhz }
                s.lte.append(n)
            }
        }
        return s
    }

    /// الباندات اللي المودم يسمعها من الخلايا القريبة (بدون اتصال)
    private func heard(_ router: RouterController, nr: Bool) -> [Int: Double?] {
        var best: [Int: Double] = [:]
        var seen = Set<Int>()
        for ch in router.heardChannels where ch.nr == nr {
            let b = Int(ch.band) ?? Int(ChannelRanges.guess(nr: nr, ch.channel)) ?? 0
            guard b > 0 else { continue }
            seen.insert(b)
            if let r = ch.rsrp { best[b] = max(best[b] ?? r, r) }
        }
        var out: [Int: Double?] = [:]
        for b in seen { out.updateValue(best[b], forKey: b) }
        return out
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private func db(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) dBm" } ?? "—" }

    // MARK: الفحص

    private func run(_ router: RouterController) async {
        defer {
            running = false
            RouterTools.shared.testing = false
            UIApplication.shared.isIdleTimerDisabled = RouterTools.shared.alertOn
            task = nil
        }
        step = "نقرا التثبيت الحالي..."
        await router.loadLockFreq()
        guard router.lockLTE != nil || router.lockNR != nil else {
            message = "ما قدرنا نقرا التثبيت من الراوتر. تأكد إنك متصل فيه."
            return
        }
        let orig = Saved(lte: router.lockLTE, nr: router.lockNR)
        if let d = try? JSONEncoder().encode(orig) { UserDefaults.standard.set(d, forKey: "lockRestore") }

        // اللي يسمعه المودم الحين قبل ما نغيّر شي
        _ = await read(router, cells: true)
        await router.refreshNeighbors()
        let heardLTE = heard(router, nr: false), heardNR = heard(router, nr: true)

        let supported = Set(router.supportedLTEBands)
        let lteList = Self.lteCandidates
        let nrList = Self.nrCandidates
        let total = Double(lteList.filter { supported.isEmpty || supported.contains($0) }.count + nrList.count)
        var done = 0.0
        var lteRes: [BandScanResult] = []
        var nrRes: [BandScanResult] = []

        // ١) كل باند 4G لحاله، و5G على التلقائي
        for b in lteList {
            if Task.isCancelled { break }
            if !supported.isEmpty && !supported.contains(b) {
                lteRes.append(BandScanResult(nr: false, band: b, status: .unsupported, reason: "راوترك ما يدعم هالباند، فما جرّبناه."))
                continue
            }
            step = "4G B\(b): نثبّت ونشوف هل البرج يعطيه..."
            let a = await router.applyLockChecked(lte: .init(mode: "3", bands: [b]), nr: .init(mode: "3", bands: RouterBands.nrCommon))
            var r = BandScanResult(nr: false, band: b, status: .off, reason: "")
            if !a.ok {
                r.reason = "الراوتر رفض التثبيت على هالباند (\(a.text))."
                lteRes.append(r); done += 1; progress = done / total; continue
            }
            var s = Snap()
            var attached = false
            let end = Date().addingTimeInterval(30)
            while Date() < end && !Task.isCancelled {
                await wait(2)
                s = await read(router, cells: false)
                if s.lte.contains(b) { attached = true; break }
            }
            if attached {
                step = "4G B\(b): متصل. ننتظر هل يضيف 5G..."
                let nrEnd = Date().addingTimeInterval(14)
                while Date() < nrEnd && !Task.isCancelled && s.nr.isEmpty {
                    await wait(2)
                    s = await read(router, cells: true)
                }
                r.rsrp = s.rsrp; r.sinr = s.sinr; r.channel = s.lteChannel; r.mhz = s.lteMHz
                r.nrAdded = Array(Set(s.nr.map { $0.band })).sorted()
                if let v = s.rsrp, v < -115 {
                    r.status = .partial
                    r.reason = "يتصل بس الإشارة ضعيفة جداً (\(db(v)))، وغالباً ما يثبت عليه."
                } else if r.nrAdded.isEmpty {
                    r.status = .partial
                    r.reason = "يتصل عليه (\(db(s.rsrp)))، بس البرج ما يضيف معه 5G."
                } else {
                    r.status = .working
                    r.reason = "البرج يعطيه (\(db(s.rsrp)))، ويضيف معه 5G على " + r.nrAdded.map { "n\($0)" }.joined(separator: " + ") + "."
                }
            } else if let h = heardLTE[b] {
                r.rsrp = h
                r.status = .partial
                r.reason = "المودم يسمعه\(h.map { " (\(db($0)))" } ?? "") بس ما قدر يتصل عليه خلال 30 ثانية. يمكن البرج مزحوم، أو الشركة مقفلته على أجهزة معيّنة."
            } else {
                r.reason = "ما لقى أي برج على هالباند خلال 30 ثانية، ولا ظهر في الخلايا القريبة."
            }
            lteRes.append(r)
            done += 1
            progress = done / total
        }
        // اللي ما ينفع معه ٥G: نقترح مرساة تضيفه
        let anchors = lteRes.filter { $0.status == .working }.sorted { ($0.rsrp ?? -200) > ($1.rsrp ?? -200) }
        for i in lteRes.indices where lteRes[i].status == .partial && lteRes[i].nrAdded.isEmpty && lteRes[i].rsrp.map({ $0 >= -115 }) ?? false {
            if let a = anchors.first {
                lteRes[i].reason += " لو تبي 5G خلّ B\(a.band) معه."
                lteRes[i].fixLTE = [a.band, lteRes[i].band]
                lteRes[i].fixNR = a.nrAdded
            }
        }

        // ٢) كل باند 5G لحاله على أفضل مرساة
        let anchor = anchors.first?.band
            ?? lteRes.filter { $0.status == .partial && $0.rsrp != nil }.max { ($0.rsrp ?? -200) < ($1.rsrp ?? -200) }?.band
        for n in nrList {
            if Task.isCancelled { break }
            var r = BandScanResult(nr: true, band: n, status: .off, reason: "")
            r.anchor = anchor
            guard let anchor else {
                r.status = .skipped
                r.reason = "ما لقينا باند 4G يتصل عليه، و5G هنا يحتاج مرساة 4G (وضع NSA)."
                nrRes.append(r); done += 1; progress = done / total; continue
            }
            step = "5G n\(n) مع مرساة B\(anchor)..."
            let a = await router.applyLockChecked(lte: .init(mode: "3", bands: [anchor]), nr: .init(mode: "3", bands: [n]))
            if !a.ok {
                r.reason = "الراوتر رفض التثبيت على هالباند (\(a.text))."
                nrRes.append(r); done += 1; progress = done / total; continue
            }
            var s = Snap()
            var hit: (band: Int, channel: String, mhz: Double?, rsrp: Double?, sinr: Double?)?
            var lteUp = false
            let end = Date().addingTimeInterval(45)
            while Date() < end && !Task.isCancelled {
                await wait(2)
                s = await read(router, cells: true)
                if s.lte.contains(anchor) { lteUp = true }
                if let h = s.nr.first(where: { $0.band == n }) { hit = h; break }
            }
            if let h = hit {
                r.rsrp = h.rsrp; r.sinr = h.sinr; r.channel = h.channel; r.mhz = h.mhz
                if let v = h.rsrp, v < -115 {
                    r.status = .partial
                    r.reason = "يشتغل مع B\(anchor) بس الإشارة ضعيفة جداً (\(db(v)))."
                } else {
                    r.status = .working
                    r.reason = "يشتغل مع مرساة B\(anchor) (\(db(h.rsrp))" + (h.mhz.map { "، \(mhzNumber($0)) MHz" } ?? "") + ")."
                }
            } else if !lteUp {
                r.reason = "مرساة B\(anchor) نفسها ما اتصلت وقت التجربة، فما قدرنا نحكم على n\(n)."
            } else if let h = heardNR[n] {
                r.rsrp = h
                r.status = .partial
                r.reason = "المودم يسمعه\(h.map { " (\(db($0)))" } ?? "") بس البرج ما أضافه مع مرساة B\(anchor). جرّب مرساة ثانية."
            } else {
                r.reason = "البرج ما أضافه مع مرساة B\(anchor) خلال 45 ثانية. غالباً ما فيه برج 5G قريب على هالباند."
            }
            nrRes.append(r)
            done += 1
            progress = done / total
        }
        // n77 لحاله ما يشتغل إذا قناة البرج في المدى المشترك ويعلنها n78
        if let i77 = nrRes.firstIndex(where: { $0.band == 77 && $0.status != .working }),
           let r78 = nrRes.first(where: { $0.band == 78 && $0.status == .working }),
           let ch = Int(r78.channel ?? ""), Self.overlap.contains(ch) {
            nrRes[i77].status = .off
            nrRes[i77].reason = "قناة البرج \(ch) في المدى المشترك بين n77 وn78، والبرج يعلنها n78. لما تثبّت n77 لحاله المودم ما يقبلها. ضيف n78 معه."
            nrRes[i77].fixLTE = r78.anchor.map { [$0] }
            nrRes[i77].fixNR = [77, 78]
        }

        // ٣) نرجّع تثبيتك
        let stopped = Task.isCancelled
        step = "نرجّع تثبيتك..."
        var back = await router.applyLockChecked(lte: orig.lte, nr: orig.nr)
        if !back.ok { await wait(4); back = await router.applyLockChecked(lte: orig.lte, nr: orig.nr) }
        if back.ok { UserDefaults.standard.removeObject(forKey: "lockRestore"); RouterTools.shared.pendingRestore = false }
        else { RouterTools.shared.pendingRestore = true }
        RouterTools.shared.fillManual(router, force: true)

        var rep = BandScanReport(date: Date(), lte: lteRes, nr: nrRes)
        let bestA = anchors.first
        let bestN = nrRes.filter { $0.status == .working }.max { ($0.rsrp ?? -200) < ($1.rsrp ?? -200) }
        if let a = bestA ?? lteRes.filter({ $0.status == .partial && $0.rsrp != nil }).max(by: { ($0.rsrp ?? -200) < ($1.rsrp ?? -200) }) {
            rep.bestLTE = [a.band]
            rep.bestNR = bestN.map { $0.band == 77 ? [77, 78] : [$0.band] }
            rep.bestText = "B\(a.band)" + (bestN.map { " + n\($0.band)" } ?? "") + ": " + (bestN != nil ? "أقوى إشارة، والبرج يدمجهم." : "أقوى 4G لقيناه، وما فيه 5G يشتغل معه.")
        }
        if !lteRes.isEmpty || !nrRes.isEmpty { report = rep }
        progress = 1
        step = ""
        message = (stopped ? "وقفنا الفحص. " : "خلص الفحص. ") + (back.ok ? "رجّعنا تثبيتك السابق." : "ما قدرنا نرجّع تثبيتك (\(back.text)). استخدم «رجّعه» في أدوات ذكية.")
    }

    func applyFix(lte: [Int]?, nr: [Int]?, _ router: RouterController) async {
        let l = lte.map { RouterController.LockSide(mode: "3", bands: $0) } ?? router.lockLTE
        let n = nr.map { RouterController.LockSide(mode: "3", bands: $0) } ?? router.lockNR
        let r = await router.applyLockChecked(lte: l, nr: n)
        RouterTools.shared.fillManual(router, force: true)
        message = r.text
    }
}

// MARK: - البطاقة

struct BandScanCard: View {
    @EnvironmentObject var router: RouterController
    @ObservedObject private var scan = BandScanner.shared
    @ObservedObject private var tools = RouterTools.shared
    @State private var confirm = false
    @State private var fix: (lte: [Int]?, nr: [Int]?, title: String)?

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar")
        f.dateFormat = "EEEE d/M • h:mm a"
        return f
    }()

    var body: some View {
        GlassCard(title: "افحص كل الباندات", icon: "antenna.radiowaves.left.and.right", highlighted: scan.running) {
            Text("يثبّت على كل باند ثواني، ويشوف هل البرج يعطيه وكم قوته، ويفسّر لك ليش اللي ما اشتغل. بالنهاية يرجّع تثبيتك. النت يقطع وقت الفحص (حوالي 4 إلى 6 دقايق).")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            if scan.running {
                ProgressView(value: scan.progress).tint(Theme.accent)
                Text(scan.step).font(.pulse(size: 13)).foregroundColor(Theme.text)
                Button("وقّف الفحص") { scan.stop() }.buttonStyle(SecondaryGlassButtonStyle())
            } else {
                Button(scan.report == nil ? "افحص كل الباندات" : "افحص من جديد") { confirm = true }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    .disabled(tools.busy || !router.connected)
            }
            if !scan.message.isEmpty { Text(scan.message).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            if let r = scan.report, !scan.running {
                Text("آخر فحص: " + Self.df.string(from: r.date)).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                if let t = r.bestText, let l = r.bestLTE {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("الأفضل لك").font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.accent)
                        Text(t).font(.pulse(size: 14)).foregroundColor(Theme.text)
                        Button("ثبّت على الأفضل") { fix = (l, r.bestNR, "ثبّت على " + t.components(separatedBy: ":").first! + "؟") }
                            .buttonStyle(SecondaryGlassButtonStyle()).disabled(tools.busy)
                    }
                    .padding(12)
                    .glass(cornerRadius: 14, highlighted: true)
                }
                section("4G", r.lte)
                section("5G", r.nr)
            }
        }
        .confirmationDialog("نفحص كل الباندات؟", isPresented: $confirm, titleVisibility: .visible) {
            Button("ابدأ الفحص") { scan.start(router) }
            Button("إلغاء", role: .cancel) {}
        } message: { Text("النت يقطع 4 إلى 6 دقايق. خلّ التطبيق مفتوح لين يخلص، وبالنهاية يرجع تثبيتك.") }
        .confirmationDialog(fix?.title ?? "", isPresented: Binding(get: { fix != nil }, set: { if !$0 { fix = nil } }), titleVisibility: .visible) {
            Button("ثبّت") { if let f = fix { Task { await scan.applyFix(lte: f.lte, nr: f.nr, router) } } }
            Button("إلغاء", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ list: [BandScanResult]) -> some View {
        if !list.isEmpty {
            Text("النتيجة: " + title).font(.pulse(size: 14, weight: .semibold)).foregroundColor(title == "5G" ? Theme.purple : Theme.accent)
            ForEach(list) { r in row(r) }
        }
    }

    private func pill(_ s: ScanStatus, _ r: BandScanResult) -> some View {
        let t: String, c: Color
        switch s {
        case .working: t = r.nr ? "شغال" : (r.nrAdded.isEmpty ? "شغال" : "شغال + يضيف 5G"); c = Theme.green
        case .partial: t = r.nrAdded.isEmpty && (r.rsrp ?? -200) >= -115 && !r.nr ? "شغال بدون 5G" : "ضعيف أو جزئي"; c = Theme.orange
        case .off: t = r.nr && r.fixNR != nil ? "ما اشتغل لحاله" : "ما ينسمع"; c = Theme.bad
        case .unsupported: t = "الراوتر ما يدعمه"; c = Theme.secondaryText
        case .skipped: t = "ما انفحص"; c = Theme.secondaryText
        }
        return Pill(text: t, fg: c, bg: c.opacity(0.16))
    }

    private func row(_ r: BandScanResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(r.label).font(.pulse(size: 17, weight: .bold)).foregroundColor(Theme.text)
                if let v = r.rsrp {
                    Text("\(Int(v)) dBm" + (r.sinr.map { " • SINR \(Int($0))" } ?? ""))
                        .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Spacer(minLength: 0)
                pill(r.status, r)
            }
            Text(r.reason).font(.pulse(size: 13)).foregroundColor(Theme.text)
            if let ch = r.channel, !ch.isEmpty {
                Text("قناة \(ch)" + (r.mhz.map { " • \(mhzNumber($0)) MHz" } ?? "")).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
            if r.fixLTE != nil || r.fixNR != nil {
                let t = (r.fixLTE ?? []).map { "B\($0)" } + (r.fixNR ?? []).map { "n\($0)" }
                Button("طبّق: " + t.joined(separator: " + ")) { fix = (r.fixLTE, r.fixNR, "تثبّت على " + t.joined(separator: " + ") + "؟") }
                    .buttonStyle(SecondaryGlassButtonStyle()).disabled(tools.busy)
            }
        }
        .padding(.vertical, 8)
    }
}
