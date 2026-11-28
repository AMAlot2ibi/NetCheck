import Foundation

// MARK: - البيانات

struct PSPort: Hashable {
    let port: UInt16
    let label: String
}

enum PSCatalog {
    /// بورتات TCP الرسمية لـ PSN + Remote Play
    static let tcpPorts: [PSPort] = [
        PSPort(port: 80, label: "HTTP"),
        PSPort(port: 443, label: "HTTPS"),
        PSPort(port: 3478, label: "PSN"),
        PSPort(port: 3479, label: "PSN"),
        PSPort(port: 3480, label: "PSN"),
        PSPort(port: 9295, label: "Remote Play"),
    ]
    static let officialText = "TCP: 80, 443, 3478, 3479, 3480\nUDP: 3478, 3479, 49152–65535"
}

struct PortResult: Identifiable {
    let port: PSPort
    let open: Bool
    var id: UInt16 { port.port }
}

struct PortMapping: Identifiable {
    let id = UUID()
    let externalPort: Int
    let internalPort: Int
    let proto: String
    let internalClient: String
    let description: String
    let enabled: Bool
}

// MARK: - UPnP: نسأل الراوتر وش البورتات المفتوحة

enum UPnPError: LocalizedError {
    case noResponse, noService, badResponse
    var errorDescription: String? {
        switch self {
        case .noResponse: return "الراوتر ما رد على UPnP (ممكن مقفل من إعداداته، أو IP الراوتر غلط)."
        case .noService: return "الراوتر رد بس ما يدعم إدارة البورتات عن طريق UPnP."
        case .badResponse: return "رد غير مفهوم من الراوتر."
        }
    }
}

struct UPnPGateway {
    let control: URL
    let serviceType: String

    static func find(gateway: String) async throws -> UPnPGateway {
        var location: URL?
        for st in ["urn:schemas-upnp-org:device:InternetGatewayDevice:1",
                   "urn:schemas-upnp-org:device:InternetGatewayDevice:2",
                   "upnp:rootdevice"] {
            if let l = try? await discoverLocation(gateway: gateway, st: st) { location = l; break }
        }
        guard let location else { throw UPnPError.noResponse }

        let (data, _) = try await URLSession.shared.data(from: location)
        let parser = ServiceListParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()

        let base = parser.urlBase.flatMap { URL(string: $0) } ?? location
        for key in ["WANIPConnection:2", "WANIPConnection:1", "WANPPPConnection:1"] {
            if let s = parser.services.first(where: { $0.type.contains(key) }),
               let url = URL(string: s.control, relativeTo: base)?.absoluteURL {
                return UPnPGateway(control: url, serviceType: s.type)
            }
        }
        throw UPnPError.noService
    }

    /// SSDP مباشر للراوتر (Unicast) عشان ما نحتاج صلاحية Multicast من أبل
    private static func discoverLocation(gateway: String, st: String) async throws -> URL {
        let msg = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: \(st)\r\n\r\n"
        let reply = try await UDP.request(host: gateway, port: 1900, payload: Data(msg.utf8), timeout: 2.5)
        let text = String(decoding: reply.data, as: UTF8.self)
        for line in text.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("location:") {
            let value = line.dropFirst("location:".count).trimmingCharacters(in: .whitespaces)
            if let url = URL(string: value) { return url }
        }
        throw UPnPError.noResponse
    }

    func externalIP() async throws -> String? {
        try await soap("GetExternalIPAddress")["NewExternalIPAddress"]
    }

    func portMappings(limit: Int = 64) async -> [PortMapping] {
        var result: [PortMapping] = []
        for i in 0..<limit {
            guard let r = try? await soap("GetGenericPortMappingEntry",
                                          args: ["NewPortMappingIndex": "\(i)"]) else { break }
            result.append(PortMapping(
                externalPort: Int(r["NewExternalPort"] ?? "") ?? 0,
                internalPort: Int(r["NewInternalPort"] ?? "") ?? 0,
                proto: r["NewProtocol"] ?? "?",
                internalClient: r["NewInternalClient"] ?? "?",
                description: r["NewPortMappingDescription"] ?? "",
                enabled: r["NewEnabled"] != "0"))
        }
        return result
    }

    private func soap(_ action: String, args: [String: String] = [:]) async throws -> [String: String] {
        let argXML = args.map { "<\($0.key)>\($0.value)</\($0.key)>" }.joined()
        let body = """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body><u:\(action) xmlns:u="\(serviceType)">\(argXML)</u:\(action)></s:Body>
        </s:Envelope>
        """
        var req = URLRequest(url: control, timeoutInterval: 4)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPAction")
        req.httpBody = Data(body.utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UPnPError.badResponse }
        return FlatXMLParser.parse(data)
    }
}

