import SwiftUI
import MapKit
import CoreLocation
import UIKit
import AudioToolbox

// MARK: - البوصلة والموقع

final class CompassManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var heading: Double?
    @Published var location: CLLocation?
    @Published var denied = false
    @Published var accuracy: Double?
    private let lm = CLLocationManager()

    override init() {
        super.init()
        lm.delegate = self
        lm.headingFilter = 1
        lm.desiredAccuracy = kCLLocationAccuracyBest
    }

    func start() {
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        lm.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { lm.startUpdatingHeading() }
    }

    func stop() {
        lm.stopUpdatingHeading()
        lm.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        denied = [.denied, .restricted].contains(m.authorizationStatus)
        if !denied { m.startUpdatingLocation() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        heading = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        accuracy = h.headingAccuracy
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        if let x = l.last { location = x }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

// MARK: - حسابات زوايا

enum Geo {
    static func norm360(_ a: Double) -> Double { let x = a.truncatingRemainder(dividingBy: 360); return x < 0 ? x + 360 : x }
    /// الفرق من a إلى b (موجب = يمين)
    static func diff(_ from: Double, _ to: Double) -> Double {
        var d = norm360(to) - norm360(from)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let φ1 = a.latitude * .pi / 180, φ2 = b.latitude * .pi / 180
        let Δλ = (b.longitude - a.longitude) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return norm360(atan2(y, x) * 180 / .pi)
    }
    static func destination(_ a: CLLocationCoordinate2D, bearing: Double, meters: Double) -> CLLocationCoordinate2D {
        let R = 6_371_000.0, δ = meters / R, θ = bearing * .pi / 180
        let φ1 = a.latitude * .pi / 180, λ1 = a.longitude * .pi / 180
        let φ2 = asin(sin(φ1) * cos(δ) + cos(φ1) * sin(δ) * cos(θ))
        let λ2 = λ1 + atan2(sin(θ) * sin(δ) * cos(φ1), cos(δ) - sin(φ1) * sin(φ2))
        return CLLocationCoordinate2D(latitude: φ2 * 180 / .pi, longitude: λ2 * 180 / .pi)
    }
    static func compassName(_ a: Double) -> String {
        let names = ["شمال", "شمال شرق", "شرق", "جنوب شرق", "جنوب", "جنوب غرب", "غرب", "شمال غرب"]
        return names[Int((norm360(a) + 22.5) / 45) % 8]
    }
}

// MARK: - تقييم الإشارة (5G وزنه أكبر)

enum SignalScore {
    static func n(_ v: Double?, _ lo: Double, _ hi: Double) -> Double? {
        guard let v else { return nil }
        return min(1, max(0, (v - lo) / (hi - lo)))
    }
    static func part(rsrp: String?, sinr: String?) -> Double? {
        let a = n(signalValue(rsrp), -120, -75), b = n(signalValue(sinr), -5, 25)
        switch (a, b) {
        case let (x?, y?): return x * 0.5 + y * 0.5
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return nil
        }
    }
    /// 0...1 — الـ 5G 90% والـ 4G 10%
    static func score(_ s: [String: String]) -> Double? {
        let lte = part(rsrp: s["rsrp"], sinr: s["sinr"])
        let nr = part(rsrp: s["nrrsrp"], sinr: s["nrsinr"])
        switch (nr, lte) {
        case let (x?, y?): return x * 0.9 + y * 0.1
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return nil
        }
    }
    static func color(_ v: Double?) -> Color {
        guard let v else { return Color.white.opacity(0.12) }
        if v >= 0.7 { return Theme.green }
        if v >= 0.5 { return Color(red: 0.75, green: 0.9, blue: 0.35) }
        if v >= 0.35 { return Theme.orange }
        return Color(red: 0.9, green: 0.3, blue: 0.3)
    }
    static func label(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v >= 0.7 { return "ممتاز" }
        if v >= 0.5 { return "جيد" }
        if v >= 0.35 { return "متوسط" }
        return "ضعيف"
    }
}

// MARK: - الأبراج (OpenCelliD)

struct CellTower: Identifiable, Equatable {
    let id: String
    let mnc: Int
    let radio: String
    let site: Int
    var cellIDs: [Int]
    var lat: Double
    var lon: Double
    var samples: Int
    var manual = false
    var coord: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    var operatorName: String {
        switch mnc { case 1: return "STC"; case 3: return "موبايلي"; case 4: return "زين"; default: return "شبكة \(mnc)" }
    }
    var color: UIColor {
        switch mnc {
        case 1: return UIColor(red: 0.50, green: 0.47, blue: 0.87, alpha: 1)
        case 3: return UIColor(red: 0.85, green: 0.35, blue: 0.19, alpha: 1)
        case 4: return UIColor(red: 0.11, green: 0.62, blue: 0.46, alpha: 1)
        default: return .gray
        }
    }
    static func == (a: CellTower, b: CellTower) -> Bool { a.id == b.id }
}

enum OpenCellID {
    enum Failure: Error { case message(String) }

    private static func intValue(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let s = v as? String { return Int(s) }
        return nil
    }
    private static func dbl(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func page(key: String, box: (Double, Double, Double, Double), offset: Int) async throws -> [[String: Any]] {
        var c = URLComponents(string: "https://opencellid.org/cell/getInArea")!
        c.queryItems = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "BBOX", value: String(format: "%.5f,%.5f,%.5f,%.5f", box.0, box.1, box.2, box.3)),
            URLQueryItem(name: "mcc", value: "420"),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "format", value: "json"),
        ]
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = try? JSONSerialization.jsonObject(with: data)
        if let d = obj as? [String: Any], let cells = d["cells"] as? [[String: Any]] { return cells }
        let text = String(data: data, encoding: .utf8) ?? ""
        if code == 429 || text.contains("\"code\":7") { throw Failure.message("خلصت الطلبات اليومية للمفتاح (1000). جرب بكرة.") }
        if code == 403 || text.lowercased().contains("invalid") || text.contains("\"code\":2") { throw Failure.message("المفتاح مرفوض. تأكد إنك نسخته صح.") }
        if code == 503 { throw Failure.message("الموقع مزحوم الحين، جرب بعد شوي.") }
        if text.contains("\"code\":1") || text.lowercased().contains("no cells") || text.contains("\"count\":0") { return [] }
        if obj is [String: Any] { return [] }
        throw Failure.message("رد غير مفهوم من OpenCelliD (\(code)).")
    }

    /// يدور خلية وحدة برقمها (يحتاج TAC)
    static func lookup(key: String, mnc: Int, tac: Int, eci: Int) async -> CellTower? {
        var c = URLComponents(string: "https://opencellid.org/cell/get")!
        c.queryItems = [
            URLQueryItem(name: "key", value: key), URLQueryItem(name: "mcc", value: "420"),
            URLQueryItem(name: "mnc", value: String(mnc)), URLQueryItem(name: "lac", value: String(tac)),
            URLQueryItem(name: "cellid", value: String(eci)), URLQueryItem(name: "radio", value: "LTE"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lat = dbl(d["lat"]), let lon = dbl(d["lon"]) else { return nil }
        return CellTower(id: "\(mnc)-LTE-\(eci / 256)", mnc: mnc, radio: "LTE", site: eci / 256, cellIDs: [eci],
                         lat: lat, lon: lon, samples: intValue(d["samples"]) ?? 0)
    }

    /// يجيب الأبراج حول نقطة (يقسم المنطقة مربعات صغيرة)
    static func towers(key: String, center: CLLocationCoordinate2D, radiusKm: Double) async throws -> [CellTower] {
        let dLat = radiusKm / 111.0
        let dLon = radiusKm / (111.0 * max(0.2, cos(center.latitude * .pi / 180)))
        let tile = 0.015
        let nLat = max(1, Int(ceil(2 * dLat / tile))), nLon = max(1, Int(ceil(2 * dLon / tile)))
        let stepLat = 2 * dLat / Double(nLat), stepLon = 2 * dLon / Double(nLon)
        var raw: [[String: Any]] = []
        for i in 0..<nLat {
            for j in 0..<nLon {
                let box = (center.latitude - dLat + Double(i) * stepLat, center.longitude - dLon + Double(j) * stepLon,
                           center.latitude - dLat + Double(i + 1) * stepLat, center.longitude - dLon + Double(j + 1) * stepLon)
                var offset = 0
                while offset < 200 {
                    let got = try await page(key: key, box: box, offset: offset)
                    raw += got
                    if got.count < 50 { break }
                    offset += 50
                }
            }
        }
        // تجميع الخلايا في مواقع (eNB / gNB)
        var groups: [String: CellTower] = [:]
        var sums: [String: (Double, Double, Int)] = [:]
        var seen = Set<String>()
        for c in raw {
            guard let mnc = intValue(c["mnc"]), let cid = intValue(c["cellid"]),
                  let lat = dbl(c["lat"]), let lon = dbl(c["lon"]) else { continue }
            let radio = (c["radio"] as? String ?? "").uppercased()
            // 4G و 5G بس — نشيل 2G و 3G
            guard radio == "LTE" || radio == "NR" else { continue }
            guard seen.insert("\(mnc)-\(radio)-\(cid)").inserted else { continue }
            let site = radio == "NR" ? cid / 4096 : cid / 256
            let id = "\(mnc)-\(radio)-\(site)"
            let s = sums[id] ?? (0, 0, 0)
            sums[id] = (s.0 + lat, s.1 + lon, s.2 + 1)
            if var t = groups[id] {
                t.cellIDs.append(cid)
                t.samples += intValue(c["samples"]) ?? 0
                groups[id] = t
            } else {
                groups[id] = CellTower(id: id, mnc: mnc, radio: radio, site: site, cellIDs: [cid], lat: lat, lon: lon,
                                       samples: intValue(c["samples"]) ?? 0)
            }
        }
        for (id, s) in sums where s.2 > 0 {
            groups[id]?.lat = s.0 / Double(s.2)
            groups[id]?.lon = s.1 / Double(s.2)
        }
        return Array(groups.values)
    }
}

// MARK: - المواقع المحفوظة

struct SavedPlace: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var lat: Double
    var lon: Double
    var coord: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    var text: String { String(format: "%.6f, %.6f", lat, lon) }
}

final class PlacesStore: ObservableObject {
    @Published var places: [SavedPlace] = [] { didSet { save() } }
    private let key = "savedPlaces"

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let p = try? JSONDecoder().decode([SavedPlace].self, from: d) { places = p }
    }
    private func save() {
        if let d = try? JSONEncoder().encode(places) { UserDefaults.standard.set(d, forKey: key) }
    }
    func add(_ name: String, _ c: CLLocationCoordinate2D) {
        let n = name.trimmingCharacters(in: .whitespaces)
        places.insert(SavedPlace(name: n.isEmpty ? "موقع \(places.count + 1)" : n, lat: c.latitude, lon: c.longitude), at: 0)
    }
    func remove(_ p: SavedPlace) { places.removeAll { $0.id == p.id } }
}

