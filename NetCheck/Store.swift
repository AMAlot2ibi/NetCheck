import SwiftUI
import StoreKit

// MARK: - الشراء: تجربة 3 أيام + نسخة كاملة مدى الحياة (StoreKit 2)
//
// في App Store Connect لازم تسوي منتجين (Non-Consumable):
//   1) netcheck.trial3     السعر 0   الاسم: "3-day Trial"
//   2) netcheck.lifetime   السعر اللي تبيه   الاسم: "النسخة الكاملة مدى الحياة"

@MainActor
final class StoreManager: ObservableObject {
    static let trialID = "netcheck.trial3"
    static let fullID = "netcheck.lifetime"
    static let trialDays = 3

    enum Access: Equatable {
        case loading
        case full
        case trial(remaining: TimeInterval)
        case trialNotStarted
        case expired
    }

    @Published var products: [String: Product] = [:]
    @Published var purchased = false
    @Published var trialStart: Date?
    @Published var busy = false
    @Published var message: String?
    @Published var loaded = false
    private var updates: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        #if STORE
        Task { await load() }
        #else
        loaded = true
        purchased = true
        #endif
    }

    deinit { updates?.cancel() }

    var access: Access {
        #if STOREDEV
        if !loaded || products.isEmpty { return .full }   // نسخة اختبار خارج آب ستور
        #endif
        guard loaded else { return .loading }
        if purchased { return .full }
        guard let start = trialStart else { return .trialNotStarted }
        let left = start.addingTimeInterval(Double(Self.trialDays) * 86_400).timeIntervalSinceNow
        return left > 0 ? .trial(remaining: left) : .expired
    }

    /// كل المزايا مفتوحة (تجربة شغالة أو شراء)
    var unlocked: Bool {
        #if STORE
        switch access {
        case .full, .trial, .loading: return true
        default: return false
        }
        #else
        return true
        #endif
    }

    /// أفضل السيرفرات بعد الشراء بس
    var premium: Bool {
        #if STORE
        return access == .full && purchased
        #else
        return true
        #endif
    }

    func load() async {
        do {
            let list = try await Product.products(for: [Self.trialID, Self.fullID])
            products = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        } catch {
            message = "ما قدرت أجيب أسعار آب ستور. تأكد من النت."
        }
        await refresh()
        loaded = true
    }

    func refresh() async {
        var full = false
        var trial: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == Self.fullID { full = true }
            if t.productID == Self.trialID { trial = t.originalPurchaseDate }
        }
        // التجربة تبقى محسوبة حتى لو انحذفت من الصلاحيات (نبحث في السجل)
        if trial == nil {
            for await result in Transaction.all {
                if case .verified(let t) = result, t.productID == Self.trialID { trial = t.originalPurchaseDate; break }
            }
        }
        purchased = full
        trialStart = trial
    }

    func buy(_ id: String) async {
        guard let p = products[id] else { message = "المنتج مو متاح الحين."; return }
        busy = true
        defer { busy = false }
        do {
            switch try await p.purchase() {
            case .success(let v):
                if case .verified(let t) = v {
                    await t.finish()
                    await refresh()
                    message = id == Self.fullID ? "✅ شكرًا! انفتحت النسخة الكاملة مدى الحياة." : "✅ بدأت تجربتك المجانية \(Self.trialDays) أيام."
                } else {
                    message = "⚠️ ما قدرت أتحقق من الشراء."
                }
            case .pending: message = "الشراء ينتظر موافقة."
            case .userCancelled: break
            @unknown default: break
            }
        } catch {
            message = "⚠️ \(error.localizedDescription)"
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        try? await AppStore.sync()
        await refresh()
        message = purchased ? "✅ رجعت مشترياتك." : "ما لقيت شراء سابق على حسابك."
    }

    /// كود عرض من Apple (Offer Code) — هذا "كود التفعيل" المسموح
    func redeemCode() {
        if #available(iOS 16.0, *) {
            guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
            Task {
                try? await AppStore.presentOfferCodeRedeemSheet(in: scene)
                await refresh()
            }
        } else {
            SKPaymentQueue.default().presentCodeRedemptionSheet()
        }
    }

    func remainingText(_ t: TimeInterval) -> String {
        let h = Int(t / 3600)
        return h >= 24 ? "\(h / 24) يوم و \(h % 24) ساعة" : "\(h) ساعة"
    }
}

// MARK: - شاشة الشراء

struct PaywallView: View {
    @EnvironmentObject var store: StoreManager
    var compact = false

