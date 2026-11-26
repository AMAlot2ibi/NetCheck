import SwiftUI
import WebKit
import UIKit

/// يفتح صفحة الراوتر داخل التطبيق، وبعد ما تسجل دخول يقدر يثبت الـ DNS
@MainActor
final class RouterController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var selectedTab = 0
    @Published var status: String?
    @Published var isBusy = false
    @Published var isLoading = false
    @Published var fullScreen = false

    let webView: WKWebView

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        // نسخة الكمبيوتر من صفحة الراوتر (الجوال يحولك لإعلان تطبيق هواوي)
        cfg.defaultWebpagePreferences.preferredContentMode = .desktop
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func open(ip: String) {
        let clean = ip.trimmingCharacters(in: .whitespaces)
        let urlString = clean.hasPrefix("http") ? clean : "http://\(clean)/"
        guard let url = URL(string: urlString) else { return }
        status = nil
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
        case "ERR_LOGIN":
            status = "⚠️ سجّل دخول في صفحة الراوتر تحت أول، بعدين اضغط تثبيت."
        case "ERR_NOAPI":
            UIPasteboard.general.string = "\(primary)\n\(secondary)"
            status = "⚠️ راوترك ما يدعم التثبيت التلقائي. نسخت لك العناوين: افتح من الصفحة تحت الإعدادات ← LAN/DHCP ← DNS والصقها."
        default:
            UIPasteboard.general.string = "\(primary)\n\(secondary)"
            status = "⚠️ الراوتر رفض التغيير (\(result)). نسخت لك العناوين، ثبّتها يدويًا من الصفحة تحت."
        }
    }

    private func runJS(_ body: String, args: [String: Any]) async -> String {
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
        await runJS(Self.tokenJS + Self.updateJS, args: ["PATH": path, "FIELDS": fields])
    }

    func postRaw(_ path: String, body: String) async -> String {
        await runJS(Self.tokenJS + Self.postJS, args: ["PATH": path, "BODY": body])
    }

    private func handle(_ r: APIResult, assign: ([String: String]) -> Void) -> Bool {
        switch r {
        case .ok(let d): assign(d); return true
        case .loginRequired: advancedError = "سجّل دخول في صفحة الراوتر أول (تبويب الراوتر)، بعدين ارجع هنا."; return false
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
        }
    }

    private func describe(_ result: String, success: String) -> String {
        switch result {
        case "OK": return success
        case "ERR_LOGIN": return "⚠️ انتهت الجلسة، سجّل دخول من جديد في صفحة الراوتر."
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

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLoading = true }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoading = false }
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
}

enum RouterBands {
    /// باندات LTE المنتشرة في السعودية والخليج
    static let common = [1, 3, 7, 8, 20, 28, 38, 40, 41, 42]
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
