import SwiftUI
import MapKit
import UIKit

// MARK: - مراكز البيانات (مناطق AWS، نقيس زمن الاتصال لكل وحدة)

struct DataCenter: Identifiable, Hashable {
    let id: String
    let name: String
    let lat: Double
    let lon: Double
    var host: String { "ec2.\(id).amazonaws.com" }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    static let all: [DataCenter] = [
        DataCenter(id: "me-south-1", name: "البحرين", lat: 26.07, lon: 50.56),
        DataCenter(id: "me-central-1", name: "الإمارات", lat: 25.20, lon: 55.27),
        DataCenter(id: "ap-south-1", name: "مومباي", lat: 19.08, lon: 72.88),
        DataCenter(id: "eu-south-1", name: "ميلانو", lat: 45.46, lon: 9.19),
        DataCenter(id: "eu-central-1", name: "فرانكفورت", lat: 50.11, lon: 8.68),
        DataCenter(id: "eu-west-3", name: "باريس", lat: 48.86, lon: 2.35),
        DataCenter(id: "eu-west-2", name: "لندن", lat: 51.51, lon: -0.13),
        DataCenter(id: "eu-west-1", name: "أيرلندا", lat: 53.35, lon: -6.26),
        DataCenter(id: "eu-north-1", name: "ستوكهولم", lat: 59.33, lon: 18.07),
        DataCenter(id: "af-south-1", name: "كيب تاون", lat: -33.92, lon: 18.42),
        DataCenter(id: "ap-southeast-1", name: "سنغافورة", lat: 1.35, lon: 103.82),
        DataCenter(id: "us-east-1", name: "فرجينيا", lat: 38.95, lon: -77.45),
    ]
}

@MainActor
final class PingMapModel: ObservableObject {
    @Published var pings: [String: Double] = [:]
    @Published var failed: Set<String> = []
    @Published var isRunning = false

    func run() async {
        isRunning = true
        defer { isRunning = false }
        pings = [:]
        failed = []
        await withTaskGroup(of: (String, Double?).self) { group in
            for dc in DataCenter.all {
                group.addTask { (dc.id, await TCPPing.best(host: dc.host, port: 443, tries: 4)) }
            }
            for await (id, ms) in group {
                if let ms { pings[id] = ms } else { failed.insert(id) }
            }
        }
    }
}

func pingColor(_ ms: Double?) -> UIColor {
    guard let ms else { return .systemGray }
    if ms < 50 { return UIColor(red: 0.24, green: 0.88, blue: 0.56, alpha: 1) }
    if ms < 100 { return UIColor(red: 1.0, green: 0.78, blue: 0.45, alpha: 1) }
    return .systemRed
}

// MARK: - الخريطة (MKMapView عشان تشتغل من iOS 15 وفيها دائرة)

final class DCAnnotation: MKPointAnnotation {
    var dcID = ""
    var ms: Double?
}

struct PingMapView: UIViewRepresentable {
    let home: CLLocationCoordinate2D
    let radiusKm: Double
    let pings: [String: Double]
    let onSetHome: (CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSetHome: onSetHome) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.pointOfInterestFilter = .excludingAll
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPress(_:)))
        map.addGestureRecognizer(press)
        map.setRegion(MKCoordinateRegion(center: home, latitudinalMeters: radiusKm * 2600, longitudinalMeters: radiusKm * 2600), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSetHome = onSetHome
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)

        map.addOverlay(MKCircle(center: home, radius: radiusKm * 1000))

        let homePin = MKPointAnnotation()
        homePin.coordinate = home
        homePin.title = "موقعك"
        map.addAnnotation(homePin)

        for dc in DataCenter.all {
            let a = DCAnnotation()
            a.dcID = dc.id
            a.ms = pings[dc.id]
            a.coordinate = dc.coordinate
            a.title = dc.name
            a.subtitle = pings[dc.id].map { String(format: "%.0f ms", $0) } ?? "—"
            map.addAnnotation(a)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSetHome: (CLLocationCoordinate2D) -> Void
        init(onSetHome: @escaping (CLLocationCoordinate2D) -> Void) { self.onSetHome = onSetHome }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map = g.view as? MKMapView else { return }
            let point = g.location(in: map)
            onSetHome(map.convert(point, toCoordinateFrom: map))
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let circle = overlay as? MKCircle else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKCircleRenderer(circle: circle)
            r.fillColor = UIColor(red: 0.37, green: 0.91, blue: 1.0, alpha: 0.15)
            r.strokeColor = UIColor(red: 0.37, green: 0.91, blue: 1.0, alpha: 0.9)
            r.lineWidth = 2
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let v = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
            v.canShowCallout = true
            if let dc = annotation as? DCAnnotation {
                v.markerTintColor = pingColor(dc.ms)
                v.glyphText = dc.ms.map { String(format: "%.0f", $0) }
                v.displayPriority = .required
            } else {
                v.markerTintColor = UIColor(red: 0.54, green: 0.17, blue: 0.89, alpha: 1)
                v.glyphImage = UIImage(systemName: "house.fill")
                v.displayPriority = .required
            }
            return v
        }
    }
}

