import Foundation
import Security
import Network

/// يعدّ البايتات اللي تنزل أو ترتفع عبر كل الاتصالات
final class TransferCounter: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var _bytes: Int64 = 0
    private var _active = false
    private var _lastError: Error?

    var restart: (@Sendable (URLSession) -> Void)?

    var bytes: Int64 { lock.lock(); defer { lock.unlock() }; return _bytes }
    var lastError: Error? { lock.lock(); defer { lock.unlock() }; return _lastError }
    var active: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _active }
        set { lock.lock(); _active = newValue; lock.unlock() }
    }

    private func add(_ n: Int64) { lock.lock(); _bytes += n; lock.unlock() }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        add(Int64(data.count))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        add(bytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as? URLError)?.code != .cancelled {
                lock.lock(); _lastError = error; lock.unlock()
            }
            return
        }
        // خلص الملف قبل نهاية الوقت؟ نبدأ واحد ثاني
        if active { restart?(session) }
    }
}

// MARK: - السيرفرات

enum SpeedRegion: String, CaseIterable, Identifiable {
    case auto, riyadh, jeddah, eastern
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "تلقائي"
        case .riyadh: return "الرياض"
        case .jeddah: return "جدة"
        case .eastern: return "الشرقية"
        }
    }

    var searchTerms: [String] {
        switch self {
        case .auto: return []
        case .riyadh: return ["Riyadh"]
        case .jeddah: return ["Jeddah"]
        case .eastern: return ["Dammam", "Khobar", "Dhahran"]
        }
    }
}

struct SpeedServer: Sendable {
    let label: String
    let pingURL: URL
    let downloadURL: URL
    let uploadURL: URL

    static let cloudflare = SpeedServer(
        label: "Cloudflare (الأقرب)",
        pingURL: URL(string: "https://speed.cloudflare.com/__down?bytes=0")!,
        downloadURL: URL(string: "https://speed.cloudflare.com/__down?bytes=50000000")!,
        uploadURL: URL(string: "https://speed.cloudflare.com/__up")!)
}

/// يضيف رقم عشوائي للرابط عشان ما ينقرأ من الكاش
func cacheBusted(_ url: URL) -> URL {
    guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
    var items = comps.queryItems ?? []
    items.append(URLQueryItem(name: "nc", value: String(UInt64.random(in: 0...UInt64.max))))
    comps.queryItems = items
    return comps.url ?? url
}

// MARK: - بنق حقيقي: زمن فتح اتصال TCP مع السيرفر (قريب جدًا من ping العادي)

enum TCPPing {
    static func once(host: String, port: UInt16, timeout: TimeInterval = 2) async -> Double? {
        await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let queue = DispatchQueue(label: "netcheck.tcpping")
            var done = false
            var t0 = CFAbsoluteTimeGetCurrent()
            func finish(_ v: Double?) {
                guard !done else { return }
                done = true
                conn.cancel()
                cont.resume(returning: v)
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .preparing: t0 = CFAbsoluteTimeGetCurrent()
                case .ready: finish((CFAbsoluteTimeGetCurrent() - t0) * 1000)
                case .failed, .waiting: finish(nil)
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    /// أفضل قيمة من عدة محاولات
    static func best(host: String, port: UInt16, tries: Int = 3) async -> Double? {
        _ = await once(host: host, port: port)   // تسخين DNS
        var out: [Double] = []
        for _ in 0..<tries { if let v = await once(host: host, port: port) { out.append(v) } }
        return out.min()
    }
}

extension SpeedServer {
    var pingHost: String { pingURL.host ?? "" }
    var pingPort: UInt16 {
        if let p = pingURL.port { return UInt16(p) }
        return pingURL.scheme == "http" ? 80 : 443
    }
}

// MARK: - Fast.com (سيرفرات نتفلكس، غالبًا داخل شبكة مزود الخدمة نفسه)

enum FastCom {
    static func server(preferCities: [String]) async -> (SpeedServer, String)? {
        guard let api = URL(string: "https://api.fast.com/netflix/speedtest/v2?https=true&token=YXNkZmFzZGxmbnNkYWZoYXNkZmhrYWxm&urlCount=5"),
              let r = try? await URLSession.shared.data(from: api),
              let json = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any],
              let targets = json["targets"] as? [[String: Any]], !targets.isEmpty else { return nil }

        func city(_ t: [String: Any]) -> String { ((t["location"] as? [String: Any])?["city"] as? String) ?? "" }
        let lowered = preferCities.map { $0.lowercased() }
        let pick = targets.first { t in lowered.contains { city(t).lowercased().contains($0) } } ?? targets[0]
        guard let raw = pick["url"] as? String, var comps = URLComponents(string: raw) else { return nil }

        let basePath = comps.path
        comps.path = basePath + "/range/0-0"
        guard let ping = comps.url else { return nil }
        comps.path = basePath + "/range/0-26214400"
        guard let down = comps.url else { return nil }
        comps.path = basePath + "/range/0-0"
        guard let up = comps.url else { return nil }
        let c = city(pick)
        return (SpeedServer(label: "Netflix (Fast.com)" + (c.isEmpty ? "" : " · \(c)"),
                            pingURL: ping, downloadURL: down, uploadURL: up), c)
    }
}

/// سيرفرات الشركات السعودية على شبكة Speedtest (STC، موبايلي، زين...)
enum OoklaDirectory {
    struct Entry {
        let url: String
        let host: String?
        let name: String
        let sponsor: String
        let cc: String
    }

