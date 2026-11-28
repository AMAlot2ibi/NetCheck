import Foundation

struct DNSResolver: Hashable, Codable {
    let name: String
    let primary: String
    let secondary: String
    var isRouter: Bool = false
}

struct DNSResult: Identifiable {
    let resolver: DNSResolver
    let medianMs: Double?
    let successRate: Double
    var id: String { resolver.name }
}

enum DNSCatalog {
    static let resolvers: [DNSResolver] = [
        DNSResolver(name: "Cloudflare", primary: "1.1.1.1", secondary: "1.0.0.1"),
        DNSResolver(name: "Cloudflare Family", primary: "1.1.1.3", secondary: "1.0.0.3"),
        DNSResolver(name: "Google", primary: "8.8.8.8", secondary: "8.8.4.4"),
        DNSResolver(name: "Quad9", primary: "9.9.9.9", secondary: "149.112.112.112"),
        DNSResolver(name: "OpenDNS (Cisco)", primary: "208.67.222.222", secondary: "208.67.220.220"),
        DNSResolver(name: "AdGuard", primary: "94.140.14.14", secondary: "94.140.15.15"),
        DNSResolver(name: "AdGuard بدون فلترة", primary: "94.140.14.140", secondary: "94.140.14.141"),
        DNSResolver(name: "Control D", primary: "76.76.2.0", secondary: "76.76.10.0"),
        DNSResolver(name: "NextDNS", primary: "45.90.28.0", secondary: "45.90.30.0"),
        DNSResolver(name: "CleanBrowsing", primary: "185.228.168.9", secondary: "185.228.169.9"),
        DNSResolver(name: "Comodo Secure", primary: "8.26.56.26", secondary: "8.20.247.20"),
        DNSResolver(name: "UltraDNS", primary: "64.6.64.6", secondary: "64.6.65.6"),
        DNSResolver(name: "Level3 / Lumen", primary: "4.2.2.1", secondary: "4.2.2.2"),
        DNSResolver(name: "Alternate DNS", primary: "76.76.19.19", secondary: "76.223.122.150"),
        DNSResolver(name: "Hurricane Electric", primary: "74.82.42.42", secondary: "—"),
        DNSResolver(name: "Yandex", primary: "77.88.8.8", secondary: "77.88.8.1"),
        DNSResolver(name: "Quad101", primary: "101.101.101.101", secondary: "101.102.103.104"),
    ]

    /// مواقع نسأل عنها (فيها مواقع ألعاب)
    static let domains = ["google.com", "youtube.com", "playstation.com", "playstation.net",
                          "apple.com", "whatsapp.net", "amazon.com", "netflix.com",
                          "epicgames.com", "wikipedia.org"]
}

enum DNSPacket {
    static func query(id: UInt16, name: String) -> Data {
        var d = Data([UInt8(id >> 8), UInt8(id & 0xFF), 0x01, 0x00, 0x00, 0x01,
                      0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        for label in name.split(separator: ".") {
            let bytes = Array(label.utf8)
            d.append(UInt8(bytes.count))
            d.append(contentsOf: bytes)
        }
        d.append(contentsOf: [0x00, 0x00, 0x01, 0x00, 0x01])   // نهاية الاسم + A + IN
        return d
    }

    static func matches(_ data: Data, id: UInt16) -> Bool {
        let b = [UInt8](data.prefix(4))
        guard data.count >= 12, b.count == 4 else { return false }
        return (UInt16(b[0]) << 8 | UInt16(b[1])) == id && (b[2] & 0x80) != 0
    }

    static func isSuccess(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(4))
        return b.count == 4 && (b[3] & 0x0F) == 0
    }
}

@MainActor
final class DNSBenchmark: ObservableObject {
    @Published var results: [DNSResult] = []
    @Published var isRunning = false
    @Published var progress: Double = 0
    @Published var custom: [DNSResolver] = {
        guard let d = UserDefaults.standard.data(forKey: "customDNS") else { return [] }
        return (try? JSONDecoder().decode([DNSResolver].self, from: d)) ?? []
    }() {
        didSet { if let d = try? JSONEncoder().encode(custom) { UserDefaults.standard.set(d, forKey: "customDNS") } }
    }
    @Published var draftName = ""
    @Published var draftPrimary = ""
    @Published var draftSecondary = ""
    @Published var customTesting = false
    @Published var customResult: DNSResult?
    @Published var customSecondaryOK: Bool?

