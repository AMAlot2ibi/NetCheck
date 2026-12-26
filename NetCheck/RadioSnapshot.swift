import SwiftUI

// MARK: - الترددات اللي كانت شغالة (تنحفظ مع نتيجة فحص السرعة)

struct RadioCarrier: Codable, Hashable, Identifiable {
    let nr: Bool
    let band: String        // رقم الباند بس: 1 أو 78
    let channel: String
    let pci: String?
    let mhz: Double?        // عرض القناة
    let rsrp: Double?
    let sinr: Double?
    var id: String { "\(nr)-\(channel)-\(pci ?? "")" }
    var label: String { (nr ? "N" : "B") + band }
}

struct RadioSnapshot: Codable {
    let carriers: [RadioCarrier]
    let lock: String?
    var totalMHz: Double { carriers.compactMap(\.mhz).reduce(0, +) }
    var lteMHz: Double { carriers.filter { !$0.nr }.compactMap(\.mhz).reduce(0, +) }
    var nrMHz: Double { carriers.filter(\.nr).compactMap(\.mhz).reduce(0, +) }
    var summary: String { carriers.map(\.label).joined(separator: " + ") }
}

func mhzNumber(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }

extension RouterController {
    /// يجمع الترددات الشغالة الحين من قراءة الإشارة
    func radioSnapshot() -> RadioSnapshot? {
        func digits(_ s: String?) -> String? { let d = (s ?? "").filter(\.isNumber); return d.isEmpty ? nil : d }
        func bw(_ s: String) -> Double? { Double(s.lowercased().replacingOccurrences(of: "mhz", with: "").trimmingCharacters(in: .whitespaces)) }
        let entries = BandEntry.parse(signal["band"] ?? "")
        let nrSec = nrSecCells, lteSec = lteSecCells
        var out: [RadioCarrier] = []
        var firstLTE = true, firstNR = true
        for e in entries where !e.nr {
            let sc = lteSec.first { $0.arfcn == e.freq }
            out.append(RadioCarrier(nr: false, band: e.number, channel: e.freq,
                                    pci: firstLTE ? digits(value(["pci", "lte_pci"])) : digits(sc?.pci),
                                    mhz: bw(e.bw) ?? sc.flatMap { bw($0.bw) },
                                    rsrp: firstLTE ? signalValue(value(["rsrp", "lte_rsrp"])) : signalValue(sc?.rsrp),
                                    sinr: firstLTE ? signalValue(value(["sinr", "lte_sinr"])) : signalValue(sc?.sinr)))
            firstLTE = false
        }
        // 5G: قائمة الخلايا أدق. سطر الباندات يكتب نفس القناة برقم ثاني، فما نجمعهم مع بعض
        let nrEntries = entries.filter(\.nr)
        if !nrSec.isEmpty {
            for (k, sc) in nrSec.enumerated() where !out.contains(where: { $0.nr && $0.channel == sc.arfcn }) {
                let e = k < nrEntries.count ? nrEntries[k] : nil
                out.append(RadioCarrier(nr: true, band: sc.number.isEmpty ? (e?.number ?? "") : sc.number, channel: sc.arfcn, pci: digits(sc.pci),
                                        mhz: bw(sc.bw) ?? e.flatMap { bw($0.bw) },
                                        rsrp: signalValue(sc.rsrp), sinr: signalValue(sc.sinr)))
            }
        } else {
            for e in nrEntries {
                out.append(RadioCarrier(nr: true, band: e.number, channel: e.freq,
                                        pci: firstNR ? digits(value(["nrpci", "nr_pci", "scc_pci"])) : nil,
                                        mhz: bw(e.bw),
                                        rsrp: firstNR ? signalValue(value(["nrrsrp", "nr_rsrp"])) : nil,
                                        sinr: firstNR ? signalValue(value(["nrsinr", "nr_sinr"])) : nil))
                firstNR = false
            }
        }
        guard !out.isEmpty else { return nil }
        let lock = lockLTE == nil && lockNR == nil ? nil : "4G: \(lockLTE?.text(nr: false) ?? "—") • 5G: \(lockNR?.text(nr: true) ?? "—")"
        return RadioSnapshot(carriers: out, lock: lock)
    }
}

/// مجموع عرض الترددات (4G + 5G) مع كل تردد لحاله
struct BandwidthTotalView: View {
    let snapshot: RadioSnapshot
    var showSignal = false