    enum Outcome {
        case found(SpeedServer)
        case noList
        case noneResponded(Int)
    }

    static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.speedtest.net/", forHTTPHeaderField: "Referer")
        return req
    }

    // MARK: القائمة

    static func find(region: SpeedRegion) async -> Outcome {
        var entries = await fromJSON(region.searchTerms)
        if entries.isEmpty { entries = await fromXML(region) }
        return await pickBest(entries)
    }

    /// الأقرب لك حسب موقعك (Speedtest يرتب القائمة حسب موقع الـ IP حقك)
    static func nearest() async -> Outcome {
        await pickBest(await fromJSON([nil]))
    }

    private static func pickBest(_ entries: [Entry]) async -> Outcome {
        var seen = Set<String>()
        let unique = entries.filter { seen.insert($0.host ?? $0.url).inserted }
        guard !unique.isEmpty else { return .noList }

        let candidates = Array(unique.prefix(8))
        let working: [(SpeedServer, Double)] = await withTaskGroup(of: (SpeedServer, Double)?.self) { group in
            for c in candidates { group.addTask { await probe(c) } }
            var out: [(SpeedServer, Double)] = []
            for await item in group { if let item { out.append(item) } }
            return out
        }
        if let best = working.min(by: { $0.1 < $1.1 }) { return .found(best.0) }
        return .noneResponded(candidates.count)
    }

    private static func fromJSON(_ terms: [String?]) async -> [Entry] {
        var out: [Entry] = []
        for term in terms {
            let q = term.map { "&search=\($0)" } ?? ""
            guard let url = URL(string: "https://www.speedtest.net/api/js/servers?engine=js&limit=20\(q)") else { continue }
            guard let r = try? await URLSession.shared.data(for: request(url, timeout: 8)),
                  let arr = try? JSONSerialization.jsonObject(with: r.0) as? [[String: Any]] else { continue }
            for d in arr {
                guard let u = d["url"] as? String else { continue }
                let cc = (d["cc"] as? String ?? "SA").uppercased()
                if term != nil && cc != "SA" { continue }
                out.append(Entry(url: u, host: d["host"] as? String,
                                 name: d["name"] as? String ?? (term ?? ""),
                                 sponsor: d["sponsor"] as? String ?? "", cc: cc))
            }
        }
        return out
    }

    /// القائمة القديمة (XML): ترجع أقرب السيرفرات لك، نفلترها بالمدينة
    private static func fromXML(_ region: SpeedRegion) async -> [Entry] {
        let terms = region.searchTerms.map { $0.lowercased() }
        for link in ["https://www.speedtest.net/speedtest-servers-static.php",
                     "https://c.speedtest.net/speedtest-servers-static.php"] {
            guard let url = URL(string: link),
                  let r = try? await URLSession.shared.data(for: request(url, timeout: 10)) else { continue }
            let parser = ServerXMLParser()
            let xml = XMLParser(data: r.0)
            xml.delegate = parser
            xml.parse()
            let matches = parser.entries.filter { e in
                e.cc == "SA" && terms.contains { e.name.lowercased().contains($0) }
            }
            if !matches.isEmpty { return matches }
        }
        return []
    }