    static func validIP(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { p in Int(p).map { (0...255).contains($0) && String($0) == p } ?? false }
    }

    /// يختبر DNS كتبته بنفسك ويحطه في الترتيب مع الباقي
    func testCustom(name: String, primary: String, secondary: String) async {
        let n = name.trimmingCharacters(in: .whitespaces)
        let r = DNSResolver(name: n.isEmpty ? "يدوي \(primary)" : n, primary: primary, secondary: secondary.isEmpty ? "—" : secondary)
        customTesting = true
        customResult = nil
        customSecondaryOK = nil
        let res = await Self.test(r)
        customResult = res
        if Self.validIP(secondary) {
            let id = UInt16.random(in: 1...UInt16.max)
            let reply = try? await UDP.request(host: secondary, port: 53, payload: DNSPacket.query(id: id, name: "google.com"),
                                               timeout: 2, accept: { DNSPacket.matches($0, id: id) })
            customSecondaryOK = reply.map { DNSPacket.isSuccess($0.data) } ?? false
        }
        customTesting = false
        custom.removeAll { $0.primary == r.primary }
        custom.insert(r, at: 0)
        results.removeAll { $0.resolver.primary == r.primary && !$0.resolver.isRouter }
        results.append(res)
        results.sort(by: Self.rank)
    }

    func removeCustom(_ r: DNSResolver) {
        custom.removeAll { $0 == r }
        results.removeAll { $0.resolver == r }
    }

    func run(gateway: String) async {
        isRunning = true
        defer { isRunning = false }
        results = []
        progress = 0

        let router = DNSResolver(name: "الراوتر (DNS مزود الخدمة)", primary: gateway, secondary: "—", isRouter: true)
        let all = [router] + DNSCatalog.resolvers + custom.filter { c in !DNSCatalog.resolvers.contains { $0.primary == c.primary } }
        var finished = 0

        await withTaskGroup(of: DNSResult.self) { group in
            for r in all { group.addTask { await Self.test(r) } }
            for await res in group {
                finished += 1
                progress = Double(finished) / Double(all.count)
                results.append(res)
                results.sort(by: Self.rank)
            }
        }
    }

    /// جولتين: الأولى تقيس السيرفر وهو يدوّر الجواب، الثانية من الكاش
    nonisolated static func test(_ r: DNSResolver) async -> DNSResult {
        var times: [Double] = []
        var attempts = 0
        for _ in 0..<2 {
            for domain in DNSCatalog.domains {
                attempts += 1
                let id = UInt16.random(in: 1...UInt16.max)
                if let reply = try? await UDP.request(host: r.primary, port: 53,
                                                      payload: DNSPacket.query(id: id, name: domain),
                                                      timeout: 2,
                                                      accept: { DNSPacket.matches($0, id: id) }),
                   DNSPacket.isSuccess(reply.data) {
                    times.append(reply.rtt * 1000)
                }
            }
        }
        return DNSResult(resolver: r, medianMs: times.median,
                         successRate: Double(times.count) / Double(max(attempts, 1)))
    }

    nonisolated static func rank(_ a: DNSResult, _ b: DNSResult) -> Bool {
        switch (a.medianMs, b.medianMs) {
        case let (x?, y?):
            if abs(a.successRate - b.successRate) > 0.15 { return a.successRate > b.successRate }
            return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.resolver.name < b.resolver.name
        }
    }
}