    var body: some View {
        let total = snapshot.totalMHz
        GlassCard(title: showSignal ? "الترددات اللي كانت شغالة" : "مجموع الترددات", icon: "square.stack.3d.up") {
            if total > 0 {
                HStack(alignment: .firstTextBaseline) {
                    Text("المجموع").font(.pulse(size: 14)).foregroundColor(Theme.secondaryText)
                    Spacer()
                    Text(mhzNumber(total)).font(.pulse(size: 34, weight: .light)).foregroundColor(Theme.text).monospacedDigit()
                    Text("MHz").font(.pulse(size: 14)).foregroundColor(Theme.secondaryText)
                }
                GeometryReader { g in
                    let parts = snapshot.carriers.filter { ($0.mhz ?? 0) > 0 }
                    let gaps = CGFloat(max(parts.count - 1, 0)) * 2
                    HStack(spacing: 2) {
                        ForEach(parts) { c in
                            Rectangle().fill(c.nr ? Theme.purple : Theme.accent)
                                .frame(width: max(2, (g.size.width - gaps) * CGFloat((c.mhz ?? 0) / total)))
                        }
                    }
                }
                .frame(height: 10)
                .clipShape(Capsule())
                .environment(\.layoutDirection, .leftToRight)
            }
            ForEach(Array(snapshot.carriers.enumerated()), id: \.element.id) { i, c in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Pill(text: c.nr ? "5G" : "4G", fg: c.nr ? Theme.purple : Theme.accent, bg: (c.nr ? Theme.purple : Theme.accent).opacity(0.18))
                            Text(c.label).font(.pulse(size: 16, weight: .bold)).foregroundColor(Theme.text)
                            if i == 0 && !c.nr { Pill(text: "أساسي", fg: Theme.green, bg: Theme.green.opacity(0.18)) }
                        }
                        Text("قناة \(c.channel)" + (c.pci.map { " • PCI \($0)" } ?? "")).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(c.mhz.map { "\(mhzNumber($0)) MHz" } ?? "—").font(.pulse(size: 14, weight: .medium)).foregroundColor(Theme.text)
                        if showSignal {
                            Text("RSRP \(c.rsrp.map { "\(Int($0))" } ?? "—") • SINR \(c.sinr.map { "\(Int($0))" } ?? "—")")
                                .font(.pulse(size: 11)).foregroundColor(Theme.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
                .frame(minHeight: 40)
            }
            if total > 0 && snapshot.lteMHz > 0 && snapshot.nrMHz > 0 {
                Text("4G \(mhzNumber(snapshot.lteMHz)) + 5G \(mhzNumber(snapshot.nrMHz)) = \(mhzNumber(total)) MHz")
                    .font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
            if showSignal, let l = snapshot.lock {
                Text("التثبيت وقتها: " + l).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
        }
    }
}

// MARK: - تفاصيل نتيجة فحص السرعة

struct SpeedResultDetailView: View {
    let result: SpeedResult
    @Environment(\.presentationMode) private var presentationMode

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar")
        f.dateFormat = "EEEE d/M • h:mm a"
        return f
    }()

    private func f(_ v: Double?, _ fmt: String) -> String? { v.map { String(format: fmt, $0) } }

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "تفاصيل الاختبار", subtitle: Self.df.string(from: result.date)) {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }.buttonStyle(SecondaryGlassButtonStyle())
                }
                GlassCard {
                    Text(([result.operatorName, result.server].filter { !$0.isEmpty }).joined(separator: " • "))
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    HStack(spacing: 8) {
                        MetricTile(title: "تنزيل", value: f(result.down, "%.0f"), unit: "Mbps", icon: "arrow.down", tint: Theme.accent)
                        MetricTile(title: "رفع", value: f(result.up, "%.0f"), unit: "Mbps", icon: "arrow.up", tint: Theme.purple)
                    }
                    HStack(spacing: 8) {
                        MetricTile(title: "بنق", value: f(result.ping, "%.0f"), unit: "ms", icon: "bolt", tint: Theme.orange)
                        MetricTile(title: "تذبذب", value: f(result.jitter, "%.0f"), unit: "ms", icon: "waveform.path", tint: Theme.green)
                    }
                }
                if let r = result.radio {
                    BandwidthTotalView(snapshot: r, showSignal: true)
                } else {
                    GlassCard {
                        Text("ما فيه معلومات ترددات لهالاختبار: الجوال ما كان متصل بالراوتر وقته، أو الاختبار قبل هالميزة.")
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
    }
}
