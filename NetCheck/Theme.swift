import SwiftUI
import UIKit
import CoreText

// MARK: - الألوان (نفس تصميم موقع بِنقة "خريطة النبض": رمادي دافئ + بيج)

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

enum Theme {
    static let base = Color(hex: 0x262523)          // الخلفية
    static let text = Color(hex: 0xEDE6DA)          // النص (كريمي دافئ بدل الأبيض)
    /// اللون البارز (بيج)
    static let accent = Color(hex: 0xD8BD94)
    static let blue = accent
    static let violet = accent
    static let cyan = accent
    static let purple = Color(hex: 0xC8B6E2)        // الرفع (بنفسجي هادي مثل قنوات 5G في الموقع)
    static let green = Color(hex: 0x9CCB9A)         // جيد
    static let orange = Color(hex: 0xE8C77A)        // تنبيه
    static let bad = Color(hex: 0xE39A8F)           // ضعيف
    static let mint = text
    static let secondaryText = Color(hex: 0xB3AA9C)
    static let line = Color(hex: 0xEDE6DA, opacity: 0.12)
}

// MARK: - الخط: Alexandria (ينزل مع البناء)، وإذا ما توفر يرجع لخط النظام

enum PulseFont {
    private static var cache: [String: UIFont] = [:]
    private static let baseName: String? = {
        for n in ["Alexandria", "Alexandria-Regular", "Alexandria-Thin"] where UIFont(name: n, size: 12) != nil { return n }
        return UIFont.fontNames(forFamilyName: "Alexandria").first
    }()

    static func axis(_ w: Font.Weight) -> CGFloat {
        switch w {
        case .ultraLight: return 200
        case .thin: return 250
        case .light: return 300
        case .medium: return 450
        case .semibold: return 520
        case .bold: return 600
        case .heavy, .black: return 700
        default: return 380
        }
    }

    static func uiFont(_ size: CGFloat, _ w: Font.Weight) -> UIFont? {
        guard let baseName else { return nil }
        let wght = axis(w)
        let key = "\(size)-\(wght)"
        if let f = cache[key] { return f }
        guard let base = UIFont(name: baseName, size: size) else { return nil }
        let attr = UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        let desc = base.fontDescriptor.addingAttributes([attr: [0x77676874: wght]])   // محور wght
        let f = UIFont(descriptor: desc, size: size)
        cache[key] = f
        return f
    }
}

extension Font {
    /// بديل .system(size:weight:design:) بخط التصميم الجديد. المونو يبقى مونو (للـ IP والأرقام التقنية)
    static func pulse(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        if design == .monospaced { return .system(size: size, weight: weight, design: .monospaced) }
        if let f = PulseFont.uiFont(size, weight) { return Font(f) }
        return .system(size: size, weight: weight, design: .default)
    }
}

struct GlassBackground: View {
    var body: some View {
        ZStack {
            Theme.base
            PulseMapBackground()
        }
        .ignoresSafeArea()
    }
}

// MARK: - خلفية «خريطة النبض» (نفس الموقع): نقاط باهتة، خطوط من الرياض للمدن، ونبضة تتوسع

private enum PulseMap {
    static let size = CGSize(width: 1440, height: 900)
    static let riyadh = CGPoint(x: 720, y: 700)
    // (المدينة، النقطة، نقطة التحكم بالمنحنى)
    static let cities: [(String, CGPoint, CGPoint)] = [
        ("جدة", CGPoint(x: 560, y: 780), CGPoint(x: 640, y: 590)),
        ("الدمام", CGPoint(x: 820, y: 650), CGPoint(x: 770, y: 540)),
        ("البحرين", CGPoint(x: 870, y: 635), CGPoint(x: 795, y: 525)),
        ("دبي", CGPoint(x: 1040, y: 700), CGPoint(x: 880, y: 590)),
        ("فرانكفورت", CGPoint(x: 300, y: 470), CGPoint(x: 510, y: 360))
    ]
    /// نحوّل إحداثيات التصميم (1440×900) لمقاس الشاشة، ونعبّي الشاشة كاملة (مثل slice في الموقع)
    static func transform(_ canvas: CGSize) -> (scale: CGFloat, dx: CGFloat, dy: CGFloat) {
        let s = max(canvas.width / size.width, canvas.height / size.height)
        return (s, (canvas.width - size.width * s) / 2, (canvas.height - size.height * s) / 2)
    }
}

