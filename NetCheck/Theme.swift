import SwiftUI
import UIKit

// MARK: - الألوان

enum Theme {
    static let base = Color(red: 0.04, green: 0.06, blue: 0.17)
    static let blue = Color(red: 0.17, green: 0.30, blue: 1.0)
    static let violet = Color(red: 0.54, green: 0.17, blue: 0.89)
    static let cyan = Color(red: 0.37, green: 0.91, blue: 1.0)
    static let purple = Color(red: 0.71, green: 0.42, blue: 1.0)
    static let green = Color(red: 0.24, green: 0.88, blue: 0.56)
    static let orange = Color(red: 1.0, green: 0.78, blue: 0.45)
    static let mint = Color(red: 0.56, green: 0.94, blue: 0.82)
    static let secondaryText = Color.white.opacity(0.72)
}

struct GlassBackground: View {
    var body: some View {
        ZStack {
            Theme.base
            RadialGradient(colors: [Theme.blue, Theme.blue.opacity(0)],
                           center: UnitPoint(x: 0.85, y: 0), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Theme.violet, Theme.violet.opacity(0)],
                           center: UnitPoint(x: 0, y: 1), startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

// MARK: - الزجاج: Liquid Glass الأصلي على iOS 26، وشكل قريب منه على الأقدم

struct GlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var highlighted = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            nativeGlass(content)
        } else {
            fallback(content)
        }
    }

    @available(iOS 26.0, *)
    private func nativeGlass(_ content: Content) -> AnyView {
        #if compiler(>=6.2)
        let glass: Glass = highlighted ? Glass.regular.tint(Color.white.opacity(0.28)).interactive() : Glass.regular
        return AnyView(content.glassEffect(glass, in: shape))
        #else
        return AnyView(fallback(content))
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.white.opacity(highlighted ? 0.24 : 0.06)))
            )
            .overlay(shape.stroke(Color.white.opacity(highlighted ? 0.55 : 0.2), lineWidth: 1))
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
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Theme.base)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.75 : 0.93)))
                .opacity(isEnabled ? 1 : 0.55)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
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
                .font(.system(size: 15, weight: .semibold))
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
                    Text(subtitle).font(.system(size: 13)).foregroundColor(Theme.secondaryText)
                }
                Text(title).font(.system(size: 30, weight: .bold)).foregroundColor(.white)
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
                    Text(title).font(.system(size: 16, weight: .semibold))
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
            Text(value).font(.system(size: 15, design: mono ? .monospaced : .default)).foregroundColor(.white)
        }
        .font(.system(size: 15))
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
            .font(.system(size: 16, design: .monospaced))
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
            .font(.system(size: 16))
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
        Text(text).font(.system(size: 13)).foregroundColor(Theme.secondaryText)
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
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(tint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "—")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .numericTransition()
                Text(unit).font(.system(size: 12)).foregroundColor(Theme.secondaryText)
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
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [Theme.cyan, Theme.purple], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, geo.size.width * value))
            }
        }
        .frame(height: 8)
        .animation(.easeOut(duration: 0.25), value: value)
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