final class ServiceListParser: NSObject, XMLParserDelegate {
    var services: [(type: String, control: String)] = []
    var urlBase: String?
    private var text = ""
    private var type: String?
    private var control: String?
    private var inService = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        if elementName == "service" { inService = true; type = nil; control = nil }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "serviceType" where inService: type = v
        case "controlURL" where inService: control = v
        case "URLBase": urlBase = v
        case "service":
            if let t = type, let c = control { services.append((t, c)) }
            inService = false
        default: break
        }
        text = ""
    }
}

final class FlatXMLParser: NSObject, XMLParserDelegate {
    private var values: [String: String] = [:]
    private var text = ""

    static func parse(_ data: Data) -> [String: String] {
        let d = FlatXMLParser()
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = true
        p.delegate = d
        p.parse()
        return d.values
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) { text = "" }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !v.isEmpty { values[elementName] = v }
        text = ""
    }
}

// MARK: - الموديل

@MainActor
final class PlayStationModel: ObservableObject {
    @Published var isRunning = false
    @Published var portResults: [PortResult] = []
    @Published var mappings: [PortMapping] = []
    @Published var routerExternalIP: String?
    @Published var publicIP: String?
    @Published var colo: String?
    @Published var upnpError: String?
    @Published var verdict: [String] = []

    func run(psIP: String, gateway: String) async {
        isRunning = true
        defer { isRunning = false }
        verdict = []; upnpError = nil; mappings = []; routerExternalIP = nil; portResults = []

        let ps = psIP.trimmingCharacters(in: .whitespaces)
        async let pubTask = Self.fetchPublicInfo()
        async let upnpTask = Self.fetchUPnP(gateway: gateway)
        async let portsTask = Self.scan(host: ps)
        let (pub, upnp, ports) = await (pubTask, upnpTask, portsTask)

        publicIP = pub.ip
        colo = pub.colo
        portResults = ports

        var lines: [String] = []
        switch upnp {
        case .success(let info):
            routerExternalIP = info.externalIP
            mappings = info.mappings
            if let ext = info.externalIP, let pubIP = pub.ip {
                if NetUtils.isPrivateIPv4(ext) || ext != pubIP {
                    lines.append("⚠️ عندك Double NAT أو CGNAT: الراوتر ياخذ IP داخلي (\(ext)) مو العام. هذا أشهر سبب لـ NAT Type 3. الحل: اطلب من مزود الخدمة IP عام، أو حوّل المودم الثاني إلى Bridge.")
                } else {
                    lines.append("✅ الراوتر ياخذ IP عام مباشرة، ما فيه Double NAT.")
                }
            }
            if !ps.isEmpty {
                let psMaps = info.mappings.filter { $0.internalClient == ps }
                if psMaps.isEmpty {
                    lines.append("ℹ️ البلايستيشن ما فتح أي بورت عن طريق UPnP. شغّله وسوّ \"اختبار اتصال الإنترنت\" فيه ثم أعد الفحص. إذا ما زال فاضي افتح البورتات يدويًا (Port Forwarding).")
                } else {
                    lines.append("✅ البلايستيشن فاتح \(psMaps.count) بورت تلقائيًا (UPnP شغّال) — غالبًا NAT Type 2.")
                }
            }
        case .failure(let e):
            upnpError = e.localizedDescription
            lines.append("ℹ️ ما قدرت أقرأ قائمة UPnP من الجوال. هذا طبيعي حتى لو UPnP شغال: iOS يمنع التطبيقات الموقعة يدويًا من البحث في الشبكة. البورتات المفتوحة تطلع من الراوتر مباشرة تحت.")
        }
        if ps.isEmpty { lines.append("اكتب IP البلايستيشن عشان أفحص بورتاته وأطابقه مع الراوتر.") }
        verdict = lines
    }

    nonisolated static func fetchPublicInfo() async -> (ip: String?, colo: String?) {
        // 1.1.1.1 يجبر IPv4 عشان نقارن صح مع الراوتر
        guard let result = try? await URLSession.shared.data(from: URL(string: "https://1.1.1.1/cdn-cgi/trace")!)
        else { return (nil, nil) }
        var dict: [String: String] = [:]
        for line in String(decoding: result.0, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { dict[String(parts[0])] = String(parts[1]) }
        }
        return (dict["ip"], dict["colo"])
    }

    nonisolated static func fetchUPnP(gateway: String) async
        -> Result<(externalIP: String?, mappings: [PortMapping]), Error> {
        do {
            let igd = try await UPnPGateway.find(gateway: gateway)
            let ext = try? await igd.externalIP()
            let maps = await igd.portMappings()
            return .success((ext, maps))
        } catch {
            return .failure(error)
        }
    }

    nonisolated static func scan(host: String) async -> [PortResult] {
        guard !host.isEmpty else { return [] }
        return await withTaskGroup(of: PortResult.self) { group in
            for p in PSCatalog.tcpPorts {
                group.addTask { PortResult(port: p, open: await PortProbe.tcp(host: host, port: p.port)) }
            }
            var out: [PortResult] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.port.port < $1.port.port }
        }
    }
}