enum CoordParser {
    static func valid(_ a: Double, _ b: Double) -> CLLocationCoordinate2D? {
        (-90...90).contains(a) && (-180...180).contains(b) && !(a == 0 && b == 0) ? CLLocationCoordinate2D(latitude: a, longitude: b) : nil
    }

    private static func first(_ pattern: String, _ t: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = t as NSString
        guard let m = re.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    /// يفهم: 24.7136, 46.6753 — 24°42'49.0"N 46°40'31.1"E — روابط جوجل ماب
    static func parse(_ raw: String) -> CLLocationCoordinate2D? {
        var t = raw.removingPercentEncoding ?? raw
        let arabic = ["٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4", "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9", "،": ",", "٫": "."]
        for (k, v) in arabic { t = t.replacingOccurrences(of: k, with: v) }
        // DMS
        if let g = first(#"(\d{1,2})[°º]\s*(\d{1,2})['′]\s*([\d.]+)?["″]?\s*([NS])[\s,]*(\d{1,3})[°º]\s*(\d{1,2})['′]\s*([\d.]+)?["″]?\s*([EW])"#, t) {
            func dms(_ d: String, _ m: String, _ s: String) -> Double { (Double(d) ?? 0) + (Double(m) ?? 0) / 60 + (Double(s) ?? 0) / 3600 }
            var a = dms(g[0], g[1], g[2]), b = dms(g[4], g[5], g[6])
            if g[3].uppercased() == "S" { a = -a }
            if g[7].uppercased() == "W" { b = -b }
            return valid(a, b)
        }
        // !3d24.7!4d46.6 (مكان الدبوس في روابط جوجل)
        if let g = first(#"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#, t), let a = Double(g[0]), let b = Double(g[1]) { return valid(a, b) }
        // q= / ll= / query= / @
        if let g = first(#"(?:[?&](?:q|ll|query|center|daddr|destination)=|@)(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)"#, t),
           let a = Double(g[0]), let b = Double(g[1]) { return valid(a, b) }
        // أي رقمين عشريين
        if let g = first(#"(-?\d{1,2}\.\d+)\s*[,\s]\s*(-?\d{1,3}\.\d+)"#, t), let a = Double(g[0]), let b = Double(g[1]) { return valid(a, b) }
        return nil
    }

    /// للروابط المختصرة (maps.app.goo.gl): نفتح الرابط ونقرأ الرابط النهائي
    static func resolve(_ raw: String) async -> CLLocationCoordinate2D? {
        if let c = parse(raw) { return c }
        guard let r = raw.range(of: #"https?://\S+"#, options: .regularExpression), let url = URL(string: String(raw[r])) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
        if let final = resp.url?.absoluteString, let c = parse(final) { return c }
        if let html = String(data: data.prefix(300_000), encoding: .utf8), let c = parse(html) { return c }
        return nil
    }
}

// MARK: - نموذج التوجيه

@MainActor
final class AlignModel: ObservableObject {
    struct Bucket { var sum: Double; var count: Int; var avg: Double { sum / Double(count) } }

    @Published var buckets: [Int: Bucket] = [:]       // كل 5 درجات
    @Published var center: Double?
    @Published var scanning = false
    @Published var currentScore: Double?
    @Published var towers: [CellTower] = []
    @Published var loadingTowers = false
    @Published var towerStatus: String?
    @Published var aligned = false

    // وضع "الجوال بيدي": قراءة الراوتر بس
    @Published var history: [Double] = []
    @Published var peak: Double?
    @Published var peakSignal: [String: String] = [:]
    @Published var atPeak = false
    @Published var backToPeak = false
    private var dropped = false

    /// يرجع: 1 = قمة جديدة، 2 = رجع للقمة، 0 = لا شي
    func handSample(_ sc: Double, signal: [String: String]) -> Int {
        history.append(sc)
        if history.count > 90 { history.removeFirst(history.count - 90) }
        guard let p = peak else { peak = sc; peakSignal = signal; atPeak = true; return 0 }
        if sc > p + 0.01 {
            peak = sc; peakSignal = signal; atPeak = true; dropped = false; backToPeak = false
            return 1
        }
        if sc < p * 0.9 { dropped = true; backToPeak = false }
        atPeak = sc >= p * 0.97
        if atPeak && dropped { dropped = false; backToPeak = true; return 2 }
        return 0
    }

    func resetPeak() { history = []; peak = nil; peakSignal = [:]; atPeak = false; backToPeak = false; dropped = false }

    // مرحلتين: 0 يمين ويسار، 1 فوق وتحت — كل وحدة لها قمة
    struct StageState { var history: [Double] = []; var peak: Double?; var peakSignal: [String: String] = [:] }
    @Published var stage = 0
    private var saved: [Int: StageState] = [:]
    var stagePeaks: [Int: Double] { var d = saved.compactMapValues(\.peak); d[stage] = peak; return d }

    func switchStage(_ new: Int) {
        guard new != stage else { return }
        saved[stage] = StageState(history: history, peak: peak, peakSignal: peakSignal)
        let st = saved[new] ?? StageState()
        stage = new
        history = st.history; peak = st.peak; peakSignal = st.peakSignal
        atPeak = false; backToPeak = false; dropped = false
    }

    /// 1 يرتفع، -1 ينزل، 0 ثابت
    var trend: Int {
        guard history.count >= 4 else { return 0 }
        let last = history[history.count - 1]
        let prev = history.suffix(4).dropLast().reduce(0, +) / 3
        if last - prev > 0.015 { return 1 }
        if prev - last > 0.015 { return -1 }
        return 0
    }

    static let step = 5.0

    var best: (heading: Double, score: Double)? {
        guard let b = buckets.filter({ $0.value.count > 0 }).max(by: { $0.value.avg < $1.value.avg }) else { return nil }
        return (Double(b.key) * Self.step, b.value.avg)
    }

    func bucketScore(at heading: Double) -> Double? {
        let k = Int((Geo.norm360(heading) / Self.step).rounded()) % Int(360 / Self.step)
        return buckets[k]?.avg
    }

    func record(heading: Double, score: Double) {
        let k = Int((Geo.norm360(heading) / Self.step).rounded()) % Int(360 / Self.step)
        var b = buckets[k] ?? Bucket(sum: 0, count: 0)
        // آخر القراءات أهم: نخلي المتوسط على آخر 4 تقريبًا
        if b.count >= 4 { b.sum = b.avg * 3; b.count = 3 }
        b.sum += score; b.count += 1
        buckets[k] = b
    }

    func reset(center c: Double?) {
        buckets = [:]
        center = c
        aligned = false
    }

    // أبراج حددها المستخدم بنفسه (تنحفظ على رقم الموقع eNB)
    static let manualKey = "manualTowers"

    func manualTowers() -> [CellTower] {
        let d = UserDefaults.standard.dictionary(forKey: Self.manualKey) as? [String: [String: Double]] ?? [:]
        return d.compactMap { id, v in
            guard let lat = v["lat"], let lon = v["lon"], let mnc = v["mnc"], let site = v["site"] else { return nil }
            return CellTower(id: id, mnc: Int(mnc), radio: "LTE", site: Int(site), cellIDs: [], lat: lat, lon: lon, samples: 0, manual: true)
        }
    }

    func saveManual(mnc: Int, site: Int, at c: CLLocationCoordinate2D) {
        var d = UserDefaults.standard.dictionary(forKey: Self.manualKey) as? [String: [String: Double]] ?? [:]
        d["\(mnc)-LTE-\(site)"] = ["lat": c.latitude, "lon": c.longitude, "mnc": Double(mnc), "site": Double(site)]
        UserDefaults.standard.set(d, forKey: Self.manualKey)
        mergeManual()
    }

    func removeManual(id: String) {
        var d = UserDefaults.standard.dictionary(forKey: Self.manualKey) as? [String: [String: Double]] ?? [:]
        d[id] = nil
        UserDefaults.standard.set(d, forKey: Self.manualKey)
        towers.removeAll { $0.id == id && $0.manual }
        mergeManual()
    }

    /// اليدوي يغلب القاعدة لنفس الموقع
    func mergeManual() {
        let manual = manualTowers()
        let ids = Set(manual.map(\.id))
        towers = towers.filter { !ids.contains($0.id) && !$0.manual } + manual
    }

    var operatorCounts: String {
        let db = towers.filter { !$0.manual }
        return [(1, "STC"), (4, "زين"), (3, "موبايلي")]
            .map { m, n in "\(n) \(db.filter { $0.mnc == m }.count)" }
            .joined(separator: " • ")
    }

    func loadTowers(key: String, at loc: CLLocationCoordinate2D, radiusKm: Double) async {
        guard !key.isEmpty else { towerStatus = "حط مفتاح OpenCelliD عشان تطلع الأبراج."; return }
        loadingTowers = true
        towerStatus = "أجيب الأبراج حولك..."
        do {
            let t = try await OpenCellID.towers(key: key, center: loc, radiusKm: radiusKm)
            towers = t
            mergeManual()
            towerStatus = t.isEmpty ? "ما لقيت أبراج 4G/5G مسجلة في هالنطاق. جرب نطاق أكبر أو حدد برجك بنفسك." : nil
        } catch OpenCellID.Failure.message(let m) {
            towerStatus = "⚠️ " + m
        } catch {
            towerStatus = "⚠️ ما قدرت أتصل بـ OpenCelliD: \(error.localizedDescription)"
        }
        loadingTowers = false
    }
}

// MARK: - الرادار (90 درجة)

struct AlignRadar: View {
    let center: Double
    let heading: Double?
    let best: (heading: Double, score: Double)?
    let scoreAt: (Double) -> Double?
    let aligned: Bool

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2, cy = size.height - 10
            let R = min(size.width / 2 - 24, size.height - 30), r0 = R * 0.22
            func pt(_ rel: Double, _ r: Double) -> CGPoint {
                let a = rel * .pi / 180
                return CGPoint(x: cx + r * sin(a), y: cy - r * cos(a))
            }
            func sector(_ a1: Double, _ a2: Double, _ ri: Double, _ ro: Double) -> Path {
                var p = Path()
                p.move(to: pt(a1, ri))
                p.addLine(to: pt(a1, ro))
                p.addArc(center: CGPoint(x: cx, y: cy), radius: ro, startAngle: .degrees(a1 - 90), endAngle: .degrees(a2 - 90), clockwise: false)
                p.addLine(to: pt(a2, ri))
                p.addArc(center: CGPoint(x: cx, y: cy), radius: ri, startAngle: .degrees(a2 - 90), endAngle: .degrees(a1 - 90), clockwise: true)
                p.closeSubpath()
                return p
            }
            // الشرائح
            var rel = -45.0
            while rel < 45 {
                let h = center + rel + 2.5
                ctx.fill(sector(rel, rel + 5, r0, R), with: .color(SignalScore.color(scoreAt(h))))
                ctx.stroke(sector(rel, rel + 5, r0, R), with: .color(Color(red: 0.05, green: 0.08, blue: 0.13)), lineWidth: 1.5)
                rel += 5
            }
            // حلقات
            for f in [0.48, 0.74] {
                var p = Path()
                p.addArc(center: CGPoint(x: cx, y: cy), radius: R * f, startAngle: .degrees(-135), endAngle: .degrees(-45), clockwise: false)
                ctx.stroke(p, with: .color(.black.opacity(0.35)), lineWidth: 1)
            }
            // تسميات
            for a in [-45.0, 0, 45] {
                let t = Text("\(Int(Geo.norm360(center + a).rounded()))°").font(.pulse(size: 11)).foregroundColor(.white.opacity(0.7))
                ctx.draw(t, at: pt(a, R + 14))
            }
            // أفضل اتجاه
            if let b = best {
                let d = Geo.diff(center, b.heading)
                if abs(d) <= 45 {
                    let p = pt(d, R - 8)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(Theme.mint))
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(.black.opacity(0.6)), lineWidth: 2)
                    ctx.draw(Text("الأقوى").font(.pulse(size: 11, weight: .semibold)).foregroundColor(Theme.text), at: pt(d, R - 28))
                }
            }
            // السهم
            if let h = heading {
                let d = max(-47, min(47, Geo.diff(center, h)))
                let col: Color = aligned ? Theme.green : Theme.text
                var line = Path()
                line.move(to: CGPoint(x: cx, y: cy))
                line.addLine(to: pt(d, R - 14))
                ctx.stroke(line, with: .color(col), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                var head = Path()
                head.move(to: pt(d, R - 2))
                head.addLine(to: pt(d - 4.5, R - 22))
                head.addLine(to: pt(d + 4.5, R - 22))
                head.closeSubpath()
                ctx.fill(head, with: .color(col))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: cx - 10, y: cy - 10, width: 20, height: 20)), with: .color(aligned ? Theme.green : Theme.cyan))
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - خريطة الأبراج

final class PlaceAnnotation: MKPointAnnotation {
    var temp = false
}

final class TowerAnnotation: MKPointAnnotation {
    var towerID = ""
    var tint: UIColor = .gray
    var serving = false
    var aimed = false
}

struct TowerMapView: UIViewRepresentable {
    let user: CLLocationCoordinate2D?
    let heading: Double?
    let bestHeading: Double?
    let towers: [CellTower]
    let servingID: String?
    let aimedID: String?
    let radiusKm: Double
    var satellite = false
    var places: [SavedPlace] = []
    var marker: CLLocationCoordinate2D? = nil
    var focus: CLLocationCoordinate2D? = nil
    var focusToken = 0
    var onLongPress: (CLLocationCoordinate2D) -> Void = { _ in }
    var onCenter: (CLLocationCoordinate2D) -> Void = { _ in }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onLongPress: (CLLocationCoordinate2D) -> Void = { _ in }
        var onCenter: (CLLocationCoordinate2D) -> Void = { _ in }
        var lastSatellite: Bool?
        var placesSig = ""
        var lastFocus = 0

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map = g.view as? MKMapView else { return }
            onLongPress(map.convert(g.location(in: map), toCoordinateFrom: map))
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let c = mapView.centerCoordinate
            DispatchQueue.main.async { self.onCenter(c) }
        }

        var towerSig = ""
        var coneHeading: Double = -999
        var bestSig = ""
        var centered = false
        var cone: MKPolygon?
        var bestLine: MKPolyline?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let p = overlay as? MKPolygon {
                let r = MKPolygonRenderer(polygon: p)
                r.fillColor = UIColor.white.withAlphaComponent(0.18)
                r.strokeColor = UIColor.white.withAlphaComponent(0.7)
                r.lineWidth = 1
                return r
            }
            if let l = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: l)
                r.strokeColor = UIColor(red: 0.6, green: 0.9, blue: 0.4, alpha: 0.95)
                r.lineWidth = 3
                r.lineDashPattern = [6, 4]
                return r
            }
            if let c = overlay as? MKCircle {
                let r = MKCircleRenderer(circle: c)
                r.strokeColor = UIColor.white.withAlphaComponent(0.15)
                r.lineWidth = 1
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let p = annotation as? PlaceAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "place") as? MKMarkerAnnotationView
                    ?? MKMarkerAnnotationView(annotation: p, reuseIdentifier: "place")
                v.annotation = p
                v.canShowCallout = true
                v.markerTintColor = p.temp ? .systemRed : .systemYellow
                v.glyphImage = UIImage(systemName: p.temp ? "mappin" : "star.fill")
                v.displayPriority = .required
                return v
            }
            guard let t = annotation as? TowerAnnotation else { return nil }
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: "tower") as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: t, reuseIdentifier: "tower")
            v.annotation = t
            v.canShowCallout = true
            v.markerTintColor = t.serving ? UIColor(red: 0.3, green: 0.85, blue: 0.4, alpha: 1) : t.tint
            v.glyphImage = UIImage(systemName: t.serving ? "antenna.radiowaves.left.and.right" : "dot.radiowaves.up.forward")
            v.displayPriority = (t.serving || t.aimed) ? .required : .defaultHigh
            v.transform = (t.serving || t.aimed) ? CGAffineTransform(scaleX: 1.25, y: 1.25) : .identity
            v.alpha = t.aimed || t.serving ? 1 : 0.85
            return v
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        if #available(iOS 16.0, *) {
            let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            cfg.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = cfg
        } else {
            map.mapType = .mutedStandard
            map.pointOfInterestFilter = .excludingAll
        }
        map.showsUserLocation = true
        map.showsCompass = false
        map.showsBuildings = false
        map.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPress(_:))))
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let co = context.coordinator
        co.onLongPress = onLongPress
        co.onCenter = onCenter
        if co.lastSatellite != satellite {
            co.lastSatellite = satellite
            if #available(iOS 16.0, *) {
                if satellite {
                    let cfg = MKHybridMapConfiguration(elevationStyle: .flat)
                    cfg.pointOfInterestFilter = .excludingAll
                    map.preferredConfiguration = cfg
                } else {
                    let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                    cfg.pointOfInterestFilter = .excludingAll
                    map.preferredConfiguration = cfg
                }
            } else {
                map.mapType = satellite ? .hybrid : .mutedStandard
            }
        }
        if focusToken != co.lastFocus, let f = focus {
            co.lastFocus = focusToken
            co.centered = true
            map.setRegion(MKCoordinateRegion(center: f, latitudinalMeters: 700, longitudinalMeters: 700), animated: true)
        }
        let psig = places.map { "\($0.id)\($0.name)" }.joined(separator: ",") + "|" + (marker.map { "\($0.latitude),\($0.longitude)" } ?? "")
        if psig != co.placesSig {
            co.placesSig = psig
            map.removeAnnotations(map.annotations.filter { $0 is PlaceAnnotation })
            for p in places {
                let a = PlaceAnnotation(); a.coordinate = p.coord; a.title = p.name; a.subtitle = p.text
                map.addAnnotation(a)
            }
            if let m = marker {
                let a = PlaceAnnotation(); a.coordinate = m; a.temp = true
                a.title = "الموقع المختار"; a.subtitle = String(format: "%.6f, %.6f", m.latitude, m.longitude)
                map.addAnnotation(a)
            }
        }
        if let u = user, !co.centered {
            co.centered = true
            map.setRegion(MKCoordinateRegion(center: u, latitudinalMeters: radiusKm * 2200, longitudinalMeters: radiusKm * 2200), animated: false)
        }
        // الأبراج
        let sig = towers.map { "\($0.id)\($0.manual ? "m\($0.lat)" : "")" }.joined(separator: ",") + "|\(servingID ?? "")|\(aimedID ?? "")|\(radiusKm)"
        if sig != co.towerSig {
            co.towerSig = sig
            map.removeAnnotations(map.annotations.filter { $0 is TowerAnnotation })
            map.removeOverlays(map.overlays.filter { $0 is MKCircle })
            if let u = user { map.addOverlay(MKCircle(center: u, radius: radiusKm * 1000)) }
            for t in towers {
                let a = TowerAnnotation()
                a.coordinate = t.coord
                a.towerID = t.id
                a.tint = t.color
                a.serving = t.id == servingID
                a.aimed = t.id == aimedID
                a.title = (a.serving ? "متصل • " : "") + "\(t.operatorName) \(t.radio == "NR" ? "5G" : "4G")" + (t.manual ? " (حددته أنت)" : "")
                if let u = user {
                    let d = CLLocation(latitude: u.latitude, longitude: u.longitude).distance(from: CLLocation(latitude: t.lat, longitude: t.lon))
                    a.subtitle = String(format: "%.2f كم • %.0f° • موقع %d", d / 1000, Geo.bearing(u, t.coord), t.site)
                }
                map.addAnnotation(a)
            }
        }
        // مخروط الاتجاه
        if let u = user, let h = heading, abs(Geo.diff(co.coneHeading, h)) >= 2 {
            co.coneHeading = h
            if let c = co.cone { map.removeOverlay(c) }
            let len = radiusKm * 1000
            var pts = [u]
            for a in stride(from: -8.0, through: 8.0, by: 4) { pts.append(Geo.destination(u, bearing: h + a, meters: len)) }
            let poly = MKPolygon(coordinates: pts, count: pts.count)
            co.cone = poly
            map.addOverlay(poly)
        }
        // خط أقوى اتجاه
        let bs = bestHeading.map { "\(Int($0))" } ?? ""
        if let u = user, bs != co.bestSig {
            co.bestSig = bs
            if let l = co.bestLine { map.removeOverlay(l) ; co.bestLine = nil }
            if let b = bestHeading {
                let pts = [u, Geo.destination(u, bearing: b, meters: radiusKm * 1000)]
                let l = MKPolyline(coordinates: pts, count: 2)
                co.bestLine = l
                map.addOverlay(l)
            }
        }
    }
}