struct PulseMapBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let (s, dx, dy) = PulseMap.transform(size)
                let P = { (p: CGPoint) in CGPoint(x: dx + p.x * s, y: dy + p.y * s) }
                let dot = Color(hex: 0xEDE6DA)
                // نقاط الخريطة: تبهت كل ما بعدت عن الوسط (مثل القناع البيضاوي في الموقع)
                let cx = 720.0, cy = 560.0, rx = 680.0, ry = 340.0
                var y = 11.0
                while y < 900 {
                    var x = 11.0
                    while x < 1440 {
                        let d = sqrt(pow((x - cx) / rx, 2) + pow((y - cy) / ry, 2))
                        if d < 1 {
                            let k = d < 0.7 ? 1 - (d / 0.7) * 0.4 : 0.6 * (1 - (d - 0.7) / 0.3)
                            let c = P(CGPoint(x: x, y: y)), r = max(0.8, 1.6 * s)
                            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(dot.opacity(0.12 * k)))
                        }
                        x += 22
                    }
                    y += 22
                }
                // الخطوط من الرياض للمدن
                let acc = Theme.accent
                for (name, city, ctrl) in PulseMap.cities {
                    var path = Path(); path.move(to: P(PulseMap.riyadh)); path.addQuadCurve(to: P(city), control: P(ctrl))
                    ctx.stroke(path, with: .color(acc.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                    let c = P(city)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4 * s, y: c.y - 4 * s, width: 8 * s, height: 8 * s)), with: .color(acc.opacity(0.5)))
                    ctx.draw(Text(name).font(.pulse(size: max(9, 12 * s))).foregroundColor(acc.opacity(0.35)), at: CGPoint(x: c.x, y: c.y - 14 * s))
                }
                let r = P(PulseMap.riyadh)
                ctx.fill(Path(ellipseIn: CGRect(x: r.x - 6 * s, y: r.y - 6 * s, width: 12 * s, height: 12 * s)), with: .color(acc))
                ctx.draw(Text("الرياض").font(.pulse(size: max(9, 12 * s))).foregroundColor(acc.opacity(0.55)), at: CGPoint(x: r.x, y: r.y - 18 * s))
                // خط النبض تحت
                var wave = Path(); wave.move(to: P(CGPoint(x: 0, y: 820)))
                var wx = 0.0, i = 0
                while wx < 1440 { wx += 20; i += 1; wave.addLine(to: P(CGPoint(x: wx, y: i % 8 == 4 ? 802 : (i % 2 == 1 ? 814 : 820)))) }
                ctx.stroke(wave, with: .color(acc.opacity(0.25)), lineWidth: 1.5)
            }
            .drawingGroup()

            // النبضة حول الرياض (تتوقف لو الجهاز مفعّل تقليل الحركة)
            if !reduceMotion {
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in
                        let (s, dx, dy) = PulseMap.transform(size)
                        let k = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
                        let rad = 6 * s * (1 + 8 * k)
                        let c = CGPoint(x: dx + PulseMap.riyadh.x * s, y: dy + PulseMap.riyadh.y * s)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)),
                                   with: .color(Theme.accent.opacity(0.7 * (1 - k))), lineWidth: 1)
                    }
                }
            }

            // إطار بيج خفيف على الأطراف
            RadialGradient(stops: [.init(color: .clear, location: 0.45), .init(color: Theme.accent.opacity(0.14), location: 0.85), .init(color: Theme.accent.opacity(0.28), location: 1)],
                           center: .center, startRadius: 0, endRadius: 900)
        }
        .opacity(0.5) // أخف من الموقع: الشاشات في التطبيق أضيق والنصوص فوق الخريطة مباشرة
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - البطاقات: خط رفيع بدل الزجاج

