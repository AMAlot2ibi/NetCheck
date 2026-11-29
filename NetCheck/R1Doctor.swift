import SwiftUI

// MARK: - فحص الـ R1: ليش البنق يرتفع لما السوني على الـ R1؟

@MainActor
final class R1DoctorModel: ObservableObject {
    struct Finding: Identifiable {
        enum Level { case good, warn, bad }
        let id = UUID()
        let level: Level
        let title: String
        let detail: String
    }

    @Published var running = false
    @Published var step = ""
    @Published var findings: [Finding] = []
    @Published var lan: Double?
    @Published var upstream: Double?
    @Published var upstreamIP: String?
    @Published var idle: Double?
    @Published var loaded: Double?
    @Published var mbps: Double?

    private func median(_ host: String, port: UInt16 = 80, count: Int = 10) async -> Double? {
        var s: [Double] = []
        for _ in 0..<count {
            if let v = await TCPPing.once(host: host, port: port, timeout: 1.5) { s.append(v) }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        return s.medianValue
    }

    /// تحميل 7 ثواني من Cloudflare مع قياس البنق بنفس الوقت
    private func loadTest() async -> (Double?, Double?) {
        let counter = TransferCounter()
        let c = URLSessionConfiguration.ephemeral
        c.httpMaximumConnectionsPerHost = 6
        let session = URLSession(configuration: c, delegate: counter, delegateQueue: OperationQueue())
        defer { session.invalidateAndCancel() }
        let start: @Sendable (URLSession) -> Void = { s in
            s.dataTask(with: cacheBusted(URL(string: "https://speed.cloudflare.com/__down?bytes=100000000")!)).resume()
        }
        counter.restart = start
        counter.active = true
        for _ in 0..<6 { start(session) }
        let t0 = CFAbsoluteTimeGetCurrent()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        var s: [Double] = []
        while CFAbsoluteTimeGetCurrent() - t0 < 8 {
            if let v = await TCPPing.once(host: "speed.cloudflare.com", port: 443, timeout: 3) { s.append(v) }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        let secs = CFAbsoluteTimeGetCurrent() - t0
        counter.active = false
        counter.restart = nil
        return (s.medianValue, Double(counter.bytes) * 8 / secs / 1_000_000)
    }

    func run(r1IP: String, bestDirect: Double?, radiusKm: Double, filterOn: Bool, strictOn: Bool, pingAssist: Double) async {
        running = true
        defer { running = false; step = "" }
        findings = []
        lan = nil; upstream = nil; upstreamIP = nil; idle = nil; loaded = nil; mbps = nil

        step = "أقيس البنق للـ R1..."
        lan = await median(r1IP)
        guard lan != nil else {
            findings.append(.init(level: .bad, title: "ما وصلت للـ R1",
                                  detail: "خل جوالك على واي فاي الـ R1 (مو واي فاي راوتر الـ 5G) وجرب مرة ثانية."))
            return
        }

        step = "أدور راوتر الـ 5G ورا الـ R1..."
        for ip in ["192.168.8.1", "192.168.100.1", "192.168.1.1", "192.168.0.1"] where ip != r1IP {
            if let v = await median(ip, count: 6) { upstream = v; upstreamIP = ip; break }
        }

        step = "أقيس البنق للنت والخط فاضي..."
        _ = await TCPPing.once(host: "speed.cloudflare.com", port: 443)
        var idleSamples: [Double] = []
        for _ in 0..<12 {
            if let v = await TCPPing.once(host: "speed.cloudflare.com", port: 443, timeout: 2) { idleSamples.append(v) }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        idle = idleSamples.medianValue
        let jitter = idleSamples.jitterValue

        step = "أقيس البنق والسرعة وقت التحميل..."
        let (ld, sp) = await loadTest()
        loaded = ld; mbps = sp

        // ——— النتائج ———
        if let l = lan {
            findings.append(l < 8
                ? .init(level: .good, title: "الجوال ↔ الـ R1: \(Int(l)) ms", detail: "الاتصال بالـ R1 سليم.")
                : .init(level: .warn, title: "الجوال ↔ الـ R1: \(Int(l)) ms", detail: "عالي للشبكة المحلية. إذا السوني على واي فاي الـ R1 وصّله بكيبل."))
        }
        if let u = upstream, let ip = upstreamIP {
            let hop = max(0, u - (lan ?? 0))
            findings.append(.init(level: .bad, title: "NAT مزدوج: راوتر 5G (\(ip)) ← R1",
                                  detail: "السوني ورا راوترين، فممكن يطلع NAT Type 3 واللعبة تمرّر الاتصال عن طريق سيرفرات وسيطة وهذا يرفع البنق. الحل: في راوتر الـ 5G فعّل DMZ لعنوان الـ R1، وخل UPnP شغال في الـ R1."))
            if hop > 6 {
                findings.append(.init(level: .warn, title: "الـ R1 يضيف \(Int(hop)) ms قبل ما يوصل للراوتر",
                                      detail: "معالج الـ R1 مزحوم. طفّ الميزات الثقيلة مثل Anti-Bufferbloat و Hyper-Traffic وجرب."))
            }
        }
        if let i = idle {
            findings.append(.init(level: i < 40 ? .good : .warn, title: "بنق النت والخط فاضي: \(Int(i)) ms" + (jitter.map { " • تذبذب \(Int($0))" } ?? ""),
                                  detail: i < 40 ? "طبيعي." : "عالي حتى بدون تحميل: المشكلة غالبًا من الإشارة أو البرج مو من الـ R1."))
        }
        if let l = loaded, let i = idle {
            let add = l - i
            findings.append(add < 30
                ? .init(level: .good, title: "وقت التحميل يزيد \(Int(max(0, add))) ms بس", detail: "الـ R1 ينظّم الزحمة زين.")
                : .init(level: .bad, title: "وقت التحميل يرتفع البنق +\(Int(add)) ms",
                        detail: "أي تحميل في البيت يرفع بنق السوني. فعّل Anti-Bufferbloat في الـ R1 على 70–80% من أقل سرعة توصلها، أو قلل التحميل وقت اللعب."))
        }
        if let s = mbps {
            if let best = bestDirect, best > 0, s < best * 0.6 {
                findings.append(.init(level: .bad, title: "السرعة عن طريق الـ R1: \(Int(s)) Mbps (أعلى نتيجة عندك \(Int(best)))",
                                      detail: "الـ R1 يخنق السرعة: إما Anti-Bufferbloat مضبوط على رقم أقل من سرعتك، أو المعالج ما يلحق. ارفع حد السرعة أو طفّه، وتأكد إن كيبل WAN يشتغل على 1000Mbps."))
            } else {
                findings.append(.init(level: .good, title: "السرعة عن طريق الـ R1: \(Int(s)) Mbps", detail: bestDirect == nil ? "سوّ اختبار سرعة والسوني على المودم مباشرة عشان أقارن." : "قريبة من سرعتك المعتادة."))
            }
        }
        // إعدادات الفلتر
        if !filterOn {
            findings.append(.init(level: .good, title: "الفلتر الجغرافي موقف", detail: "إذا البنق عالي والفلتر موقف، المشكلة من الـ NAT أو الزحمة مو من الفلتر."))
        } else {
            if radiusKm < 800 {
                findings.append(.init(level: .warn, title: "الدائرة صغيرة (\(Int(radiusKm)) كم)",
                                      detail: "ممكن تحجب سيرفرات الخليج القريبة وتخلي اللعبة تجيبك لسيرفر أبعد. خلها 1000–1500 كم."))
            }
            if !strictOn {
                findings.append(.init(level: .warn, title: "Strict Mode موقف", detail: "في Call of Duty السيرفرات البعيدة تعدّي. شغّله."))
            }
            if pingAssist > 40 {
                findings.append(.init(level: .warn, title: "Ping Assist عالي (\(Int(pingAssist)) ms)", detail: "يسمح بسيرفرات بعيدة بنقها لين \(Int(pingAssist)). خله 0–20."))
            }
            findings.append(.init(level: .warn, title: "تأكد من مواقع السيرفرات",
                                  detail: "سيرفرات الخليج (Google في الدمام) أحيانًا يحسبها الـ R1 في أمريكا ويحجبها، فتروح لسيرفر أبعد. اضغط \"صحّح كل المواقع\" في قائمة السيرفرات."))
        }
    }
}

struct R1DoctorCard: View {
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var tester: SpeedTester
    @StateObject private var model = R1DoctorModel()
    @AppStorage("r1RadiusKm") private var radiusKm = 1500.0
    @AppStorage("r1PingAssist") private var pingAssist = 0.0
    @AppStorage("r1Filter") private var filterOn = true
    @AppStorage("r1Strict") private var strictOn = true
    @State private var showGuide = false

    var body: some View {
        GlassCard(title: "فحص الـ R1 (ارتفاع البنق)", icon: "stethoscope", highlighted: true) {
            Text("يقيس الطريق كامل من جوالك للـ R1 ثم للراوتر ثم للنت، وقت الفراغ ووقت التحميل، ويقول لك وش يرفع البنق. خل جوالك على واي فاي الـ R1.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
            Button {
                Task {
                    await model.run(r1IP: router.routerIP,
                                    bestDirect: tester.results.compactMap(\.down).max(),
                                    radiusKm: radiusKm, filterOn: filterOn, strictOn: strictOn, pingAssist: pingAssist)
                }
            } label: {
                HStack(spacing: 6) {
                    if model.running { ProgressView().tint(Theme.base) }
                    Text(model.running ? "أفحص..." : "ابدأ الفحص")
                }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(model.running)
            if !model.step.isEmpty { Text(model.step).font(.footnote).foregroundColor(.white) }

            ForEach(model.findings) { f in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: f.level == .good ? "checkmark.circle.fill" : (f.level == .warn ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                        .foregroundColor(f.level == .good ? Theme.green : (f.level == .warn ? Theme.orange : .red))
                        .font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.title).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                        Text(f.detail).font(.system(size: 12)).foregroundColor(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glass(cornerRadius: 14)
            }

            Button(showGuide ? "إخفاء الإعدادات المثالية" : "الإعدادات المثالية عشان ما يرتفع البنق") {
                withAnimation { showGuide.toggle() }
            }
            .buttonStyle(SecondaryGlassButtonStyle())
            if showGuide { R1SettingsGuide() }
        }
    }
}

struct R1SettingsGuide: View {
    private let sections: [(String, [String])] = [
        ("راوتر الـ 5G (هواوي/ZOWEE)", [
            "فعّل DMZ لعنوان الـ R1 (من التطبيق: تبويب DNS ← بطاقة DMZ، وأنت متصل بالراوتر).",
            "ثبّت IP الـ R1 في الراوتر عشان ما يتغير ويخرب الـ DMZ.",
            "لا توصّل السوني على الراوتر والـ R1 بنفس الوقت.",
        ]),
        ("الـ R1 — الاتصال", [
            "UPnP: شغّال، عشان السوني ياخذ NAT Type 2.",
            "كيبل Cat6 بين الراوتر ومنفذ WAN في الـ R1، والسوني بكيبل على منفذ LAN.",
            "تأكد إن منفذ WAN يشتغل على 1000Mbps مو 100.",
        ]),
        ("الـ R1 — تنظيم الزحمة (Anti-Bufferbloat / QoS)", [
            "على 5G السرعة تتغير طول اليوم، فالرقم الثابت يا يخنق الخط يا ما ينفع.",
            "إذا ما فيه أحد يحمّل وقت اللعب: طفّه.",
            "إذا فيه تحميل في البيت: خله على 70–80% من أقل سرعة توصلها (من نتائج اختبار السرعة).",
            "Hyper-Traffic: موقف (يكرر البكتات ويثقّل المعالج).",
        ]),
        ("الـ R1 — الفلتر الجغرافي", [
            "موقع البيت صحيح على الخريطة (ضغطة مطوّلة على بيتك ثم \"أرسل موقعي\").",
            "الدائرة 1000–1500 كم عشان تشمل سيرفرات الخليج.",
            "Strict Mode: شغّال لـ Call of Duty.",
            "Ping Assist: من 0 إلى 20.",
            "صحّح مواقع السيرفرات الغلط (زر \"صحّح كل المواقع\").",
        ]),
        ("السوني", [
            "بكيبل، مو واي فاي.",
            "MTU من فحص التطبيق (تبويب البلايستيشن).",
            "الـ DNS ما يأثر على البنق داخل القيم، بس يسرّع الدخول.",
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(sections, id: \.0) { sec in
                VStack(alignment: .leading, spacing: 6) {
                    Text(sec.0).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.mint)
                    ForEach(sec.1, id: \.self) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Text("•").foregroundColor(Theme.cyan)
                            Text(line).font(.system(size: 13)).foregroundColor(.white).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Text("بعد كل تعديل: سوّ الفحص مرة ثانية وشوف الفرق.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
        .padding(12)
        .glass(cornerRadius: 16)
    }
}
