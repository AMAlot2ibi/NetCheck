import SwiftUI
import WebKit
import UIKit
import Security
import CryptoKit
import CommonCrypto

/// يفتح صفحة الراوتر داخل التطبيق، وبعد ما تسجل دخول يقدر يثبت الـ DNS
@MainActor
final class RouterController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    @Published var selectedTab = UserDefaults.standard.integer(forKey: "lastTab") {
        didSet { UserDefaults.standard.set(selectedTab, forKey: "lastTab") }
    }
    @Published var connected = false
    @Published var detected: DetectedRouter?
    @Published var detecting = false
    @Published var connectStep: String?
    @Published var loginError: String?
    @Published var status: String?
    @Published var isBusy = false
    @Published var isLoading = false
    @Published var fullScreen = false
    /// صفحة الراوتر ما تنفتح إلا إذا طلبها المستخدم (اتصال، أو أمر يحتاج الراوتر)
    @Published var pageOpened = false
    private var autoLoginAllowed = false

    let webView: WKWebView

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        // نسخة الكمبيوتر من صفحة الراوتر (الجوال يحولك لإعلان تطبيق هواوي)
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        let hook = WKUserScript(source: Self.netLogHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        cfg.userContentController.addUserScript(hook)
        // تكبير وتصغير بحرية حتى لو الصفحة تمنعه
        cfg.ignoresViewportScaleLimits = true
        cfg.userContentController.addUserScript(WKUserScript(source: Self.fitPageJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let proxy = WeakScriptHandler()
        cfg.userContentController.add(proxy, name: "netlog")
        cfg.userContentController.add(proxy, name: "r1ping")
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        proxy.target = self
    }

    /// صفحات مثل الـ R1 أعرض من الشاشة وتنقص من اليمين: نخلي الصفحة كاملة تبان وتقدر تكبّر
    static let fitPageJS = """
    (function () {
      function fit() {
        var w = Math.max(document.documentElement.scrollWidth, document.body ? document.body.scrollWidth : 0);
        if (w <= window.innerWidth + 8) return;
        var m = document.querySelector('meta[name="viewport"]');
        if (!m) { m = document.createElement('meta'); m.name = 'viewport'; document.head.appendChild(m); }
        m.content = 'width=' + Math.min(Math.max(w, 1000), 1600) + ', minimum-scale=0.2, maximum-scale=5, user-scalable=yes';
      }
      fit(); setTimeout(fit, 800); setTimeout(fit, 2500);
    })();
    """

    // MARK: سجل الأوامر (عشان نعرف أوامر صفحة الراوتر، مثل Geo-Filter في NetDuma)

    @Published var recording = false
    @Published var netLog: [String] = []

    /// رسائل البنق المباشر من الـ R1 (منفذ 8082) تجي هنا
    var onR1Ping: ((String) -> Void)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "r1ping" {
            if let s = message.body as? String { onR1Ping?(s) }
            return
        }
        // نحفظ "كلمة التعريف" اللي تستخدمها صفحة الـ R1 لاتصال البنق (8082)
        if let text = message.body as? String, text.contains("\"ws-open\""), text.contains(":8082"),
           let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            UserDefaults.standard.set(obj["proto"] as? String ?? "", forKey: "r1WSProto")
        }
        guard recording, let text = message.body as? String else { return }
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        netLog.append("[\(time)] \(text)")
        if netLog.count > 1500 { netLog.removeFirst(netLog.count - 1500) }
    }

    func open(ip: String) {
        let clean = ip.trimmingCharacters(in: .whitespaces)
        let urlString = clean.hasPrefix("http") ? clean : "http://\(clean)/"
        guard let url = URL(string: urlString) else { return }
        status = nil
        autoLoginAttemptsThisLoad = 0
        pageOpened = true
        webView.load(URLRequest(url: url))
    }

    /// تثبيت DNS في راوترات هواوي (HiLink: 192.168.8.1) عن طريق نفس جلسة الدخول
    func applyDNS(primary: String, secondary: String) async {
        isBusy = true
        defer { isBusy = false }
        status = "جاري التثبيت..."

        let result = await updateFields("/api/dhcp/settings",
                                        ["DnsStatus": "0", "PrimaryDns": primary, "SecondaryDns": secondary])
        switch result {
        case "OK":
            status = "✅ تم تثبيت DNS في الراوتر: \(primary) \(secondary)\nأعد اتصال البلايستيشن بالشبكة (أو أطفئه وشغّله) عشان ياخذ الـ DNS الجديد."
            await loadCurrentDNS()
        case "ERR_LOGIN", _ where result.hasPrefix("ERR_READ"):
            status = hasSavedPassword
                ? "⚠️ ما قدرت أسجل دخول بالباسورد المحفوظ. تأكد منه في تبويب الراوتر."
                : "⚠️ احفظ باسورد الراوتر في تبويب الراوتر، وبعدها أثبّت لك تلقائي."
        case "ERR_NOAPI":
            UIPasteboard.general.string = "\(primary)\n\(secondary)"
            status = "⚠️ راوترك ما يدعم التثبيت التلقائي. نسخت لك العناوين: افتح من الصفحة تحت الإعدادات ← LAN/DHCP ← DNS والصقها."
        default:
            UIPasteboard.general.string = "\(primary)\n\(secondary)"
            status = "⚠️ الراوتر رفض التغيير (\(result)). نسخت لك العناوين، ثبّتها يدويًا من الصفحة تحت."
        }
    }

    func runJS(_ body: String, args: [String: Any]) async -> String {
        await withCheckedContinuation { cont in
            webView.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
                switch result {
                case .success(let value): cont.resume(returning: (value as? String) ?? "ERR_UNKNOWN")
                case .failure(let error): cont.resume(returning: "ERR_JS: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: إعدادات متقدمة (هواوي HiLink)

    @Published var signal: [String: String] = [:]
    @Published var deviceInfo: [String: String] = [:]
    @Published var netMode: [String: String] = [:]
    @Published var operatorName: String?
    @Published var advancedError: String?
    @Published var advancedStatus: String?

    enum APIResult { case ok([String: String]), loginRequired, unsupported(String) }

    func apiGet(_ path: String) async -> APIResult {
        await ensurePageLoaded()
        let first = await rawGet(path)
        if case .loginRequired = first, await ensureLoggedIn() { return await rawGet(path) }
        return first
    }

    private func rawGet(_ path: String) async -> APIResult {
        let text = await runJS(Self.apiGetJS, args: ["PATH": path])
        if text.hasPrefix("ERR_") { return .unsupported(text) }
        let dict = FlatXMLParser.parse(Data(text.utf8))
        if text.contains("<error>") {
            let code = dict["code"] ?? ""
            return ["100003", "125002", "125003", "108003"].contains(code) ? .loginRequired : .unsupported("خطأ \(code)")
        }
        if !text.contains("<response>") { return .unsupported("رد غير مفهوم") }
        return .ok(dict)
    }

    /// يقرأ الإعداد، يغيّر الحقول المطلوبة، ويرسله للراوتر
    func updateFields(_ path: String, _ fields: [String: String]) async -> String {
        await withSession { await self.runJS(Self.tokenJS + Self.updateJS, args: ["PATH": path, "FIELDS": fields]) }
    }

    func postRaw(_ path: String, body: String) async -> String {
        await withSession { await self.runJS(Self.tokenJS + Self.postJS, args: ["PATH": path, "BODY": body]) }
    }

    /// يتأكد إن صفحة الراوتر مفتوحة، ولو انتهت الجلسة يسجل دخول تلقائي ويعيد المحاولة
    func withSession(_ op: () async -> String) async -> String {
        await ensurePageLoaded()
        let r = await op()
        if r == "ERR_LOGIN" || r.hasPrefix("ERR_READ"), await ensureLoggedIn() { return await op() }
        return r
    }

    // MARK: بيانات الدخول والدخول التلقائي

    @Published var hasSavedPassword = Keychain.get("routerPassword") != nil

    enum RouterProfile: String, CaseIterable, Identifiable {
        case huawei, netdumaR1, netdumaR23, fiber
        var id: String { rawValue }
        var title: String {
            switch self {
            case .huawei: return "هواوي 5G"
            case .netdumaR1: return "NetDuma R1"
            case .netdumaR23: return "R2/R3"
            case .fiber: return "ألياف/أخرى"
            }
        }
        var defaultIP: String {
            switch self {
            case .huawei: return "192.168.8.1"
            case .netdumaR1: return "192.168.88.1"
            case .netdumaR23: return "192.168.77.1"
            case .fiber: return "192.168.100.1"
            }
        }
        var defaultUser: String {
            switch self {
            case .huawei: return "admin"
            case .netdumaR1: return "Netduma R1"
            case .netdumaR23: return "admin"
            case .fiber: return ""
            }
        }
    }

    @Published var profile = RouterProfile(rawValue: UserDefaults.standard.string(forKey: "routerProfile") ?? "") ?? .huawei

    /// يرجّع بيانات الجهاز المحفوظة (IP واسم المستخدم والباسورد) ويفتح صفحته
    func switchProfile(_ p: RouterProfile) {
        profile = p
        let d = UserDefaults.standard
        d.set(p.rawValue, forKey: "routerProfile")
        d.set(d.string(forKey: "profile.\(p.rawValue).ip") ?? p.defaultIP, forKey: "routerIP")
        d.set(d.string(forKey: "profile.\(p.rawValue).user") ?? p.defaultUser, forKey: "routerUser")
        Keychain.set(Keychain.get("routerPassword.\(p.rawValue)") ?? "", for: "routerPassword")
        hasSavedPassword = Keychain.get("routerPassword") != nil
        netMode = [:]; signal = [:]; devices = []; forwards = []; dmz = [:]; upnp = [:]; currentDNS = [:]
        // ما نتصل: نقفل الصفحة القديمة بس، والاتصال لما تضغط "اتصال"
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        pageOpened = false
        autoLoginAllowed = false
        connected = false
    }

    /// زر "اتصال": يفتح صفحة الراوتر ويسجل دخول بالباسورد المحفوظ
    func connect() async -> Bool {
        autoLoginAllowed = true
        loginError = nil
        connectStep = "أفتح الراوتر..."
        defer { connectStep = nil }
        if !pageIsRouter() { open(ip: routerIP) }
        // راوتر بدون باسورد (مثل NetDuma R1): نفتح الصفحة ونعتبره متصل
        if Keychain.get("routerPassword")?.isEmpty ?? true {
            await ensurePageLoaded()
            connected = pageIsRouter()
            return connected
        }
        if profile == .fiber || profile == .netdumaR23 {
            await ensurePageLoaded()
            if let pw = Keychain.get("routerPassword"), !pw.isEmpty {
                connectStep = "أعبّي الباسورد..."
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                _ = await runJS(Self.autoLoginJS, args: ["U": routerUser, "P": pw])
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            connected = pageIsRouter()
            return connected
        }
        connected = await ensureLoggedIn()
        return connected
    }

    // MARK: التعرف التلقائي على الراوتر

    enum RouterKind: String { case cpe, hilink, netduma, fiber, unknown }

    struct DetectedRouter: Equatable {
        var ip: String
        var kind: RouterKind
        var name: String
        var kindTitle: String {
            switch kind {
            case .cpe: return "راوتر 5G/4G"
            case .hilink: return "راوتر هواوي"
            case .netduma: return "NetDuma"
            case .fiber: return "مودم ألياف"
            case .unknown: return "راوتر"
            }
        }
    }

    /// يحدد وش المزايا اللي تشتغل مع الراوتر الحالي
    var kind: RouterKind {
        if let d = detected, d.ip == routerIP { return d.kind }
        switch profile {
        case .huawei: return .cpe
        case .netdumaR1, .netdumaR23: return .netduma
        case .fiber: return .fiber
        }
    }
    var supportsCellular: Bool { kind == .cpe }
    var supportsHiLink: Bool { kind == .cpe || kind == .hilink }

    var routerIP: String {
        let v = UserDefaults.standard.string(forKey: "routerIP") ?? ""
        return v.isEmpty ? "192.168.8.1" : v
    }
    var routerUser: String { UserDefaults.standard.string(forKey: "routerUser") ?? "admin" }
    private var autoLoginAttemptsThisLoad = 0

    func saveCredentials(ip: String, user: String, password: String) {
        let d = UserDefaults.standard
        d.set(ip, forKey: "routerIP")
        d.set(user, forKey: "routerUser")
        d.set(ip, forKey: "profile.\(profile.rawValue).ip")
        d.set(user, forKey: "profile.\(profile.rawValue).user")
        if !password.isEmpty {
            Keychain.set(password, for: "routerPassword")
            Keychain.set(password, for: "routerPassword.\(profile.rawValue)")
        }
        hasSavedPassword = Keychain.get("routerPassword") != nil
    }

    func forgetPassword() {
        Keychain.set("", for: "routerPassword")
        Keychain.set("", for: "routerPassword.\(profile.rawValue)")
        hasSavedPassword = false
    }

    private func pageIsRouter() -> Bool {
        guard let host = webView.url?.host else { return false }
        return routerIP.contains(host)
    }

    func ensurePageLoaded() async {
        if !pageIsRouter() { open(ip: routerIP) }
        // ننتظر لين يجهز هيكل الصفحة بس (ما ننتظر كل الصور والملفات) — حد أقصى 12 ثانية
        for i in 0..<80 {
            if pageIsRouter() {
                if !webView.isLoading { break }
                if i % 2 == 1 {
                    let st = await runJS("return document.readyState;", args: [:])
                    if st == "interactive" || st == "complete" { break }
                }
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    func isLoggedIn() async -> Bool {
        if case .ok(let d) = await rawGet("/api/user/state-login"), let state = d["State"] { return state == "0" }
        if case .ok = await rawGet("/api/device/information") { return true }
        return false
    }

    func ensureLoggedIn() async -> Bool {
        autoLoginAllowed = true
        await ensurePageLoaded()
        if await isLoggedIn() { return true }
        guard let pw = Keychain.get("routerPassword"), !pw.isEmpty else { return false }
        // الطريقة السريعة: نفس دخول صفحة هواوي/ZOWEE (challenge_login + authentication_login)
        let d = UserDefaults.standard
        var scramRejected: String?
        if profile == .huawei && !d.bool(forKey: "scramDisabled") {
            connectStep = "أسجل دخول..."
            switch await scramLogin(user: routerUser, password: pw) {
            case .ok:
                if await isLoggedIn() { return true }
            case .wrongPassword(let code):
                if code == "108003" {   // الحساب مقفول مؤقتًا
                    loginError = "⚠️ الراوتر قفل الدخول مؤقتًا من كثر المحاولات. انتظر شوي وجرب."
                    return false
                }
                scramRejected = code
            case .unsupported:
                break
            }
        }
        // دخول من صفحة الراوتر نفسها (محاولة وحدة بس لو السريعة انرفضت، عشان ما ينقفل الحساب)
        connectStep = "أسجل دخول من الصفحة..."
        let maxClicks = scramRejected == nil ? 3 : 1
        var clicks = 0
        for _ in 0..<6 where clicks < maxClicks {
            let r = await runJS(Self.autoLoginJS, args: ["U": routerUser, "P": pw])
            if r == "CLICKED" || r == "ENTER" {
                clicks += 1
                for _ in 0..<8 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if await isLoggedIn() {
                        // الصفحة نجحت والسريعة انرفضت = طريقتنا ما تناسب هالإصدار، نوقفها
                        if scramRejected != nil { d.set(true, forKey: "scramDisabled") }
                        return true
                    }
                }
            } else {
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
        if await isLoggedIn() { return true }
        if let code = scramRejected {
            loginError = "⚠️ الباسورد غلط (\(code)). وقفت عشان الراوتر ما يقفل الحساب. صحّح الباسورد واضغط حفظ."
        }
        return false
    }

    // MARK: دخول SCRAM (نفس طريقة صفحة الراوتر)

    enum ScramResult { case ok, wrongPassword(String), unsupported }

    static let scramChallengeJS = """
    const parse = (t) => new DOMParser().parseFromString(t, 'text/xml');
    const get = async (u) => (await fetch(u, { credentials: 'include', cache: 'no-store' })).text();
    let tok = '';
    try { tok = (parse(await get('/api/webserver/token')).querySelector('token')?.textContent || '').slice(-32); } catch (e) {}
    if (!tok) { try { tok = parse(await get('/api/webserver/SesTokInfo')).querySelector('TokInfo')?.textContent || ''; } catch (e) {} }
    try {
      const r = await fetch('/api/user/challenge_login', { method: 'POST', credentials: 'include',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': tok },
        body: '<?xml version="1.0" encoding="UTF-8"?><request><username>' + U + '</username><firstnonce>' + NONCE + '</firstnonce><mode>1</mode></request>' });
      const d = parse(await r.text());
      const code = d.querySelector('error code')?.textContent;
      if (code) return JSON.stringify({ error: code });
      const g = (n) => d.querySelector(n)?.textContent || '';
      const t2 = (r.headers.get('__RequestVerificationToken') || '').split('#')[0];
      return JSON.stringify({ salt: g('salt'), iterations: g('iterations'), servernonce: g('servernonce'), token: t2 || tok });
    } catch (e) { return JSON.stringify({ error: 'js' }); }
    """

    static let scramFinalJS = """
    try {
      const r = await fetch('/api/user/authentication_login', { method: 'POST', credentials: 'include',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': TOK },
        body: '<?xml version="1.0" encoding="UTF-8"?><request><clientproof>' + PROOF + '</clientproof><finalnonce>' + FINAL + '</finalnonce></request>' });
      const t = await r.text();
      if (t.includes('<error>')) return 'ERR ' + (new DOMParser().parseFromString(t, 'text/xml').querySelector('error code')?.textContent || '');
      return 'OK';
    } catch (e) { return 'ERR js'; }
    """

    func scramLogin(user: String, password: String) async -> ScramResult {
        var nonceBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &nonceBytes)
        let nonce = nonceBytes.map { String(format: "%02x", $0) }.joined()
        let safeUser = user.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        let json = await runJS(Self.scramChallengeJS, args: ["U": safeUser, "NONCE": nonce])
        guard let data = json.data(using: .utf8), let d = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return .unsupported }
        if let e = d["error"] {
            // 108006/108007 باسورد غلط، 108003 الحساب مقفول مؤقتًا
            return ["108006", "108007", "108003", "108010"].contains(e) ? .wrongPassword(e) : .unsupported
        }
        guard let salt = d["salt"], let iter = Int(d["iterations"] ?? ""), let server = d["servernonce"], !salt.isEmpty, !server.isEmpty,
              let proof = Self.scramProof(password: password, saltHex: salt, iterations: iter, first: nonce, final: server) else { return .unsupported }
        let r = await runJS(Self.scramFinalJS, args: ["PROOF": proof, "FINAL": server, "TOK": d["token"] ?? ""])
        if r == "OK" { return .ok }
        let code = r.replacingOccurrences(of: "ERR ", with: "")
        return ["108006", "108007", "108003", "108010"].contains(code) ? .wrongPassword(code) : .unsupported
    }

    static func scramProof(password: String, saltHex: String, iterations: Int, first: String, final: String) -> String? {
        var salt = [UInt8]()
        var idx = saltHex.startIndex
        while idx < saltHex.endIndex {
            let next = saltHex.index(idx, offsetBy: 2, limitedBy: saltHex.endIndex) ?? saltHex.endIndex
            guard let b = UInt8(saltHex[idx..<next], radix: 16) else { return nil }
            salt.append(b); idx = next
        }
        let pw = Array(password.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let st = pw.withUnsafeBufferPointer { pp in
            pp.baseAddress!.withMemoryRebound(to: Int8.self, capacity: pw.count) { cp in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), cp, pw.count, salt, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &derived, 32)
            }
        }
        guard st == kCCSuccess else { return nil }
        let clientKey = Data(HMAC<SHA256>.authenticationCode(for: Data(derived), using: SymmetricKey(data: Data("Client Key".utf8))))
        let storedKey = Data(SHA256.hash(data: clientKey))
        let auth = first + "," + final + "," + final
        let sig = Data(HMAC<SHA256>.authenticationCode(for: storedKey, using: SymmetricKey(data: Data(auth.utf8))))
        return zip(clientKey, sig).map { String(format: "%02x", $0 ^ $1) }.joined()
    }

    private func autoFillAfterLoad() async {
        guard autoLoginAllowed, autoLoginAttemptsThisLoad < 2, let pw = Keychain.get("routerPassword"), !pw.isEmpty else { return }
        autoLoginAttemptsThisLoad += 1
        try? await Task.sleep(nanoseconds: 800_000_000)
        if await isLoggedIn() { return }
        _ = await runJS(Self.autoLoginJS, args: ["U": routerUser, "P": pw])
    }

    private func handle(_ r: APIResult, assign: ([String: String]) -> Void) -> Bool {
        switch r {
        case .ok(let d): assign(d); return true
        case .loginRequired: advancedError = "ما قدرت أسجل دخول. احفظ باسورد الراوتر في تبويب الراوتر (خانة بيانات الراوتر)."; return false
        case .unsupported(let m): advancedError = "راوترك ما يدعم هالخاصية (\(m))."; return false
        }
    }

    func refreshSignal() async {
        let r = await apiGet("/api/device/signal")
        if handle(r, assign: { signal = $0 }) { advancedError = nil }
    }

    func loadAdvanced() async {
        advancedError = nil
        await refreshSignal()
        guard advancedError == nil else { return }
        _ = handle(await apiGet("/api/device/information")) { deviceInfo = $0 }
        _ = handle(await apiGet("/api/net/net-mode")) { netMode = $0 }
        if case .ok(let plmn) = await apiGet("/api/net/current-plmn") {
            operatorName = plmn["FullName"] ?? plmn["ShortName"]
            plmnNumeric = plmn["Numeric"]
        }
    }

    @Published var plmnNumeric: String?
    @Published var neighborCells: [[String: String]] = []

    func loadPLMN() async {
        if case .ok(let plmn) = await apiGet("/api/net/current-plmn") {
            operatorName = plmn["FullName"] ?? plmn["ShortName"]
            plmnNumeric = plmn["Numeric"]
        }
    }

    static let neighborJS = """
    try {
      const out = [];
      for (const path of ['/api/net/neighbor-cell-info', '/api/device/neighbor-cell', '/api/net/ncell-info', '/api/net/cell-info']) {
        try {
          const r = await fetch(path, { credentials: 'include', cache: 'no-store' });
          const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
          if (doc.querySelector('error') || !doc.querySelector('response')) continue;
          Array.from(doc.querySelectorAll('response *')).forEach(el => {
            const kids = Array.from(el.children);
            if (kids.length >= 2 && kids.every(k => k.children.length === 0) && kids.some(k => /pci/i.test(k.tagName))) {
              const o = {}; kids.forEach(k => o[k.tagName.toLowerCase()] = (k.textContent || '').trim());
              out.push(o);
            }
          });
          if (out.length) break;
        } catch (e) {}
      }
      return JSON.stringify(out);
    } catch (e) { return '[]'; }
    """

    // قراءات إضافية من كل الواجهات المعروفة (CQI و MCS و BLER و TAC ...)
    @Published var cellExtra: [String: String] = [:]
    @Published var probeReport = ""

    static let probePaths = ["/api/device/signal", "/api/net/signal-para", "/api/net/cell-info", "/api/net/serving-cell",
                             "/api/net/nr-cell-info", "/api/net/ca-info", "/api/device/seccellinfo", "/api/monitoring/status",
                             "/api/net/current-plmn", "/api/net/net-mode", "/api/net/neighbor-cell-info", "/api/net/ncell-info",
                             "/api/net/cell-scan", "/api/net/lock-freq", "/api/net/nr-signal", "/api/device/nr-signal"]

    static let probeJS = """
    const out = {};
    for (const path of PATHS) {
      try {
        const r = await fetch(path, { credentials: 'include', cache: 'no-store' });
        const t = await r.text();
        const doc = new DOMParser().parseFromString(t, 'text/xml');
        if (!doc.querySelector('response') || doc.querySelector('error')) continue;
        const o = {};
        Array.from(doc.querySelectorAll('response *')).forEach(el => {
          if (el.children.length === 0) {
            let k = el.tagName.toLowerCase(), i = 2;
            while (o[k] !== undefined) { k = el.tagName.toLowerCase() + '#' + i; i++; }
            o[k] = (el.textContent || '').trim();
          }
        });
        out[path] = o;
      } catch (e) {}
    }
    return JSON.stringify(out);
    """

    func probeCellInfo() async {
        let json = await runJS(Self.probeJS, args: ["PATHS": Self.probePaths])
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [String: String]] else { return }
        var merged: [String: String] = [:]
        var report = ""
        for path in Self.probePaths {
            guard let d = obj[path] else { continue }
            report += "[\(path)]\n"
            for k in d.keys.sorted() {
                report += "\(k)=\(d[k] ?? "")\n"
                if merged[k] == nil, let v = d[k], !v.isEmpty { merged[k] = v }
            }
            report += "\n"
        }
        cellExtra = merged
        probeReport = report
    }

    func refreshNeighbors() async {
        let json = await runJS(Self.neighborJS, args: [:])
        if let data = json.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            neighborCells = arr
        }
    }

    private func describe(_ result: String, success: String) -> String {
        switch result {
        case "OK": return success
        case "ERR_LOGIN": return "⚠️ ما قدرت أسجل دخول. احفظ باسورد الراوتر الصحيح في تبويب الراوتر."
        case "ERR_NOAPI": return "⚠️ راوترك ما يدعم هالخاصية."
        default: return "⚠️ الراوتر رفض التغيير (\(result))."
        }
    }

    func setNetworkMode(_ mode: String) async {
        advancedStatus = "جاري التغيير..."
        let r = await updateFields("/api/net/net-mode", ["NetworkMode": mode])
        advancedStatus = describe(r, success: "✅ تم تغيير وضع الشبكة. ممكن ينقطع النت ثواني.")
        _ = handle(await apiGet("/api/net/net-mode")) { netMode = $0 }
    }

    func setLTEBands(_ bands: Set<Int>) async {
        let mask: String
        if bands.isEmpty || bands == Set(RouterBands.common) {
            mask = RouterBands.allMask
        } else {
            let value = bands.reduce(UInt64(0)) { $0 | (UInt64(1) << UInt64($1 - 1)) }
            mask = String(value, radix: 16, uppercase: true)
        }
        advancedStatus = "جاري تثبيت الباند..."
        let r = await updateFields("/api/net/net-mode", ["LTEBand": mask])
        advancedStatus = describe(r, success: "✅ تم. إذا انقطع النت ارجع اختر \"الكل\".")
        _ = handle(await apiGet("/api/net/net-mode")) { netMode = $0 }
    }

    func rebootRouter() async {
        let r = await postRaw("/api/device/control", body: "<?xml version=\"1.0\" encoding=\"UTF-8\"?><request><Control>1</Control></request>")
        advancedStatus = describe(r, success: "✅ الراوتر يعيد التشغيل الحين (حوالي دقيقتين).")
    }

    // MARK: البورتات و DMZ و UPnP

    struct Forward: Identifiable, Hashable {
        let id = UUID()
        let name: String
        let proto: String
        let wan: String
        let lan: String
        let ip: String
        let enabled: Bool
        var kind = "vs"        // vs = تحويل المنافذ، sa = تطبيقات خاصة، r1
        var index = 0          // ترتيبه في قائمة الراوتر
        var kindTitle: String { kind == "sa" ? "تطبيق خاص" : (kind == "r1" ? "R1" : "تحويل منافذ") }
    }

    @Published var forwards: [Forward] = []
    @Published var dmz: [String: String] = [:]
    @Published var upnp: [String: String] = [:]
    @Published var portsStatus: String?

    func loadPorts() async {
        let json = await withSession { await self.runJS(Self.listForwardsJS, args: [:]) }
        if let data = json.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            forwards = arr.enumerated().map { (i, d) -> Forward in
                let proto: String
                switch d["VirtualServerProtocol"] ?? "" {
                case "6": proto = "TCP"
                case "17": proto = "UDP"
                case "0": proto = "TCP+UDP"
                default: proto = d["VirtualServerProtocol"] ?? "?"
                }
                let wanEnd = d["VirtualServerWanEndPort"].flatMap { $0.isEmpty || $0 == d["VirtualServerWanPort"] ? nil : $0 }
                let lanEnd = d["VirtualServerLanEndPort"].flatMap { $0.isEmpty || $0 == d["VirtualServerLanPort"] ? nil : $0 }
                return Forward(name: d["VirtualServerIPName"] ?? "",
                               proto: proto,
                               wan: (d["VirtualServerWanPort"] ?? "") + (wanEnd.map { "-\($0)" } ?? ""),
                               lan: (d["VirtualServerLanPort"] ?? "") + (lanEnd.map { "-\($0)" } ?? ""),
                               ip: d["VirtualServerIPAddress"] ?? "",
                               enabled: d["VirtualServerStatus"] != "0", kind: "vs", index: i)
            }
        } else if json.hasPrefix("ERR") && json != "ERR_NOAPI" {
            forwards = []
            portsStatus = describe(json, success: "")
        } else {
            forwards = []
        }
        // التطبيقات الخاصة (راوترات ZOWEE وبعض هواوي تحط البورتات هنا)
        let sa = await runJS(Self.listSpecialJS, args: [:])
        if let data = sa.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            forwards += arr.enumerated().map { (i, d) -> Forward in
                func proto(_ v: String?) -> String { v == "6" ? "TCP" : (v == "17" ? "UDP" : "TCP+UDP") }
                let a = d["SpecialApplicationStartOpenPort0"] ?? "", b = d["SpecialApplicationEndOpenPort0"] ?? ""
                let open = a + (b.isEmpty || b == a || b == "0" ? "" : "-\(b)")
                return Forward(name: d["SpecialApplicationTriggerName"] ?? "",
                               proto: proto(d["SpecialApplicationOpenProtocol"]),
                               wan: d["SpecialApplicationTriggerPort"] ?? "", lan: open, ip: "",
                               enabled: d["SpecialApplicationTriggerStatus"] != "0", kind: "sa", index: i)
            }
        }
        if case .ok(let d) = await apiGet("/api/security/dmz") { dmz = d }
        if case .ok(let u) = await apiGet("/api/security/upnp") { upnp = u }
    }

    /// يفتح بورتات الألعاب المختارة (يدمجها عشان ما تتكرر) ويحذف بورتات التطبيق القديمة
    func applyGamePorts(_ games: [GamePreset], ip: String) async {
        guard !ip.isEmpty else { portsStatus = "⚠️ اكتب IP البلايستيشن أول."; return }
        if games.isEmpty { await removeNetCheckPorts(); return }
        portsStatus = "جاري فتح البورتات..."
        var servers: [[String: String]] = []
        for (proto, code) in [("TCP", "6"), ("UDP", "17")] {
            let ranges = GamePreset.merged(games.flatMap { proto == "TCP" ? $0.tcp : $0.udp })
            for (n, r) in ranges.enumerated() {
                servers.append(["name": "NC_\(proto)_\(n + 1)", "proto": code,
                                "start": String(r.lowerBound), "end": String(r.upperBound), "ip": ip])
            }
        }
        let r = await withSession { await self.runJS(Self.tokenJS + Self.setForwardsJS, args: ["SERVERS": servers]) }
        let names = games.map(\.title).joined(separator: "، ")
        portsStatus = describe(r, success: "✅ فتحت بورتات: \(names). أعد اختبار الاتصال في البلايستيشن.")
        await loadPorts()
    }

    // MARK: بورتات NetDuma R1 (صفحة Port Forwarding)

    var isR1: Bool { profile == .netdumaR1 }

    func loadR1Forwards() async {
        await ensurePageLoaded()
        let json = await runJS(Self.r1ListForwardsJS, args: [:])
        guard let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            portsStatus = "⚠️ ما قدرت أقرأ بورتات الـ R1 (\(json.prefix(60)))."
            return
        }
        forwards = arr.map { d in
            let c = d["cells"] as? [String] ?? []
            return Forward(name: c.first ?? "", proto: c.count > 2 ? c[2] : "",
                           wan: c.count > 1 ? c[1] : "", lan: c.count > 1 ? c[1] : "",
                           ip: c.count > 3 ? c[3] : "", enabled: true, kind: "r1")
        }
    }

    /// يحذف قواعد التطبيق القديمة (NC...) ويضيف بورتات الألعاب المختارة ويضغط Apply
    func applyR1GamePorts(_ games: [GamePreset], ip: String) async {
        guard let last = ip.split(separator: ".").last, Int(last) != nil else {
            portsStatus = "⚠️ اكتب IP البلايستيشن في شبكة الـ R1 (مثل 192.168.88.176)."
            return
        }
        portsStatus = games.isEmpty ? "جاري حذف بورتات التطبيق من الـ R1..." : "جاري إضافة البورتات في الـ R1..."
        var rules: [[String: String]] = []
        for proto in ["tcp", "udp"] {
            let ranges = GamePreset.merged(games.flatMap { proto == "tcp" ? $0.tcp : $0.udp })
            for (n, r) in ranges.enumerated() {
                rules.append(["rule": "NC\(proto)\(n + 1)", "start": String(r.lowerBound),
                              "end": String(r.upperBound), "proto": proto])
            }
        }
        await ensurePageLoaded()
        let r = await runJS(Self.r1SetForwardsJS, args: ["RULES": rules, "IPLAST": String(last), "PREFIX": "NC"])
        if r == "OK" {
            let names = games.map(\.title).joined(separator: "، ")
            portsStatus = games.isEmpty ? "✅ حذفت بورتات التطبيق من الـ R1." : "✅ أضفت بورتات \(names) في الـ R1 وطبّقتها."
        } else {
            portsStatus = "⚠️ الـ R1 ما نفّذ (\(r.prefix(60)))."
        }
        await loadR1Forwards()
    }

    static let r1FormHelpersJS = """
    const PF = '/cgi-bin/portforward.sh';
    const post = async (body) => {
      const r = await fetch(PF, { method: 'POST', credentials: 'include',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body });
      return r.status;
    };
    const list = async () => {
      const t = await (await fetch(PF, { credentials: 'include', cache: 'no-store' })).text();
      const doc = new DOMParser().parseFromString(t, 'text/html');
      return Array.from(doc.querySelectorAll('input[name="section"]')).map(inp => {
        const row = inp.closest('tr') || inp.closest('form');
        const cells = row ? Array.from(row.querySelectorAll('td')).map(td => (td.textContent || '').trim()).filter(x => x && x !== 'Delete') : [];
        return { section: inp.value, cells };
      });
    };

    """

    static let r1ListForwardsJS = r1FormHelpersJS + """
    try { return JSON.stringify(await list()); } catch (e) { return 'ERR ' + e; }
    """

    static let r1SetForwardsJS = r1FormHelpersJS + """
    try {
      const rules = await list();
      for (const r of rules) {
        if (r.cells.some(c => c.startsWith(PREFIX))) await post('section=' + encodeURIComponent(r.section) + '&delete=Delete');
      }
      for (const x of RULES) {
        await post(new URLSearchParams({ rule: x.rule, start: x.start, end: x.end, proto: x.proto, ip: IPLAST, add: 'Add Rule' }).toString());
      }
      await post('apply=Apply');
      return 'OK';
    } catch (e) { return 'ERR ' + e; }
    """

    func removeNetCheckPorts() async {
        portsStatus = "جاري الحذف..."
        let r = await withSession { await self.runJS(Self.tokenJS + Self.setForwardsJS, args: ["SERVERS": [[String: String]]()]) }
        _ = await withSession { await self.runJS(Self.tokenJS + Self.deleteSpecialJS, args: ["MODE": "prefix", "PREFIX": "NC_", "INDEX": -1, "NAME": "", "WITHINDEX": false]) }
        await loadPorts()
        let left = forwards.filter { $0.name.hasPrefix("NC_") }
        portsStatus = left.isEmpty ? describe(r, success: "✅ حذفت البورتات اللي فتحها التطبيق.") : "⚠️ الراوتر ما حذف \(left.count) بورت. احذفها واحد واحد من القائمة."
    }

    /// يحذف بورت وحدة (بنفس طريقة صفحة الراوتر: يرسل القائمة بدونه) ويتأكد إنه انحذف
    func deleteForward(_ f: Forward) async {
        portsStatus = "جاري حذف \(f.name.isEmpty ? f.wan : f.name)..."
        let js = f.kind == "sa" ? Self.deleteSpecialJS : Self.deleteVirtualJS
        var r = await withSession { await self.runJS(Self.tokenJS + js, args: ["MODE": "index", "PREFIX": "", "INDEX": f.index, "NAME": f.name, "WITHINDEX": true]) }
        await loadPorts()
        var still = forwards.contains { $0.kind == f.kind && $0.name == f.name && $0.wan == f.wan }
        if still && r == "OK" {
            // محاولة ثانية بدون أرقام الترتيب (بعض الإصدارات تبيها كذا)
            let idx = forwards.first { $0.kind == f.kind && $0.name == f.name && $0.wan == f.wan }?.index ?? f.index
            r = await withSession { await self.runJS(Self.tokenJS + js, args: ["MODE": "index", "PREFIX": "", "INDEX": idx, "NAME": f.name, "WITHINDEX": false]) }
            await loadPorts()
            still = forwards.contains { $0.kind == f.kind && $0.name == f.name && $0.wan == f.wan }
        }
        if !still { portsStatus = "✅ انحذف \(f.name.isEmpty ? f.wan : f.name) من الراوتر." }
        else { portsStatus = r == "OK" ? "⚠️ الراوتر قال تم بس البورت ما زال موجود. سجّل لي الحذف من صفحة الراوتر." : describe(r, success: "") }
    }

    func deleteAllPorts() async {
        portsStatus = "جاري حذف كل البورتات..."
        let a = await withSession { await self.runJS(Self.tokenJS + Self.deleteVirtualJS, args: ["MODE": "all", "PREFIX": "", "INDEX": -1, "NAME": "", "WITHINDEX": false]) }
        let b = await withSession { await self.runJS(Self.tokenJS + Self.deleteSpecialJS, args: ["MODE": "all", "PREFIX": "", "INDEX": -1, "NAME": "", "WITHINDEX": false]) }
        await loadPorts()
        portsStatus = forwards.isEmpty ? "✅ حذفت كل البورتات من الراوتر." : "⚠️ بقى \(forwards.count) بورت (\(a), \(b))."
    }

    static let listSpecialJS = """
    try {
      const r = await fetch('/api/security/special-applications', { credentials: 'include', cache: 'no-store' });
      const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
      if (!doc.querySelector('response')) return 'ERR_NOAPI';
      return JSON.stringify(Array.from(doc.querySelectorAll('LanPorts > LanPort')).map(s => {
        const o = {}; Array.from(s.children).forEach(c => o[c.tagName] = (c.textContent || '').trim()); return o;
      }));
    } catch (e) { return 'ERR_NOAPI'; }
    """

    /// MODE: index (يحذف وحدة)، prefix (يحذف اللي يبدأ بـ PREFIX)، all (يحذف الكل)
    static let deleteSpecialJS = """
    const sdoc = parse(await get('/api/security/special-applications'));
    const serr = sdoc.querySelector('error code');
    if (serr) { const c = serr.textContent; return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c; }
    if (!sdoc.querySelector('response')) return 'ERR_NOAPI';
    const all = Array.from(sdoc.querySelectorAll('LanPorts > LanPort'));
    const nameOf = (e) => (e.querySelector('SpecialApplicationTriggerName')?.textContent || '').trim();
    const keep = all.filter((e, i) => MODE === 'all' ? false : MODE === 'prefix' ? !nameOf(e).startsWith(PREFIX) : !(i === INDEX && (!NAME || nameOf(e) === NAME)));
    if (keep.length === all.length) return 'OK';
    const g = (e, t) => (e.querySelector(t)?.textContent || '').trim();
    const items = keep.map((e, i) => {
      let x = '<LanPort>' + Array.from(e.children).map(c => `<${c.tagName}>${c.textContent}</${c.tagName}>`).join('');
      const a = g(e, 'SpecialApplicationStartOpenPort0'), b = g(e, 'SpecialApplicationEndOpenPort0');
      x += `<SpecialApplicationOpenPort>${b && b !== a ? a + '-' + b : a}</SpecialApplicationOpenPort><index>${i}</index>`;
      return x + '</LanPort>';
    });
    return await post('/api/security/special-applications', '<?xml version="1.0" encoding="UTF-8"?><request><LanPorts>' + items.join('') + '</LanPorts></request>');
    """

    static let deleteVirtualJS = """
    const vdoc = parse(await get('/api/security/virtual-servers'));
    const verr = vdoc.querySelector('error code');
    if (verr) { const c = verr.textContent; return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c; }
    if (!vdoc.querySelector('response')) return 'ERR_NOAPI';
    const all = Array.from(vdoc.querySelectorAll('Server'));
    const nameOf = (e) => (e.querySelector('VirtualServerIPName')?.textContent || '').trim();
    const keep = all.filter((e, i) => MODE === 'all' ? false : MODE === 'prefix' ? !nameOf(e).startsWith(PREFIX) : !(i === INDEX && (!NAME || nameOf(e) === NAME)));
    if (keep.length === all.length) return 'OK';
    const items = keep.map((e, i) => '<Server>' + Array.from(e.children).filter(c => c.tagName !== 'index').map(c => `<${c.tagName}>${c.textContent}</${c.tagName}>`).join('') + (WITHINDEX ? `<index>${i}</index>` : '') + '</Server>');
    return await post('/api/security/virtual-servers', '<?xml version="1.0" encoding="UTF-8"?><request><Servers>' + items.join('') + '</Servers></request>');
    """

    func setDMZ(enabled: Bool, ip: String) async {
        if enabled && ip.isEmpty { portsStatus = "⚠️ اكتب IP البلايستيشن أول."; return }
        var fields = ["DmzStatus": enabled ? "1" : "0"]
        if enabled { fields["DmzIPAddress"] = ip }
        let r = await updateFields("/api/security/dmz", fields)
        portsStatus = describe(r, success: enabled ? "✅ فعّلت DMZ للبلايستيشن، كل البورتات صارت مفتوحة له." : "✅ قفلت DMZ.")
        await loadPorts()
    }

    func setUPnP(enabled: Bool) async {
        let r = await updateFields("/api/security/upnp", ["UpnpStatus": enabled ? "1" : "0"])
        portsStatus = describe(r, success: enabled ? "✅ فعّلت UPnP." : "✅ قفلت UPnP.")
        await loadPorts()
    }

    // MARK: MTU

    @Published var mtuStatus: String?

    func setMTU(_ value: Int) async {
        mtuStatus = "جاري التثبيت..."
        let path = "/api/dialup/connection"
        switch await apiGet(path) {
        case .ok(let d) where d["MTU"] != nil:
            let r = await updateFields(path, ["MTU": String(value)])
            mtuStatus = describe(r, success: "✅ ثبّت MTU = \(value) في الراوتر.")
        case .ok:
            mtuStatus = "⚠️ راوترك ما يعرض إعداد MTU. ثبّته في البلايستيشن نفسه."
        case .loginRequired:
            mtuStatus = "⚠️ احفظ باسورد الراوتر في تبويب الراوتر أول."
        case .unsupported(let m):
            mtuStatus = "⚠️ راوترك ما يدعم تغيير MTU من هنا (\(m))."
        }
    }

    // MARK: الـ DNS المثبت حاليًا

    @Published var currentDNS: [String: String] = [:]
    @Published var wanDNS: [String] = []
    @Published var dnsReadError: String?

    func loadCurrentDNS() async {
        dnsReadError = nil
        switch await apiGet("/api/dhcp/settings") {
        case .ok(let d): currentDNS = d
        case .loginRequired: dnsReadError = "احفظ باسورد الراوتر في تبويب الراوتر عشان أقرأ الإعداد."
        case .unsupported(let m): dnsReadError = "ما قدرت أقرأ إعداد الـ DNS (\(m))."
        }
        if case .ok(let st) = await apiGet("/api/monitoring/status") {
            wanDNS = [st["PrimaryDns"], st["SecondaryDns"]].compactMap { $0 }.filter { !$0.isEmpty }
        }
    }

    /// يرجّع الـ DNS لتلقائي: الأجهزة تاخذ الراوتر كـ DNS (اللي ياخذه من مزود الخدمة)
    func setAutoDNS() async {
        isBusy = true
        defer { isBusy = false }
        status = "جاري التثبيت..."
        let r = await updateFields("/api/dhcp/settings", ["DnsStatus": "1"])
        status = describe(r, success: "✅ رجّعت الـ DNS على الراوتر (تلقائي) لأنه كان الأسرع.")
        await loadCurrentDNS()
    }

    // MARK: الأجهزة المتصلة بالراوتر

    struct RouterDevice: Identifiable, Hashable {
        var id: String { mac.isEmpty ? ip : mac }
        let ip: String
        let name: String
        let mac: String
    }

    @Published var devices: [RouterDevice] = []
    @Published var devicesLoading = false

    func loadDevices() async {
        devicesLoading = true
        defer { devicesLoading = false }
        let json = await withSession { await self.runJS(Self.listDevicesJS, args: [:]) }
        guard let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else {
            if json.hasPrefix("ERR") { portsStatus = describe(json, success: "") }
            return
        }
        var seen = Set<String>()
        devices = arr.compactMap { d -> RouterDevice? in
            let ip = d["ip"] ?? ""
            guard !ip.isEmpty, seen.insert(ip).inserted else { return nil }
            return RouterDevice(ip: ip, name: d["name"] ?? "", mac: d["mac"] ?? "")
        }
        .sorted { $0.ip.localizedStandardCompare($1.ip) == .orderedAscending }
        if case .ok(let d) = await apiGet("/api/security/dmz") { dmz = d }
    }

    // MARK: وضع الشبكة والنطاقات (المخفية في صفحة الراوتر)

    struct BandOption: Identifiable, Hashable {
        var id: String { "\(label)-\(mask)" }
        let label: String
        let mask: UInt64
    }

    @Published var accessModes: [String] = []
    @Published var lteOptions: [BandOption] = []
    @Published var nrOptions: [BandOption] = []
    @Published var modesLoading = false

    static func modeName(_ code: String?) -> String {
        switch code ?? "" {
        case "00": return "تلقائي"
        case "03": return "4G فقط"
        case "04": return "5G NSA"
        case "05": return "5G SA"
        case "06": return "NSA + SA"
        case "08": return "5G"
        case "0302": return "4G + 3G"
        case "02": return "3G فقط"
        case "": return "—"
        default: return "غير معروف"
        }
    }

    private static func bandLabel(_ name: String, nr: Bool) -> String {
        let nums = name.split(whereSeparator: { !$0.isNumber })
        guard let n = nums.last else { return name }
        return (nr ? "n" : "B") + n
    }

    func loadNetworkModes() async {
        modesLoading = true
        defer { modesLoading = false }
        _ = handle(await apiGet("/api/net/net-mode")) { netMode = $0 }
        let json = await withSession { await self.runJS(Self.modeListJS, args: [:]) }
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        accessModes = obj["access"] as? [String] ?? []
        let lists = obj["lists"] as? [String: [[String: String]]] ?? [:]
        let lteKey = lists.keys.first { $0.lowercased().contains("lte") }
        let nrKey = lists.keys.first { $0.lowercased().contains("nr") }
        lteOptions = Self.bandOptions(lteKey.flatMap { lists[$0] } ?? [], fallbackMask: netMode["LTEBand"], nr: false)
        nrOptions = Self.bandOptions(nrKey.flatMap { lists[$0] } ?? [], fallbackMask: nrBandKey.flatMap { netMode[$0] }, nr: true)
        if lteOptions.isEmpty {
            lteOptions = RouterBands.common.map { BandOption(label: "B\($0)", mask: UInt64(1) << UInt64($0 - 1)) }
        }
        await refreshSignal()
    }

    /// كل باند لحاله: الرقم اللي فيه أكثر من باند (مثل "الكل") نفكّه لباندات مفردة
    static func bandOptions(_ items: [[String: String]], fallbackMask: String?, nr: Bool) -> [BandOption] {
        var masks = Set<UInt64>()
        let values = items.compactMap { $0["value"] } + (items.isEmpty ? [fallbackMask].compactMap { $0 } : [])
        for v in values {
            guard !v.uppercased().hasPrefix("7FFFFFFF"), !v.uppercased().hasPrefix("3FFFFFFF"),
                  let m = UInt64(v, radix: 16), m != 0 else { continue }
            for bit in 0..<64 where m & (UInt64(1) << UInt64(bit)) != 0 { masks.insert(UInt64(1) << UInt64(bit)) }
        }
        return masks.sorted().map { m in
            let band = m.trailingZeroBitCount + 1
            return BandOption(label: (nr ? "n" : "B") + String(band), mask: m)
        }
    }

    func setBandMask(key: String, mask: String) async {
        advancedStatus = "جاري تثبيت النطاقات..."
        let r = await updateFields("/api/net/net-mode", [key: mask])
        advancedStatus = describe(r, success: "✅ تم تثبيت النطاقات. إذا انقطع النت اضغط \"الكل\".")
        _ = handle(await apiGet("/api/net/net-mode")) { netMode = $0 }
    }

    // MARK: قفل الترددات / البرج (صفحة المطورين: /api/net/lock-freq)

    struct LockSide: Equatable {
        var mode: String          // 3 = نطاقات، 1 = تردد، 2 = خلية (تردد + PCI)، 0 = بدون قفل
        var bands: [Int]
        var freq: String = ""
        var pci: String = ""
    }

    @Published var lockLTE: LockSide?
    @Published var lockNR: LockSide?
    @Published var supportedLTEBands: [Int] = []
    @Published var lockStatus: String?

    static let lockReadJS = """
    try {
      const r = await fetch('/api/net/lock-freq', { credentials: 'include', cache: 'no-store' });
      const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
      const code = doc.querySelector('error code')?.textContent;
      if (code) return (code === '100003' || code === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + code;
      const side = (tag) => {
        const el = doc.querySelector(tag);
        if (!el) return null;
        const items = Array.from(el.querySelectorAll('freq_info')).map(f => ({
          band: (f.querySelector('band')?.textContent || '').trim(),
          freq: (f.querySelector('freq')?.textContent || '').trim(),
          pci: (f.querySelector('pci')?.textContent || '').trim() }));
        return { mode: (el.querySelector('lock_mode')?.textContent || '').trim(),
                 all: (el.querySelector('all_bands')?.textContent || '').trim(), items };
      };
      let supported = '';
      try {
        const b = new DOMParser().parseFromString(await (await fetch('/api/net/lte-band-info', { credentials: 'include' })).text(), 'text/xml');
        supported = b.querySelector('supported_lte_band_list')?.textContent || '';
      } catch (e) {}
      return JSON.stringify({ lte: side('lte_info'), nr: side('nr_info'), supported });
    } catch (e) { return 'ERR_NOAPI'; }
    """

    func loadLockFreq() async {
        lockStatus = nil
        await ensurePageLoaded()
        var json = await runJS(Self.lockReadJS, args: [:])
        if json == "ERR_LOGIN", await ensureLoggedIn() { json = await runJS(Self.lockReadJS, args: [:]) }
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            lockStatus = json == "ERR_LOGIN" ? "⚠️ احفظ باسورد الراوتر واضغط اتصال." : "⚠️ راوترك ما يدعم قفل الترددات من هنا (\(json.prefix(40)))."
            return
        }
        func parse(_ any: Any?) -> LockSide? {
            guard let d = any as? [String: Any] else { return nil }
            let items = d["items"] as? [[String: String]] ?? []
            let all = (d["all"] as? String ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let bands = all.isEmpty ? items.compactMap { Int($0["band"] ?? "") } : all
            return LockSide(mode: d["mode"] as? String ?? "", bands: bands,
                            freq: items.first?["freq"] ?? "", pci: items.first?["pci"] ?? "")
        }
        lockLTE = parse(obj["lte"])
        lockNR = parse(obj["nr"])
        if let hex = obj["supported"] as? String, let v = UInt64(hex, radix: 16) {
            supportedLTEBands = (1...64).filter { v & (UInt64(1) << UInt64($0 - 1)) != 0 }
        }
    }

    private func sideXML(_ tag: String, _ s: LockSide) -> String {
        var x = "<\(tag)><lock_mode>\(s.mode)</lock_mode><freq_infos>"
        if s.mode == "3" {
            for b in s.bands { x += "<freq_info><band>\(b)</band></freq_info>" }
        } else if s.mode != "0" {
            x += "<freq_info><band>\(s.bands.first ?? 0)</band><freq>\(s.freq)</freq>"
            if !s.pci.isEmpty { x += "<pci>\(s.pci)</pci>" }
            x += "</freq_info>"
        }
        x += "</freq_infos><all_bands>\(s.bands.map(String.init).joined(separator: ","))</all_bands></\(tag)>"
        return x
    }

    /// يرسل القفل للراوتر ويقرأه مرة ثانية عشان نتأكد إنه انحفظ
    func applyLock(lte: LockSide?, nr: LockSide?) async {
        lockStatus = "جاري التطبيق..."
        var body = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><request>"
        if let lte { body += sideXML("lte_info", lte) }
        if let nr { body += sideXML("nr_info", nr) }
        body += "</request>"
        let r = await postRaw("/api/net/lock-freq", body: body)
        if r == "OK" {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await loadLockFreq()
            lockStatus = "✅ انحفظ في الراوتر. ممكن ينقطع النت ثواني وهو يتصل بالبرج."
        } else {
            lockStatus = "⚠️ الراوتر رفض (\(r.prefix(50)))."
        }
    }

    /// يقرأ البرج الحالي من الإشارة: النطاق والتردد ورقم الخلية
    func currentCell(nr: Bool) async -> (band: String, freq: String, pci: String)? {
        await refreshSignal()
        let s = signal
        func num(_ v: String?) -> String {
            guard let v else { return "" }
            if let r = v.range(of: "DL:") {
                return String(v[r.upperBound...].prefix { $0.isNumber })
            }
            return v.filter(\.isNumber)
        }
        let entries = BandEntry.parse(s["band"] ?? "")
        if nr {
            let e = entries.first(where: { $0.nr })
            var band = e?.number ?? num(s["nrband"] ?? s["nr_band"])
            if band.count > 3 { band = "" }
            let freq = num(s["nrearfcn"] ?? s["nrdlfreq"] ?? s["nr_arfcn"]).nilIfEmpty ?? e?.freq ?? ""
            let pci = num(s["nrpci"] ?? s["nr_pci"])
            return (band.isEmpty && freq.isEmpty && pci.isEmpty) ? nil : (band, freq, pci)
        }
        let e = entries.first(where: { !$0.nr })
        let band = e?.number ?? (entries.isEmpty ? num(s["band"]) : "")
        let freq = num(s["earfcn"] ?? s["dlfrequency"] ?? s["ltedlfreq"]).nilIfEmpty ?? e?.freq ?? ""
        let pci = num(s["pci"])
        return (band.isEmpty && freq.isEmpty && pci.isEmpty) ? nil : (band, freq, pci)
    }

    // MARK: البرج المتصل (الإشارة + تجميع الترددات)

    @Published var caCells: [[String: String]] = []
    @Published var networkTypeEx: String?

    static let secCellJS = """
    try {
      const out = [];
      for (const path of ['/api/device/seccellinfo', '/api/net/ca-info']) {
        try {
          const r = await fetch(path, { credentials: 'include', cache: 'no-store' });
          const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
          if (doc.querySelector('error')) continue;
          const resp = doc.querySelector('response');
          if (!resp) continue;
          // كل عنصر فيه أبناء = خلية
          Array.from(resp.querySelectorAll('*')).forEach(el => {
            const kids = Array.from(el.children);
            if (kids.length >= 2 && kids.every(k => k.children.length === 0)) {
              const o = {}; kids.forEach(k => o[k.tagName] = (k.textContent || '').trim());
              if (Object.values(o).some(v => v !== '')) out.push(o);
            }
          });
          if (out.length) break;
        } catch (e) {}
      }
      return JSON.stringify(out);
    } catch (e) { return '[]'; }
    """

    func refreshCellInfo() async {
        await refreshSignal()
        let json = await runJS(Self.secCellJS, args: [:])
        if let data = json.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            caCells = arr
        }
        if case .ok(let st) = await rawGet("/api/monitoring/status") {
            networkTypeEx = st["CurrentNetworkTypeEx"] ?? st["CurrentNetworkType"]
        }
    }

    // MARK: 5G

    /// اسم حقل باندات 5G في الراوتر (يختلف حسب الموديل)
    var nrBandKey: String? {
        netMode.keys.first { $0.range(of: "^nr.?band", options: [.regularExpression, .caseInsensitive]) != nil }
    }

    func setNRBands(_ bands: Set<Int>) async {
        guard let key = nrBandKey else { advancedStatus = "⚠️ راوترك ما يعرض باندات 5G."; return }
        let current = netMode[key] ?? ""
        let value: String
        if current.contains(",") || current.lowercased().hasPrefix("n") {
            value = bands.sorted().map { current.lowercased().hasPrefix("n") ? "n\($0)" : "\($0)" }.joined(separator: ",")
        } else {
            let mask = bands.reduce(UInt64(0)) { $0 | (UInt64(1) << UInt64($1 - 1)) }
            value = bands.isEmpty || bands == Set(RouterBands.nrCommon) ? RouterBands.allMask : String(mask, radix: 16, uppercase: true)
        }
        advancedStatus = "جاري تثبيت باندات 5G..."
        let r = await updateFields("/api/net/net-mode", [key: value])
        advancedStatus = describe(r, success: "✅ تم. إذا انقطع النت ارجع اختر \"الكل\".")
        _ = handle(await apiGet("/api/net/net-mode")) { netMode = $0 }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLoading = true }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if recording, let url = navigationAction.request.url, url.scheme != "about" {
            let method = navigationAction.request.httpMethod ?? "GET"
            var line = "{\"t\":\"nav\",\"method\":\"\(method)\",\"url\":\"\(url.absoluteString)\""
            if let body = navigationAction.request.httpBody, let text = String(data: body, encoding: .utf8) {
                line += ",\"body\":\"\(text.replacingOccurrences(of: "\"", with: "'"))\""
            }
            line += "}"
            let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            netLog.append("[\(time)] \(line)")
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        Task { await autoFillAfterLoad() }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { isLoading = false }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        // -999 = الصفحة انتقلت لصفحة ثانية قبل ما تكمل، مو خطأ
        if (error as NSError).code == NSURLErrorCancelled { return }
        status = "⚠️ ما قدرت أفتح صفحة الراوتر: \(error.localizedDescription). تأكد إنك على واي فاي الراوتر ومن الـ IP."
    }

    // روابط "تفتح في نافذة جديدة" نفتحها في نفس الصفحة
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil || navigationAction.targetFrame?.isMainFrame == false {
            webView.load(navigationAction.request)
        }
        return nil
    }

    // رسائل التنبيه والتأكيد اللي تطلعها صفحة الراوتر
    private func presentAlert(_ alert: UIAlertController) {
        let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "تم", style: .default) { _ in completionHandler() })
        presentAlert(a)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "موافق", style: .default) { _ in completionHandler(true) })
        presentAlert(a)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "موافق", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        presentAlert(a)
    }

    /// بعض الراوترات تستخدم HTTPS بشهادة ذاتية — نقبلها للعناوين المحلية فقط
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           NetUtils.isPrivateIPv4(challenge.protectionSpace.host) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    // MARK: سكربتات هواوي HiLink (تشتغل داخل جلسة الدخول)

    static let netLogHookJS = """
    (function () {
      if (window.__ncHooked) return; window.__ncHooked = true;
      const send = (o) => { try { window.webkit.messageHandlers.netlog.postMessage(JSON.stringify(o)); } catch (e) {} };
      const mask = (s) => typeof s !== 'string' ? s : s
        .replace(/("?(pass(word)?|pwd|passwd)"?\\s*[:=]\\s*"?)[^"&,}<]*/gi, '$1***')
        .replace(/(<(Password|password)>)[^<]*/g, '$1***');
      const cut = (s) => (typeof s === 'string' && s.length > 3000) ? s.slice(0, 3000) + '…' : s;
      const bodyText = (b) => typeof b === 'string' ? b : (b instanceof URLSearchParams ? b.toString() : (b ? '[' + (b.constructor && b.constructor.name) + ']' : ''));
      const of = window.fetch;
      if (of) window.fetch = async function (input, init) {
        const url = typeof input === 'string' ? input : (input && input.url);
        const method = (init && init.method) || (input && input.method) || 'GET';
        const body = bodyText(init && init.body);
        const res = await of.apply(this, arguments);
        try { const t = await res.clone().text(); send({ t: 'fetch', method, url, body: cut(mask(body)), status: res.status, resp: cut(mask(t)) }); } catch (e) {}
        return res;
      };
      const oo = XMLHttpRequest.prototype.open, os = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, u) { this.__nc = { method: m, url: u }; return oo.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function (b) {
        const info = this.__nc || {};
        this.addEventListener('loadend', () => {
          let r = ''; try { r = typeof this.response === 'string' ? this.response : JSON.stringify(this.response); } catch (e) {}
          send({ t: 'xhr', method: info.method, url: info.url, body: cut(mask(bodyText(b))), status: this.status, resp: cut(mask(r)) });
        });
        return os.apply(this, arguments);
      };
      const OWS = window.WebSocket;
      if (OWS) {
        const W = function (u, p) {
          const ws = p ? new OWS(u, p) : new OWS(u);
          if (String(u).indexOf(':8082') >= 0) window.__nc8082 = ws;
          send({ t: 'ws-open', url: String(u), proto: p ? String(p) : '' });
          const s = ws.send;
          ws.send = function (d) { send({ t: 'ws-send', url: String(u), body: cut(mask(typeof d === 'string' ? d : '[binary]')) }); return s.apply(ws, arguments); };
          ws.addEventListener('message', (e) => send({ t: 'ws-recv', url: String(u), resp: cut(mask(typeof e.data === 'string' ? e.data : '[binary]')) }));
          return ws;
        };
        W.prototype = OWS.prototype; W.CONNECTING = 0; W.OPEN = 1; W.CLOSING = 2; W.CLOSED = 3;
        window.WebSocket = W;
      }
      // النماذج العادية (Form): تعبئة الخانات والضغط على الزر
      const logForm = (f, btn) => {
        try {
          const fd = new FormData(f);
          if (btn && btn.name) fd.append(btn.name, btn.value || '');
          const body = new URLSearchParams(fd).toString();
          send({ t: 'form', method: (f.getAttribute('method') || 'GET').toUpperCase(), url: f.action || location.href, body: cut(mask(body)) });
        } catch (e) {}
      };
      document.addEventListener('submit', (e) => logForm(e.target, e.submitter), true);
      const fs = HTMLFormElement.prototype.submit;
      HTMLFormElement.prototype.submit = function () { logForm(this); return fs.apply(this, arguments); };
      // الأزرار والروابط اللي تشغل أوامر (onclick / javascript:)
      document.addEventListener('click', (e) => {
        const el = e.target && e.target.closest ? e.target.closest('button, input[type=button], input[type=submit], a, [onclick]') : null;
        if (!el) return;
        const label = (el.innerText || el.value || el.getAttribute('title') || '').trim().slice(0, 40);
        const href = el.getAttribute && el.getAttribute('href');
        const oc = el.getAttribute && el.getAttribute('onclick');
        send({ t: 'click', label, href: href || undefined, onclick: oc ? cut(oc) : undefined, page: location.pathname });
      }, true);
      send({ t: 'page', url: location.href });
    })();
    """

    static let apiGetJS = """
    try {
      const r = await fetch(PATH, { credentials: 'include', cache: 'no-store' });
      return await r.text();
    } catch (e) { return 'ERR_FETCH'; }
    """

    static let tokenJS = """
    const parse = (t) => new DOMParser().parseFromString(t, 'text/xml');
    const get = async (u) => (await fetch(u, { credentials: 'include', cache: 'no-store' })).text();
    let token = null;
    try { token = parse(await get('/api/webserver/SesTokInfo')).querySelector('TokInfo')?.textContent || null; } catch (e) {}
    if (!token) {
      const meta = document.querySelector('meta[name="csrf_token"]');
      if (meta) token = meta.getAttribute('content');
    }
    if (!token) {
      try { const t = parse(await get('/api/webserver/token')).querySelector('token')?.textContent; if (t) token = t.slice(-32); } catch (e) {}
    }
    const post = async (path, body) => {
      const r = await fetch(path, {
        method: 'POST', credentials: 'include',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': token || '' },
        body
      });
      const out = await r.text();
      if (out.includes('<response>OK</response>')) return 'OK';
      const code = parse(out).querySelector('error code')?.textContent;
      if (code === '125002' || code === '125003' || code === '100003') return 'ERR_LOGIN';
      return 'ERR_WRITE ' + (code || r.status);
    };

    """

    static let updateJS = """
    let text;
    try { text = await get(PATH); } catch (e) { return 'ERR_NOAPI'; }
    const doc = parse(text);
    const err = doc.querySelector('error code');
    if (err) {
      const c = err.textContent;
      return (c === '125002' || c === '100003' || c === '108003') ? 'ERR_LOGIN' : ('ERR_READ ' + c);
    }
    const resp = doc.querySelector('response');
    if (!resp || resp.children.length === 0) return 'ERR_NOAPI';
    for (const [name, value] of Object.entries(FIELDS)) {
      let el = resp.querySelector(name);
      if (!el) { el = doc.createElement(name); resp.appendChild(el); }
      el.textContent = value;
    }
    const body = '<?xml version="1.0" encoding="UTF-8"?><request>' +
      Array.from(resp.children).map(c => `<${c.tagName}>${c.textContent}</${c.tagName}>`).join('') +
      '</request>';
    return await post(PATH, body);
    """

    static let postJS = """
    return await post(PATH, BODY);
    """

    static let autoLoginJS = """
    const visible = (el) => !!el && el.offsetParent !== null;
    const pw = Array.from(document.querySelectorAll('input[type="password"]')).find(visible);
    if (!pw) return 'NO_FORM';
    const setVal = (el, v) => {
      const d = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
      d.set.call(el, v);
      ['input', 'change', 'keyup', 'blur'].forEach(t => el.dispatchEvent(new Event(t, { bubbles: true })));
    };
    const user = document.querySelector('#login_username, #username, #userName, input[name="username"]')
      || Array.from(document.querySelectorAll('input[type="text"]')).find(visible);
    if (user && visible(user) && U) setVal(user, U);
    setVal(pw, P);
    const named = document.querySelector('#login_btn, #pop_login, #loginBtn, #login_button, #btnLogin, button[type="submit"], input[type="submit"]');
    const byText = Array.from(document.querySelectorAll('button, a, div, span, input[type="button"]')).find(b =>
      visible(b) && /^(log ?in|sign ?in|تسجيل الدخول|تسجيل دخول|دخول|登录)$/i.test((b.innerText || b.value || '').trim()));
    const btn = (named && visible(named)) ? named : byText;
    if (btn) { btn.click(); return 'CLICKED'; }
    pw.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, which: 13, bubbles: true }));
    pw.dispatchEvent(new KeyboardEvent('keyup', { key: 'Enter', keyCode: 13, which: 13, bubbles: true }));
    if (pw.form && pw.form.requestSubmit) pw.form.requestSubmit();
    return 'ENTER';
    """

    static let modeListJS = """
    try {
      const r = await fetch('/api/net/net-mode-list', { credentials: 'include', cache: 'no-store' });
      const doc = new DOMParser().parseFromString(await r.text(), 'text/xml');
      const code = doc.querySelector('error code')?.textContent;
      if (code) return (code === '100003' || code === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + code;
      const access = Array.from(doc.querySelectorAll('AccessList > Access')).map(e => e.textContent.trim());
      const lists = {};
      doc.querySelectorAll('*').forEach(el => {
        if (/BandList$/i.test(el.tagName)) {
          lists[el.tagName] = Array.from(el.children).map(c => ({
            name: (c.querySelector('Name')?.textContent || '').trim(),
            value: (c.querySelector('Value')?.textContent || '').trim()
          }));
        }
      });
      return JSON.stringify({ access, lists });
    } catch (e) { return 'ERR_NOAPI'; }
    """

    static let listForwardsJS = """
    try {
      const r = await fetch('/api/security/virtual-servers', { credentials: 'include', cache: 'no-store' });
      const t = await r.text();
      const doc = new DOMParser().parseFromString(t, 'text/xml');
      const err = doc.querySelector('error code');
      if (err) { const c = err.textContent; return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c; }
      if (!doc.querySelector('response')) return 'ERR_NOAPI';
      const list = Array.from(doc.querySelectorAll('Server')).map(s => {
        const o = {}; Array.from(s.children).forEach(c => o[c.tagName] = c.textContent); return o;
      });
      return JSON.stringify(list);
    } catch (e) { return 'ERR_NOAPI'; }
    """

    /// الأجهزة من قائمة الواي فاي وقائمة الشبكة (حسب الموديل)
    static let listDevicesJS = """
    const out = [];
    const parse = (t) => new DOMParser().parseFromString(t, 'text/xml');
    let needLogin = false;
    for (const path of ['/api/lan/HostInfo', '/api/wlan/host-list']) {
      try {
        const r = await fetch(path, { credentials: 'include', cache: 'no-store' });
        const doc = parse(await r.text());
        const code = doc.querySelector('error code')?.textContent;
        if (code === '100003' || code === '125002') { needLogin = true; continue; }
        doc.querySelectorAll('Host').forEach(h => {
          const g = (n) => (h.querySelector(n)?.textContent || '').trim();
          const ip = g('IpAddress').split(';')[0];
          const name = g('ActualName') || g('HostName') || g('AssociatedSsid');
          out.push({ ip, name, mac: g('MacAddress') });
        });
      } catch (e) {}
    }
    if (!out.length && needLogin) return 'ERR_LOGIN';
    return JSON.stringify(out);
    """

    /// يحذف بورتات NetCheck القديمة ويضيف الجديدة، ويحافظ على باقي بورتاتك
    static let setForwardsJS = """
    let text;
    try { text = await get('/api/security/virtual-servers'); } catch (e) { return 'ERR_NOAPI'; }
    const doc = parse(text);
    const err = doc.querySelector('error code');
    if (err) { const c = err.textContent; return (c === '100003' || c === '125002') ? 'ERR_LOGIN' : 'ERR_READ ' + c; }
    const resp = doc.querySelector('response');
    if (!resp) return 'ERR_NOAPI';
    const existing = Array.from(resp.querySelectorAll('Server'));
    const kept = existing.filter(e => !((e.querySelector('VirtualServerIPName') || {}).textContent || '').startsWith('NC_'));
    const ser = (el) => '<Server>' + Array.from(el.children).map(c => `<${c.tagName}>${c.textContent}</${c.tagName}>`).join('') + '</Server>';
    const defaults = ['VirtualServerIPName','VirtualServerStatus','VirtualServerRemoteIP','VirtualServerWanPort','VirtualServerWanEndPort','VirtualServerLanPort','VirtualServerLanEndPort','VirtualServerIPAddress','VirtualServerProtocol'];
    const fields = existing.length ? Array.from(existing[0].children).map(c => c.tagName) : defaults;
    const ranges = fields.includes('VirtualServerWanEndPort');
    const add = [];
    for (const s of SERVERS) {
      const parts = ranges ? [[s.start, s.end]] :
        Array.from({ length: (+s.end) - (+s.start) + 1 }, (_, i) => [String(+s.start + i), String(+s.start + i)]);
      parts.forEach(([a, b], i) => {
        const v = {
          VirtualServerIPName: s.name + (parts.length > 1 ? '_' + i : ''), VirtualServerStatus: '1', VirtualServerRemoteIP: '',
          VirtualServerWanPort: a, VirtualServerWanEndPort: b, VirtualServerLanPort: a, VirtualServerLanEndPort: b,
          VirtualServerIPAddress: s.ip, VirtualServerProtocol: s.proto
        };
        add.push('<Server>' + fields.map(f => `<${f}>${v[f] ?? ''}</${f}>`).join('') + '</Server>');
      });
    }
    const body = '<?xml version="1.0" encoding="UTF-8"?><request><Servers>' + kept.map(ser).join('') + add.join('') + '</Servers></request>';
    return await post('/api/security/virtual-servers', body);
    """
}

