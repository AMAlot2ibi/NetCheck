import Foundation

// MARK: - التعرف على الراوتر من صفحته (بدون تسجيل دخول)

extension RouterController {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2.5
        c.timeoutIntervalForResource = 4
        c.httpCookieStorage = nil
        return URLSession(configuration: c)
    }()

    private static func fetch(_ urlString: String) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse) != nil else { return nil }
        return String(data: data.prefix(300_000), encoding: .utf8) ?? String(data: data.prefix(300_000), encoding: .isoLatin1)
    }

    private static func tag(_ name: String, in xml: String) -> String? {
        guard let r = xml.range(of: "<\(name)>", options: .caseInsensitive),
              let e = xml.range(of: "</\(name)>", options: .caseInsensitive, range: r.upperBound..<xml.endIndex) else { return nil }
        let v = xml[r.upperBound..<e.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// مودمات الألياف المنتشرة في السعودية (STC، موبايلي، زين، سلام...)
    private static let fiberBrands: [(brand: String, keys: [String], model: String)] = [
        ("Huawei", ["echolife", "optixstar", "hg8145", "hg8245", "eg8145", "hn8145", "hg8546", "eg8247", "k662", "huawei"], #"(?i)\b(HG8\d{3}[A-Z0-9]*|EG8\d{3}[A-Z0-9]*|HN8\d{3}[A-Z0-9]*|K\d{3}[A-Z]?|OptiXstar\s*[A-Z0-9-]+)"#),
        ("ZTE", ["zte", "zxhn", "f670", "f680", "f6600", "f660", "f6640", "h298"], #"(?i)\b(ZXHN\s*[A-Z0-9]+|F6\d{2,3}[A-Z]*|H\d{3}[A-Z])\b"#),
        ("Nokia", ["nokia", "alcatel", "g-240", "g-2425", "g-1425", "g-2426", "beacon"], #"(?i)\b(G-\d{3,4}[A-Z]?-?[A-Z]?|Beacon\s*\d+)"#),
        ("FiberHome", ["fiberhome", "hg6145", "hg6243", "an5506", "hg6143"], #"(?i)\b(HG6\d{3}[A-Z]*|AN55\d{2}[-A-Z0-9]*)"#),
        ("TP-Link", ["tp-link", "tplink", "archer", "deco"], #"(?i)\b(Archer\s*[A-Z0-9]+|Deco\s*[A-Z0-9]+|XX\d{3}[A-Z-]*)"#),
        ("D-Link", ["d-link", "dlink"], #"(?i)\b(DIR-\d+[A-Z]*|DSL-\d+[A-Z]*)"#),
        ("Tenda", ["tenda"], #"(?i)\b([A-Z]{1,2}\d{1,2}[A-Z]?)\b"#),
        ("Xiaomi", ["xiaomi", "miwifi", "redmi"], #"(?i)\b(AX\d{4})"#),
        ("Linksys", ["linksys"], #"(?i)\b(E[A-Z]?\d{4}|MR\d{4})"#),
        ("ASUS", ["asus"], #"(?i)\b(RT-[A-Z0-9]+|GT-[A-Z0-9]+)"#),
    ]

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: m.numberOfRanges > 1 ? 1 : 0)).trimmingCharacters(in: .whitespaces)
    }

    static func identify(ip: String) async -> DetectedRouter? {
        // 1) هواوي HiLink / ZOWEE (راوترات 5G و 4G)
        if let x = await fetch("http://\(ip)/api/device/basic_information"), x.contains("<response>") {
            let name = tag("devicename", in: x) ?? tag("DeviceName", in: x) ?? tag("productfamily", in: x) ?? "Huawei"
            let classify = (tag("classify", in: x) ?? "").lowercased()
            let mobile = ["cpe", "mobile-wifi", "hilink", "datacard"].contains(classify) || x.lowercased().contains("<multimode>")
                || name.uppercased().hasPrefix("H1") || name.uppercased().hasPrefix("B") || name.uppercased().hasPrefix("E5")
            var vendor = "Huawei"
            if let v = await fetch("http://\(ip)/config/global/config.xml"), let t = tag("title", in: v) { vendor = t }
            return DetectedRouter(ip: ip, kind: mobile ? .cpe : .hilink, name: "\(vendor) \(name)".replacingOccurrences(of: "  ", with: " "))
        }
        // 2) الصفحة الرئيسية
        guard let html = await fetch("http://\(ip)/") else { return nil }
        let low = html.lowercased()
        let title = firstMatch(#"(?is)<title>\s*([^<]{1,80})\s*</title>"#, in: html) ?? ""
        if low.contains("netduma") || low.contains("dumaos") {
            return DetectedRouter(ip: ip, kind: .netduma, name: low.contains("dumaos") ? "NetDuma R2/R3 (DumaOS)" : "NetDuma R1")
        }
        for b in fiberBrands where b.keys.contains(where: { low.contains($0) }) {
            let model = firstMatch(b.model, in: title + " " + html.prefix(60_000)) ?? ""
            let name = [b.brand, model].filter { !$0.isEmpty }.joined(separator: " ")
            return DetectedRouter(ip: ip, kind: .fiber, name: name)
        }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return DetectedRouter(ip: ip, kind: .unknown, name: clean.isEmpty ? "راوتر \(ip)" : clean)
    }

    /// يدور الراوتر على الشبكة ويختار النوع والبيانات المحفوظة له
    func autoDetect(gateway: String?) async {
        guard !detecting else { return }
        detecting = true
        defer { detecting = false }
        var ips: [String] = []
        for ip in [routerIP, gateway ?? "", "192.168.8.1", "192.168.100.1", "192.168.1.1", "192.168.0.1", "192.168.88.1", "192.168.77.1", "10.0.0.1"]
        where !ip.isEmpty && !ips.contains(ip) { ips.append(ip) }
        for ip in ips {
            if let d = await Self.identify(ip: ip) {
                detected = d
                let target: RouterProfile
                switch d.kind {
                case .cpe, .hilink: target = .huawei
                case .netduma: target = d.name.contains("R1") ? .netdumaR1 : .netdumaR23
                case .fiber, .unknown: target = .fiber
                }
                if target != profile { switchProfile(target) }
                UserDefaults.standard.set(ip, forKey: "routerIP")
                UserDefaults.standard.set(ip, forKey: "profile.\(target.rawValue).ip")
                return
            }
        }
        detected = nil
    }
}
