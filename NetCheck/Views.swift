import SwiftUI
import UIKit

// MARK: - التبويبات

enum AppTab: Int, CaseIterable {
    case speed, playstation, dns, router

    var title: String {
        switch self {
        case .speed: return "السرعة"
        case .playstation: return "بلايستيشن"
        case .dns: return "DNS"
        case .router: return "الراوتر"
        }
    }

    var icon: String {
        switch self {
        case .speed: return "speedometer"
        case .playstation: return "gamecontroller.fill"
        case .dns: return "globe"
        case .router: return "network"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var router: RouterController

    private var tab: AppTab { AppTab(rawValue: router.selectedTab) ?? .speed }

    var body: some View {
        ZStack {
            GlassBackground()
            Group {
                switch tab {
                case .speed: SpeedView()
                case .playstation: PlayStationView()
                case .dns: DNSView()
                case .router: RouterView()
                }
            }
            .transition(.opacity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassTabBar(selection: $router.selectedTab)
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
    }
}

struct GlassTabBar: View {
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.rawValue) { t in
                let selected = selection == t.rawValue
                Button {
                    hideKeyboard()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selection = t.rawValue }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 19, weight: .semibold))
                        Text(t.title).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(selected ? .white : Color.white.opacity(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(selected ? 0.2 : 0)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
            }
        }
        .padding(6)
        .frame(maxWidth: 520)
        .glassCapsule()
    }
}

struct ConnectionPill: View {
    @EnvironmentObject var net: NetworkStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(net.isConnected ? Theme.green : Color.red).frame(width: 8, height: 8)
            Text(net.isWiFi ? "واي فاي" : (net.isConnected ? "بيانات" : "غير متصل"))
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassCapsule()
    }
}

private func fmt(_ v: Double?, _ f: String = "%.1f") -> String? { v.map { String(format: f, $0) } }

private func twoColumns(_ regular: Bool) -> [GridItem] {
    regular
        ? [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), spacing: 16, alignment: .top)]
        : [GridItem(.flexible(), alignment: .top)]
}

// MARK: - السرعة

struct GaugeView: View {
    let value: Double
    let caption: String

    private var fraction: Double { min(log10(max(value, 1)) / 3, 1) }   // 1 → 1000 Mbps

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: max(0.001, 0.75 * fraction))
                .stroke(AngularGradient(colors: [Theme.cyan, Theme.purple], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(135))
                .animation(.easeOut(duration: 0.35), value: fraction)
            VStack(spacing: 4) {
                Text(String(format: "%.0f", value))
                    .font(.system(size: 60, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .numericTransition()
                Text(caption).font(.system(size: 14)).foregroundColor(Theme.secondaryText)
            }
            .offset(y: 6)
        }
        .frame(width: 240, height: 240)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct RegionPicker: View {
    @Binding var selection: SpeedRegion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SpeedRegion.allCases) { r in
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { selection = r }
                } label: {
                    Text(r.title)
                        .font(.system(size: 14, weight: selection == r ? .semibold : .regular))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .glass(cornerRadius: 14, highlighted: selection == r)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct SpeedView: View {
    @EnvironmentObject var tester: SpeedTester
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "فحص الشبكة", subtitle: "أهلًا") { ConnectionPill() }
            RegionPicker(selection: $tester.region)
                .disabled(tester.isRunning)

            if hSize == .regular {
                HStack(alignment: .top, spacing: 16) {
                    gaugeCard
                    VStack(spacing: 16) {
                        metrics
                        startButton
                    }
                }
            } else {
                gaugeCard
                metrics
                startButton
            }

            if let n = tester.notice {
                Text(n).font(.footnote).foregroundColor(Theme.orange)
            }
            if case .failed(let msg) = tester.phase {
                Text(msg).font(.footnote).foregroundColor(.red)
            }
            Text("للألعاب: بنق أقل من 40ms وتذبذب أقل من 10ms ممتاز.")
                .font(.footnote)
                .foregroundColor(Theme.secondaryText)
        }
    }

    private var gaugeValue: Double {
        tester.liveMbps > 0 ? tester.liveMbps : (tester.downloadMbps ?? 0)
    }

    private var gaugeCard: some View {
        VStack(spacing: 6) {
            GaugeView(value: gaugeValue, caption: "Mbps · \(tester.phaseTitle)")
            Text(tester.serverLabel ?? (tester.region == .auto ? "Cloudflare (الأقرب)" : "سيرفر \(tester.region.title)"))
                .font(.system(size: 12))
                .foregroundColor(Theme.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .glass(cornerRadius: 32)
    }

    private var metrics: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            MetricTile(title: "التحميل", value: fmt(tester.downloadMbps), unit: "Mbps", icon: "arrow.down", tint: Theme.cyan)
            MetricTile(title: "الرفع", value: fmt(tester.uploadMbps), unit: "Mbps", icon: "arrow.up", tint: Theme.purple)
            MetricTile(title: "البنق", value: fmt(tester.pingMs, "%.0f"), unit: "ms", icon: "bolt.fill", tint: Theme.orange)
            MetricTile(title: "التذبذب", value: fmt(tester.jitterMs, "%.0f"), unit: "ms", icon: "waveform.path", tint: Theme.mint)
        }
    }

    private var startButton: some View {
        Button {
            Task { await tester.run() }
        } label: {
            HStack(spacing: 8) {
                if tester.isRunning { ProgressView().tint(Theme.base) }
                Text(tester.isRunning ? tester.phaseTitle : "ابدأ الاختبار")
            }
        }
        .buttonStyle(PrimaryGlassButtonStyle())
        .disabled(tester.isRunning)
    }
}