enum RouterBands {
    /// باندات LTE المنتشرة في السعودية والخليج
    static let common = [1, 3, 7, 8, 20, 28, 38, 40, 41, 42]
    /// باندات 5G المنتشرة (n78 الأشهر في السعودية)
    static let nrCommon = [1, 3, 28, 41, 77, 78, 79]

    static func parseNR(_ value: String?) -> Set<Int> {
        guard let value, !value.isEmpty else { return [] }
        if value.contains(",") || value.lowercased().hasPrefix("n") {
            return Set(value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "n", with: "")) })
        }
        if value.uppercased().hasPrefix("7FFFFFFF") { return Set(nrCommon) }
        guard let v = UInt64(value, radix: 16) else { return [] }
        return Set((1...64).filter { v & (UInt64(1) << UInt64($0 - 1)) != 0 })
    }
    static let allMask = "7FFFFFFFFFFFFFFF"

    static func parse(_ hex: String?) -> Set<Int> {
        guard let hex, let value = UInt64(hex.replacingOccurrences(of: "0x", with: ""), radix: 16) else { return [] }
        if hex.uppercased().hasPrefix("7FFFFFFF") { return Set(common) }
        return Set((1...64).filter { value & (UInt64(1) << UInt64($0 - 1)) != 0 })
    }
}

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - حفظ الباسورد في Keychain