// MARK: - الشاشة

struct AntennaAlignView: View {
    @EnvironmentObject var router: RouterController
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var compass = CompassManager()
    @StateObject private var model = AlignModel()
    @State private var keyInput = ""
    @State private var apiKey = Keychain.get("opencellid") ?? ""
    @State private var editingKey = false
    @AppStorage("alignRadiusKm") private var radiusKm = 2.0
    @AppStorage("alignSavedHeading") private var savedHeading = -1.0
    @AppStorage("alignSavedScore") private var savedScore = 0.0
    @AppStorage("alignHandMode") private var handMode = true
    @AppStorage("alignSatellite") private var satellite = false
    @State private var pressed: CLLocationCoordinate2D?
    @State private var showPinDialog = false
    @State private var mapCenter: CLLocationCoordinate2D?
    @State private var fetchedOnce = false
    @StateObject private var places = PlacesStore()
    @State private var showFullMap = false
    @State private var coordText = ""
    @State private var coordStatus: String?
    @State private var focus: CLLocationCoordinate2D?
    @State private var focusToken = 0
    @State private var placeName = ""

    private var s: [String: String] { router.signal }
    private var userCoord: CLLocationCoordinate2D? { compass.location?.coordinate }

    private var servingMNC: Int? { router.plmnNumeric.flatMap { $0.count >= 5 ? Int($0.dropFirst(3)) : nil } }
    private var servingECI: Int? {
        guard let raw = s["cell_id"], !raw.isEmpty else { return nil }
        return Int(raw) ?? Int(raw, radix: 16)
    }
    private var servingTAC: Int? {
        guard let raw = s["tac"] ?? s["lac"] ?? s["TAC"], !raw.isEmpty else { return nil }
        return Int(raw) ?? Int(raw, radix: 16)
    }
    private var servingOperator: String {
        switch servingMNC { case 1: return "STC"; case 3: return "موبايلي"; case 4: return "زين"; default: return "شبكتك" }
    }