// MARK: - بلايستيشن

struct PlayStationView: View {
    @EnvironmentObject var net: NetworkStatus
    @EnvironmentObject var model: PlayStationModel
    @EnvironmentObject var mtu: MTUTester
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("psIP") private var psIP = ""
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"

    private var gateway: String { routerIP.isEmpty ? net.gatewayGuess : routerIP }

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "بلايستيشن", subtitle: "البورتات و NAT و MTU")
            LazyVGrid(columns: twoColumns(hSize == .regular), alignment: .leading, spacing: 16) {
                devicesCard
                if !model.verdict.isEmpty { verdictCard }
                if model.publicIP != nil || model.routerExternalIP != nil { ipCard }
                upnpCard
                if !model.portResults.isEmpty { portsCard }
                mtuCard
                officialCard
            }
        }
    }

    private var devicesCard: some View {
        GlassCard(title: "الأجهزة", icon: "gamecontroller.fill") {
            VStack(alignment: .leading, spacing: 8) {
                Text("IP البلايستيشن").font(.system(size: 13)).foregroundColor(Theme.secondaryText)
                GlassField(placeholder: "مثال 192.168.8.20", text: $psIP)
                Text("IP الراوتر").font(.system(size: 13)).foregroundColor(Theme.secondaryText)
                GlassField(placeholder: net.gatewayGuess, text: $routerIP)
                Text("IP البلايستيشن تلقاه في: الإعدادات ← الشبكة ← حالة الاتصال.")
                    .font(.footnote).foregroundColor(Theme.secondaryText)
                Button {
                    hideKeyboard()
                    Task { await model.run(psIP: psIP, gateway: gateway) }
                } label: {
                    HStack(spacing: 8) {
                        if model.isRunning { ProgressView().tint(Theme.base) }
                        Text(model.isRunning ? "جاري الفحص..." : "افحص البورتات و NAT")
                    }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(model.isRunning || !net.isWiFi)
                .padding(.top, 4)
                if !net.isWiFi {
                    Text("لازم تكون على نفس الواي فاي حق البلايستيشن.")
                        .font(.footnote).foregroundColor(Theme.orange)
                }
            }
        }
    }

    private var verdictCard: some View {
        GlassCard(title: "النتيجة", icon: "checkmark.seal.fill", highlighted: true) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(model.verdict, id: \.self) { line in
                    Text(line).font(.system(size: 15)).foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var ipCard: some View {
        GlassCard(title: "عناوين IP", icon: "number") {
            VStack(spacing: 10) {
                InfoRow(label: "IP العام", value: model.publicIP ?? "—")
                InfoRow(label: "IP الراوتر الخارجي", value: model.routerExternalIP ?? "—")
                InfoRow(label: "أقرب سيرفر Cloudflare", value: model.colo ?? "—")
            }
        }
    }

    private var upnpCard: some View {
        GlassCard(title: "البورتات المفتوحة في الراوتر", icon: "door.left.hand.open") {
            if model.mappings.isEmpty {
                Text(model.upnpError ?? "اضغط افحص عشان أقرأ البورتات من الراوتر (UPnP).")
                    .font(.system(size: 14)).foregroundColor(Theme.secondaryText)
            } else {
                VStack(spacing: 10) {
                    ForEach(model.mappings) { m in
                        let isPS = !psIP.isEmpty && m.internalClient == psIP
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(m.proto) \(m.externalPort) → \(m.internalClient):\(m.internalPort)")
                                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.white)
                                    .environment(\.layoutDirection, .leftToRight)
                                if !m.description.isEmpty {
                                    Text(m.description).font(.system(size: 12)).foregroundColor(Theme.secondaryText)
                                }
                            }
                            Spacer()
                            if isPS { Image(systemName: "gamecontroller.fill").foregroundColor(Theme.cyan) }
                        }
                    }
                }
            }
        }
    }

    private var portsCard: some View {
        GlassCard(title: "بورتات البلايستيشن نفسه", icon: "cable.connector") {
            VStack(spacing: 10) {
                ForEach(model.portResults) { r in
                    HStack {
                        Text("TCP \(r.port.port)").font(.system(size: 14, design: .monospaced)).foregroundColor(.white)
                        Text(r.port.label).font(.system(size: 13)).foregroundColor(Theme.secondaryText)
                        Spacer()
                        Image(systemName: r.open ? "checkmark.circle.fill" : "xmark.circle")
                            .foregroundColor(r.open ? Theme.green : Theme.secondaryText)
                    }
                }
                Text("طبيعي تطلع أغلبها مغلقة على الجهاز نفسه؛ المهم بورتات الراوتر. 9295 يفتح إذا Remote Play مفعّل.")
                    .font(.footnote).foregroundColor(Theme.secondaryText)
            }
        }
    }

    private var mtuCard: some View {
        GlassCard(title: "أفضل MTU", icon: "ruler") {
            VStack(alignment: .leading, spacing: 10) {
                if let best = mtu.bestMTU {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(best)")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(Theme.green)
                        Spacer()
                    }
                    Text(best >= 1500
                         ? "شبكتك تتحمل 1500، خل MTU في البلايستيشن تلقائي."
                         : "حط MTU يدوي = \(best) في البلايستيشن.")
                        .font(.system(size: 15)).foregroundColor(.white)
                }
                if let e = mtu.error { Text(e).font(.footnote).foregroundColor(Theme.orange) }
                if !mtu.log.isEmpty {
                    Text(mtu.log.joined(separator: "  "))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.secondaryText)
                }
                Button {
                    Task { await mtu.run() }
                } label: {
                    HStack(spacing: 8) {
                        if mtu.isRunning { ProgressView().tint(.white) }
                        Text(mtu.isRunning ? "جاري الاختبار..." : "اختبر أفضل MTU")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                .disabled(mtu.isRunning)
                Text("البلايستيشن 5: الإعدادات ← الشبكة ← الإعدادات ← إعداد اتصال الإنترنت ← شبكتك ← الإعدادات المتقدمة ← MTU ← يدوي.")
                    .font(.footnote).foregroundColor(Theme.secondaryText)
            }
        }
    }

    private var officialCard: some View {
        GlassCard(title: "بورتات PSN الرسمية", icon: "list.bullet.rectangle") {
            VStack(alignment: .leading, spacing: 10) {
                Text(PSCatalog.officialText)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(.white)
                    .environment(\.layoutDirection, .leftToRight)
                Button("انسخ البورتات") { UIPasteboard.general.string = PSCatalog.officialText }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
        }
    }
}