    final class ServerXMLParser: NSObject, XMLParserDelegate {
        var entries: [Entry] = []
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes a: [String: String] = [:]) {
            guard elementName == "server", let u = a["url"] else { return }
            entries.append(Entry(url: u, host: a["host"], name: a["name"] ?? "",
                                 sponsor: a["sponsor"] ?? "", cc: (a["cc"] ?? "").uppercased()))
        }
    }

    // MARK: فحص السيرفر: نجرب أكثر من طريقة لين وحدة تشتغل

    private struct Style {
        let ping: String
        let probe: String
        let download: String
        let upload: String
    }

    private static let styles = [
        Style(ping: "/hello", probe: "/download?size=200000",
              download: "/download?size=25000000", upload: "/upload"),
        Style(ping: "/speedtest/latency.txt", probe: "/speedtest/random500x500.jpg",
              download: "/speedtest/random4000x4000.jpg", upload: "/speedtest/upload.php"),
    ]

    private static func bases(for e: Entry) -> [String] {
        var hostPort = e.host
        if hostPort == nil, let u = URL(string: e.url), let h = u.host {
            hostPort = u.port.map { "\(h):\($0)" } ?? h
        }
        guard let hp = hostPort else { return [] }
        return ["https://\(hp)", "http://\(hp)"]
    }

    static func probe(_ e: Entry) async -> (SpeedServer, Double)? {
        let label = [e.sponsor, e.name].filter { !$0.isEmpty }.joined(separator: " · ")
        for base in bases(for: e) {
            for st in styles {
                guard let probeURL = URL(string: base + st.probe),
                      let pingURL = URL(string: base + st.ping),
                      let downURL = URL(string: base + st.download),
                      let upURL = URL(string: base + st.upload) else { continue }
                guard let r = try? await URLSession.shared.data(for: request(cacheBusted(probeURL), timeout: 3)),
                      (r.1 as? HTTPURLResponse)?.statusCode == 200, r.0.count > 1000 else { continue }
                let server = SpeedServer(label: label.isEmpty ? base : label,
                                         pingURL: pingURL, downloadURL: downURL, uploadURL: upURL)
                guard let ms = await TCPPing.best(host: server.pingHost, port: server.pingPort) else { continue }
                return (server, ms)
            }
        }
        return nil
    }
}

// MARK: - الاختبار

@MainActor
final class SpeedTester: ObservableObject {
    enum Phase: Equatable { case idle, finding, ping, download, upload, done, failed(String) }

    @Published var phase: Phase = .idle
    @Published var region: SpeedRegion = .auto
    @Published var serverLabel: String?
    @Published var notice: String?
    @Published var pingMs: Double?
    @Published var jitterMs: Double?
    @Published var downloadMbps: Double?
    @Published var uploadMbps: Double?
    @Published var liveMbps: Double = 0

    private let duration: TimeInterval = 10   // ثواني لكل اختبار
    private let streams = 6                   // اتصالات متوازية

    var isRunning: Bool { [.finding, .ping, .download, .upload].contains(phase) }

    var phaseTitle: String {
        switch phase {
        case .idle: return "جاهز"
        case .finding: return "اختيار السيرفر..."
        case .ping: return "قياس البنق..."
        case .download: return "قياس التحميل..."
        case .upload: return "قياس الرفع..."
        case .done: return "تم"
        case .failed: return "فشل"
        }
    }

    private var task: Task<Void, Never>?

    func start() {
        guard !isRunning else { return }
        task = Task { await run() }
    }

    func stop() {
        task?.cancel()
    }

