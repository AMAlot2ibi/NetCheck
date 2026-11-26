import Foundation

/// يدور أكبر MTU يمشي بدون تقسيم (Ping مع Don't Fragment)
enum ICMPPing {
    enum Outcome { case ok, tooBig, fragNeeded, timeout, error(String) }

    private static let IP_DONTFRAG_OPT: Int32 = 28   // IP_DONTFRAG في Darwin

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count {
            sum += UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1])
            i += 2
        }
        if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(truncatingIfNeeded: sum)
    }

    /// payload = حجم البيانات؛ MTU = payload + 28
    static func ping(host: String, payload: Int, seq: UInt16, timeout: Int = 1) -> Outcome {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return .error("socket \(errno)") }
        defer { close(fd) }

        var one: Int32 = 1
        if setsockopt(fd, IPPROTO_IP, IP_DONTFRAG_OPT, &one, socklen_t(MemoryLayout<Int32>.size)) != 0 {
            return .error("DF \(errno)")
        }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return .error("bad host") }

        let ident = UInt16.random(in: 1...UInt16.max)
        var packet: [UInt8] = [8, 0, 0, 0,
                               UInt8(ident >> 8), UInt8(ident & 0xFF),
                               UInt8(seq >> 8), UInt8(seq & 0xFF)]
        packet += (0..<payload).map { UInt8(truncatingIfNeeded: $0) }
        let sum = checksum(packet)
        packet[2] = UInt8(sum >> 8)
        packet[3] = UInt8(sum & 0xFF)

        let sent: Int = packet.withUnsafeBytes { raw in
            withUnsafePointer(to: addr) { ap in
                ap.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if sent < 0 { return errno == EMSGSIZE ? .tooBig : .error("send \(errno)") }

        var buf = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(TimeInterval(timeout))
        while Date() < deadline {
            let n = recv(fd, &buf, buf.count, 0)
            if n < 0 { return .timeout }
            guard n >= 8 else { continue }
            var off = 0
            if buf[0] >> 4 == 4 { off = Int(buf[0] & 0x0F) * 4 }   // نتخطى IP header
            guard n >= off + 8 else { continue }
            let type = buf[off], code = buf[off + 1]
            let rseq = UInt16(buf[off + 6]) << 8 | UInt16(buf[off + 7])
            if type == 0 && rseq == seq { return .ok }
            if type == 3 && code == 4 { return .fragNeeded }
        }
        return .timeout
    }
}

@MainActor
final class MTUTester: ObservableObject {
    @Published var isRunning = false
    @Published var bestMTU: Int?
    @Published var log: [String] = []
    @Published var error: String?

    private let targets = ["1.1.1.1", "9.9.9.9", "8.8.8.8"]

    func run() async {
        isRunning = true
        defer { isRunning = false }
        bestMTU = nil; error = nil; log = []

        // 1) نختار سيرفر يرد على البنق
        var target: String?
        for t in targets where await fits(t, payload: 1172) { target = t; break }
        guard let target else {
            error = "ما قدرت أوصل لسيرفرات البنق. تأكد من الاتصال."
            return
        }
        log.append("السيرفر: \(target)")

        // 2) نتأكد إن Don't Fragment شغال (1501 لازم يفشل)
        if await fits(target, payload: 1473) {
            error = "الجهاز ما طبّق Don't Fragment، فالنتيجة ما بتكون دقيقة."
            return
        }

        // 3) بحث ثنائي بين 1200 و 1500
        if await fits(target, payload: 1472) {
            bestMTU = 1500
            log.append("✅ 1500 يمشي")
            return
        }
        var lo = 1172, hi = 1472     // lo يمشي، hi ما يمشي
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            let ok = await fits(target, payload: mid)
            log.append("\(mid + 28): \(ok ? "✅" : "❌")")
            if ok { lo = mid } else { hi = mid }
        }
        bestMTU = lo + 28
    }

    /// محاولتين عشان لو ضاعت حزمة
    private func fits(_ host: String, payload: Int) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            for attempt in 0..<2 {
                switch ICMPPing.ping(host: host, payload: payload, seq: UInt16(payload * 2 + attempt)) {
                case .ok: return true
                case .tooBig, .fragNeeded: return false
                case .timeout, .error: continue
                }
            }
            return false
        }.value
    }
}