// MARK: - DNS

struct DNSView: View {
    @EnvironmentObject var net: NetworkStatus
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var bench: DNSBenchmark
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("dns1") private var dns1 = "1.1.1.1"
    @AppStorage("dns2") private var dns2 = "1.0.0.1"
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"

    private var best: DNSResult? {
        bench.results.first { $0.medianMs != nil && !$0.resolver.isRouter }
    }
    private var maxMs: Double { bench.results.compactMap(\.medianMs).max() ?? 1 }

    private func sendToRouter(_ r: DNSResolver) {
        dns1 = r.primary
        dns2 = r.secondary == "—" ? "" : r.secondary
        withAnimation { router.selectedTab = AppTab.router.rawValue }
    }

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "أفضل DNS", subtitle: "\(DNSCatalog.resolvers.count) شركة عالمية + الراوتر")

            Button {
                Task { await bench.run(gateway: routerIP.isEmpty ? net.gatewayGuess : routerIP) }
            } label: {
                HStack(spacing: 8) {
                    if bench.isRunning { ProgressView().tint(Theme.base) }
                    Text(bench.isRunning ? "جاري اختبار السيرفرات..." : "اختبر كل سيرفرات DNS")
                }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(bench.isRunning)

            if bench.isRunning { GlassProgressBar(value: bench.progress) }

            if let best, !bench.isRunning {
                GlassCard(title: "الأفضل لك", icon: "rosette", highlighted: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(best.resolver.name).font(.system(size: 26, weight: .bold)).foregroundColor(.white)
                        Text("\(best.resolver.primary)   \(best.resolver.secondary)")
                            .font(.system(size: 15, design: .monospaced)).foregroundColor(.white)
                            .environment(\.layoutDirection, .leftToRight)
                        Text(String(format: "%.0f ms • نجاح %.0f%%", best.medianMs ?? 0, best.successRate * 100))
                            .font(.system(size: 13)).foregroundColor(Theme.secondaryText)
                        HStack(spacing: 8) {
                            Button("ثبّته في الراوتر") { sendToRouter(best.resolver) }
                                .buttonStyle(SecondaryGlassButtonStyle())
                            Button("انسخ") {
                                UIPasteboard.general.string = "\(best.resolver.primary)\n\(best.resolver.secondary)"
                            }
                            .buttonStyle(SecondaryGlassButtonStyle())
                        }
                    }
                }
            }

            if !bench.results.isEmpty {
                LazyVGrid(columns: twoColumns(hSize == .regular), spacing: 10) {
                    ForEach(Array(bench.results.enumerated()), id: \.element.id) { index, r in
                        DNSRow(rank: index + 1, result: r, maxMs: maxMs)
                            .contextMenu {
                                if !r.resolver.isRouter {
                                    Button("ثبّته في الراوتر") { sendToRouter(r.resolver) }
                                    Button("انسخ العناوين") {
                                        UIPasteboard.general.string = "\(r.resolver.primary)\n\(r.resolver.secondary)"
                                    }
                                }
                            }
                    }
                }
            }

            GlassCard(title: "كيف أغيّر الـ DNS؟", icon: "questionmark.circle") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("البلايستيشن 5: الإعدادات ← الشبكة ← الإعدادات ← إعداد اتصال الإنترنت ← شبكتك ← الإعدادات المتقدمة ← إعدادات DNS ← يدوي.")
                    Text("الآيفون: الإعدادات ← Wi-Fi ← زر (i) ← إعداد DNS ← يدوي.")
                    Text("أو ثبّته في الراوتر من تبويب الراوتر عشان يطبق على كل الأجهزة.")
                }
                .font(.system(size: 14))
                .foregroundColor(Theme.secondaryText)
            }
        }
    }
}