    private var fullPrice: String { store.products[StoreManager.fullID]?.displayPrice ?? "—" }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.open.fill")
                .font(.pulse(size: 44))
                .foregroundColor(Theme.mint)
            Text(store.access == .expired ? "انتهت التجربة المجانية" : "جرّب كل المزايا مجانًا")
                .font(.pulse(size: 24, weight: .bold)).foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 8) {
                feature("antenna.radiowaves.left.and.right", "إشارة الراوتر ودمج الترددات وقفل الأبراج")
                feature("gamecontroller.fill", "أدوات البلايستيشن: البورتات، IP ثابت، ثبات البنق")
                feature("location.north.line.fill", "توجيه الأنتينا وخريطة الأبراج")
                feature("globe", "أفضل DNS وتثبيته في الراوتر")
                feature("bolt.fill", "اختبار السرعة على أفضل السيرفرات")
            }
            .padding(14)
            .glass(cornerRadius: 18)

            if store.access == .trialNotStarted {
                Button {
                    Task { await store.buy(StoreManager.trialID) }
                } label: {
                    Text("ابدأ التجربة المجانية \(StoreManager.trialDays) أيام")
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(store.busy)
                Text("مجانًا \(StoreManager.trialDays) أيام بكل المزايا. بعدها تقفل المزايا المدفوعة (يبقى اختبار السرعة العادي مجاني) لين تشتري النسخة الكاملة \(fullPrice) مرة وحدة. ما فيه أي خصم تلقائي.")
                    .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText).multilineTextAlignment(.center)
            }

            Button {
                Task { await store.buy(StoreManager.fullID) }
            } label: {
                Text("النسخة الكاملة مدى الحياة • \(fullPrice)")
            }
            .buttonStyle(store.access == .trialNotStarted ? AnyButtonStyle(SecondaryGlassButtonStyle()) : AnyButtonStyle(PrimaryGlassButtonStyle()))
            .disabled(store.busy)

            HStack(spacing: 10) {
                Button("عندي كود") { store.redeemCode() }
                    .buttonStyle(SecondaryGlassButtonStyle())
                Button("استرجاع الشراء") { Task { await store.restore() } }
                    .buttonStyle(SecondaryGlassButtonStyle())
            }
            if store.busy { ProgressView().tint(Theme.text) }
            if let m = store.message { Text(m).font(.pulse(size: 13)).foregroundColor(Theme.text).multilineTextAlignment(.center) }
            HStack(spacing: 14) {
                Link("سياسة الخصوصية", destination: Legal.privacyURL)
                Link("شروط الاستخدام", destination: Legal.termsURL)
            }
            .font(.pulse(size: 13))
            .foregroundColor(Theme.cyan)
        }
        .padding(20)
        .frame(maxWidth: 520)
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundColor(Theme.cyan).frame(width: 24)
            Text(text).font(.pulse(size: 14)).foregroundColor(Theme.text)
            Spacer(minLength: 0)
        }
    }
}

struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ s: S) { make = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

/// يقفل الشاشة لو التجربة خلصت وما فيه شراء
struct LockedGate<Content: View>: View {
    @EnvironmentObject var store: StoreManager
    @ViewBuilder var content: Content

    var body: some View {
        if store.unlocked {
            content
        } else {
            ScrollView { PaywallView().frame(maxWidth: .infinity) }
        }
    }
}

/// شريط صغير يبين كم باقي من التجربة
struct TrialBanner: View {
    @EnvironmentObject var store: StoreManager
    @State private var show = false

    var body: some View {
        #if STORE
        if case .trial(let left) = store.access {
            Button { show = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                    Text("باقي من التجربة: \(store.remainingText(left))")
                    Spacer()
                    Text("اشترِ").fontWeight(.bold)
                }
                .font(.pulse(size: 12, weight: .semibold))
                .foregroundColor(Theme.text)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glassCapsule()
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $show) {
                ZStack { GlassBackground(); ScrollView { PaywallView() } }
                    .environmentObject(store)
                    .preferredColorScheme(.dark)
                    .environment(\.layoutDirection, .rightToLeft)
            }
        }
        #endif
    }
}

enum Legal {
    static let privacyURL = URL(string: "https://amalot2ibi.github.io/NetCheck/privacy.html")!
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let supportURL = URL(string: "https://amalot2ibi.github.io/NetCheck/support.html")!
}

/// سيرفرات LibreSpeed الخاصة فيك (بعد الشراء). حط عناوينها هنا لما تشغّلها.
enum PremiumServers {
    static let list: [(name: String, base: String)] = [
        // ("الرياض", "https://riyadh.example.com"),
        // ("جدة", "https://jeddah.example.com"),
    ]

    static var servers: [SpeedServer] {
        list.compactMap { s in
            guard let ping = URL(string: s.base + "/backend/empty.php"),
                  let down = URL(string: s.base + "/backend/garbage.php?ckSize=100"),
                  let up = URL(string: s.base + "/backend/empty.php") else { return nil }
            return SpeedServer(label: "NetCheck • \(s.name)", pingURL: ping, downloadURL: down, uploadURL: up)
        }
    }
}
