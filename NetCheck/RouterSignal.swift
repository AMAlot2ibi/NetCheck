import SwiftUI
import UIKit

// MARK: - شاشة "إشارة الراوتر" (إشارة + دمج الترددات + إعدادات الشبكة)

struct RouterSignalView: View {
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var store: StoreManager
    @Environment(\.presentationMode) private var presentationMode
    @AppStorage("signalTab") private var tab = 0

    private let tabs: [(String, String)] = [("إشارة الراوتر", "antenna.radiowaves.left.and.right"),
                                            ("دمج الترددات", "square.3.layers.3d"),
                                            ("أدوات ذكية", "wand.and.stars")]

    var body: some View {
        ZStack(alignment: .bottom) {
            GlassBackground()
            Group {
                if tab == 0 || !store.unlocked { SignalTab(close: close) } else if tab == 2 { ToolsTab(close: close) } else { BandsTab(close: close) }
            }
            if store.unlocked {
                tabBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            if router.plmnNumeric == nil { await router.loadPLMN() }
            if router.lockLTE == nil { await router.loadLockFreq() }
            RouterTools.shared.attach(router)
            await router.probeCellInfo()
            await router.refreshNeighbors()
            var n = 0
            while !Task.isCancelled {
                await router.refreshSignal()
                if n % 3 == 2 { await router.probeCellInfo() }
                n += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func close() { presentationMode.wrappedValue.dismiss() }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(tabs.indices, id: \.self) { i in
                let on = tab == i
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { tab = i }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tabs[i].1).font(.pulse(size: 19, weight: .semibold))
                        Text(tabs[i].0).font(.pulse(size: 11, weight: .medium))
                    }
                    .foregroundColor(on ? Theme.mint : Color.white.opacity(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(on ? 0.18 : 0)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(maxWidth: 520)
        .glassCapsule()
    }
}

// MARK: - قراءة القيم من الراوتر (أسماء كثيرة لنفس الحقل)

extension RouterController {
    func value(_ keys: [String]) -> String? {
        for k in keys {
            if let v = signal[k], !v.isEmpty { return v }
            if let v = cellExtra[k.lowercased()], !v.isEmpty { return v }
        }
        return nil
    }
}

enum Metric {
    case rsrp, sinr, rsrq, rssi, cqi, mcs

    var title: String {
        switch self {
        case .rsrp: return "قوة الإشارة (RSRP)"
        case .sinr: return "نقاوة الإشارة (SINR)"
        case .rsrq: return "جودة الإشارة (RSRQ)"
        case .rssi: return "الإشارة الكلية (RSSI)"
        case .cqi: return "كفاءة القناة (CQI)"
        case .mcs: return "تعديل التنزيل (MCS)"
        }
    }
    var range: (Double, Double) {
        switch self {
        case .rsrp: return (-125, -65)
        case .sinr: return (-5, 30)
        case .rsrq: return (-25, -3)
        case .rssi: return (-110, -40)
        case .cqi: return (0, 15)
        case .mcs: return (0, 28)
        }
    }
    var thresholds: (Double, Double, Double) {
        switch self {
        case .rsrp: return (-80, -90, -100)
        case .sinr: return (20, 13, 0)
        case .rsrq: return (-10, -15, -20)
        case .rssi: return (-65, -75, -85)
        case .cqi: return (12, 9, 6)
        case .mcs: return (20, 15, 10)
        }
    }
    func format(_ raw: String?) -> String? {
        guard let v = signalValue(raw) else { return nil }
        switch self {
        case .cqi: return "\(Int(v)) / 15"
        case .mcs: return "\(Int(v))"
        case .rsrp, .rssi: return raw?.lowercased().contains("dbm") == true ? raw : "\(Int(v)) dBm"
        case .sinr: return raw?.lowercased().contains("db") == true ? raw : String(format: "%.1f dB", v)
        case .rsrq: return raw?.lowercased().contains("db") == true ? raw : "\(Int(v)) dB"
        }
    }
}

struct DotBar: View {
    let fraction: Double
    let color: Color
    var count = 36

    var body: some View {
        GeometryReader { g in
            let spacing: CGFloat = 3
            let w = max(2, (g.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            HStack(spacing: spacing) {
                ForEach(0..<count, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Double(i) < fraction * Double(count) ? color : Color.white.opacity(0.1))
                        .frame(width: w, height: 9)
                }
            }
        }
        .frame(height: 9)
    }
}

struct MetricRow: View {
    let metric: Metric
    let raw: String?

    var body: some View {
        let v = signalValue(raw)
        let t = metric.thresholds
        let q = quality(v, excellent: t.0, good: t.1, fair: t.2)
        let (lo, hi) = metric.range
        let f = v.map { min(1, max(0, ($0 - lo) / (hi - lo))) } ?? 0
        VStack(spacing: 8) {
            HStack {
                Text(metric.title).font(.pulse(size: 14)).foregroundColor(Theme.secondaryText)
                Spacer()
                Text(metric.format(raw) ?? "--")
                    .font(.pulse(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(Theme.text)
                    .environment(\.layoutDirection, .leftToRight)
                Text(q?.text ?? "بانتظار الإشارة")
                    .font(.pulse(size: 13, weight: .semibold))
                    .foregroundColor(q?.color ?? Theme.secondaryText)
                    .frame(width: 92, alignment: .trailing)
            }
            DotBar(fraction: f, color: q?.color ?? .clear)
        }
        .padding(.vertical, 6)
    }
}

struct SectionTitle: View {
    let text: String
    var color: Color = Theme.mint

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(color.opacity(0.35)).frame(height: 1)
            Text(text).font(.pulse(size: 15, weight: .semibold)).foregroundColor(color).fixedSize()
            Rectangle().fill(color.opacity(0.35)).frame(height: 1)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - تبويب الإشارة

struct SignalTab: View {
    @EnvironmentObject var router: RouterController
    let close: () -> Void
    @State private var copied = false

    private var entries: [BandEntry] { BandEntry.parse(router.signal["band"] ?? "") }
    private var lteEntries: [BandEntry] { entries.filter { !$0.nr } }
    private var nrEntries: [BandEntry] { entries.filter { $0.nr } }
    private var hasNR: Bool { router.value(["nrrsrp", "nr_rsrp", "nrsinr"]) != nil }

    private var summary: String {
        if !entries.isEmpty { return entries.map(\.label).joined(separator: " + ") }
        var p: [String] = []
        if let b = router.signal["band"] { p.append("B" + b.filter(\.isNumber)) }
        if hasNR { p.append("5G") }
        return p.isEmpty ? "—" : p.joined(separator: " + ")
    }

    private var layers: String? {
        router.value(["nrrank", "nr_rank", "nrdlrank", "nrlayers", "nr_layers", "nrmimo", "nr_mimo", "dl_mimo_layers"])
            .flatMap { signalValue($0) }.map { "\(Int($0)) طبقات" }
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        if let o = router.operatorName { parts.append(o) }
        if let t = router.networkTypeEx { parts.append(RouterSignalHelpers.netType(t)) }
        return parts.joined(separator: " • ")
    }

    private var eci: Int? {
        guard let raw = router.value(["cell_id", "cellid", "cell_id_lte"]) else { return nil }
        return Int(raw) ?? Int(raw, radix: 16)
    }

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "إشارة الراوتر", subtitle: headerSubtitle) {
                Button("تم", action: close).buttonStyle(SecondaryGlassButtonStyle())
            }

            if let e = router.advancedError { Text(e).font(.pulse(size: 13)).foregroundColor(Theme.orange) }

            GlassCard(highlighted: true) {
                Text("الباندات الملتقطة").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                Text(summary)
                    .font(.pulse(size: 30, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.text)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if let snap = router.radioSnapshot(), snap.totalMHz > 0 {
                BandwidthTotalView(snapshot: snap)
            }

            signalCard

            towerCard

            reportCard

            Color.clear.frame(height: 80)
        }
    }

    private var signalCard: some View {
        GlassCard {
            SectionTitle(text: "مرساة الجيل الرابع" + (lteEntries.first.map { " · \($0.label)" } ?? ""))
            MetricRow(metric: .rsrp, raw: router.value(["rsrp", "lte_rsrp"]))
            MetricRow(metric: .sinr, raw: router.value(["sinr", "lte_sinr"]))
            MetricRow(metric: .rsrq, raw: router.value(["rsrq", "lte_rsrq"]))
            MetricRow(metric: .rssi, raw: router.value(["rssi", "lte_rssi"]))
            MetricRow(metric: .cqi, raw: router.value(["cqi0", "cqi", "lte_cqi", "dl_cqi", "lte_cqi0"]))
            MetricRow(metric: .mcs, raw: RouterSignalHelpers.mcs(router.value(["dl_mcs", "mcs", "lte_mcs", "dlmcs", "lte_dl_mcs"])))

            nrSection
        }
    }

    @ViewBuilder
    private var nrSection: some View {
        if !router.nrSecCells.isEmpty {
            // كل ناقل 5G بقراءاته: N77 الأول، N77 الثاني ...
            ForEach(Array(router.nrSecCells.enumerated()), id: \.offset) { i, c in
                SectionTitle(text: secTitle(c, i), color: Theme.purple)
                MetricRow(metric: .rsrp, raw: c.rsrp)
                MetricRow(metric: .sinr, raw: c.sinr)
                MetricRow(metric: .rsrq, raw: c.rsrq)
                MetricRow(metric: .rssi, raw: c.rssi)
                if i == 0 {
                    MetricRow(metric: .cqi, raw: router.value(["nrcqi0", "nrcqi", "nr_cqi"]))
                    MetricRow(metric: .mcs, raw: RouterSignalHelpers.mcs(router.value(["nrdlmcs", "nr_dl_mcs", "nrmcs"])))
                    blerRow(router.value(["nrbler", "nr_bler"]))
                }
                Text(secLine(c))
                    .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                    .frame(maxWidth: .infinity)
            }
        } else if hasNR || !nrEntries.isEmpty {
            let e = nrEntries.first
            SectionTitle(text: nrTitle(e), color: Theme.purple)
            nrRows(router.value(["nrrsrp", "nr_rsrp"]), router.value(["nrsinr", "nr_sinr"]), router.value(["nrrsrq", "nr_rsrq"]),
                   router.value(["nrcqi0", "nrcqi", "nr_cqi", "nrdlcqi", "nr_cqi0"]),
                   RouterSignalHelpers.mcs(router.value(["nrdlmcs", "nr_dl_mcs", "nrmcs", "nr_mcs"])),
                   router.value(["nrbler", "nr_bler", "nrdlbler", "nr_dl_bler", "bler"]))
            if let e {
                Text("التردد \(e.freq) • \(RouterSignalHelpers.mhzText(e)) • عرض \(e.bw)")
                    .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var towerCard: some View {
        GlassCard {
            SectionTitle(text: "البرج والخلية المتصل بها")
            InfoRow(label: "معرف الخلية (Cell ID)", value: router.value(["cell_id", "cellid"]) ?? "—")
            InfoRow(label: "معرف برج الإرسال (eNB / gNB)", value: eci.map { String($0 / 256) } ?? "—")
            InfoRow(label: "معرف الخلية الفيزيائي (PCI)", value: router.value(["pci", "lte_pci"]) ?? "—")
            if let npci = router.value(["nrpci", "nr_pci"]) ?? router.nrSecCells.first?.pci ?? router.value(["scc_pci"]) {
                InfoRow(label: "PCI الـ 5G", value: npci)
            }
            InfoRow(label: "كود المنطقة (TAC)", value: router.value(["tac", "lac", "lte_tac"]).map(RouterSignalHelpers.decimal) ?? "—")
            InfoRow(label: "رمز الشبكة والمشغل (PLMN)", value: router.plmnNumeric ?? "—")
        }
    }

    private var reportCard: some View {
        GlassCard {
            Button {
                UIPasteboard.general.string = reportText()
                copied = true
            } label: {
                Label(copied ? "انتسخ ✓ أرسله لي" : "انسخ تقرير الإشارة", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryGlassButtonStyle())
            Text("إذا أي قراءة طالعة \"--\"، انسخ التقرير وأرسله لي عشان أربطها.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
        }
    }

    /// قيم الناقل الإضافي (من ca-info / seccellinfo) بأسماء موحدة
    private func scell(_ i: Int) -> [String: String]? {
        let nrCells = router.caCells.filter { c in c.keys.contains { $0.lowercased().contains("nr") } || (c["band"] ?? "").lowercased().hasPrefix("n") }
        let list = nrCells.isEmpty ? router.caCells : nrCells
        guard i < list.count else { return nil }
        let c = list[i]
        func pick(_ word: String) -> String? { c.first { $0.key.lowercased().contains(word) }?.value }
        return ["rsrp": pick("rsrp"), "sinr": pick("sinr"), "rsrq": pick("rsrq"), "cqi": pick("cqi"), "mcs": pick("mcs"), "bler": pick("bler")]
            .compactMapValues { $0 }
    }

    private func nrTitle(_ e: BandEntry?) -> String {
        var t = "قناة الجيل الخامس"
        if let e { t += " · " + e.label.uppercased() }
        if let l = layers { t += " · " + l }
        return t
    }

    private func secTitle(_ c: SecCell, _ i: Int) -> String {
        var t = "قناة الجيل الخامس · " + c.band.uppercased()
        let o = ordinal(c, i)
        if !o.isEmpty { t += " " + o }
        if i == 0, let l = layers { t += " · " + l }
        return t
    }

    private func secLine(_ c: SecCell) -> String {
        var t = "التردد " + c.arfcn
        if let ch = Int(c.arfcn), let f = RouterSignalHelpers.mhz(band: c.band, nr: true, channel: ch) { t += " • " + RouterSignalHelpers.mhzString(f) }
        t += " • عرض " + c.bw + " • PCI " + c.pci
        return t
    }

    private func ordinal(_ c: SecCell, _ i: Int) -> String {
        let same = router.nrSecCells.prefix(i + 1).filter { $0.band.uppercased() == c.band.uppercased() }.count
        let total = router.nrSecCells.filter { $0.band.uppercased() == c.band.uppercased() }.count
        guard total > 1 else { return "" }
        return ["الأول", "الثاني", "الثالث", "الرابع", "الخامس"][min(same - 1, 4)]
    }

    private func blerRow(_ bler: String?) -> some View {
        HStack {
            Text("الكتل التالفة (BLER)").font(.pulse(size: 14)).foregroundColor(Theme.secondaryText)
            Spacer()
            Text(bler.flatMap { signalValue($0) }.map { "\(Int($0))%" } ?? "--")
                .font(.pulse(size: 18, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func nrRows(_ rsrp: String?, _ sinr: String?, _ rsrq: String?, _ cqi: String?, _ mcs: String?, _ bler: String?) -> some View {
        MetricRow(metric: .rsrp, raw: rsrp)
        MetricRow(metric: .sinr, raw: sinr)
        MetricRow(metric: .rsrq, raw: rsrq)
        MetricRow(metric: .cqi, raw: cqi)
        MetricRow(metric: .mcs, raw: mcs)
        HStack {
            Text("الكتل التالفة (BLER)").font(.pulse(size: 14)).foregroundColor(Theme.secondaryText)
            Spacer()
            Text(bler.flatMap { signalValue($0) }.map { "\(Int($0))%" } ?? "--")
                .font(.pulse(size: 18, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
        }
        .padding(.vertical, 6)
    }

    private func reportText() -> String {
        var t = "Pingah signal report\n\n[signal]\n"
        for k in router.signal.keys.sorted() { t += "\(k)=\(router.signal[k] ?? "")\n" }
        t += "\nplmn=\(router.plmnNumeric ?? "")\n\n"
        t += router.probeReport
        if !router.caCells.isEmpty { t += "[ca]\n" + router.caCells.map { $0.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", ") }.joined(separator: "\n") + "\n\n" }
        if !router.neighborCells.isEmpty { t += "[neighbors]\n" + router.neighborCells.map { $0.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", ") }.joined(separator: "\n") + "\n" }
        return t
    }
}

/// خلية إضافية من nrseccell_list: arfcn,band,bw,pci,rsrp,rsrq,rssi,sinr
struct SecCell: Identifiable {
    let arfcn: String, band: String, bw: String, pci: String, rsrp: String, rsrq: String, rssi: String, sinr: String
    var id: String { arfcn + pci }
    var nr: Bool { band.uppercased().hasPrefix("N") }
    var number: String { String(band.filter(\.isNumber)) }

    static func parse(_ raw: String?) -> [SecCell] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw.split(separator: ";").compactMap { part in
            let f = part.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count >= 4, !f[0].isEmpty else { return nil }
            func g(_ i: Int) -> String { i < f.count ? f[i] : "" }
            return SecCell(arfcn: g(0), band: g(1), bw: g(2), pci: g(3), rsrp: g(4), rsrq: g(5), rssi: g(6), sinr: g(7))
        }
    }
}

extension RouterController {
    var nrSecCells: [SecCell] { SecCell.parse(cellExtra["nrseccell_list"]) }
    var lteSecCells: [SecCell] { SecCell.parse(cellExtra["lteseccell_list"]) }
    /// nei_cellid=No1:46No2:47No3:149
    var neighborPCIs: [String] {
        guard let raw = value(["nei_cellid"]), let re = try? NSRegularExpression(pattern: "No\\d+:(\\d+)") else { return [] }
        let ns = raw as NSString
        return re.matches(in: raw, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }
}

enum RouterSignalHelpers {
    /// mcsDownCarrier1Code0:3 mcsDownCarrier1Code1:0 → 3
    static func mcs(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if let r = raw.range(of: #"(Code0|Carrier1):(\d+)"#, options: .regularExpression) {
            return String(raw[r].split(separator: ":").last ?? "")
        }
        return Int(raw) != nil ? raw : nil
    }

    static func netType(_ v: String) -> String {
        switch v {
        case "1011": return "4G+"
        case "101": return "4G / 5G NSA"
        case "111": return "5G NSA"
        case "112": return "5G SA"
        default: return v
        }
    }

    static func decimal(_ raw: String) -> String {
        if Int(raw) != nil { return raw }
        if let v = Int(raw.replacingOccurrences(of: "0x", with: ""), radix: 16) { return "\(v)" }
        return raw
    }

    /// تحويل رقم القناة (EARFCN / NR-ARFCN) إلى ميغاهيرتز
    static func mhz(band: String, nr: Bool, channel: Int) -> Double? {
        if nr {
            if channel >= 600_000 && channel < 2_016_667 { return 3000 + 0.015 * Double(channel - 600_000) }
            if channel < 600_000 { return 0.005 * Double(channel) }
            return nil
        }
        let table: [Int: (Double, Int)] = [1: (2110, 0), 3: (1805, 1200), 7: (2620, 2750), 8: (925, 3450), 20: (791, 6150),
                                          28: (758, 9210), 38: (2570, 37750), 40: (2300, 38650), 41: (2496, 39650), 42: (3400, 41590)]
        let b = Int(band.filter(\.isNumber)) ?? 0
        if let (f, off) = table[b] { return f + 0.1 * Double(channel - off) }
        return nil
    }

    static func mhzText(_ e: BandEntry) -> String {
        guard let ch = Int(e.freq), let f = mhz(band: e.band, nr: e.nr, channel: ch) else { return "" }
        return mhzString(f)
    }

    static func mhzString(_ f: Double) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.maximumFractionDigits = 1
        nf.locale = Locale(identifier: "en_US")
        return (nf.string(from: NSNumber(value: f)) ?? "\(f)") + " MHz"
    }

    static func cellsText(_ n: Int) -> String {
        switch n {
        case 1: return "خلية وحدة"
        case 2: return "خليتين"
        case 3...10: return "\(n) خلايا"
        default: return "\(n) خلية"
        }
    }
}

// MARK: - تبويب دمج الترددات

struct BandInfo: Identifiable {
    let num: Int
    let nr: Bool
    let mhz: String
    let duplex: String
    let tag: String
    let note: String
    var id: String { (nr ? "n" : "b") + "\(num)" }
    var label: String { (nr ? "N" : "B") + "\(num)" }

    static let nrList: [BandInfo] = [
        .init(num: 78, nr: true, mhz: "3,500", duplex: "TDD", tag: "سعة", note: "أساس الـ 5G في السعودية: قناة عريضة ومدى متوسط"),
        .init(num: 41, nr: true, mhz: "2,500", duplex: "TDD", tag: "سعة", note: "عند زين وموبايلي: قناة عريضة داخل المدن"),
        .init(num: 1, nr: true, mhz: "2,100", duplex: "FDD", tag: "توازن", note: "طيف 4G يشتغل 5G: مدى أوسع وعرض أقل"),
        .init(num: 28, nr: true, mhz: "700", duplex: "FDD", tag: "تغطية", note: "أبعد مدى وأقوى اختراق للجدران، وقناته ضيقة"),
        .init(num: 77, nr: true, mhz: "3,700", duplex: "TDD", tag: "سعة", note: "C-Band عريض ويشمل مدى n78"),
        .init(num: 3, nr: true, mhz: "1,800", duplex: "FDD", tag: "توازن", note: "طيف 4G يوسّع تغطية الـ 5G"),
        .init(num: 20, nr: true, mhz: "800", duplex: "FDD", tag: "تغطية", note: "تغطية بعيدة على طيف 4G"),
    ]
    static let lteList: [BandInfo] = [
        .init(num: 1, nr: false, mhz: "2,100", duplex: "FDD", tag: "توازن", note: "تردد أساسي عند الشركات الثلاث"),
        .init(num: 3, nr: false, mhz: "1,800", duplex: "FDD", tag: "توازن", note: "الأكثر انتشارًا وثباتًا عند الكل"),
        .init(num: 8, nr: false, mhz: "900", duplex: "FDD", tag: "تغطية", note: "تغطية واسعة وداخل المباني"),
        .init(num: 20, nr: false, mhz: "800", duplex: "FDD", tag: "تغطية", note: "مدى بعيد"),
        .init(num: 28, nr: false, mhz: "700", duplex: "FDD", tag: "تغطية", note: "أقوى اختراق للجدران، وقناته ضيقة"),
        .init(num: 38, nr: false, mhz: "2,600", duplex: "TDD", tag: "سعة", note: "عند موبايلي وزين: سعة عالية في المدن"),
        .init(num: 41, nr: false, mhz: "2,500", duplex: "TDD", tag: "سعة", note: "عند زين وموبايلي، ويشمل مدى B38"),
    ]
}

struct HeardChannel: Identifiable {
    let nr: Bool
    let band: String       // "1" أو "77"
    let channel: String
    var rsrp: Double?
    var cells: [[String: String]]
    var serving: Bool
    var id: String { "\(nr)-\(channel)" }
    var label: String { (nr ? "N" : "B") + band }
}

struct Pill: View {
    let text: String
    let fg: Color
    let bg: Color
    var body: some View {
        Text(text).font(.pulse(size: 12, weight: .semibold)).foregroundColor(fg)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(bg))
    }
}

struct BandsTab: View {
    @EnvironmentObject var router: RouterController
    let close: () -> Void
    @State private var selNR: Set<Int> = []
    @State private var selLTE: Set<Int> = []
    @State private var loaded = false
    @State private var confirmApply = false
    @State private var confirmUnlock = false
    @State private var openChannel: HeardChannel?
    @State private var lastRead = Date()
    @AppStorage("bandsAutoApply") private var autoApply = true
    @State private var pending: Task<Void, Never>?
    @State private var primLTE: Int?
    @State private var primNR: Int?
    @State private var primDirty = false
    @ObservedObject private var tools = RouterTools.shared

    private var lockedNR: Set<Int> { router.lockNR?.mode == "3" ? Set(router.lockNR?.bands ?? []) : [] }
    private var lockedLTE: Set<Int> { router.lockLTE?.mode == "3" ? Set(router.lockLTE?.bands ?? []) : [] }

    /// الراوتر على "كل الباندات" = تلقائي
    private var lteAuto: Bool {
        let all = Set(router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands)
        return lockedLTE.isEmpty || lockedLTE.isSuperset(of: all) || lockedLTE.count >= 8
    }
    private var nrAuto: Bool { lockedNR.isEmpty || lockedNR.isSuperset(of: Set(RouterBands.nrCommon)) || lockedNR.count >= 6 }
    private var autoMode: Bool { lteAuto && nrAuto && !(router.lockLTE?.isCell ?? false) && !(router.lockNR?.isCell ?? false) }

    /// الباندات اللي الراوتر شغال عليها الحين
    private var activeLTE: Set<Int> {
        var s = Set(BandEntry.parse(router.signal["band"] ?? "").filter { !$0.nr }.compactMap { Int($0.number) })
        if s.isEmpty, let b = router.signal["band"].flatMap({ Int($0.filter(\.isNumber)) }), b < 100 { s.insert(b) }
        return s
    }
    private var activeNR: Set<Int> {
        Set(BandEntry.parse(router.signal["band"] ?? "").filter(\.nr).compactMap { Int($0.number) } + router.nrSecCells.compactMap { Int($0.number) })
    }

    private var applied: Bool {
        guard !selLTE.isEmpty, !primDirty else { return false }
        return !lteAuto && selLTE == lockedLTE && (nrAuto ? selNR.isEmpty || selNR == activeNR : selNR == lockedNR)
    }

    private var channels: [HeardChannel] { router.heardChannels }

    private func nearbyCount(_ b: BandInfo) -> Int {
        channels.filter { $0.nr == b.nr && $0.band == "\(b.num)" }.count
    }

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "دمج الترددات", subtitle: router.operatorName) {
                Button("تم", action: close).buttonStyle(SecondaryGlassButtonStyle())
            }

            Toggle(isOn: $autoApply) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("طبّق على الراوتر مباشرة").font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                    Text("بعد ثانيتين من آخر اختيار، ويقطع النت ثواني وهو يتصل").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                }
            }
            .tint(Theme.mint)
            .padding(14)
            .glass(cornerRadius: 18)

            if autoMode {
                Label("الراوتر الحين على الاختيار التلقائي. الصح على الترددات اللي متصل عليها.", systemImage: "info.circle")
                    .font(.pulse(size: 13)).foregroundColor(Theme.mint)
            }

            header("ترددات الجيل الخامس (5G NR)", "اختر ترددات 5G تندمج مع شبكة 4G (وضع NSA)", "bolt.fill")
            GlassCard { bandList(BandInfo.nrList, sel: $selNR); primaryRow(nr: true) }.disabled(tools.busy)

            header("ترددات الجيل الرابع (4G LTE)", "اختر تردد أو أكثر لدمج الترددات (2CA / 3CA / 4CA)", "antenna.radiowaves.left.and.right")
            GlassCard { bandList(BandInfo.lteList, sel: $selLTE); primaryRow(nr: false) }.disabled(tools.busy)

            HStack {
                header("قنوات يسمعها المودم الآن", "قراءة ما تقطع النت. اضغط على قناة تشوف خلاياها وتثبّت على وحدة منها (تثبيت البرج).", "dot.radiowaves.left.and.right")
                Button {
                    Task { await router.refreshSignal(); await router.probeCellInfo(); lastRead = Date() }
                } label: { Image(systemName: "arrow.clockwise").foregroundColor(Theme.mint) }
            }
            GlassCard {
                SectionTitle(text: RouterSignalHelpers.channelCount(channels.count))
                ForEach(channels) { ch in
                    Button { openChannel = ch } label: { channelRow(ch) }
                        .buttonStyle(.plain)
                    if ch.id != channels.last?.id { Divider().background(Color.white.opacity(0.1)) }
                }

                TimelineView(.periodic(from: .now, by: 5)) { ctx in
                    Text("آخر قراءة: قبل \(Int(ctx.date.timeIntervalSince(lastRead))) ثانية")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                        .frame(maxWidth: .infinity)
                }
            }

            BandScanCard()

            ManualLockCard()

            Button { if !applied { confirmApply = true } } label: {
                Label(pending != nil ? "يتطبق بعد ثواني..." : (applied ? "مثبّت في الراوتر" : "ثبّت في الراوتر"),
                      systemImage: applied ? "checkmark.seal.fill" : "square.and.arrow.down")
                    .font(.pulse(size: 17, weight: .semibold))
                    .foregroundColor(applied ? Theme.mint : Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .glass(cornerRadius: 27, highlighted: !applied)
            }
            .buttonStyle(.plain)
            .disabled(selLTE.isEmpty || tools.busy)

            Button { confirmUnlock = true } label: {
                Label("إلغاء التثبيت والعودة للاختيار التلقائي", systemImage: "lock.open")
                    .font(.pulse(size: 15, weight: .semibold))
                    .foregroundColor(Color(red: 1, green: 0.45, blue: 0.6))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .glass(cornerRadius: 25)
            }
            .buttonStyle(.plain)

            if let st = router.lockStatus { Text(st).font(.pulse(size: 13)).foregroundColor(Theme.text) }
            Label("التثبيت يحصر الراوتر في الترددات المختارة، والإلغاء يرجّعه للتلقائي.", systemImage: "info.circle")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)

            Color.clear.frame(height: 80)
        }
        .onAppear(perform: syncSelection)
        .onReceive(router.$lockLTE) { _ in if pending == nil { syncSelection() } }
        .onReceive(router.$signal) { _ in if !loaded || (autoMode && pending == nil && selLTE.isEmpty) { syncSelection() } }
        .onReceive(router.$cellExtra) { _ in lastRead = Date() }
        .confirmationDialog("تثبّت الراوتر على الترددات المختارة؟", isPresented: $confirmApply, titleVisibility: .visible) {
            Button("ثبّت") {
                Task {
                    await applySelection()
                }
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("4G: " + ordered(selLTE, primLTE).map { "B\($0)" }.joined(separator: " + ") + "\n5G: " + (selNR.isEmpty ? "بدون تغيير" : ordered(selNR, primNR).map { "n\($0)" }.joined(separator: " + ")))
        }
        .confirmationDialog("ترجع الراوتر للاختيار التلقائي؟", isPresented: $confirmUnlock, titleVisibility: .visible) {
            Button("ايه، فك التثبيت") {
                let lte = router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands
                Task {
                    await router.applyLock(lte: .init(mode: "3", bands: lte), nr: .init(mode: "3", bands: RouterBands.nrCommon))
                    tools.fillManual(router, force: true)
                    syncSelection()
                }
            }
            Button("إلغاء", role: .cancel) {}
        }
        .sheet(item: $openChannel) { ch in
            ChannelCellsSheet(channel: ch).environmentObject(router)
        }
    }

    private func syncSelection() {
        guard router.lockLTE != nil else { return }
        loaded = true
        selLTE = lteAuto ? activeLTE : lockedLTE
        selNR = nrAuto ? activeNR : lockedNR
        primLTE = lteAuto ? nil : router.lockLTE?.bands.first
        primNR = nrAuto ? nil : router.lockNR?.bands.first
        primDirty = false
    }

    /// الأساسي أول في الأمر، وبعده الباقي بالترتيب
    private func ordered(_ sel: Set<Int>, _ prim: Int?) -> [Int] {
        let a = sel.sorted()
        guard let prim, sel.contains(prim) else { return a }
        return [prim] + a.filter { $0 != prim }
    }

    private func applySelection() async {
        let r = await router.applyLockChecked(lte: .init(mode: "3", bands: ordered(selLTE, primLTE)),
                                              nr: selNR.isEmpty ? router.lockNR : .init(mode: "3", bands: ordered(selNR, primNR)))
        if r.ok { primDirty = false; tools.fillManual(router, force: true) }
    }

    @ViewBuilder
    private func primaryRow(nr: Bool) -> some View {
        let sel = nr ? selNR : selLTE
        let prim = nr ? primNR : primLTE
        if sel.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("الأساسي")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                    ForEach(sel.sorted(), id: \.self) { b in
                        Button {
                            if nr { primNR = b } else { primLTE = b }
                            primDirty = true
                            scheduleApply()
                        } label: {
                            Text((nr ? "N" : "B") + "\(b) " + (prim == b ? "أساسي" : "ثانوي"))
                                .font(.pulse(size: 14, weight: prim == b ? .semibold : .regular))
                                .foregroundColor(prim == b ? Theme.accent : Theme.text)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .glass(cornerRadius: 22, highlighted: prim == b)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("هذا يحط الباند أول في الأمر، والبرج له القرار الأخير. للتحكم الأدق ثبّت التردد من «تثبيت يدوي» تحت.")
                    .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
            .padding(.top, 8)
        }
    }

    private func scheduleApply() {
        pending?.cancel()
        guard autoApply, !selLTE.isEmpty else { pending = nil; return }
        pending = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            await applySelection()
            pending = nil
        }
    }

    private func header(_ title: String, _ sub: String, _ icon: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.pulse(size: 20, weight: .semibold)).foregroundColor(Theme.mint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.pulse(size: 17, weight: .bold)).foregroundColor(Theme.text)
                Text(sub).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }

    private func tagColors(_ tag: String) -> (Color, Color) {
        switch tag {
        case "سعة": return (Theme.purple, Theme.purple.opacity(0.22))
        case "توازن": return (Theme.mint, Theme.mint.opacity(0.18))
        default: return (Color.white.opacity(0.55), Color.white.opacity(0.1))
        }
    }

    private func bandList(_ list: [BandInfo], sel: Binding<Set<Int>>) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { b in
                let on = sel.wrappedValue.contains(b.num)
                let near = nearbyCount(b)
                Button {
                    if on { sel.wrappedValue.remove(b.num) } else { sel.wrappedValue.insert(b.num) }
                    scheduleApply()
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(b.label).font(.pulse(size: 20, weight: .bold, design: .rounded))
                                    .foregroundColor(on ? Theme.mint : Theme.text)
                                Text("• \(b.mhz) MHz").font(.pulse(size: 15)).foregroundColor(Theme.secondaryText)
                                Pill(text: b.duplex, fg: Color.white.opacity(0.7), bg: Color.white.opacity(0.1))
                                let tc = tagColors(b.tag)
                                Pill(text: b.tag, fg: tc.0, bg: tc.1)
                                if (b.nr ? activeNR : activeLTE).contains(b.num) {
                                    Pill(text: "● شغال", fg: Theme.green, bg: Theme.green.opacity(0.18))
                                }
                                if near > 0 {
                                    Pill(text: near == 1 ? "قناة قربك" : (near == 2 ? "قناتان قربك" : "\(near) قنوات قربك"),
                                         fg: Theme.mint, bg: Theme.mint.opacity(0.18))
                                }
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(b.note).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.pulse(size: 26))
                            .foregroundColor(on ? Theme.mint : Color.white.opacity(0.5))
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if b.id != list.last?.id { Divider().background(Color.white.opacity(0.1)) }
            }
        }
    }

    private func channelRow(_ ch: HeardChannel) -> some View {
        let t = Metric.rsrp.thresholds
        let q = quality(ch.rsrp, excellent: t.0, good: t.1, fair: t.2)
        let mhz = Int(ch.channel).flatMap { RouterSignalHelpers.mhz(band: ch.band, nr: ch.nr, channel: $0) }
        return VStack(spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Pill(text: ch.nr ? "5G" : "4G", fg: ch.nr ? Theme.purple : Theme.mint, bg: (ch.nr ? Theme.purple : Theme.mint).opacity(0.2))
                        Text(ch.label).font(.pulse(size: 16, weight: .bold)).foregroundColor(Theme.text)
                        if let mhz { Text(RouterSignalHelpers.mhzString(mhz)).font(.pulse(size: 14)).foregroundColor(Theme.secondaryText) }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    HStack(spacing: 6) {
                        if ch.serving { Pill(text: "● خليتك عليها", fg: Theme.mint, bg: Theme.mint.opacity(0.18)) }
                        Text("قناة \(ch.channel) • \(RouterSignalHelpers.cellsText(ch.cells.count))")
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(ch.rsrp.map { "\(Int($0))" } ?? "--").font(.pulse(size: 28, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
                        Text("dBm").font(.pulse(size: 13, weight: .semibold)).foregroundColor(q?.color ?? Theme.secondaryText)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    HStack(spacing: 4) {
                        Text(q?.text ?? "—").font(.pulse(size: 13, weight: .semibold)).foregroundColor(q?.color ?? Theme.secondaryText)
                        Image(systemName: "chevron.down").font(.pulse(size: 11)).foregroundColor(Theme.mint)
                    }
                }
            }
            TickMeter(fraction: ch.rsrp.map { min(1, max(0, ($0 + 125) / 60)) } ?? 0, color: q?.color ?? Theme.green)
        }
        .padding(.vertical, 8)
    }
}

extension RouterSignalHelpers {
    static func channelCount(_ n: Int) -> String {
        switch n {
        case 0: return "ما فيه قنوات"
        case 1: return "قناة وحدة"
        case 2: return "قناتين"
        case 3: return "ثلاث قنوات"
        case 4: return "أربع قنوات"
        default: return "\(n) قنوات"
        }
    }
}

struct TickMeter: View {
    let fraction: Double
    let color: Color
    var count = 40

    var body: some View {
        GeometryReader { g in
            let step = g.size.width / CGFloat(count - 1)
            let marker = Int((fraction * Double(count - 1)).rounded())
            ZStack(alignment: .leading) {
                ForEach(0..<count, id: \.self) { i in
                    let major = i % 4 == 0
                    let filled = i >= marker
                    RoundedRectangle(cornerRadius: 1)
                        .fill(i == marker ? color : (filled ? color.opacity(0.75) : Color.white.opacity(0.25)))
                        .frame(width: i == marker ? 4 : 2, height: i == marker ? 22 : (major ? 16 : 10))
                        .offset(x: CGFloat(i) * step - (i == marker ? 2 : 1))
                }
            }
            .frame(height: 22, alignment: .bottom)
        }
        .frame(height: 22)
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - خلايا القناة + التثبيت على خلية

struct ChannelCellsSheet: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    let channel: HeardChannel
    @State private var confirmPCI: String?
    @State private var added: String?

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "\(channel.label) • قناة \(channel.channel)", subtitle: channel.nr ? "5G" : "4G") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }.buttonStyle(SecondaryGlassButtonStyle())
                }
                GlassCard(title: "الخلايا على هالقناة", icon: "dot.radiowaves.left.and.right") {
                    ForEach(Array(channel.cells.enumerated()), id: \.offset) { _, c in
                        let pci = c["pci"] ?? c["nrpci"] ?? "—"
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text("PCI \(pci)").font(.pulse(size: 16, weight: .bold)).foregroundColor(Theme.text)
                                    if c["serving"] == "1" { Pill(text: "متصل عليها", fg: Theme.mint, bg: Theme.mint.opacity(0.18)) }
                                }
                                Text([c["rsrp"].map { "RSRP \($0)" }, c["sinr"].map { "SINR \($0)" }, c["rsrq"].map { "RSRQ \($0)" }]
                                        .compactMap { $0 }.joined(separator: " • "))
                                    .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer()
                            Button { added = RouterTools.shared.addManual(nr: channel.nr, LockItem(band: channel.band, freq: channel.channel, pci: pci)) ?? "انضافت للقائمة اليدوية. احفظها من «تثبيت يدوي»." } label: { Image(systemName: "plus") }
                                .buttonStyle(SecondaryGlassButtonStyle())
                                .disabled(Int(pci) == nil || Int(channel.band) == nil)
                                .accessibilityLabel("أضف للقائمة اليدوية")
                            Button("ثبّت عليها") { confirmPCI = pci }
                                .buttonStyle(SecondaryGlassButtonStyle())
                                .disabled(Int(pci) == nil || Int(channel.band) == nil)
                        }
                        .padding(10)
                        .glass(cornerRadius: 14)
                    }
                    if let added { Text(added).font(.pulse(size: 13)).foregroundColor(Theme.accent) }
                    if let st = router.lockStatus { Text(st).font(.pulse(size: 13)).foregroundColor(Theme.text) }
                    Text("التثبيت على خلية يخلي الراوتر يتصل عليها بس. إذا ضعفت بينقطع النت، فكّه من \"إلغاء التثبيت\".")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .confirmationDialog("تثبّت الراوتر على PCI \(confirmPCI ?? "")؟", isPresented: Binding(get: { confirmPCI != nil }, set: { if !$0 { confirmPCI = nil } }),
                            titleVisibility: .visible) {
            Button("ثبّت") {
                guard let pci = confirmPCI, let b = Int(channel.band) else { return }
                let side = RouterController.LockSide(mode: "2", bands: [b], freq: channel.channel, pci: pci)
                Task {
                    if channel.nr { await router.applyLock(lte: router.lockLTE, nr: side) }
                    else { await router.applyLock(lte: side, nr: router.lockNR) }
                    RouterTools.shared.fillManual(router, force: true)
                }
            }
            Button("إلغاء", role: .cancel) {}
        }
    }
}

extension RouterController {
    // القنوات اللي يسمعها المودم: الحالية + الجيران
    var heardChannels: [HeardChannel] {
        let s = signal
        var list: [HeardChannel] = []
        let allEntries = BandEntry.parse(s["band"] ?? "")
        let sec = nrSecCells
        let entries = sec.isEmpty ? allEntries : allEntries.filter { !$0.nr }
        var nrIndex = 0
        for e in entries {
            var rsrp: Double?
            var pci: String?
            if !e.nr { rsrp = signalValue(s["rsrp"]); pci = s["pci"] }
            else if nrIndex == 0 { rsrp = signalValue(s["nrrsrp"]); pci = s["nrpci"]; nrIndex += 1 }
            else { nrIndex += 1 }
            var cells: [[String: String]] = [["pci": pci ?? "—", "rsrp": rsrp.map { "\(Int($0))" } ?? "", "serving": "1"]]
            if !e.nr { cells += neighborPCIs.filter { $0 != pci }.map { ["pci": $0] } }
            if !list.contains(where: { $0.channel == e.freq && $0.nr == e.nr }) {
                list.append(HeardChannel(nr: e.nr, band: e.number, channel: e.freq, rsrp: rsrp, cells: cells, serving: true))
            }
        }
        for c in sec {
            let cell = ["pci": c.pci, "rsrp": c.rsrp, "sinr": c.sinr, "rsrq": c.rsrq]
            if let i = list.firstIndex(where: { $0.nr && $0.channel == c.arfcn }) {
                if !list[i].cells.contains(where: { $0["pci"] == c.pci }) { list[i].cells.append(cell) }
            } else {
                list.append(HeardChannel(nr: true, band: c.number, channel: c.arfcn, rsrp: signalValue(c.rsrp), cells: [cell], serving: false))
            }
        }
        if entries.isEmpty, let b = s["band"], let f = s["earfcn"] {
            list.append(HeardChannel(nr: false, band: b.filter(\.isNumber), channel: f.filter(\.isNumber), rsrp: signalValue(s["rsrp"]),
                                     cells: [["pci": s["pci"] ?? "—", "rsrp": s["rsrp"] ?? ""]], serving: true))
        }
        for c in neighborCells {
            let ch = (c["earfcn"] ?? c["arfcn"] ?? c["nrarfcn"] ?? c["freq"] ?? c["dl_earfcn"] ?? "").filter(\.isNumber)
            guard !ch.isEmpty else { continue }
            let nr = (Int(ch) ?? 0) >= 100_000 || (c["band"] ?? "").lowercased().hasPrefix("n") || c.keys.contains { $0.hasPrefix("nr") }
            let r = signalValue(c["rsrp"] ?? c["nrrsrp"])
            if let i = list.firstIndex(where: { $0.channel == ch && $0.nr == nr }) {
                if !list[i].cells.contains(where: { $0["pci"] == c["pci"] }) { list[i].cells.append(c) }
                if let r, r > (list[i].rsrp ?? -200), !list[i].serving { list[i].rsrp = r }
            } else {
                list.append(HeardChannel(nr: nr, band: (c["band"] ?? "").filter(\.isNumber), channel: ch, rsrp: r, cells: [c], serving: false))
            }
        }
        return list
    }
}