struct GlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background(shape.fill(highlighted ? Theme.accent.opacity(0.08) : Color.white.opacity(0.03)))
            .background(shape.fill(Theme.base.opacity(0.86)))
            .overlay(shape.stroke(highlighted ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: highlighted ? 1.2 : 1))
    }
}

extension View {
    func glass(cornerRadius: CGFloat = 24, highlighted: Bool = false) -> some View {
        modifier(GlassModifier(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                               highlighted: highlighted))
    }

    func glassCapsule(highlighted: Bool = false) -> some View {
        modifier(GlassModifier(shape: Capsule(), highlighted: highlighted))
    }

    @ViewBuilder
    func numericTransition() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.numericText())
        } else {
            self
        }
    }
}

// MARK: - الأزرار

struct PrimaryGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryBody(configuration: configuration)
    }

    private struct PrimaryBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.pulse(size: 17, weight: .semibold))
                .foregroundColor(Theme.accent)
                .tint(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Capsule().fill(Theme.accent.opacity(configuration.isPressed ? 0.2 : 0.09)))
                .overlay(Capsule().stroke(Theme.accent, lineWidth: 1.4))
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
        }
    }
}

struct SecondaryGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SecondaryBody(configuration: configuration)
    }

    private struct SecondaryBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.pulse(size: 15, weight: .medium))
                .foregroundColor(Theme.text)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .glassCapsule(highlighted: configuration.isPressed)
                .opacity(isEnabled ? 1 : 0.5)
        }
    }
}

// MARK: - مكونات

struct ScreenScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 1400)
                .frame(maxWidth: .infinity)
        }
    }
}

struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                if let subtitle {
                    Text(subtitle).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
                }
                Text(title).font(.pulse(size: 32, weight: .light)).foregroundColor(Theme.text)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

struct GlassCard<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    var highlighted = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 8) {
                    if let icon { Image(systemName: icon).foregroundColor(Theme.cyan) }
                    Text(title).font(.pulse(size: 16, weight: .semibold))
                }
                .foregroundColor(Theme.text)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glass(cornerRadius: 24, highlighted: highlighted)
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var mono = true

    var body: some View {
        HStack {
            Text(label).foregroundColor(Theme.secondaryText)
            Spacer()
            Text(value).font(.pulse(size: 15, design: mono ? .monospaced : .default)).foregroundColor(Theme.text)
        }
        .font(.pulse(size: 15))
    }
}

struct GlassField: View {
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .numbersAndPunctuation

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Color.white.opacity(0.45)))
            .keyboardType(keyboard)
            .submitLabel(.done)
            .disableAutocorrection(true)
            .textInputAutocapitalization(.never)
            .font(.pulse(size: 16, design: .monospaced))
            .foregroundColor(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .glass(cornerRadius: 14)
            .environment(\.layoutDirection, .leftToRight)
    }
}

struct GlassSecureField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(Color.white.opacity(0.45)))
            .submitLabel(.done)
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)
            .font(.pulse(size: 16))
            .foregroundColor(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .glass(cornerRadius: 14)
            .environment(\.layoutDirection, .leftToRight)
    }
}

struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.pulse(size: 13)).foregroundColor(Theme.secondaryText)
    }
}

struct MetricTile: View {
    let title: String
    let value: String?
    let unit: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.pulse(size: 12, weight: .medium))
                .foregroundColor(tint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "—")
                    .font(.pulse(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(Theme.text)
                    .numericTransition()
                Text(unit).font(.pulse(size: 12)).foregroundColor(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glass(cornerRadius: 20)
    }
}

struct GlassProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.text.opacity(0.1))
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(8, geo.size.width * value))
            }
        }
        .frame(height: 4)
        .animation(.easeOut(duration: 0.25), value: value)
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let pts = Array(values.suffix(60))
            let maxV = max(pts.max() ?? 1, 1)
            let minV = min(pts.min() ?? 0, maxV - 1)
            Path { p in
                for (i, v) in pts.enumerated() {
                    let x = pts.count > 1 ? geo.size.width * CGFloat(i) / CGFloat(pts.count - 1) : 0
                    let y = geo.size.height * (1 - CGFloat((v - minV) / (maxV - minV)))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
