import Foundation
import Network

// MARK: - حالة الاتصال (واي فاي / بيانات)

@MainActor
final class NetworkStatus: ObservableObject {
    @Published var isConnected = false
    @Published var isWiFi = false
    @Published var localIP: String?

    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi)
            let ip = NetUtils.wifiIPv4()
            Task { @MainActor in
                self?.isConnected = connected
                self?.isWiFi = wifi
                self?.localIP = ip
            }
        }
        monitor.start(queue: DispatchQueue(label: "netcheck.path"))
    }

    var gatewayGuess: String { NetUtils.guessGateway(from: localIP) }
}

// MARK: - أدوات عامة

enum NetUtils {
    /// IP الجوال على شبكة الواي فاي (واجهة en0)
    static func wifiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let addr = iface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: iface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }

    /// تخمين IP الراوتر: نفس الشبكة وآخر رقم 1
    static func guessGateway(from ip: String?) -> String {
        let parts = (ip ?? "").split(separator: ".")
        guard parts.count == 4 else { return "192.168.1.1" }
        return parts.prefix(3).joined(separator: ".") + ".1"
    }

    static func isPrivateIPv4(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10
            || (p[0] == 172 && (16...31).contains(p[1]))
            || (p[0] == 192 && p[1] == 168)
            || (p[0] == 100 && (64...127).contains(p[1]))   // CGNAT
    }
}

extension Array where Element == Double {
    var median: Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

// MARK: - UDP: يرسل رسالة وينتظر الرد ويقيس الزمن

enum UDP {
    struct Reply { let data: Data; let rtt: TimeInterval }

    static func request(host: String, port: UInt16, payload: Data, timeout: TimeInterval,
                        accept: @escaping (Data) -> Bool = { _ in true }) async throws -> Reply {
        try await withCheckedThrowingContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host),
                                    port: NWEndpoint.Port(rawValue: port)!,
                                    using: .udp)
            let queue = DispatchQueue(label: "netcheck.udp")
            var done = false
            var sentAt = CFAbsoluteTimeGetCurrent()

            func finish(_ result: Result<Reply, Error>) {
                guard !done else { return }
                done = true
                conn.cancel()
                cont.resume(with: result)
            }

            func receive() {
                conn.receiveMessage { data, _, _, error in
                    if let error { finish(.failure(error)); return }
                    if let data, accept(data) {
                        finish(.success(Reply(data: data, rtt: CFAbsoluteTimeGetCurrent() - sentAt)))
                    } else if !done {
                        receive()
                    }
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    sentAt = CFAbsoluteTimeGetCurrent()
                    conn.send(content: payload, completion: .contentProcessed { err in
                        if let err { finish(.failure(err)) }
                    })
                    receive()
                case .failed(let e):
                    finish(.failure(e))
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(.failure(URLError(.timedOut))) }
        }
    }
}

// MARK: - TCP: هل البورت مفتوح؟

enum PortProbe {
    static func tcp(host: String, port: UInt16, timeout: TimeInterval = 1.5) async -> Bool {
        await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host),
                                    port: NWEndpoint.Port(rawValue: port)!,
                                    using: .tcp)
            let queue = DispatchQueue(label: "netcheck.tcp.\(port)")
            var done = false

            func finish(_ open: Bool) {
                guard !done else { return }
                done = true
                conn.cancel()
                cont.resume(returning: open)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .waiting, .failed, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
}
