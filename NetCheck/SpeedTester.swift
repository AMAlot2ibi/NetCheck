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

@MainActor
final class SpeedTester: ObservableObject {
    enum Phase: Equatable { case idle, ping, download, upload, done, failed(String) }

    @Published var phase: Phase = .idle
    @Published var pingMs: Double?
    @Published var jitterMs: Double?
    @Published var downloadMbps: Double?
    @Published var uploadMbps: Double?
    @Published var liveMbps: Double = 0

    private let duration: TimeInterval = 10   // ثواني لكل اختبار
    private let streams = 6                   // اتصالات متوازية

    var isRunning: Bool { [.ping, .download, .upload].contains(phase) }

    var phaseTitle: String {
        switch phase {
        case .idle: return "جاهز"
        case .ping: return "قياس البنق..."
        case .download: return "قياس التحميل..."
        case .upload: return "قياس الرفع..."
        case .done: return "تم"
        case .failed: return "فشل"
        }
    }

    func run() async {
        pingMs = nil; jitterMs = nil; downloadMbps = nil; uploadMbps = nil
        do {
            phase = .ping
            try await measurePing()
            phase = .download
            downloadMbps = try await measureTransfer(upload: false)
            phase = .upload
            uploadMbps = try await measureTransfer(upload: true)
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
        liveMbps = 0
    }

    // MARK: البنق والتذبذب (Jitter)

    private func measurePing() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let url = URL(string: "https://speed.cloudflare.com/__down?bytes=0")!
        _ = try await session.data(from: url)   // تسخين: DNS + TLS

        var samples: [Double] = []
        for _ in 0..<20 {
            let t0 = CFAbsoluteTimeGetCurrent()
            _ = try await session.data(from: url)
            samples.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
        pingMs = samples.median
        let diffs = zip(samples, samples.dropFirst()).map { abs($0 - $1) }
        jitterMs = diffs.isEmpty ? nil : diffs.reduce(0, +) / Double(diffs.count)
    }

    // MARK: التحميل والرفع

    private func measureTransfer(upload: Bool) async throws -> Double {
        let counter = TransferCounter()
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = streams
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: counter, delegateQueue: OperationQueue())
        defer { session.invalidateAndCancel() }

        var randomData = Data(count: upload ? 8_000_000 : 0)
        if upload {
            let count = randomData.count
            randomData.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        }
        let payload = randomData
        let downURL = URL(string: "https://speed.cloudflare.com/__down?bytes=50000000")!
        let upURL = URL(string: "https://speed.cloudflare.com/__up")!

        let startTask: @Sendable (URLSession) -> Void = { s in
            if upload {
                var req = URLRequest(url: upURL)
                req.httpMethod = "POST"
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                s.uploadTask(with: req, from: payload).resume()
            } else {
                s.dataTask(with: downURL).resume()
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
