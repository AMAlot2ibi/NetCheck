import SwiftUI
import UIKit

// MARK: - بيانات الراوتر (IP + الباسورد) والدخول التلقائي

struct RouterCredentialsCard: View {
    @EnvironmentObject var router: RouterController
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"
    @AppStorage("routerUser") private var routerUser = "admin"
    @State private var password = ""
    @State private var expanded = false
    @State private var message: String?
    @State private var working = false

    var body: some View {
        GlassCard {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: "key.fill").foregroundColor(Theme.cyan)
                    Text("بيانات الراوتر").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    if router.hasSavedPassword {
                        Text("محفوظ").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.green)
                    }
                    Image(systemName: "chevron.down").rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .foregroundColor(.white)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                FieldLabel("IP الراوتر")
                GlassField(placeholder: "192.168.8.1", text: $routerIP)
                FieldLabel("اسم المستخدم (غالبًا admin)")
                GlassField(placeholder: "admin", text: $routerUser, keyboard: .asciiCapable)
                FieldLabel("الباسورد")
                GlassSecureField(placeholder: router.hasSavedPassword ? "•••••• محفوظ" : "باسورد صفحة الراوتر", text: $password)

                HStack(spacing: 8) {
                    Button {
                        save()
                    } label: {
                        HStack(spacing: 6) {
                            if working { ProgressView().tint(Theme.base) }
                            Text("احفظ وادخل")
                        }
                    }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    .disabled(working)
                    if router.hasSavedPassword {
                        Button("امسح الباسورد") { router.forgetPassword(); message = "انمسح الباسورد." }
                            .buttonStyle(SecondaryGlassButtonStyle())
                    }
                }
                if let message {
                    Text(message).font(.footnote).foregroundColor(.white)
                }
                Text("الباسورد ينحفظ في Keychain داخل جوالك بس، والتطبيق يستخدمه يسجل دخول تلقائي ويثبت الإعدادات بدون ما تفتح الصفحة.")
                    .font(.footnote).foregroundColor(Theme.secondaryText)
            }
        }
    }

    private var isOpen: Bool { expanded || !router.hasSavedPassword }

    private func save() {
        hideKeyboard()
        router.saveCredentials(ip: routerIP, user: routerUser, password: password)
        password = ""
        working = true
        message = "جاري تسجيل الدخول..."
        Task {
            router.open(ip: router.routerIP)
            let ok = await router.ensureLoggedIn()
            working = false
            message = ok ? "✅ تم تسجيل الدخول." : "⚠️ ما قدرت أسجل دخول تلقائي. تأكد من الباسورد، أو سجّل من الصفحة تحت."
            if ok { withAnimation { expanded = false } }
        }
    }
}

// MARK: - DMZ: اختر جهاز من الأجهزة المتصلة بالراوتر

struct DMZCard: View {
    @EnvironmentObject var router: RouterController
    @AppStorage("psIP") private var psIP = ""
    @State private var selected = ""

    private var dmzOn: Bool { router.dmz["DmzStatus"] == "1" }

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

            ForEach(router.devices) { d in
                Button {
                    selected = d.ip
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selected == d.ip ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(selected == d.ip ? Theme.cyan : Theme.secondaryText)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.name.isEmpty ? "جهاز بدون اسم" : d.name)
                                .font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                            Text(d.ip).font(.system(size: 12, design: .monospaced)).foregroundColor(Theme.secondaryText)
                        }
                        Spacer()
                        if d.ip == psIP { Image(systemName: "gamecontroller.fill").foregroundColor(Theme.cyan) }
                        if dmzOn && router.dmz["DmzIPAddress"] == d.ip {
                            Text("DMZ").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.green)
                        }
                    }
                    .padding(10)
                    .glass(cornerRadius: 14, highlighted: selected == d.ip)
                }
                .buttonStyle(.plain)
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
        .task {
            if router.devices.isEmpty && router.hasSavedPassword { await router.loadDevices() }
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
    @AppStorage("psIP") private var psIP = ""

    private var upnpOn: Bool { router.upnp["UpnpStatus"] == "1" }

    var body: some View {
        GlassCard(title: "البورتات للبلايستيشن", icon: "door.left.hand.open") {
            FieldLabel("IP البلايستيشن")
            GlassField(placeholder: "192.168.8.20", text: $psIP)
            Button("افتح بورتات PSN") {
                hideKeyboard()
                Task { await router.openPSNPorts(ip: psIP) }
            }
            .buttonStyle(PrimaryGlassButtonStyle())
            .disabled(psIP.isEmpty)
            HStack(spacing: 8) {
                Button(upnpOn ? "قفل UPnP" : "فعّل UPnP") {
                    Task { await router.setUPnP(enabled: !upnpOn) }
                }
                .buttonStyle(SecondaryGlassButtonStyle())
                Button("احذف بورتات التطبيق") { Task { await router.removeNetCheckPorts() } }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
            Text("UPnP: \(router.upnp.isEmpty ? "—" : (upnpOn ? "مفعّل" : "مقفل"))")
                .font(.system(size: 13)).foregroundColor(Theme.secondaryText)
            if let s = router.portsStatus {
                Text(s).font(.footnote).foregroundColor(.white)
            }
            if !router.forwards.isEmpty {
                Text("البورتات المفتوحة في الراوتر").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                ForEach(router.forwards) { f in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(f.proto) \(f.wan) → \(f.ip):\(f.lan)")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundColor(f.enabled ? .white : Theme.secondaryText)
                            .environment(\.layoutDirection, .leftToRight)
                        if !f.name.isEmpty {
                            Text(f.name).font(.system(size: 11)).foregroundColor(Theme.secondaryText)
                        }
                    }
                }
            }
            Text("يفتح TCP 3478-3480 و UDP 3478-3479 للبلايستيشن. إذا ما تحسن نوع NAT جرّب DMZ.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
        }
        .task { await router.loadPorts() }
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
