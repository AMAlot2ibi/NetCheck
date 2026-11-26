import SwiftUI
import UIKit

// MARK: - مكونات مشتركة

struct ConnectionBadge: View {
    @EnvironmentObject var net: NetworkStatus

    var body: some View {
        HStack {
            Image(systemName: net.isWiFi ? "wifi" : (net.isConnected ? "antenna.radiowaves.left.and.right" : "wifi.slash"))
            Text(net.isWiFi ? "متصل بالواي فاي" : (net.isConnected ? "متصل ببيانات الجوال" : "غير متصل"))
            Spacer()
            if let ip = net.localIP {
                Text(ip).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(net.isConnected ? Color.primary : Color.red)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct MetricCard: View {
    let title: String
    let value: String?
    let unit: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.subheadline).foregroundStyle(color)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "—").font(.title.bold()).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GaugeView: View {
    let value: Double
    let title: String

    // مقياس لوغاريتمي من 1 إلى 1000 ميقابت
    private var fraction: Double { min(log10(max(value, 1)) / 3, 1) }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.gray.opacity(0.2), style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * fraction)
                .stroke(AngularGradient(colors: [.cyan, .blue, .purple, .pink], center: .center),
                        style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(135))
                .animation(.easeOut(duration: 0.3), value: fraction)
            VStack(spacing: 2) {
                Text(String(format: "%.0f", value))
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("Mbps").font(.headline).foregroundStyle(.secondary)
                Text(title).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(width: 240, height: 240)
        .padding(.top, 8)
    }
}

private func fmt(_ v: Double?, _ f: String = "%.1f") -> String? { v.map { String(format: f, $0) } }

// MARK: - شاشة السرعة

struct SpeedView: View {
    @StateObject private var tester = SpeedTester()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ConnectionBadge()
                    GaugeView(value: tester.liveMbps, title: tester.phaseTitle)

                    HStack(spacing: 12) {
                        MetricCard(title: "التحميل", value: fmt(tester.downloadMbps), unit: "Mbps",
                                   icon: "arrow.down.circle.fill", color: .blue)
                        MetricCard(title: "الرفع", value: fmt(tester.uploadMbps), unit: "Mbps",
                                   icon: "arrow.up.circle.fill", color: .purple)
                    }
                    HStack(spacing: 12) {
                        MetricCard(title: "البنق", value: fmt(tester.pingMs, "%.0f"), unit: "ms",
                                   icon: "bolt.fill", color: .orange)
                        MetricCard(title: "التذبذب", value: fmt(tester.jitterMs, "%.0f"), unit: "ms",
                                   icon: "waveform.path", color: .teal)
                    }

                    Button {
                        Task { await tester.run() }
                    } label: {
                        Text(tester.isRunning ? "جاري الاختبار..." : "ابدأ الاختبار")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tester.isRunning)

                    if case .failed(let msg) = tester.phase {
                        Text(msg).foregroundStyle(.red).font(.footnote)
                    }
                    Text("القياس عن طريق سيرفرات Cloudflare الأقرب لك. للألعاب: بنق أقل من 40ms وتذبذب أقل من 10ms ممتاز.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding()
            }
            .navigationTitle("فحص الشبكة")
        }
    }
}

// MARK: - شاشة البلايستيشن

struct PlayStationView: View {
    @EnvironmentObject var net: NetworkStatus
    @StateObject private var model = PlayStationModel()
    @StateObject private var mtu = MTUTester()
    @AppStorage("psIP") private var psIP = ""
    @AppStorage("routerIP") private var gatewayIP = "192.168.8.1"