struct DNSRow: View {
    let rank: Int
    let result: DNSResult
    let maxMs: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("\(rank)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(rank <= 3 ? 0.25 : 0.1)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.resolver.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                    Text(result.resolver.primary).font(.system(size: 12, design: .monospaced)).foregroundColor(Theme.secondaryText)
                }
                Spacer()
                if let ms = result.medianMs {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(String(format: "%.0f ms", ms))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.white)
                        Text(String(format: "%.0f%%", result.successRate * 100))
                            .font(.system(size: 11))
                            .foregroundColor(result.successRate < 0.9 ? Theme.orange : Theme.secondaryText)
                    }
                } else {
                    Text("ما رد").font(.system(size: 14)).foregroundColor(.red)
                }
            }
            if let ms = result.medianMs {
                GeometryReader { geo in
                    Capsule()
                        .fill(color(ms))
                        .frame(width: max(6, geo.size.width * ms / maxMs), height: 5)
                }
                .frame(height: 5)
            }
        }
        .padding(14)
        .glass(cornerRadius: 20)
    }

    private func color(_ ms: Double) -> Color {
        ms < 30 ? Theme.green : (ms < 80 ? Theme.orange : Color.red)
    }
}

// MARK: - الراوتر

struct RouterView: View {
    @EnvironmentObject var router: RouterController
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"
    @AppStorage("dns1") private var dns1 = "1.1.1.1"
    @AppStorage("dns2") private var dns2 = "1.0.0.1"
    @State private var showDNS = true

