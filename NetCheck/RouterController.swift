import SwiftUI
import WebKit
import UIKit

/// يفتح صفحة الراوتر داخل التطبيق، وبعد ما تسجل دخول يقدر يثبت الـ DNS
@MainActor
final class RouterController: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var selectedTab = 0
    @Published var status: String?
    @Published var isBusy = false
    @Published var isLoading = false

    let webView: WKWebView

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        webView.navigationDelegate = self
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

        let result = await runJS(Self.huaweiSetDNS, args: ["P": primary, "S": secondary])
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

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLoading = true }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoading = false }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { isLoading = false }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        status = "⚠️ ما قدرت أفتح صفحة الراوتر: \(error.localizedDescription). تأكد إنك على واي فاي الراوتر ومن الـ IP."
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

    // MARK: سكربت هواوي HiLink

    static let huaweiSetDNS = """
    const parse = (t) => new DOMParser().parseFromString(t, 'text/xml');
    const get = async (u) => (await fetch(u, { credentials: 'include', cache: 'no-store' })).text();

    let token = null;
    const meta = document.querySelector('meta[name="csrf_token"]');
    if (meta) token = meta.getAttribute('content');
    if (!token) {
      try { token = parse(await get('/api/webserver/SesTokInfo')).querySelector('TokInfo')?.textContent || null; } catch (e) {}
    }
    if (!token) {
      try { const t = parse(await get('/api/webserver/token')).querySelector('token')?.textContent; if (t) token = t.slice(-32); } catch (e) {}
    }

    let text;
    try { text = await get('/api/dhcp/settings'); } catch (e) { return 'ERR_NOAPI'; }
    const doc = parse(text);
    const err = doc.querySelector('error code');
    if (err) {
      const c = err.textContent;
      return (c === '125002' || c === '100003' || c === '108003') ? 'ERR_LOGIN' : ('ERR_READ ' + c);
    }
    const resp = doc.querySelector('response');
    if (!resp || !resp.querySelector('DhcpIPAddress')) return 'ERR_NOAPI';

    const set = (name, value) => {
      let el = resp.querySelector(name);
      if (!el) { el = doc.createElement(name); resp.appendChild(el); }
      el.textContent = value;
    };
    set('DnsStatus', '0');
    set('PrimaryDns', P);
    set('SecondaryDns', S || '');

    const body = '<?xml version="1.0" encoding="UTF-8"?><request>' +
      Array.from(resp.children).map(c => `<${c.tagName}>${c.textContent}</${c.tagName}>`).join('') +
      '</request>';

    const r = await fetch('/api/dhcp/settings', {
      method: 'POST',
      credentials: 'include',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        '__RequestVerificationToken': token || ''
      },
      body
    });
    const out = await r.text();
    if (out.includes('<response>OK</response>')) return 'OK';
    const code = parse(out).querySelector('error code')?.textContent;
    if (code === '125002' || code === '125003' || code === '100003') return 'ERR_LOGIN';
    return 'ERR_WRITE ' + (code || r.status);
    """
}

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - شاشة الراوتر

struct RouterView: View {
    @EnvironmentObject var router: RouterController
    @AppStorage("routerIP") private var routerIP = "192.168.8.1"
    @AppStorage("dns1") private var dns1 = "1.1.1.1"
    @AppStorage("dns2") private var dns2 = "1.0.0.1"
    @State private var showDNS = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    TextField("IP الراوتر", text: $routerIP, prompt: Text("192.168.8.1"))
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.decimalPad)
                        .environment(\.layoutDirection, .leftToRight)
                    Button("فتح") { router.open(ip: routerIP.isEmpty ? "192.168.8.1" : routerIP) }
                        .buttonStyle(.borderedProminent)
                    Button { router.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.bordered)
                }

                DisclosureGroup("تثبيت DNS في الراوتر", isExpanded: $showDNS) {
                    VStack(spacing: 8) {
                        HStack {
                            TextField("DNS الأساسي", text: $dns1).textFieldStyle(.roundedBorder)
                            TextField("DNS الاحتياطي", text: $dns2).textFieldStyle(.roundedBorder)
                        }
                        .keyboardType(.decimalPad)
                        .environment(\.layoutDirection, .leftToRight)

                        HStack {
                            Menu("اختر شركة") {
                                ForEach(DNSCatalog.resolvers, id: \.name) { r in
                                    Button(r.name) {
                                        dns1 = r.primary
                                        dns2 = r.secondary == "—" ? "" : r.secondary
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                            Button {
                                Task { await router.applyDNS(primary: dns1, secondary: dns2) }
                            } label: {
                                if router.isBusy { ProgressView() } else { Text("ثبّت في الراوتر") }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(router.isBusy || dns1.isEmpty)
                        }
                        Text("سجّل دخولك في الصفحة تحت بالباسورد حقك أول، بعدين اضغط ثبّت.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.top, 6)
                }

                if let s = router.status {
                    Text(s).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                }

                ZStack {
                    WebViewContainer(webView: router.webView)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    if router.isLoading { ProgressView() }
                }
            }
            .padding(.horizontal)
            .navigationTitle("الراوتر")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if router.webView.url == nil { router.open(ip: routerIP.isEmpty ? "192.168.8.1" : routerIP) }
            }
        }
    }
}