// MARK: - الشاشة

struct PingMapScreen: View {
    @StateObject private var model = PingMapModel()
    @StateObject private var r1 = R1Controller()
    @EnvironmentObject var router: RouterController
    @AppStorage("mapMode") private var mode = 0
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("homeLat") private var homeLat = 24.7136
    @AppStorage("homeLon") private var homeLon = 46.6753
    @AppStorage("mapRadiusKm") private var radiusKm = 1500.0

    private var home: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: homeLat, longitude: homeLon) }

    private func distanceKm(_ dc: DataCenter) -> Double {
        CLLocation(latitude: homeLat, longitude: homeLon)
            .distance(from: CLLocation(latitude: dc.lat, longitude: dc.lon)) / 1000
    }

    private var sorted: [DataCenter] {
        DataCenter.all.sorted { (model.pings[$0.id] ?? 9999) < (model.pings[$1.id] ?? 9999) }
    }

    var body: some View {
        ScreenScroll {
            ScreenHeader(title: "الخريطة", subtitle: mode == 0 ? "مراكز البيانات القريبة منك" : "التحكم في NetDuma R1")

            HStack(spacing: 8) {
                ForEach(0..<2, id: \.self) { i in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { mode = i }
                    } label: {
                        Label(i == 0 ? "مراكز البيانات" : "NetDuma R1", systemImage: i == 0 ? "globe" : "scope")
                            .font(.system(size: 14, weight: mode == i ? .bold : .regular))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .glass(cornerRadius: 14, highlighted: mode == i)
                    }
                    .buttonStyle(.plain)
                }
            }

            if mode == 1 {
                R1Panel(r1: r1)
                    .onAppear { r1.router = router }
                    .onDisappear { r1.stopAll() }
            } else {
                dataCentersContent
            }
        }
    }

    @ViewBuilder
    private var dataCentersContent: some View {

            PingMapView(home: home, radiusKm: radiusKm, pings: model.pings) { c in
                homeLat = c.latitude
                homeLon = c.longitude
            }
            .frame(height: hSize == .regular ? 540 : 380)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))

            GlassCard {
                HStack {
                    Text("نصف قطر الدائرة").font(.system(size: 14)).foregroundColor(Theme.secondaryText)
                    Spacer()
                    Text("\(Int(radiusKm)) كم").font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundColor(.white)
                }
                Slider(value: $radiusKm, in: 300...6000, step: 100).tint(Theme.cyan)
                Text("اضغط مطوّل على الخريطة عشان تحدد موقعك.")
                    .font(.footnote).foregroundColor(Theme.secondaryText)
                Button {
                    Task { await model.run() }
                } label: {
                    HStack(spacing: 8) {
                        if model.isRunning { ProgressView().tint(Theme.base) }
                        Text(model.isRunning ? "جاري القياس..." : "قِس البنق لكل المراكز")
                    }
                }
                .buttonStyle(PrimaryGlassButtonStyle())
                .disabled(model.isRunning)
            }

            if !model.pings.isEmpty {
                GlassCard(title: "النتائج", icon: "chart.bar.fill") {
                    VStack(spacing: 8) {
                        ForEach(sorted) { dc in
                            let inside = distanceKm(dc) <= radiusKm
                            HStack(spacing: 10) {
                                Circle().fill(Color(pingColor(model.pings[dc.id]))).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(dc.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                                    Text("\(Int(distanceKm(dc))) كم" + (inside ? " • داخل الدائرة" : ""))
                                        .font(.system(size: 12))
                                        .foregroundColor(inside ? Theme.cyan : Theme.secondaryText)
                                }
                                Spacer()
                                Text(model.pings[dc.id].map { String(format: "%.0f ms", $0) } ?? "ما رد")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(.white)
                            }
                        }
                    }
                }
            }

            Text("هذي قياسات لمراكز بيانات قريبة من سيرفرات الألعاب، تعطيك فكرة وين أقل بنق. اللعبة هي اللي تختار السيرفر؛ عشان تفرض الدائرة على اللعبة نفسها تحتاج راوتر فيه Geo-Filter مثل NetDuma.")
                .font(.footnote).foregroundColor(Theme.secondaryText)
    }
}
