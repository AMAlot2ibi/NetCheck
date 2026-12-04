import SwiftUI
import UIKit
import CoreText

// MARK: - الألوان (تصميم "نبض حيّ": أسود + برتقالي واحد)

enum Theme {
    static let base = Color.black
    /// اللون الوحيد البارز في التطبيق
    static let accent = Color(red: 1.0, green: 0.541, blue: 0.239)      // #FF8A3D
    static let blue = accent
    static let violet = accent
    static let cyan = accent
    static let purple = Color(red: 1.0, green: 0.70, blue: 0.50)         // برتقالي فاتح (الرفع)
    static let green = Color(red: 0.36, green: 0.84, blue: 0.54)         // جيد
    static let orange = Color(red: 1.0, green: 0.80, blue: 0.30)         // تنبيه (كهرماني)
    static let mint = Color(white: 0.92)
    static let secondaryText = Color(white: 0.6)
    static let line = Color.white.opacity(0.12)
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
        Color.black.ignoresSafeArea()
    }
}

// MARK: - البطاقات: خط رفيع بدل الزجاج

struct GlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .background(shape.fill(highlighted ? Theme.accent.opacity(0.08) : Color.white.opacity(0.03)))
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
                .foregroundColor(.white)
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
                Text(title).font(.pulse(size: 32, weight: .light)).foregroundColor(.white)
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
                .foregroundColor(.white)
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
            Text(value).font(.pulse(size: 15, design: mono ? .monospaced : .default)).foregroundColor(.white)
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
            .foregroundColor(.white)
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
            .foregroundColor(.white)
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
                    .foregroundColor(.white)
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
                Capsule().fill(Color.white.opacity(0.1))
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