    private var servingTower: CellTower? {
        let mnc = servingMNC
        guard let eci = servingECI else { return nil }
        let candidates = model.towers.filter { mnc == nil || $0.mnc == mnc }
        if let t = candidates.first(where: { $0.cellIDs.contains(eci) }) { return t }
        return candidates.first(where: { $0.radio == "LTE" && $0.site == eci / 256 })
    }

    /// الخط الأخضر: للبرج المتصل، وإلا أقوى اتجاه من المسح، وإلا المحفوظ
    private var lineHeading: Double? {
        servingBearing ?? model.best?.heading ?? (savedHeading >= 0 ? savedHeading : nil)
    }

    private var servingBearing: Double? {
        guard let u = userCoord, let t = servingTower else { return nil }
        return Geo.bearing(u, t.coord)
    }

    private var hasNR: Bool { signalValue(s["nrrsrp"]) != nil || signalValue(s["nrsinr"]) != nil }

    private var aimedTower: CellTower? {
        guard !handMode else { return nil }
        guard let u = userCoord, let h = compass.heading else { return nil }
        let withDiff = model.towers.map { ($0, abs(Geo.diff(h, Geo.bearing(u, $0.coord)))) }.filter { $0.1 <= 7 }
        return withDiff.min(by: { $0.1 < $1.1 })?.0
    }

