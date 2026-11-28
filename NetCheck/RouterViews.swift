import SwiftUI
import UIKit

// MARK: - بيانات الراوتر (IP + الباسورد) والدخول التلقائي

struct RouterCredentialsCard: View {
    @EnvironmentObject var router: RouterController
    @EnvironmentObject var net: NetworkStatus
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"
    @AppStorage("routerUser") private var routerUser = "admin"
    @State private var password = ""
    @State private var message: String?
    @State private var working = false

    var body: some View {
        GlassCard {
            HStack {
                Image(systemName: "wifi.router.fill").foregroundColor(Theme.cyan)
                Text("الراوتر").font(.system(size: 16, weight: .semibold))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(router.connected ? Theme.green : (working ? Theme.orange : Color.white.opacity(0.3)))
                        .frame(width: 9, height: 9)
                    Text(router.connected ? "متصل" : (working ? (router.connectStep ?? "جاري الاتصال...") : "غير متصل"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(router.connected ? Theme.green : Theme.secondaryText)
                }
            }
            .foregroundColor(.white)

            HStack(spacing: 10) {
                Image(systemName: router.detected == nil ? "magnifyingglass" : "checkmark.seal.fill")
                    .foregroundColor(router.detected == nil ? Theme.secondaryText : Theme.green)
                VStack(alignment: .leading, spacing: 2) {
                    if let d = router.detected {
                        Text(d.name).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        Text("\(d.kindTitle) • \(d.ip)").font(.system(size: 12)).foregroundColor(Theme.secondaryText)
                            .environment(\.layoutDirection, .leftToRight)
                    } else {
                        Text(router.detecting ? "أدور الراوتر على شبكتك..." : "ما تعرّفت على الراوتر")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                        Text("لازم تكون على واي فاي الراوتر").font(.system(size: 12)).foregroundColor(Theme.secondaryText)
                    }
                }
                Spacer()
                Button {
                    Task { await router.autoDetect(gateway: net.gatewayGuess); password = "" }
                } label: {
                    if router.detecting { ProgressView().tint(.white) } else { Image(systemName: "arrow.clockwise") }
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                .disabled(router.detecting)
                .accessibilityLabel("تعرّف على الراوتر")
            }
            .padding(12)
            .glass(cornerRadius: 16)
            .task { if router.detected == nil { await router.autoDetect(gateway: net.gatewayGuess) } }

            HStack(spacing: 8) {
                ForEach(RouterController.RouterProfile.allCases) { p in
                    Button {
                        guard router.profile != p else { return }
                        password = ""
                        router.switchProfile(p)
                        message = router.hasSavedPassword || p == .netdumaR1 ? nil : "اكتب باسورد \(p.title) واضغط اتصال."
                    } label: {
                        Text(p.title)
                            .font(.system(size: 13, weight: router.profile == p ? .bold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .glassCapsule(highlighted: router.profile == p)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("IP")
                    GlassField(placeholder: router.profile.defaultIP, text: $routerIP)
                }
                VStack(alignment: .leading, spacing: 4) {
                    FieldLabel("المستخدم")
                    GlassField(placeholder: "admin", text: $routerUser, keyboard: .asciiCapable)
                }
            }
            FieldLabel(router.profile == .netdumaR1 ? "الباسورد (اتركه فاضي إذا الـ R1 ما يطلب)" : (router.profile == .fiber ? "باسورد صفحة المودم (مكتوب غالبًا تحت المودم)" : "الباسورد"))
            GlassSecureField(placeholder: router.hasSavedPassword ? "•••••• محفوظ" : "باسورد صفحة الراوتر", text: $password)

            HStack(spacing: 8) {
                Button {
                    connect()
                } label: {
                    HStack(spacing: 6) {
                        if working { ProgressView().tint(Theme.base) }
                        Text(router.connected ? "إعادة الاتصال" : "اتصال")
                    }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(working)
                Button("حفظ") { save() }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .disabled(working)
                if router.hasSavedPassword {
                    Button { router.forgetPassword(); message = "انمسح الباسورد." } label: { Image(systemName: "trash") }
                        .buttonStyle(SecondaryGlassButtonStyle())
                        .accessibilityLabel("امسح الباسورد")
                }
            }
            if let e = router.loginError {
                Text(e).font(.footnote).foregroundColor(Theme.orange)
            } else if let message {
                Text(message).font(.footnote).foregroundColor(.white)
            }
        }
    }

    private func save() {
        hideKeyboard()
        router.saveCredentials(ip: routerIP, user: routerUser, password: password)
        password = ""
        router.loginError = nil
        message = "✅ انحفظت بيانات \(router.profile.title)."
    }

    private func connect() {
        hideKeyboard()
        if !password.isEmpty { router.saveCredentials(ip: routerIP, user: routerUser, password: password); password = "" }
        else { router.saveCredentials(ip: routerIP, user: routerUser, password: "") }
        working = true
        message = nil
        Task {
            let started = Date()
            let ok = await router.connect()
            working = false
            let secs = String(format: "%.1f", Date().timeIntervalSince(started))
            if router.loginError != nil { return }
            if router.hasSavedPassword {
                message = ok ? "✅ تم الاتصال وتسجيل الدخول (\(secs) ث)." : "⚠️ وصلت للراوتر بس ما قدرت أسجل دخول. تأكد من الباسورد."
            } else {
                message = ok ? "✅ تم الاتصال بـ \(router.profile.title) (\(secs) ث)." : "⚠️ ما قدرت أوصل لـ \(router.routerIP). تأكد إنك على واي فاي الجهاز."
            }
        }
    }
}

// MARK: - DMZ: اختر جهاز من الأجهزة المتصلة بالراوتر

struct DMZCard: View {
    @EnvironmentObject var router: RouterController
    @AppStorage("psIP") private var psIP = ""
    @State private var selected = ""

    private var dmzOn: Bool { router.dmz["DmzStatus"] == "1" }

    private var selectedName: String {
        guard !selected.isEmpty else { return "اختر جهاز" }
        if let d = router.devices.first(where: { $0.ip == selected }), !d.name.isEmpty { return d.name }
        return selected == psIP ? "البلايستيشن" : "جهاز"
    }

    var body: some View {
        GlassCard(title: "DMZ", icon: "shield.lefthalf.filled") {
            HStack {
                Text(dmzOn ? "مفعّل لـ \(router.dmz["DmzIPAddress"] ?? "")" : "مقفل")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(dmzOn ? Theme.green : Theme.secondaryText)
                Spacer()
                Button {
                    Task { await router.loadDevices() }
                } label: {
                    HStack(spacing: 6) {
                        if router.devicesLoading { ProgressView().tint(.white) }
                        Image(systemName: "arrow.clockwise")
                        Text("الأجهزة")
                    }
                }
                .buttonStyle(SecondaryGlassButtonStyle())
            }

            if router.devices.isEmpty {
                Text(router.hasSavedPassword
                     ? "اضغط \"الأجهزة\" عشان أجيب الأجهزة المتصلة بالراوتر."
                     : "احفظ باسورد الراوتر في تبويب الراوتر، وبعدها أجيب لك الأجهزة.")
                    .font(.system(size: 14)).foregroundColor(Theme.secondaryText)
            }

            if !router.devices.isEmpty {
                Menu {
                    ForEach(router.devices) { d in
                        Button {
                            selected = d.ip
                        } label: {
                            let tag = d.ip == psIP ? " 🎮" : ""
                            Text("\(d.name.isEmpty ? "جهاز بدون اسم" : d.name)\(tag)  •  \(d.ip)")
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "desktopcomputer").foregroundColor(Theme.cyan)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(selectedName).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                            Text(selected.isEmpty ? "اضغط واختر من \(router.devices.count) جهاز" : selected)
                                .font(.system(size: 12, design: .monospaced)).foregroundColor(Theme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").foregroundColor(.white)
                    }
                    .padding(12)
                    .glass(cornerRadius: 14, highlighted: true)
                }
            }

            HStack(spacing: 8) {
                Button("فعّل DMZ للجهاز المختار") {
                    Task { await router.setDMZ(enabled: true, ip: selected) }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(selected.isEmpty)
                if dmzOn {
                    Button("قفل") { Task { await router.setDMZ(enabled: false, ip: "") } }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }
            }
            if let s = router.portsStatus {
                Text(s).font(.footnote).foregroundColor(.white)
            }
            Text("DMZ يفتح كل البورتات للجهاز المختار، ويعطي البلايستيشن غالبًا NAT Type 2. لا تحطه على جوال أو كمبيوتر.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
        .onAppear {
            if selected.isEmpty {
                let current = router.dmz["DmzIPAddress"] ?? ""
                selected = current.isEmpty ? psIP : current
            }
        }
    }
}

// MARK: - فتح بورتات البلايستيشن و UPnP

struct PortsCard: View {
    @EnvironmentObject var router: RouterController
    @AppStorage("psIP") private var psIPHuawei = ""
    @AppStorage("psIPR1") private var psIPR1 = "192.168.88."

    /// IP البلايستيشن يختلف حسب الراوتر المتصل
    private var psIP: String { router.isR1 ? psIPR1 : psIPHuawei }
    private var psIPBinding: Binding<String> { router.isR1 ? $psIPR1 : $psIPHuawei }
    @AppStorage("selectedGames") private var selectedGamesRaw = ""

    private var selectedGames: Set<String> {
        Set(selectedGamesRaw.split(separator: ",").map(String.init))
    }

    private func toggle(_ g: GamePreset) {
        hideKeyboard()
        var set = selectedGames
        if set.contains(g.id) { set.remove(g.id) } else { set.insert(g.id) }
        selectedGamesRaw = set.sorted().joined(separator: ",")
    }

    private func execute() {
        hideKeyboard()
        let games = GamePreset.all.filter { selectedGames.contains($0.id) }
        Task {
            if router.isR1 { await router.applyR1GamePorts(games, ip: psIP) }
            else { await router.applyGamePorts(games, ip: psIP) }
        }
    }

    private var upnpOn: Bool { router.upnp["UpnpStatus"] == "1" }
    @State private var confirmDelete: RouterController.Forward?
    @State private var confirmAll = false

    var body: some View {
        GlassCard(title: "بورتات الألعاب", icon: "gamecontroller.fill") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: router.isR1 ? "scope" : "network")
                    Text("تنضاف في: \(router.isR1 ? "NetDuma R1" : router.profile.title)")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.green)
                FieldLabel(router.isR1 ? "IP البلايستيشن في شبكة الـ R1" : "IP البلايستيشن")
                GlassField(placeholder: router.isR1 ? "192.168.88.176" : "192.168.8.20", text: psIPBinding)
            }
            FieldLabel("اختر الألعاب، بعدين اضغط تنفيذ")
            VStack(spacing: 8) {
                ForEach(GamePreset.all) { g in
                    let on = selectedGames.contains(g.id)
                    Button { toggle(g) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(on ? Theme.green : Theme.secondaryText)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                                Text(g.portsText)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Theme.secondaryText)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .glass(cornerRadius: 14, highlighted: on)
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                execute()
            } label: {
                Text(selectedGames.isEmpty ? "تنفيذ (يحذف بورتات التطبيق)" : "تنفيذ: افتح بورتات \(selectedGames.count) لعبة")
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(psIP.isEmpty)
            HStack(spacing: 8) {
                if !router.isR1 {
                    Button(upnpOn ? "قفل UPnP" : "فعّل UPnP") {
                        Task { await router.setUPnP(enabled: !upnpOn) }
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
                Button("احذف بورتات التطبيق") {
                    Task {
                        if router.isR1 { await router.applyR1GamePorts([], ip: psIP) }
                        else { await router.removeNetCheckPorts() }
                    }
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                Button {
                    Task { if router.isR1 { await router.loadR1Forwards() } else { await router.loadPorts() } }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    .accessibilityLabel("اقرأ البورتات من الراوتر")
            }
            if !router.isR1 {
                Text("UPnP: \(router.upnp.isEmpty ? "—" : (upnpOn ? "مفعّل" : "مقفل"))")
                    .font(.system(size: 13)).foregroundColor(Theme.secondaryText)
            }
            if let s = router.portsStatus {
                Text(s).font(.footnote).foregroundColor(.white)
            }
            if !router.forwards.isEmpty {
                HStack {
                    Text("البورتات المفتوحة في الراوتر (\(router.forwards.count))").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                    Spacer()
                    if !router.isR1 {
                        Button("احذف الكل") { confirmAll = true }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.red)
                    }
                }
                ForEach(router.forwards) { f in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.kind == "sa" ? "\(f.proto) \(f.lan)  (تشغيل \(f.wan))" : "\(f.proto) \(f.wan) → \(f.ip):\(f.lan)")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundColor(f.enabled ? .white : Theme.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                            Text([f.name, f.kindTitle].filter { !$0.isEmpty }.joined(separator: " • "))
                                .font(.system(size: 11)).foregroundColor(Theme.secondaryText)
                        }
                        Spacer()
                        if !router.isR1 {
                            Button { confirmDelete = f } label: {
                                Image(systemName: "trash").foregroundColor(.red).frame(width: 34, height: 34)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("احذف \(f.name)")
                        }
                    }
                    .padding(8)
                    .glass(cornerRadius: 12)
                }
            }
            Text("بورتات Call of Duty من صفحة Activision الرسمية، و MW4 بنفس بورتات أجزاء CoD الأخيرة. إذا ما تحسن نوع NAT جرّب DMZ.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
        .task { if router.forwards.isEmpty && !router.isR1 && router.pageOpened { await router.loadPorts() } }
        .confirmationDialog("تحذف \(confirmDelete?.name ?? "هالبورت") من الراوتر؟", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("احذف", role: .destructive) {
                if let f = confirmDelete { Task { await router.deleteForward(f) } }
            }
            Button("إلغاء", role: .cancel) {}
        }
        .confirmationDialog("تحذف كل البورتات من الراوتر؟", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("احذف الكل (\(router.forwards.count))", role: .destructive) { Task { await router.deleteAllPorts() } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("يحذف تحويل المنافذ والتطبيقات الخاصة كلها، حتى اللي ما فتحها التطبيق.")
        }

    }
}

// MARK: - 5G

struct NRSignalCard: View {
    @EnvironmentObject var router: RouterController

    private var nrKeys: [String] {
        router.signal.keys.filter { $0.lowercased().hasPrefix("nr") }.sorted()
    }

    var body: some View {
        if !nrKeys.isEmpty {
            GlassCard(title: "إشارة 5G", icon: "5.circle.fill") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(nrKeys, id: \.self) { k in
                        SignalTile(title: k.uppercased(), raw: router.signal[k], q: nrQuality(k))
                    }
                }
            }
        }
    }

    private func nrQuality(_ key: String) -> Quality? {
        let v = signalValue(router.signal[key])
        switch key.lowercased() {
        case "nrrsrp": return quality(v, excellent: -80, good: -90, fair: -100)
        case "nrsinr": return quality(v, excellent: 20, good: 13, fair: 0)
        case "nrrsrq": return quality(v, excellent: -10, good: -15, fair: -20)
        default: return nil
        }
    }
}

func signalValue(_ s: String?) -> Double? {
    guard let s else { return nil }
    return Double(s.filter { "-0123456789.".contains($0) })
}

struct NRBandCard: View {
    @EnvironmentObject var router: RouterController
    @State private var selected: Set<Int> = []

    var body: some View {
        GlassCard(title: "قفل باند 5G", icon: "5.circle") {
            if router.nrBandKey == nil {
                Text("راوترك ما يعرض باندات 5G عن طريق هالواجهة. إذا راوترك 5G، افتح \"معلومات تقنية\" تحت وصوّرها لي عشان أضيفه.")
                    .font(.system(size: 14)).foregroundColor(Theme.secondaryText)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(RouterBands.nrCommon, id: \.self) { b in
                        let on = selected.contains(b)
                        Button {
                            if on { selected.remove(b) } else { selected.insert(b) }
                        } label: {
                            Text("n\(b)")
                                .font(.system(size: 14, weight: on ? .bold : .regular, design: .rounded))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .glass(cornerRadius: 12, highlighted: on)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 8) {
                    Button("الكل") {
                        selected = Set(RouterBands.nrCommon)
                        Task { await router.setNRBands(selected) }
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    Button("ثبّت المختار") { Task { await router.setNRBands(selected) } }
                        .buttonStyle(PrimaryGlassButtonStyle())
                        .disabled(selected.isEmpty)
                }
                Text("n78 هو باند 5G الأشهر في السعودية. إذا انقطع النت اضغط \"الكل\".")
                    .font(.footnote).foregroundColor(Theme.orange)
            }
        }
        .onReceive(router.$netMode) { mode in
            if let k = router.nrBandKey { selected = RouterBands.parseNR(mode[k]) }
        }
    }
}

struct RawInfoCard: View {
    @EnvironmentObject var router: RouterController
    @State private var open = false

    var body: some View {
        GlassCard {
            Button {
                withAnimation { open.toggle() }
            } label: {
                HStack {
                    Image(systemName: "doc.text.magnifyingglass").foregroundColor(Theme.cyan)
                    Text("معلومات تقنية").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundColor(.white)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Text(dump("net-mode", router.netMode) + "\n\n" + dump("signal", router.signal))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.secondaryText)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    private func dump(_ title: String, _ d: [String: String]) -> String {
        "[\(title)]\n" + d.keys.sorted().map { "\($0) = \(d[$0] ?? "")" }.joined(separator: "\n")
    }
}

// MARK: - الـ DNS المثبت في الراوتر

struct CurrentDNSCard: View {
    @EnvironmentObject var router: RouterController
    @State private var loading = false

    private func providerName(_ ip: String) -> String? {
        DNSCatalog.resolvers.first { $0.primary == ip || $0.secondary == ip }?.name
    }

    var body: some View {
        GlassCard(title: "الـ DNS المثبت في الراوتر", icon: "magnifyingglass") {
            if let e = router.dnsReadError {
                Text(e).font(.system(size: 14)).foregroundColor(Theme.orange)
            } else if router.currentDNS.isEmpty {
                Text("اضغط فحص عشان أقرأ الإعداد من الراوتر.").font(.system(size: 14)).foregroundColor(Theme.secondaryText)
            } else if router.currentDNS["DnsStatus"] == "1" {
                Text("تلقائي: الأجهزة تاخذ الـ DNS من الراوتر (مزود الخدمة).")
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
            } else {
                let p = router.currentDNS["PrimaryDns"] ?? "—"
                let s = router.currentDNS["SecondaryDns"] ?? ""
                Text(providerName(p) ?? "يدوي")
                    .font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                InfoRow(label: "الأساسي", value: p)
                if !s.isEmpty { InfoRow(label: "الاحتياطي", value: s) }
            }
            if !router.wanDNS.isEmpty {
                InfoRow(label: "DNS مزود الخدمة", value: router.wanDNS.joined(separator: "  "))
            }
            Button {
                Task {
                    loading = true
                    await router.loadCurrentDNS()
                    loading = false
                }
            } label: {
                HStack(spacing: 6) {
                    if loading { ProgressView().tint(.white) }
                    Text("افحص الـ DNS المثبت")
                }
            }
            .buttonStyle(SecondaryGlassButtonStyle())
            .disabled(loading)
        }

    }
}

// MARK: - سجل الأوامر

struct NetLogView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    @State private var copied = false

    var body: some View {
        ZStack {
            GlassBackground()
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "سجل الأوامر", subtitle: "\(router.netLog.count) أمر") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }
                GlassCard {
                    Toggle(isOn: $router.recording) {
                        HStack(spacing: 8) {
                            Circle().fill(router.recording ? Color.red : Theme.secondaryText).frame(width: 10, height: 10)
                            Text(router.recording ? "يسجّل الحين" : "التسجيل موقف")
                                .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        }
                    }
                    .tint(.red)
                    Text("١) شغّل التسجيل  ٢) ارجع لصفحة NetDuma وغيّر الدائرة في الـ Geo-Filter وحرّكها  ٣) ارجع هنا واضغط انسخ وأرسله لي. الباسوردات تنخفى تلقائي.")
                        .font(.footnote).foregroundColor(Theme.secondaryText)
                    HStack(spacing: 8) {
                        Button(copied ? "تم النسخ ✓" : "انسخ الكل") {
                            UIPasteboard.general.string = router.netLog.joined(separator: "\n\n")
                            copied = true
                        }
                        .buttonStyle(PrimaryGlassButtonStyle())
                        .disabled(router.netLog.isEmpty)
                        Button("امسح") { router.netLog.removeAll(); copied = false }
                            .buttonStyle(SecondaryGlassButtonStyle())
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(router.netLog.enumerated().reversed()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white)
                                .lineLimit(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .glass(cornerRadius: 12)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .frame(maxWidth: 1400)
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
    }
}

// MARK: - وضع الشبكة (NSA / SA) والنطاقات

struct NetworkModeView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    @State private var selLTE: Set<UInt64> = []
    @State private var selNR: Set<UInt64> = []

    private struct Option: Hashable { let code: String; let title: String }
    private let defaultOptions = [Option(code: "00", title: "تلقائي"), Option(code: "04", title: "NSA"),
                                  Option(code: "05", title: "SA"), Option(code: "06", title: "NSA + SA"),
                                  Option(code: "03", title: "4G فقط")]

    /// نعرض بس الأوضاع اللي راوترك يقول إنه يدعمها
    private var options: [Option] {
        guard !router.accessModes.isEmpty else { return defaultOptions }
        var codes = router.accessModes
        if !codes.contains("00") { codes.insert("00", at: 0) }
        return codes.map { Option(code: $0, title: RouterController.modeName($0)) }
    }

    private var current: String? { router.netMode["NetworkMode"] }
    private var nrKey: String? { router.nrBandKey }

    private func syncSelection() {
        let lte = router.netMode["LTEBand"] ?? ""
        if lte.uppercased().hasPrefix("7FFFFFFF") || lte.isEmpty {
            selLTE = Set(router.lteOptions.map(\.mask))
        } else if let v = UInt64(lte, radix: 16) {
            selLTE = Set(router.lteOptions.filter { v & $0.mask != 0 }.map(\.mask))
        }
        if let k = nrKey, let raw = router.netMode[k] {
            if raw.uppercased().hasPrefix("7FFFFFFF") {
                selNR = Set(router.nrOptions.map(\.mask))
            } else if let v = UInt64(raw, radix: 16) {
                selNR = Set(router.nrOptions.filter { v & $0.mask != 0 }.map(\.mask))
            }
        }
    }

    private func mask(_ sel: Set<UInt64>, all: [RouterController.BandOption]) -> String {
        return String(sel.reduce(UInt64(0)) { $0 | $1 }, radix: 16, uppercase: true)
    }

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "وضع الشبكة", subtitle: "الإعدادات المخفية في صفحة الراوتر") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }

                if router.modesLoading { ProgressView().tint(.white).frame(maxWidth: .infinity) }
                if let e = router.advancedError {
                    Text(e).font(.footnote).foregroundColor(Theme.orange)
                }
                if let s = router.advancedStatus {
                    Text(s).font(.footnote).foregroundColor(.white)
                }

                GlassCard(title: "وضع الشبكة", icon: "antenna.radiowaves.left.and.right") {
                    InfoRow(label: "الحالي", value: "\(RouterController.modeName(current)) (\(current ?? "—"))", mono: false)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(options, id: \.self) { o in
                            Button {
                                Task { await router.setNetworkMode(o.code) }
                            } label: {
                                Text(o.title)
                                    .font(.system(size: 14, weight: current == o.code ? .bold : .regular))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .glass(cornerRadius: 14, highlighted: current == o.code)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !router.accessModes.isEmpty {
                        Text("راوترك يقول إنه يدعم: " + router.accessModes.map { "\(RouterController.modeName($0)) (\($0))" }.joined(separator: "، "))
                            .font(.footnote).foregroundColor(Theme.secondaryText)
                    }
                    Text("راوترك يعرض فقط الأوضاع اللي يدعمها. 5G = يتصل بشبكة 5G (حسب شبكة الشركة NSA أو SA). إذا انقطع النت ارجع \"تلقائي\".")
                        .font(.footnote).foregroundColor(Theme.secondaryText)
                }

                bandCard(title: "نطاقات 4G", options: router.lteOptions, selection: $selLTE) {
                    Task { await router.setBandMask(key: "LTEBand", mask: mask(selLTE, all: router.lteOptions)) }
                }

                if let k = nrKey, !router.nrOptions.isEmpty {
                    bandCard(title: "نطاقات 5G", options: router.nrOptions, selection: $selNR) {
                        Task { await router.setBandMask(key: k, mask: mask(selNR, all: router.nrOptions)) }
                    }
                } else {
                    NRBandCard()
                }

                LockFreqCard()

                RawInfoCard()
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            await router.loadNetworkModes()
            syncSelection()
            await router.loadLockFreq()
        }
        .onReceive(router.$netMode) { _ in syncSelection() }
    }

    private func bandCard(title: String, options: [RouterController.BandOption],
                          selection: Binding<Set<UInt64>>, apply: @escaping () -> Void) -> some View {
        GlassCard(title: title, icon: "dot.radiowaves.left.and.right") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(options) { b in
                    let on = selection.wrappedValue.contains(b.mask)
                    Button {
                        if on { selection.wrappedValue.remove(b.mask) } else { selection.wrappedValue.insert(b.mask) }
                    } label: {
                        Text(b.label)
                            .font(.system(size: 14, weight: on ? .bold : .regular, design: .rounded))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .glass(cornerRadius: 12, highlighted: on)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Button("الكل") {
                    selection.wrappedValue = Set(options.map(\.mask))
                    apply()
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                Button("ثبّت المختار") { apply() }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    .disabled(selection.wrappedValue.isEmpty)
            }
            Text("المضيء هو المفعّل حاليًا في الراوتر.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
    }
}

// MARK: - صفحة الراوتر كاملة (متصفح)

struct RouterBrowserView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode

    private func circle(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 42, height: 42)
                .glassCapsule()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    var body: some View {
        ZStack {
            Theme.base.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                    Text(router.webView.url?.host ?? router.routerIP)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(Theme.secondaryText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                    if router.isLoading { ProgressView().tint(.white) }
                    circle("chevron.forward", label: "رجوع") { router.webView.goBack() }
                    circle("chevron.backward", label: "تقدم") { router.webView.goForward() }
                    circle("arrow.clockwise", label: "تحديث") {
                        if router.pageOpened { router.webView.reload() } else { router.open(ip: router.routerIP) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                WebViewContainer(webView: router.webView)
                    .ignoresSafeArea(edges: .bottom)
            }
            if let s = router.status {
                VStack {
                    Spacer()
                    Text(s).font(.footnote).foregroundColor(.white)
                        .padding(12)
                        .glass(cornerRadius: 16)
                        .padding()
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            if !router.pageOpened { router.open(ip: router.routerIP) }
        }
    }
}

// MARK: - قفل الترددات والبرج (المطور)

struct LockFreqCard: View {
    @EnvironmentObject var router: RouterController
    @State private var selLTE: Set<Int> = []
    @State private var selNR: Set<Int> = []
    @State private var manualNR = false
    @State private var manualMode = "2"
    @State private var band = ""
    @State private var freq = ""
    @State private var pci = ""

    private let nrCandidates = [1, 3, 28, 41, 77, 78, 79]

    private func modeText(_ s: RouterController.LockSide?) -> String {
        guard let s else { return "—" }
        switch s.mode {
        case "3": return "نطاقات: " + s.bands.map(String.init).joined(separator: "، ")
        case "1": return "تردد \(s.freq) (نطاق \(s.bands.first.map(String.init) ?? "?"))"
        case "2": return "خلية PCI \(s.pci) • تردد \(s.freq) • نطاق \(s.bands.first.map(String.init) ?? "?")"
        case "0": return "بدون قفل"
        default: return "وضع \(s.mode)"
        }
    }

    var body: some View {
        GlassCard(title: "قفل الترددات والبرج (المطور)", icon: "antenna.radiowaves.left.and.right") {
            VStack(alignment: .leading, spacing: 6) {
                InfoRow(label: "4G الحالي", value: modeText(router.lockLTE), mono: false)
                InfoRow(label: "5G الحالي", value: modeText(router.lockNR), mono: false)
                Button("اقرأ من الراوتر") { Task { await router.loadLockFreq(); sync() } }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }

            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("قفل النطاقات 4G")
                bandGrid(router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands, prefix: "B", sel: $selLTE)
                FieldLabel("قفل النطاقات 5G")
                bandGrid(Array(Set(nrCandidates + (router.lockNR?.bands ?? []))).sorted(), prefix: "n", sel: $selNR)
                Button("ثبّت النطاقات المختارة") {
                    Task {
                        await router.applyLock(
                            lte: selLTE.isEmpty ? nil : .init(mode: "3", bands: selLTE.sorted()),
                            nr: selNR.isEmpty ? nil : .init(mode: "3", bands: selNR.sorted()))
                    }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(selLTE.isEmpty && selNR.isEmpty)
            }

            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("قفل يدوي على برج / خلية")
                HStack(spacing: 8) {
                    ForEach([false, true], id: \.self) { isNR in
                        Button(isNR ? "5G" : "4G") { manualNR = isNR }
                            .font(.system(size: 14, weight: manualNR == isNR ? .bold : .regular))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .glass(cornerRadius: 12, highlighted: manualNR == isNR)
                            .buttonStyle(.plain)
                    }
                    ForEach(["2", "1"], id: \.self) { code in
                        Button(code == "2" ? "خلية" : "تردد فقط") { manualMode = code }
                            .font(.system(size: 14, weight: manualMode == code ? .bold : .regular))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .glass(cornerRadius: 12, highlighted: manualMode == code)
                            .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        FieldLabel("النطاق (Band)")
                        GlassField(placeholder: manualNR ? "78" : "3", text: $band, keyboard: .numberPad)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        FieldLabel(manualNR ? "التردد (ARFCN)" : "التردد (EARFCN)")
                        GlassField(placeholder: manualNR ? "636666" : "1300", text: $freq, keyboard: .numberPad)
                    }
                    if manualMode == "2" {
                        VStack(alignment: .leading, spacing: 4) {
                            FieldLabel("رقم الخلية (PCI)")
                            GlassField(placeholder: "123", text: $pci, keyboard: .numberPad)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button {
                        Task {
                            if let c = await router.currentCell(nr: manualNR) {
                                band = c.band; freq = c.freq; pci = c.pci
                                router.lockStatus = "عبّيت بيانات البرج الحالي. تأكد منها واضغط اقفل."
                            } else {
                                router.lockStatus = "⚠️ ما قدرت أقرأ بيانات البرج من الإشارة. اكتبها يدوي."
                            }
                        }
                    } label: { Label("البرج الحالي", systemImage: "dot.radiowaves.left.and.right") }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    Button("اقفل على البرج") {
                        hideKeyboard()
                        guard let b = Int(band) else { return }
                        let side = RouterController.LockSide(mode: manualMode, bands: [b], freq: freq, pci: manualMode == "2" ? pci : "")
                        Task {
                            if manualNR { await router.applyLock(lte: router.lockLTE, nr: side) }
                            else { await router.applyLock(lte: side, nr: router.lockNR) }
                        }
                    }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    .disabled(Int(band) == nil || freq.isEmpty || (manualMode == "2" && pci.isEmpty))
                }
            }

            Button("فك كل الأقفال (كل النطاقات)") {
                let lte = router.supportedLTEBands.isEmpty ? RouterBands.common : router.supportedLTEBands
                Task { await router.applyLock(lte: .init(mode: "3", bands: lte), nr: .init(mode: "3", bands: nrCandidates)) }
            }
            .buttonStyle(SecondaryGlassButtonStyle())

            if let s = router.lockStatus { Text(s).font(.footnote).foregroundColor(.white) }
            Text("القفل على برج يثبّت اتصالك عليه (أفضل إشارة وبنق أثبت)، بس لو البرج طاح أو ضعف بينقطع النت: ارجع اضغط \"فك كل الأقفال\". \"البرج الحالي\" يعبّي الخانات من الإشارة.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
        .onAppear { sync() }
    }

    private func sync() {
        if let l = router.lockLTE, l.mode == "3" { selLTE = Set(l.bands) }
        if let n = router.lockNR, n.mode == "3" { selNR = Set(n.bands) }
    }

    private func bandGrid(_ bands: [Int], prefix: String, sel: Binding<Set<Int>>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            ForEach(bands, id: \.self) { b in
                let on = sel.wrappedValue.contains(b)
                Button {
                    if on { sel.wrappedValue.remove(b) } else { sel.wrappedValue.insert(b) }
                } label: {
                    Text("\(prefix)\(b)")
                        .font(.system(size: 13, weight: on ? .bold : .regular, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .glass(cornerRadius: 10, highlighted: on)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - البرج المتصل

struct ConnectedCellView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    @State private var showConfirm = false
    @State private var lockNR = false

    private var s: [String: String] { router.signal }

    private func num(_ v: String?) -> String? {
        guard let v, !v.isEmpty else { return nil }
        if let r = v.range(of: "DL:") { return String(v[r.upperBound...].prefix { $0.isNumber }) }
        return v
    }
    private func first(_ keys: [String]) -> String? {
        for k in keys { if let v = s[k], !v.isEmpty { return v } }
        return nil
    }
    private var nrKeys: [String] { s.keys.filter { $0.lowercased().hasPrefix("nr") } }
    private var hasNR: Bool { !nrKeys.isEmpty }
    /// الراوتر أحيانًا يعطي الباند كذا: 20MHz@300(B1) + 100MHz@663334(N77)
    private var entries: [BandEntry] { BandEntry.parse(first(["band"]) ?? "") }
    private var lteEntries: [BandEntry] { entries.filter { !$0.nr } }
    private var nrEntries: [BandEntry] { entries.filter { $0.nr } }

    private var lteBand: String? {
        if !entries.isEmpty { return lteEntries.first?.number }
        return first(["band"]).map { String($0.filter(\.isNumber)) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    private var nrBand: String? {
        nrEntries.first?.number ?? first(["nrband", "nr_band"]).map { String($0.filter(\.isNumber)) }
            ?? router.lockNR.flatMap { $0.bands.count == 1 ? String($0.bands[0]) : nil }
    }

    private var summary: String {
        if !entries.isEmpty {
            var parts = entries.map(\.label)
            if hasNR && nrEntries.isEmpty { parts.append(nrBand.map { "n\($0)" } ?? "5G") }
            return parts.joined(separator: " + ")
        }
        var parts: [String] = []
        if let b = lteBand { parts.append("B\(b)") }
        for c in router.caCells {
            if let b = c["band"] ?? c["Band"] ?? c["scell_band"], !b.isEmpty {
                parts.append(b.lowercased().hasPrefix("n") || b.lowercased().hasPrefix("b") ? b.uppercased() : "B\(b)")
            }
        }
        if hasNR { parts.append(nrBand.map { "n\($0)" } ?? "5G") }
        return parts.isEmpty ? "—" : parts.joined(separator: " + ")
    }

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "البرج المتصل", subtitle: router.operatorName ?? "تحديث مباشر كل ثانيتين") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }

                GlassCard(highlighted: true) {
                    Text("الباندات الملتقطة").font(.system(size: 13)).foregroundColor(Theme.secondaryText)
                    Text(summary)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .environment(\.layoutDirection, .leftToRight)
                    if !router.caCells.isEmpty {
                        Text("تجميع ترددات (CA): \(router.caCells.count + 1) باند").font(.footnote).foregroundColor(Theme.green)
                    }
                }

                if let e = router.advancedError {
                    Text(e).font(.footnote).foregroundColor(Theme.orange)
                }

                GlassCard(title: "4G (LTE)", icon: "antenna.radiowaves.left.and.right") {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        SignalTile(title: "RSRP", raw: s["rsrp"], q: quality(signalValue(s["rsrp"]), excellent: -80, good: -90, fair: -100))
                        SignalTile(title: "SINR", raw: s["sinr"], q: quality(signalValue(s["sinr"]), excellent: 20, good: 13, fair: 0))
                        SignalTile(title: "RSRQ", raw: s["rsrq"], q: quality(signalValue(s["rsrq"]), excellent: -10, good: -15, fair: -20))
                    }
                    InfoRow(label: "النطاق", value: lteEntries.isEmpty ? (lteBand.map { "B\($0)" } ?? "—") : lteEntries.map(\.label).joined(separator: " + "))
                    InfoRow(label: "التردد (EARFCN)", value: num(first(["earfcn", "ltedlfreq", "dlfrequency"])) ?? (lteEntries.isEmpty ? "—" : lteEntries.map(\.freq).joined(separator: " / ")))
                    InfoRow(label: "رقم الخلية (PCI)", value: s["pci"] ?? "—")
                    InfoRow(label: "رقم البرج (Cell ID)", value: s["cell_id"] ?? "—")
                    InfoRow(label: "عرض النطاق", value: first(["dlbandwidth"]) ?? (lteEntries.isEmpty ? "—" : lteEntries.map(\.bw).joined(separator: " + ")))
                    Button("اقفل 4G على هالخلية") { lockNR = false; showConfirm = true }
                        .buttonStyle(SecondaryGlassButtonStyle())
                        .disabled(lteBand == nil || s["pci"] == nil)
                }

                if hasNR {
                    GlassCard(title: "5G (NR)", icon: "5.circle.fill") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            SignalTile(title: "RSRP", raw: s["nrrsrp"], q: quality(signalValue(s["nrrsrp"]), excellent: -80, good: -90, fair: -100))
                            SignalTile(title: "SINR", raw: s["nrsinr"], q: quality(signalValue(s["nrsinr"]), excellent: 20, good: 13, fair: 0))
                            SignalTile(title: "RSRQ", raw: s["nrrsrq"], q: quality(signalValue(s["nrrsrq"]), excellent: -10, good: -15, fair: -20))
                        }
                        InfoRow(label: "النطاق", value: nrEntries.isEmpty ? (nrBand.map { "n\($0)" } ?? "—") : nrEntries.map(\.label).joined(separator: " + "))
                        InfoRow(label: "التردد (ARFCN)", value: nrEntries.isEmpty ? (num(first(["nrearfcn", "nrdlfreq", "nr_arfcn"])) ?? "—") : nrEntries.map(\.freq).joined(separator: " / "))
                        if nrEntries.count > 1 {
                            Text("تجميع 5G (NR-CA): \(nrEntries.count) ناقل على n\(nrBand ?? "")").font(.footnote).foregroundColor(Theme.green)
                        }
                        InfoRow(label: "رقم الخلية (PCI)", value: first(["nrpci", "nr_pci"]) ?? "—")
                        InfoRow(label: "عرض النطاق", value: nrEntries.isEmpty ? (first(["nrdlbandwidth"]) ?? "—") : nrEntries.map(\.bw).joined(separator: " + "))
                        Button("اقفل 5G على هالخلية") { lockNR = true; showConfirm = true }
                            .buttonStyle(SecondaryGlassButtonStyle())
                            .disabled(first(["nrpci", "nr_pci"]) == nil)
                    }
                }

                if !router.caCells.isEmpty {
                    GlassCard(title: "الباندات الإضافية (CA)", icon: "square.stack.3d.up.fill") {
                        ForEach(Array(router.caCells.enumerated()), id: \.offset) { _, c in
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(c.keys.sorted(), id: \.self) { k in
                                    InfoRow(label: k, value: c[k] ?? "")
                                }
                            }
                            .padding(10)
                            .glass(cornerRadius: 14)
                        }
                    }
                }

                if let st = router.lockStatus { Text(st).font(.footnote).foregroundColor(.white) }
                RawInfoCard()
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .task {
            if router.lockLTE == nil { await router.loadLockFreq() }
            while !Task.isCancelled {
                await router.refreshCellInfo()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .confirmationDialog("تقفل الراوتر على هالخلية؟", isPresented: $showConfirm, titleVisibility: .visible) {
            Button("اقفل") { Task { await lockCurrent() } }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("لو ضعفت إشارة هالبرج بينقطع النت. تقدر تفك القفل من \"وضع الشبكة والنطاقات\".")
        }
    }

    private func lockCurrent() async {
        guard let c = await router.currentCell(nr: lockNR), let b = Int(c.band.isEmpty ? (lockNR ? (nrBand ?? "") : (lteBand ?? "")) : c.band) else {
            router.lockStatus = "⚠️ ناقص بيانات البرج (النطاق أو التردد أو PCI)."
            return
        }
        let side = RouterController.LockSide(mode: "2", bands: [b], freq: c.freq, pci: c.pci)
        if lockNR { await router.applyLock(lte: router.lockLTE, nr: side) }
        else { await router.applyLock(lte: side, nr: router.lockNR) }
    }
}

// MARK: - تحليل نص الباندات

struct BandEntry {
    let bw: String
    let freq: String
    let band: String   // B1 أو N77
    var nr: Bool { band.uppercased().hasPrefix("N") }
    var number: String { String(band.filter(\.isNumber)) }
    var label: String { (nr ? "n" : "B") + number }

    static func parse(_ s: String) -> [BandEntry] {
        guard s.contains("@"), let re = try? NSRegularExpression(pattern: "([0-9.]+\\s*MHz)?@([0-9]+)\\(([BbNn]?[0-9]+)\\)") else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            var b = g(3).uppercased()
            if b.first?.isNumber == true { b = "B" + b }
            return BandEntry(bw: g(1).replacingOccurrences(of: " ", with: ""), freq: g(2), band: b)
        }
    }
}