    private var gateway: String { gatewayIP.isEmpty ? net.gatewayGuess : gatewayIP }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("IP البلايستيشن (مثال 192.168.1.20)", text: $psIP)
                        .keyboardType(.decimalPad)
                    TextField("IP الراوتر", text: $gatewayIP, prompt: Text("IP الراوتر: \(net.gatewayGuess)"))
                        .keyboardType(.decimalPad)
                } header: {
                    Text("الأجهزة")
                } footer: {
                    Text("IP البلايستيشن تلقاه في: الإعدادات ← الشبكة ← حالة الاتصال. خانة الراوتر اتركها فاضية إذا ما تعرفه.")
                }

                Section {
                    Button {
                        Task { await model.run(psIP: psIP, gateway: gateway) }
                    } label: {
                        HStack {
                            Text(model.isRunning ? "جاري الفحص..." : "افحص البورتات و NAT")
                            Spacer()
                            if model.isRunning { ProgressView() }
                        }
                    }
                    .disabled(model.isRunning || !net.isWiFi)
                    if !net.isWiFi {
                        Text("لازم تكون على نفس الواي فاي حق البلايستيشن.").foregroundStyle(.red).font(.footnote)
                    }
                }

                if !model.verdict.isEmpty {
                    Section("النتيجة") {
                        ForEach(model.verdict, id: \.self) { Text($0) }
                    }
                }

                if model.publicIP != nil || model.routerExternalIP != nil {
                    Section("عناوين IP") {
                        LabeledContent("IP العام (من النت)", value: model.publicIP ?? "—")
                        LabeledContent("IP الخارجي حسب الراوتر", value: model.routerExternalIP ?? "—")
                        LabeledContent("أقرب سيرفر Cloudflare", value: model.colo ?? "—")
                    }
                }

                Section {
                    if model.mappings.isEmpty {
                        Text(model.upnpError ?? "ما فيه بيانات بعد").foregroundStyle(.secondary)
                    }
                    ForEach(model.mappings) { m in
                        let isPS = !psIP.isEmpty && m.internalClient == psIP
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("\(m.proto) \(m.externalPort)").font(.body.monospaced().bold())
                                Text("→ \(m.internalClient):\(m.internalPort)").font(.caption.monospaced())
                                Spacer()
                                if isPS { Image(systemName: "gamecontroller.fill").foregroundStyle(.blue) }
                            }
                            if !m.description.isEmpty {
                                Text(m.description).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("البورتات المفتوحة في الراوتر (UPnP)")
                }

                if !model.portResults.isEmpty {
                    Section {
                        ForEach(model.portResults) { r in
                            HStack {
                                Text("TCP \(r.port.port)").monospaced()
                                Text(r.port.label).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: r.open ? "checkmark.circle.fill" : "xmark.circle")
                                    .foregroundStyle(r.open ? Color.green : Color.secondary)
                            }
                        }
                    } header: {
                        Text("بورتات البلايستيشن نفسه")
                    } footer: {
                        Text("طبيعي تطلع أغلبها مغلقة على الجهاز نفسه؛ المهم هو البورتات المفتوحة في الراوتر فوق. 9295 يفتح إذا Remote Play مفعّل.")
                    }
                }

                Section {
                    Button {
                        Task { await mtu.run() }
                    } label: {
                        HStack {
                            Text(mtu.isRunning ? "جاري اختبار MTU..." : "اختبر أفضل MTU")
                            Spacer()
                            if mtu.isRunning { ProgressView() }
                        }
                    }
                    .disabled(mtu.isRunning)
                    if let best = mtu.bestMTU {
                        HStack {
                            Text("أفضل MTU").font(.headline)
                            Spacer()
                            Text("\(best)").font(.title.bold().monospacedDigit()).foregroundStyle(.green)
                        }
                        Text(best >= 1500
                             ? "شبكتك تتحمل 1500، خل MTU في البلايستيشن تلقائي."
                             : "حط MTU يدوي = \(best) في البلايستيشن.")
                            .font(.callout)
                    }
                    if let e = mtu.error { Text(e).foregroundStyle(.red).font(.footnote) }
                    if !mtu.log.isEmpty {
                        Text(mtu.log.joined(separator: "  ")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("MTU للبلايستيشن")
                } footer: {
                    Text("البلايستيشن 5: الإعدادات ← الشبكة ← الإعدادات ← إعداد اتصال الإنترنت ← اختر شبكتك ← الإعدادات المتقدمة ← MTU ← يدوي.")
                }

                Section("بورتات PSN الرسمية (للفتح اليدوي)") {
                    Text(PSCatalog.officialText).font(.callout.monospaced())
                    Button("انسخ") { UIPasteboard.general.string = PSCatalog.officialText }
                }
            }
            .navigationTitle("بلايستيشن")
        }
    }
}

// MARK: - شاشة DNS