    func run() async {
        pingMs = nil; jitterMs = nil; downloadMbps = nil; uploadMbps = nil; notice = nil
        do {
            phase = .finding
            serverLabel = region == .auto ? "يدور أقرب سيرفر لك..." : "يدور سيرفر في \(region.title)..."
            let server = await resolveServer()
            try Task.checkCancellation()
            serverLabel = server.label
            phase = .ping
            try await measurePing(server)
            phase = .download
            downloadMbps = try await measureTransfer(upload: false, server: server)
            phase = .upload
            uploadMbps = try await measureTransfer(upload: true, server: server)
            phase = .done
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                phase = .idle
                notice = "تم إيقاف الاختبار."
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
        task = nil
        liveMbps = 0
    }

    /// الترتيب: سيرفرات Speedtest في المدينة ← سيرفر نتفلكس في نفس المدينة ← Cloudflare
    private func resolveServer() async -> SpeedServer {
        if region == .auto {
            if case .found(let s) = await OoklaDirectory.nearest() { return s }
            if let f = await FastCom.server(preferCities: []) { return f.0 }
            return .cloudflare
        }
        let outcome = await OoklaDirectory.find(region: region)
        if case .found(let s) = outcome { return s }
        if let f = await FastCom.server(preferCities: region.searchTerms),
           region.searchTerms.contains(where: { f.1.lowercased().contains($0.lowercased()) }) {
            return f.0
        }
        switch outcome {
        case .noList:
            notice = "ما قدرت أجيب قائمة سيرفرات \(region.title) من Speedtest، قست على Cloudflare بدالها."
        case .noneResponded(let n):
            notice = "لقيت \(n) سيرفر في \(region.title) بس ما ردّت، قست على Cloudflare بدالها."
        case .found:
            break
        }
        return .cloudflare
    }

    // MARK: البنق والتذبذب (Jitter)

    private func measurePing(_ server: SpeedServer) async throws {
        // البنق الحقيقي: زمن فتح اتصال TCP (نفس فكرة ping بدون تأخير HTTP)
        _ = await TCPPing.once(host: server.pingHost, port: server.pingPort)   // تسخين DNS
        var tcpSamples: [Double] = []
        for _ in 0..<15 {
            try Task.checkCancellation()
            if let v = await TCPPing.once(host: server.pingHost, port: server.pingPort) { tcpSamples.append(v) }
        }
        if tcpSamples.count >= 5 {
            pingMs = tcpSamples.median
            let d = zip(tcpSamples, tcpSamples.dropFirst()).map { abs($0 - $1) }
            jitterMs = d.isEmpty ? nil : d.reduce(0, +) / Double(d.count)
            return
        }
        try await measureHTTPPing(server)
    }

    private func measureHTTPPing(_ server: SpeedServer) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["User-Agent": OoklaDirectory.browserUA]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        _ = try await session.data(from: cacheBusted(server.pingURL))   // تسخين: DNS + TLS

        var samples: [Double] = []
        for _ in 0..<20 {
            let url = cacheBusted(server.pingURL)
            let t0 = CFAbsoluteTimeGetCurrent()
            _ = try await session.data(from: url)
            samples.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
        pingMs = samples.median
        let diffs = zip(samples, samples.dropFirst()).map { abs($0 - $1) }
        jitterMs = diffs.isEmpty ? nil : diffs.reduce(0, +) / Double(diffs.count)
    }

    // MARK: التحميل والرفع

    private func measureTransfer(upload: Bool, server: SpeedServer) async throws -> Double {
        let counter = TransferCounter()
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["User-Agent": OoklaDirectory.browserUA]
        config.httpMaximumConnectionsPerHost = streams
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: counter, delegateQueue: OperationQueue())
        defer { session.invalidateAndCancel() }

        var randomData = Data(count: upload ? 4_000_000 : 0)
        if upload {
            let count = randomData.count
            randomData.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        }
        let payload = randomData
        let downURL = server.downloadURL
        let upURL = server.uploadURL

        let startTask: @Sendable (URLSession) -> Void = { s in
            if upload {
                var req = URLRequest(url: cacheBusted(upURL))
                req.httpMethod = "POST"
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                s.uploadTask(with: req, from: payload).resume()
            } else {
                s.dataTask(with: cacheBusted(downURL)).resume()
            }
        }
        counter.restart = startTask
        counter.active = true
        for _ in 0..<streams { startTask(session) }

        let t0 = CFAbsoluteTimeGetCurrent()
        var lastBytes: Int64 = 0
        var lastT = t0
        var samples: [Double] = []
        var smooth = 0.0

        while CFAbsoluteTimeGetCurrent() - t0 < duration {
            try await Task.sleep(nanoseconds: 250_000_000)
            let now = CFAbsoluteTimeGetCurrent()
            let b = counter.bytes
            let mbps = Double(b - lastBytes) * 8 / (now - lastT) / 1_000_000
            samples.append(mbps)
            smooth = smooth == 0 ? mbps : smooth * 0.7 + mbps * 0.3
            liveMbps = smooth
            lastBytes = b
            lastT = now
        }
        counter.active = false
        counter.restart = nil

        guard counter.bytes > 0 else { throw counter.lastError ?? URLError(.cannotConnectToHost) }
        // نتجاهل أول ربع (بداية بطيئة لـ TCP) ونحسب متوسط الباقي
        let steady = Array(samples.dropFirst(samples.count / 4))
        return steady.reduce(0, +) / Double(max(steady.count, 1))
    }
}