    private func distanceKm(_ t: CellTower) -> Double? {
        guard let u = userCoord else { return nil }
        return CLLocation(latitude: u.latitude, longitude: u.longitude).distance(from: CLLocation(latitude: t.lat, longitude: t.lon)) / 1000
    }

    private var hint: String {
        guard compass.heading != nil else { return "البوصلة مو متاحة. حرّك الجوال على شكل 8 عشان تتعاير." }
        guard model.scanning else { return model.best == nil ? "اضغط \"ابدأ المسح\" ولف الأنتينا ببطء يمين ويسار." : "المسح موقف. تقدر ترجع للاتجاه الأخضر." }
        guard let b = model.best, let h = compass.heading, b.score > 0 else { return "لف ببطء… أقرأ الإشارة." }
        if model.aligned { return "ممتاز: ثبّت هنا" }
        let d = Geo.diff(h, b.heading)
        if abs(d) <= 5 { return "قريب… ثبّت شوي" }
        return d > 0 ? "لف يمين \(Int(abs(d)))°" : "لف يسار \(Int(abs(d)))°"
    }

    var body: some View {
        ZStack {
            GlassBackground()
            ScreenScroll {
                ScreenHeader(title: "توجيه الأنتينا", subtitle: router.operatorName ?? "5G أولًا، بعدها 4G") {
                    Button("تم") { presentationMode.wrappedValue.dismiss() }
                        .buttonStyle(SecondaryGlassButtonStyle())
                }

                if compass.denied {
                    Text("⚠️ اسمح للتطبيق بالموقع من الإعدادات عشان تطلع الخريطة والبوصلة.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.orange)
                }
                if let e = router.advancedError { Text(e).font(.pulse(size: 13)).foregroundColor(Theme.orange) }

                // القراءات
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    SignalTile(title: "5G RSRP", raw: s["nrrsrp"], q: quality(signalValue(s["nrrsrp"]), excellent: -80, good: -90, fair: -100))
                    SignalTile(title: "5G SINR", raw: s["nrsinr"], q: quality(signalValue(s["nrsinr"]), excellent: 20, good: 13, fair: 0))
                    SignalTile(title: "4G RSRP", raw: s["rsrp"], q: quality(signalValue(s["rsrp"]), excellent: -80, good: -90, fair: -100))
                    SignalTile(title: "4G SINR", raw: s["sinr"], q: quality(signalValue(s["sinr"]), excellent: 20, good: 13, fair: 0))
                }

                Picker("", selection: $handMode) {
                    Text("الجوال بيدي").tag(true)
                    Text("الجوال على الأنتينا").tag(false)
                }
                .pickerStyle(.segmented)

                if handMode { handCard }

                // الرادار
                if !handMode {
                GlassCard(highlighted: model.aligned) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("التقييم الحالي").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                            Text(model.currentScore.map { "\(Int($0 * 100))% • \(SignalScore.label($0))" } ?? "—")
                                .font(.pulse(size: 18, weight: .bold, design: .rounded))
                                .foregroundColor(SignalScore.color(model.currentScore))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("الاتجاه").font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                            Text(compass.heading.map { "\(Int($0))° \(Geo.compassName($0))" } ?? "—")
                                .font(.pulse(size: 18, weight: .bold, design: .rounded)).foregroundColor(Theme.text)
                        }
                    }
                    AlignRadar(center: model.center ?? compass.heading ?? 0,
                               heading: compass.heading,
                               best: model.best,
                               scoreAt: { model.bucketScore(at: $0) },
                               aligned: model.aligned)
                        .frame(height: 210)
                    Text(hint)
                        .font(.pulse(size: 17, weight: .semibold))
                        .foregroundColor(model.aligned ? Theme.green : Theme.text)
                        .frame(maxWidth: .infinity)
                    if let b = model.best {
                        Text("أقوى اتجاه \(Int(b.heading))° \(Geo.compassName(b.heading)) • \(Int(b.score * 100))%")
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText).frame(maxWidth: .infinity)
                    }
                    if savedHeading >= 0 {
                        Text("المحفوظ: \(Int(savedHeading))° \(Geo.compassName(savedHeading)) • \(Int(savedScore * 100))%")
                            .font(.pulse(size: 13)).foregroundColor(Theme.mint).frame(maxWidth: .infinity)
                    }
                    HStack(spacing: 8) {
                        Button(model.scanning ? "وقّف المسح" : "ابدأ المسح") {
                            if model.scanning { model.scanning = false }
                            else {
                                if model.best == nil || model.center == nil { model.reset(center: compass.heading) }
                                model.scanning = true
                            }
                        }
                        .buttonStyle(PrimaryGlassButtonStyle())
                        Button("مسح جديد") { model.reset(center: compass.heading); model.scanning = true }
                            .buttonStyle(SecondaryGlassButtonStyle())
                    }
                    HStack(spacing: 8) {
                        Button("وسّط على اتجاهي") { model.center = compass.heading }
                            .buttonStyle(SecondaryGlassButtonStyle())
                        Button("احفظ الأقوى") {
                            if let b = model.best { savedHeading = b.heading; savedScore = b.score }
                        }
                        .buttonStyle(SecondaryGlassButtonStyle())
                        .disabled(model.best == nil)
                    }
                    if let acc = compass.accuracy, acc > 15 {
                        Text("⚠️ البوصلة غير دقيقة (±\(Int(acc))°). بعّد الجوال عن الحديد وحرّكه على شكل 8.")
                            .font(.pulse(size: 13)).foregroundColor(Theme.orange)
                    }
                }
                }

                // الخريطة
                GlassCard(title: "الأبراج حولك", icon: "map") {
                    Picker("", selection: $radiusKm) {
                        Text("1 كم").tag(1.0)
                        Text("2 كم").tag(2.0)
                        Text("3 كم").tag(3.0)
                    }
                    .pickerStyle(.segmented)

                    Toggle("صور القمر الصناعي", isOn: $satellite)
                        .font(.pulse(size: 14))
                        .tint(Theme.cyan)

                    coordBar

                    towerMap(full: false)
                        .frame(height: 340)
                        .overlay(alignment: .topTrailing) {
                            Button { showFullMap = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.pulse(size: 15, weight: .semibold))
                                    .foregroundColor(Theme.text)
                                    .frame(width: 40, height: 40)
                                    .glass(cornerRadius: 20)
                            }
                            .padding(10)
                            .accessibilityLabel("خريطة كاملة")
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .environment(\.layoutDirection, .leftToRight)

                    if let st = model.towerStatus { Text(st).font(.pulse(size: 13)).foregroundColor(Theme.orange) }
                    if fetchedOnce && !model.loadingTowers {
                        Text("في القاعدة: \(model.operatorCounts)").font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                    Text("البرج مو طالع؟ امشِ على الخط الأخضر بالقمر الصناعي، وإذا شفت العمود اضغط عليه ضغطة طويلة.")
                        .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)

                    if let t = aimedTower {
                        towerRow(t, title: t.id == servingTower?.id ? "السهم على البرج المتصل" : "السهم على برج")
                    }
                    if let t = servingTower {
                        if t.id != aimedTower?.id {
                            towerRow(t, title: handMode ? "البرج المتصل • وجّه الأنتينا على الخط الأخضر" : "البرج المتصل")
                        }
                    } else if fetchedOnce, let cid = s["cell_id"] {
                        Text("برجك (\(servingOperator) • Cell ID \(cid)) مو مسجل في القاعدة. حدده بنفسك بضغطة طويلة على الخريطة.")
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                    if let t = servingTower, t.manual {
                        Button("احذف موقع البرج اللي حددته") { model.removeManual(id: t.id) }
                            .buttonStyle(SecondaryGlassButtonStyle())
                    }
                    Button("افتح هالمكان في Google Maps") { openGoogleMaps(mapCenter ?? userCoord) }
                        .buttonStyle(SecondaryGlassButtonStyle())

                    HStack(spacing: 8) {
                        Button(model.loadingTowers ? "جاري..." : "حدّث الأبراج") { Task { await fetchTowers() } }
                            .buttonStyle(SecondaryGlassButtonStyle())
                            .disabled(model.loadingTowers || userCoord == nil)
                        Button(editingKey ? "إلغاء" : "مفتاح OpenCelliD") { editingKey.toggle(); keyInput = apiKey }
                            .buttonStyle(SecondaryGlassButtonStyle())
                    }
                    if apiKey.isEmpty || editingKey {
                        FieldLabel("مفتاح OpenCelliD (pk...)")
                        GlassField(placeholder: "pk.xxxxxxxx", text: $keyInput, keyboard: .asciiCapable)
                        Button("احفظ المفتاح") {
                            apiKey = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            Keychain.set(apiKey, for: "opencellid")
                            editingKey = false
                            Task { await fetchTowers() }
                        }
                        .buttonStyle(PrimaryGlassButtonStyle())
                    }
                    legend
                    Text("بيانات الأبراج من OpenCelliD (opencellid.org) بترخيص CC BY-SA 4.0")
                        .font(.pulse(size: 10)).foregroundColor(Theme.secondaryText)
                        .frame(maxWidth: .infinity)
                }

                placesCard

                if !router.neighborCells.isEmpty {
                    GlassCard(title: "خلايا جارة يلقطها الراوتر", icon: "dot.radiowaves.left.and.right") {
                        ForEach(Array(router.neighborCells.prefix(12).enumerated()), id: \.offset) { _, c in
                            HStack {
                                Text("PCI \(c["pci"] ?? c["PCI"] ?? "—")").font(.pulse(size: 14, weight: .semibold))
                                Spacer()
                                Text([c["band"], c["earfcn"] ?? c["arfcn"] ?? c["freq"], c["rsrp"] ?? c["RSRP"]].compactMap { $0 }.joined(separator: " • "))
                                    .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            .foregroundColor(Theme.text)
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear { compass.start(); model.mergeManual(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { compass.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: radiusKm) { _ in Task { await fetchTowers() } }
        .fullScreenCover(isPresented: $showFullMap) { fullMap }
        .confirmationDialog("وش تبي تسوي بهالمكان؟",
                            isPresented: $showPinDialog, titleVisibility: .visible) {
            if let c = pressed {
                Button("احفظه في المواقع") { places.add("", c) }
            }
            if let eci = servingECI, let c = pressed {
                Button("هذا البرج المتصل (\(servingOperator) • موقع \(eci / 256))") {
                    model.saveManual(mnc: servingMNC ?? 0, site: eci / 256, at: c)
                }
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text(pressed.map { String(format: "%.6f, %.6f", $0.latitude, $0.longitude) } ?? "")
        }
        .task {
            if router.plmnNumeric == nil { await router.loadPLMN() }
            var n = 0
            let haptic = UINotificationFeedbackGenerator()
            while !Task.isCancelled {
                await router.refreshSignal()
                let sc = SignalScore.score(router.signal)
                model.currentScore = sc
                if handMode, let sc {
                    switch model.handSample(sc, signal: router.signal) {
                    case 1: haptic.notificationOccurred(.success); AudioServicesPlaySystemSound(1057)
                    case 2: haptic.notificationOccurred(.success); AudioServicesPlaySystemSound(1054)
                    default: break
                    }
                }
                if model.scanning, let h = compass.heading, let sc {
                    if model.center == nil { model.center = h }
                    model.record(heading: h, score: sc)
                }
                // هل وصلنا لأقوى اتجاه؟
                var nowAligned = false
                if let b = model.best, let h = compass.heading, let sc, b.score >= 0.35 {
                    nowAligned = abs(Geo.diff(h, b.heading)) <= 5 && sc >= b.score * 0.95
                }
                if nowAligned && !model.aligned { haptic.notificationOccurred(.success) }
                model.aligned = nowAligned
                if n % 10 == 0 { await router.refreshNeighbors() }
                if n == 3 && model.towers.isEmpty && !apiKey.isEmpty { await fetchTowers() }
                n += 1
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    private func primary(_ sig: [String: String]) -> (name: String, rsrp: Double?, sinr: Double?) {
        if signalValue(sig["nrrsrp"]) != nil { return ("5G", signalValue(sig["nrrsrp"]), signalValue(sig["nrsinr"])) }
        return ("4G", signalValue(sig["rsrp"]), signalValue(sig["sinr"]))
    }

    private var handCard: some View {
        let sc = model.currentScore
        let peak = model.peak
        let cur = primary(s), pk = primary(model.peakSignal)
        let dRSRP: Double? = { if let a = cur.rsrp, let b = pk.rsrp { return a - b }; return nil }()
        return GlassCard(highlighted: model.atPeak) {
            Picker("", selection: Binding(get: { model.stage }, set: { model.switchStage($0) })) {
                Text("١- يمين ويسار").tag(0)
                Text("٢- فوق وتحت").tag(1)
            }
            .pickerStyle(.segmented)

            PeakGauge(value: sc, peak: peak, atPeak: model.atPeak)
                .frame(height: 190)

            HStack(spacing: 10) {
                Image(systemName: model.trend > 0 ? "arrow.up.circle.fill" : model.trend < 0 ? "arrow.down.circle.fill" : "equal.circle.fill")
                    .font(.pulse(size: 30))
                    .foregroundColor(model.trend > 0 ? Theme.green : model.trend < 0 ? .red : Theme.secondaryText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.trend > 0 ? "ترتفع" : model.trend < 0 ? "تنزل" : "ثابتة")
                        .font(.pulse(size: 16, weight: .semibold)).foregroundColor(Theme.text)
                    if let d = dRSRP, peak != nil {
                        Text(abs(d) < 1 ? "على القمة" : String(format: "تحت القمة بـ %.0f dB", abs(d)))
                            .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                    }
                }
                Spacer()
            }

            Text(model.backToPeak && model.atPeak ? "رجعت للقمة: ثبّت هنا" :
                 model.atPeak ? "على أعلى قراءة: ثبّت" :
                 (peak == nil ? (model.stage == 0 ? "حرّك الأنتينا يمين ويسار ببطء" : "ميّل الأنتينا فوق وتحت ببطء")
                              : "ارجع لين الإبرة تلمس الخط الأخضر"))
                .font(.pulse(size: 18, weight: .bold))
                .foregroundColor(model.atPeak ? Theme.green : Theme.text)
                .frame(maxWidth: .infinity)

            // الحين مقابل القمة
            VStack(spacing: 6) {
                HStack {
                    Text("").frame(maxWidth: .infinity, alignment: .leading)
                    Text("الحين").frame(width: 80)
                    Text("القمة").frame(width: 80).foregroundColor(Theme.green)
                }
                .font(.pulse(size: 12, weight: .semibold)).foregroundColor(Theme.secondaryText)
                compareRow("5G RSRP", s["nrrsrp"], model.peakSignal["nrrsrp"])
                compareRow("5G SINR", s["nrsinr"], model.peakSignal["nrsinr"])
                compareRow("4G RSRP", s["rsrp"], model.peakSignal["rsrp"])
                compareRow("4G SINR", s["sinr"], model.peakSignal["sinr"])
            }

            Sparkline(values: model.history.map { $0 * 100 })
                .frame(height: 50)
                .environment(\.layoutDirection, .leftToRight)

            if let p0 = model.stagePeaks[0], let p1 = model.stagePeaks[1] {
                Text("قمة يمين ويسار \(Int(p0 * 100))% • قمة فوق وتحت \(Int(p1 * 100))%")
                    .font(.pulse(size: 13)).foregroundColor(Theme.mint).frame(maxWidth: .infinity)
            }
            Text("التقييم: 5G بوزن 90% و4G بوزن 10%، من RSRP وSINR. فيه صوت واهتزاز مع كل قمة جديدة.")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            Button("صفّر قمة هالمرحلة") { model.resetPeak() }
                .buttonStyle(SecondaryGlassButtonStyle())
        }
    }

    private func compareRow(_ title: String, _ now: String?, _ pk: String?) -> some View {
        HStack {
            Text(title).frame(maxWidth: .infinity, alignment: .leading).foregroundColor(Theme.secondaryText)
            Text(now ?? "—").frame(width: 80).foregroundColor(Theme.text)
            Text(pk ?? "—").frame(width: 80).foregroundColor(Theme.green)
        }
        .font(.pulse(size: 13, weight: .medium, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func fetchTowers() async {
        guard let u = userCoord else { model.towerStatus = "أنتظر موقعك..."; return }
        await model.loadTowers(key: apiKey, at: u, radiusKm: radiusKm)
        fetchedOnce = true
        // برجك مو طالع؟ ندوره مباشرة برقمه
        if servingTower == nil, !apiKey.isEmpty, let mnc = servingMNC, let tac = servingTAC, let eci = servingECI,
           let t = await OpenCellID.lookup(key: apiKey, mnc: mnc, tac: tac, eci: eci) {
            if !model.towers.contains(where: { $0.id == t.id }) { model.towers.append(t) }
        }
    }

    private func towerMap(full: Bool) -> some View {
        TowerMapView(user: userCoord, heading: handMode ? nil : compass.heading,
                     bestHeading: handMode ? lineHeading : (model.best?.heading ?? lineHeading),
                     towers: model.towers, servingID: servingTower?.id, aimedID: aimedTower?.id, radiusKm: radiusKm,
                     satellite: satellite, places: places.places, marker: pressed,
                     focus: focus, focusToken: focusToken,
                     onLongPress: { c in
                         pressed = c
                         if !full { showPinDialog = true }
                     },
                     onCenter: { mapCenter = $0 })
    }

    private func go(to c: CLLocationCoordinate2D, pin: Bool) {
        if pin { pressed = c }
        focus = c
        focusToken += 1
    }

    private func pasteAndGo() {
        if let t = UIPasteboard.general.string, !t.isEmpty { coordText = t }
        Task { await goToText() }
    }

    private func goToText() async {
        let t = coordText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { coordStatus = "انسخ الإحداثيات من جوجل ماب أول."; return }
        coordStatus = "أدور المكان..."
        if let c = await CoordParser.resolve(t) {
            go(to: c, pin: true)
            coordStatus = String(format: "✓ %.6f, %.6f", c.latitude, c.longitude)
        } else {
            coordStatus = "⚠️ ما فهمت الإحداثيات. انسخها من جوجل ماب مثل: 24.7136, 46.6753"
        }
    }

    private var coordBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                GlassField(placeholder: "الصق إحداثيات أو رابط جوجل ماب", text: $coordText, keyboard: .numbersAndPunctuation)
                    .environment(\.layoutDirection, .leftToRight)
                    .onSubmit { Task { await goToText() } }
                Button("الصق") { pasteAndGo() }
                    .buttonStyle(PrimaryGlassButtonStyle())
                    .fixedSize()
            }
            if let st = coordStatus {
                Text(st).font(.pulse(size: 13)).foregroundColor(st.hasPrefix("⚠️") ? Theme.orange : Theme.green)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    private func placeInfo(_ c: CLLocationCoordinate2D) -> String {
        guard let u = userCoord else { return String(format: "%.6f, %.6f", c.latitude, c.longitude) }
        let d = CLLocation(latitude: u.latitude, longitude: u.longitude).distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
        let b = Geo.bearing(u, c)
        return String(format: "%.2f كم • %.0f° ", d / 1000, b) + Geo.compassName(b)
    }

    private var placesCard: some View {
        GlassCard(title: "المواقع المحفوظة", icon: "star.fill") {
            if places.places.isEmpty {
                Text("افتح الخريطة الكاملة واضغط ضغطة طويلة على أي مكان، أو الصق إحداثيات من جوجل ماب، وبعدها احفظ.")
                    .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            }
            ForEach(places.places) { p in
                HStack(spacing: 10) {
                    Button { go(to: p.coord, pin: false) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.name).font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                            Text(placeInfo(p.coord)).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
                            Text(p.text).font(.pulse(size: 11, design: .monospaced)).foregroundColor(Theme.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button { go(to: p.coord, pin: false) } label: { Label("روح له في الخريطة", systemImage: "scope") }
                        Button { openGoogleMaps(p.coord) } label: { Label("افتح في Google Maps", systemImage: "map") }
                        Button { UIPasteboard.general.string = p.text } label: { Label("انسخ الإحداثيات", systemImage: "doc.on.doc") }
                        if let eci = servingECI {
                            Button { model.saveManual(mnc: servingMNC ?? 0, site: eci / 256, at: p.coord) } label: {
                                Label("خلّه البرج المتصل", systemImage: "antenna.radiowaves.left.and.right")
                            }
                        }
                        Button(role: .destructive) { places.remove(p) } label: { Label("احذف", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.pulse(size: 22)).foregroundColor(Theme.cyan)
                    }
                }
                .padding(10)
                .glass(cornerRadius: 14)
            }
        }
    }

    private var fullMap: some View {
        ZStack {
            towerMap(full: true)
                .environment(\.layoutDirection, .leftToRight)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button("تم") { showFullMap = false }
                        .buttonStyle(PrimaryGlassButtonStyle())
                    Spacer()
                    Button { satellite.toggle() } label: {
                        Image(systemName: satellite ? "map" : "globe.americas.fill").frame(width: 20)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                    Button { if let u = userCoord { go(to: u, pin: false) } } label: {
                        Image(systemName: "location.fill").frame(width: 20)
                    }
                    .buttonStyle(SecondaryGlassButtonStyle())
                }
                coordBar
                    .padding(10)
                    .glass(cornerRadius: 18)
                Spacer()
                if let c = pressed {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("الموقع المختار").font(.pulse(size: 15, weight: .semibold)).foregroundColor(Theme.text)
                        Text(String(format: "%.6f, %.6f", c.latitude, c.longitude))
                            .font(.pulse(size: 13, design: .monospaced)).foregroundColor(Theme.secondaryText)
                            .environment(\.layoutDirection, .leftToRight)
                        Text(placeInfo(c)).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                        GlassField(placeholder: "اسم الموقع (مثلًا: برج موبايلي)", text: $placeName, keyboard: .default)
                        HStack(spacing: 8) {
                            Button("احفظ") { places.add(placeName, c); placeName = ""; pressed = nil }
                                .buttonStyle(PrimaryGlassButtonStyle())
                            if let eci = servingECI {
                                Button("البرج المتصل") { model.saveManual(mnc: servingMNC ?? 0, site: eci / 256, at: c); pressed = nil }
                                    .buttonStyle(SecondaryGlassButtonStyle())
                            }
                            Button { openGoogleMaps(c) } label: { Image(systemName: "map").frame(width: 20) }
                                .buttonStyle(SecondaryGlassButtonStyle())
                            Button { pressed = nil } label: { Image(systemName: "xmark").frame(width: 20) }
                                .buttonStyle(SecondaryGlassButtonStyle())
                        }
                    }
                    .padding(14)
                    .glass(cornerRadius: 22)
                } else {
                    Text("اضغط ضغطة طويلة على أي مكان عشان تختاره")
                        .font(.pulse(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .glassCapsule()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .rightToLeft)
    }

    private func openGoogleMaps(_ c: CLLocationCoordinate2D?) {
        guard let c else { return }
        let app = URL(string: String(format: "comgooglemaps://?center=%.6f,%.6f&zoom=18&views=satellite", c.latitude, c.longitude))!
        let web = URL(string: String(format: "https://www.google.com/maps/@?api=1&map_action=map&center=%.6f,%.6f&zoom=18&basemap=satellite", c.latitude, c.longitude))!
        UIApplication.shared.open(app, options: [:]) { ok in
            if !ok { UIApplication.shared.open(web) }
        }
    }

    private func towerRow(_ t: CellTower, title: String) -> some View {
        let serving = t.id == servingTower?.id
        let bearing = userCoord.map { Geo.bearing($0, t.coord) }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.pulse(size: 14, weight: .semibold)).foregroundColor(serving ? Theme.green : Theme.text)
            Text("\(t.operatorName) • \(t.radio == "NR" ? "5G" : (serving && hasNR ? "4G + 5G" : "4G")) • موقع \(t.site) • \(t.cellIDs.count) خلية")
                .font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
            HStack {
                if let d = distanceKm(t) { Text(String(format: "%.2f كم", d)) }
                if let b = bearing { Text("• \(Int(b))° \(Geo.compassName(b))") }
            }
            .font(.pulse(size: 13, weight: .medium)).foregroundColor(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glass(cornerRadius: 16, highlighted: serving)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendDot(Color(red: 0.3, green: 0.85, blue: 0.4), "متصل")
            legendDot(Color(red: 0.50, green: 0.47, blue: 0.87), "STC")
            legendDot(Color(red: 0.85, green: 0.35, blue: 0.19), "موبايلي")
            legendDot(Color(red: 0.11, green: 0.62, blue: 0.46), "زين")
        }
        .font(.pulse(size: 12))
        .foregroundColor(Theme.secondaryText)
        .frame(maxWidth: .infinity)
    }

    private func legendDot(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 9, height: 9); Text(t) }
    }
}

// MARK: - عدّاد بإبرة وخط أخضر على القمة

struct PeakGauge: View {
    let value: Double?
    let peak: Double?
    let atPeak: Bool

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let cx = size.width / 2, cy = size.height - 16
                let R = min(size.width / 2 - 20, size.height - 30)
                let c = CGPoint(x: cx, y: cy)
                // 0% يسار (180°) ... 100% يمين (0°)
                func ang(_ v: Double) -> Double { 180 - 180 * min(1, max(0, v)) }
                func pt(_ v: Double, _ r: Double) -> CGPoint {
                    let a = ang(v) * .pi / 180
                    return CGPoint(x: cx + r * cos(a), y: cy - r * sin(a))
                }
                // الخلفية الملونة
                let steps = 40
                for i in 0..<steps {
                    let v1 = Double(i) / Double(steps), v2 = Double(i + 1) / Double(steps)
                    var p = Path()
                    p.addArc(center: c, radius: R, startAngle: .degrees(-ang(v1)), endAngle: .degrees(-ang(v2)), clockwise: false)
                    ctx.stroke(p, with: .color(SignalScore.color(v1 + 0.0001).opacity(0.85)), style: StrokeStyle(lineWidth: 16))
                }
                // علامات
                for v in stride(from: 0.0, through: 1.0, by: 0.1) {
                    var p = Path(); p.move(to: pt(v, R - 14)); p.addLine(to: pt(v, R - 22))
                    ctx.stroke(p, with: .color(.white.opacity(0.5)), lineWidth: 1.5)
                }
                for v in [0.0, 0.5, 1.0] {
                    ctx.draw(Text("\(Int(v * 100))").font(.pulse(size: 11)).foregroundColor(.white.opacity(0.6)), at: pt(v, R - 34))
                }
                // خط القمة
                if let pk = peak {
                    var p = Path(); p.move(to: pt(pk, R - 26)); p.addLine(to: pt(pk, R + 14))
                    ctx.stroke(p, with: .color(Theme.green), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    ctx.draw(Text("\(Int(pk * 100))").font(.pulse(size: 13, weight: .bold)).foregroundColor(Theme.green), at: pt(pk, R + 26))
                }
                // الإبرة
                if let v = value {
                    let col: Color = atPeak ? Theme.green : Theme.text
                    var p = Path(); p.move(to: c); p.addLine(to: pt(v, R - 8))
                    ctx.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: cx - 9, y: cy - 9, width: 18, height: 18)), with: .color(atPeak ? Theme.green : Theme.cyan))
            }
            VStack {
                Spacer()
                Text(value.map { "\(Int($0 * 100))%" } ?? "—")
                    .font(.pulse(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(SignalScore.color(value))
                    .padding(.bottom, 36)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .animation(.easeOut(duration: 0.4), value: value)
    }
}