struct DNSView: View {
    @EnvironmentObject var net: NetworkStatus
    @EnvironmentObject var router: RouterController
    @StateObject private var bench = DNSBenchmark()
    @AppStorage("dns1") private var dns1 = "1.1.1.1"
    @AppStorage("dns2") private var dns2 = "1.0.0.1"
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"

    private func sendToRouter(_ r: DNSResolver) {
        dns1 = r.primary
        dns2 = r.secondary == "—" ? "" : r.secondary
        router.selectedTab = 3
    }

    private var best: DNSResult? {
        bench.results.first { $0.medianMs != nil && !$0.resolver.isRouter }
    }
    private var maxMs: Double {
        bench.results.compactMap(\.medianMs).max() ?? 1
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        Task { await bench.run(gateway: routerIP.isEmpty ? net.gatewayGuess : routerIP) }
                    } label: {
                        HStack {
                            Text(bench.isRunning ? "جاري اختبار السيرفرات..." : "اختبر كل سيرفرات DNS")
                            Spacer()
                            if bench.isRunning { ProgressView() }
                        }
                    }
                    .disabled(bench.isRunning)
                    if bench.isRunning { ProgressView(value: bench.progress) }
                } footer: {
                    Text("يختبر \(DNSCatalog.resolvers.count) شركة DNS عالمية + DNS الراوتر، بـ \(DNSCatalog.domains.count * 2) استعلام لكل وحدة، ويرتبهم حسب سرعة الرد من شبكتك.")
                }

                if let best, !bench.isRunning {
                    Section("🏆 الأفضل لك") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(best.resolver.name).font(.title2.bold())
                            Text("\(best.resolver.primary)   \(best.resolver.secondary)").font(.body.monospaced())
                            Text(String(format: "%.0f ms • نجاح %.0f%%", best.medianMs ?? 0, best.successRate * 100))
                                .foregroundStyle(.secondary)
                        }
                        Button("ثبّته في الراوتر") { sendToRouter(best.resolver) }
                        Button("انسخ العناوين") {
                            UIPasteboard.general.string = "\(best.resolver.primary)\n\(best.resolver.secondary)"
                        }
                    }
                }

                if !bench.results.isEmpty {
                    Section("الترتيب") {
                        ForEach(Array(bench.results.enumerated()), id: \.element.id) { index, r in
                            DNSRow(rank: index + 1, result: r, maxMs: maxMs)
                                .contextMenu {
                                    if !r.resolver.isRouter {
                                        Button("ثبّته في الراوتر") { sendToRouter(r.resolver) }
                                    }
                                }
                        }
                    }
                }

                Section("كيف أغيّر الـ DNS؟") {
                    Text("البلايستيشن 5: الإعدادات ← الشبكة ← الإعدادات ← إعداد اتصال الإنترنت ← اختر شبكتك ← الإعدادات المتقدمة ← إعدادات DNS ← يدوي.")
                    Text("الآيفون: الإعدادات ← Wi-Fi ← زر (i) ← إعداد DNS ← يدوي.")
                    Text("أو غيّره من الراوتر عشان يطبق على كل الأجهزة.")
                }
                .font(.callout)
            }
            .navigationTitle("أفضل DNS")
        }
    }
}

struct DNSRow: View {
    let rank: Int
    let result: DNSResult
    let maxMs: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(rank)").font(.headline).frame(width: 26)
                VStack(alignment: .leading) {
                    Text(result.resolver.name).font(.headline)
                    Text(result.resolver.primary).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                if let ms = result.medianMs {
                    VStack(alignment: .trailing) {
                        Text(String(format: "%.0f ms", ms)).font(.headline.monospacedDigit())
                        Text(String(format: "%.0f%%", result.successRate * 100))
                            .font(.caption).foregroundStyle(result.successRate < 0.9 ? Color.orange : Color.secondary)
                    }
                } else {
                    Text("ما رد").foregroundStyle(.red)
                }
            }
            if let ms = result.medianMs {
                GeometryReader { geo in
                    Capsule()
                        .fill(color(ms))
                        .frame(width: max(6, geo.size.width * ms / maxMs), height: 6)
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 2)
    }

    private func color(_ ms: Double) -> Color {
        ms < 30 ? .green : (ms < 80 ? .yellow : .orange)
    }
}