enum Keychain {
    private static func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "NetCheck",
         kSecAttrAccount as String: key]
    }

    static func set(_ value: String, for key: String) {
        SecItemDelete(base(key) as CFDictionary)
        guard !value.isEmpty else { UserDefaults.standard.removeObject(forKey: "kc_" + key); return }
        var add = base(key)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "kc_" + key)   // احتياط لو التوقيع منع Keychain
        } else {
            UserDefaults.standard.removeObject(forKey: "kc_" + key)
        }
    }

    static func get(_ key: String) -> String? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data {
            return String(data: d, encoding: .utf8)
        }
        return UserDefaults.standard.string(forKey: "kc_" + key)
    }
}

// MARK: - بورتات الألعاب (PlayStation)

struct GamePreset: Identifiable, Hashable {
    let id: String
    let title: String
    let tcp: [ClosedRange<Int>]
    let udp: [ClosedRange<Int>]

    /// من صفحة Activision الرسمية لبورتات Call of Duty (PlayStation)
    private static let codPS: (tcp: [ClosedRange<Int>], udp: [ClosedRange<Int>]) =
        ([1935...1935, 3478...3480], [3074...3079, 3478...3479])

    static let all: [GamePreset] = [
        GamePreset(id: "mw4", title: "CoD MW4", tcp: codPS.tcp, udp: codPS.udp),
        GamePreset(id: "bo7", title: "CoD BO7", tcp: codPS.tcp, udp: codPS.udp),
        GamePreset(id: "wz", title: "CoD Warzone", tcp: codPS.tcp, udp: codPS.udp),
        GamePreset(id: "fc27", title: "FC 27 (FIFA)", tcp: [3478...3480], udp: [3074...3074, 3478...3479]),
        GamePreset(id: "psn", title: "PSN عام", tcp: [3478...3480], udp: [3478...3479]),
    ]

    var portsText: String {
        func fmt(_ rs: [ClosedRange<Int>]) -> String {
            rs.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }
                .joined(separator: ", ")
        }
        return "TCP: \(fmt(tcp))   UDP: \(fmt(udp))"
    }

    /// يدمج الرينجات المتداخلة أو المتلاصقة
    static func merged(_ ranges: [ClosedRange<Int>]) -> [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for r in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, r.lowerBound <= last.upperBound + 1 {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out
    }
}

/// يمنع الدوران في الذاكرة بين صفحة الويب والتطبيق
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