    private var ip: String { routerIP.isEmpty ? "192.168.8.1" : routerIP }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeader(title: "الراوتر", subtitle: "سجّل دخولك وثبّت الـ DNS") {
                Button { router.webView.reload() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 20)
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                .accessibilityLabel("تحديث")
            }

            HStack(spacing: 8) {
                GlassField(placeholder: "192.168.8.1", text: $routerIP)
                Button("فتح") { hideKeyboard(); router.open(ip: ip) }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }

            GlassCard {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showDNS.toggle() }
                } label: {
                    HStack {
                        Image(systemName: "globe").foregroundColor(Theme.cyan)
                        Text("تثبيت DNS في الراوتر").font(.system(size: 16, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.down").rotationEffect(.degrees(showDNS ? 180 : 0))
                    }
                    .foregroundColor(.white)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showDNS {
                    HStack(spacing: 8) {
                        GlassField(placeholder: "الأساسي", text: $dns1)
                        GlassField(placeholder: "الاحتياطي", text: $dns2)
                    }
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(DNSCatalog.resolvers, id: \.name) { r in
                                Button(r.name) {
                                    dns1 = r.primary
                                    dns2 = r.secondary == "—" ? "" : r.secondary
                                }
                            }
                        } label: {
                            Text("اختر شركة")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .glassCapsule()
                        }
                        Button {
                            hideKeyboard()
                            Task { await router.applyDNS(primary: dns1, secondary: dns2) }
                        } label: {
                            HStack(spacing: 6) {
                                if router.isBusy { ProgressView().tint(Theme.base) }
                                Text("ثبّت")
                            }
                        }
                        .buttonStyle(PrimaryGlassButtonStyle())
                        .disabled(router.isBusy || dns1.isEmpty)
                    }
                    Text("سجّل دخولك في الصفحة تحت بالباسورد حقك أول، بعدين اضغط ثبّت.")
                        .font(.footnote).foregroundColor(Theme.secondaryText)
                }
            }

            if let s = router.status {
                Text(s)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ZStack {
                WebViewContainer(webView: router.webView)
                if router.isLoading { ProgressView().tint(.white) }
            }
            .frame(minHeight: 260, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: 920)
        .frame(maxWidth: .infinity)
        .onAppear {
            if router.webView.url == nil { router.open(ip: ip) }
        }
    }
}
