import Foundation
import Security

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

/// سيرفرات الشركات السعودية على شبكة Speedtest (STC، موبايلي، زين...)
enum OoklaDirectory {
    struct Entry: Decodable {
        let url: String
        let name: String?
        let sponsor: String?
        let cc: String?
    }

    static func find(region: SpeedRegion) async -> SpeedServer? {
        var entries: [Entry] = []
        for term in region.searchTerms {
            guard let url = URL(string: "https://www.speedtest.net/api/js/servers?engine=js&limit=10&search=\(term)") else { continue }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let result = try? await URLSession.shared.data(for: req),
               let list = try? JSONDecoder().decode([Entry].self, from: result.0) {
                entries += list.filter { ($0.cc ?? "SA").uppercased() == "SA" }
            }
        }
        var seen = Set<String>()
        let candidates = entries
            .filter { seen.insert($0.url).inserted }
            .prefix(8)
            .compactMap(server(from:))
        guard !candidates.isEmpty else { return nil }

        // نختار الأسرع ردًا
        let measured: [(SpeedServer, Double)] = await withTaskGroup(of: (SpeedServer, Double?).self) { group in
            for c in candidates { group.addTask { (c, await latency(c.pingURL)) } }
            var out: [(SpeedServer, Double)] = []
            for await item in group {
                if let l = item.1 { out.append((item.0, l)) }
            }
            return out
        }
        return measured.min { $0.1 < $1.1 }?.0
    }

    static func server(from e: Entry) -> SpeedServer? {
        guard let upload = URL(string: e.url) else { return nil }
        let base = upload.deletingLastPathComponent()
        let label = [e.sponsor, e.name].compactMap { $0 }.joined(separator: " · ")
        return SpeedServer(label: label.isEmpty ? (upload.host ?? "Speedtest") : label,
                           pingURL: base.appendingPathComponent("latency.txt"),
                           downloadURL: base.appendingPathComponent("random4000x4000.jpg"),
                           uploadURL: upload)
    }

    static func latency(_ url: URL) async -> Double? {
        let req = URLRequest(url: cacheBusted(url), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        let t0 = CFAbsoluteTimeGetCurrent()
        guard let r = try? await URLSession.shared.data(for: req),
              (r.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (CFAbsoluteTimeGetCurrent() - t0) * 1000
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

    func run() async {
        pingMs = nil; jitterMs = nil; downloadMbps = nil; uploadMbps = nil; notice = nil
        do {
            var server = SpeedServer.cloudflare
            if region != .auto {
                phase = .finding
                serverLabel = "يدور سيرفر في \(region.title)..."
                if let s = await OoklaDirectory.find(region: region) {
                    server = s
                } else {
                    notice = "ما قدرت أوصل لسيرفرات \(region.title)، قست على Cloudflare بدالها."
                }
            }
            serverLabel = server.label
            phase = .ping
            try await measurePing(server)
            phase = .download
            downloadMbps = try await measureTransfer(upload: false, server: server)
            phase = .upload
            uploadMbps = try await measureTransfer(upload: true, server: server)
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
        liveMbps = 0
    }

    // MARK: البنق والتذبذب (Jitter)

    private func measurePing(_ server: SpeedServer) async throws {
        let config = URLSessionConfiguration.ephemeral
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
