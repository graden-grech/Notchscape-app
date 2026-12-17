import SwiftUI
import Defaults

private struct HomeTileSurfaceModifier: ViewModifier {
    @Default(.homeTileStyle) private var style
    @Default(.homeTileTransparency) private var transparency
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if style != .original {
                Color.clear.standardMaterialPanel(cornerRadius: 16)
                    .opacity(HomeTileSurfacePolicy.opacity(style: style, transparency: transparency,
                        reduceTransparency: performance.reduceTransparency || reduceTransparency,
                        increasedContrast: contrast == .increased))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

enum NotchHeaderMetrics {
    static let controlHeight = CGFloat(NotchHeaderLayoutPolicy.controlHeight)
    static let topInset = CGFloat(NotchHeaderLayoutPolicy.topInset)
}

/// Only chooses Apple's small size; drawing, drag tracking and glass remain native.
struct CompactSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.switch)
            .controlSize(.small)
    }
}

enum AgentProviderStyle {
    static func isClaude(_ provider: String) -> Bool {
        provider.localizedCaseInsensitiveContains("claude")
    }

    static func accent(for provider: String) -> Color {
        isClaude(provider)
            ? Color(red: 0.86, green: 0.40, blue: 0.24)
            : Color(red: 0.34, green: 0.20, blue: 0.72)
    }

    static func secondary(for provider: String) -> Color {
        isClaude(provider)
            ? Color(red: 0.96, green: 0.62, blue: 0.34)
            : Color(red: 0.52, green: 0.36, blue: 0.88)
    }

    static func symbol(for provider: String) -> String {
        isClaude(provider) ? "sparkle" : "terminal.fill"
    }
}

struct AgentProviderMark: View {
    @ObservedObject private var performance = AppPerformanceManager.shared
    let provider: String
    let state: AgentActivityState
    let size: CGFloat
    var symbolOverride: String?

    private var accent: Color {
        switch state {
        case .completed: .green
        case .usageLimited: .red
        default: AgentProviderStyle.accent(for: provider)
        }
    }

    private var symbol: String {
        if let symbolOverride { return symbolOverride }
        switch state {
        case .completed: return "checkmark"
        case .interrupted: return "pause.fill"
        case .needsInput: return "exclamationmark"
        case .usageLimited: return "exclamationmark"
        case .working: return AgentProviderStyle.symbol(for: provider)
        }
    }

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rendering: GlassPresentationPolicy {
        glassRenderingPolicy(performance: performance, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion, increasedContrast: contrast == .increased)
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: max(9, size * 0.4), weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
    }

    @ViewBuilder private var statusGlyph: some View {
        if rendering.allowsDecorativeMotion {
            glyph.symbolEffect(.bounce, value: state == .completed || state == .usageLimited)
        } else { glyph }
    }

    var body: some View {
        statusGlyph.frame(width: size, height: size)
            .notchGlassSurface(in: Circle(), tint: accent, interactive: false,
                               tintStrength: 0.55, opaqueFill: accent)
            .accessibilityHidden(true)
    }
}

struct LiquidGlassSettingsBackground: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// One accessibility/performance decision shared by controls and static marks.
@MainActor
private func glassRenderingPolicy(performance: AppPerformanceManager, reduceTransparency: Bool, reduceMotion: Bool, increasedContrast: Bool) -> GlassPresentationPolicy {
    let native: Bool
    if #available(macOS 26.0, *) { native = true } else { native = false }
    return .init(supportsNativeGlass: native,
                 reduceTransparency: performance.reduceTransparency || reduceTransparency,
                 increasedContrast: increasedContrast,
                 lowImpact: performance.lowImpact, reduceMotion: performance.reduceMotion || reduceMotion)
}

/// Group only related controls. Content stays on its own readable surface.
struct NotchGlassControlGroup<Content: View>: View {
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 4, @ViewBuilder content: () -> Content) {
        self.spacing = CGFloat(GlassPresentationPolicy.groupingSpacing(Double(spacing)))
        self.content = content()
    }

    @ViewBuilder var body: some View {
        if #available(macOS 26.0, *), glassRenderingPolicy(performance: performance, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion, increasedContrast: contrast == .increased).usesNativeGlass {
            GlassEffectContainer(spacing: spacing) { content }
        } else { content }
    }
}

private struct NotchGlassButtonModifier: ViewModifier {
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let prominent: Bool
    let circular: Bool
    let diameter: CGFloat
    let brighter: Bool

    @ViewBuilder private func styled(_ content: some View) -> some View {
        if #available(macOS 26.0, *), glassRenderingPolicy(performance: performance, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion, increasedContrast: contrast == .increased).usesNativeGlass {
            if prominent { content.buttonStyle(.glassProminent).tint(Color.accentColor) }
            else { content.buttonStyle(.glass).foregroundStyle(.primary) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent).tint(Color.accentColor) }
            else { content.buttonStyle(.bordered).foregroundStyle(.primary) }
        }
    }

    @ViewBuilder func body(content: Content) -> some View {
        let label = content.fontWeight(brighter ? .semibold : nil)
        if circular {
            if #available(macOS 26.0, *) {
                styled(label).buttonBorderShape(.circle).frame(width: diameter, height: diameter)
            } else {
                styled(label).buttonBorderShape(.capsule).frame(width: diameter, height: diameter)
            }
        } else { styled(label) }
    }
}

private struct ContentPanelModifier: ViewModifier {
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tint: Color
    let cornerRadius: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let opaque = glassRenderingPolicy(performance: performance, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion, increasedContrast: contrast == .increased).usesOpaqueSurfaces
        if opaque {
            content.background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.12), lineWidth: contrast == .increased ? 1 : 0.5) }
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(tint.opacity(0.12), lineWidth: 0.5) }
        }
    }
}

/// One material for custom floating controls. Native Buttons and Settings
/// controls continue to use their system styles.
private struct NotchGlassSurfaceModifier<Surface: InsettableShape>: ViewModifier {
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shape: Surface
    let tint: Color?
    let interactive: Bool
    let overArtwork: Bool
    let tintStrength: Double
    let opaqueFill: Color

    @ViewBuilder func body(content: Content) -> some View {
        let rendering = glassRenderingPolicy(performance: performance, reduceTransparency: reduceTransparency, reduceMotion: reduceMotion, increasedContrast: contrast == .increased)
        if rendering.usesOpaqueSurfaces {
            content.background(opaqueFill, in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.5 : 0.18), lineWidth: contrast == .increased ? 1 : 0.5) }
        } else if #available(macOS 26.0, *), rendering.usesNativeGlass {
            let material: Glass = overArtwork ? .clear : .regular
            let glass = tint.map { material.tint($0.opacity(tintStrength)) } ?? material
            content.glassEffect(glass.interactive(interactive && rendering.allowsDecorativeMotion), in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .background(tint?.opacity(tintStrength) ?? .clear, in: shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
        }
    }
}

private struct AppMotionPreference: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var performance = AppPerformanceManager.shared

    func body(content: Content) -> some View {
        content.transaction {
            if reduceMotion || performance.suppressAnimations {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
    }
}

extension View {
    func respectsNotchscapeMotionPreference() -> some View {
        modifier(AppMotionPreference())
    }

    func homeTileSurface() -> some View {
        modifier(HomeTileSurfaceModifier())
    }

    func notchGlassButton(prominent: Bool = false, circular: Bool = false, diameter: CGFloat = 30, brighter: Bool = false) -> some View {
        modifier(NotchGlassButtonModifier(prominent: prominent, circular: circular, diameter: CGFloat(GlassPresentationPolicy.controlDiameter(Double(diameter))), brighter: brighter))
    }

    func standardMaterialPanel(tint: Color = .white, cornerRadius: CGFloat = 18) -> some View {
        modifier(ContentPanelModifier(tint: tint, cornerRadius: cornerRadius))
    }

    func notchGlassSurface<Surface: InsettableShape>(
        in shape: Surface, tint: Color? = nil, interactive: Bool = true,
        overArtwork: Bool = false, tintStrength: Double = 0.2,
        opaqueFill: Color = Color(nsColor: .controlBackgroundColor)
    ) -> some View {
        modifier(NotchGlassSurfaceModifier(shape: shape, tint: tint, interactive: interactive,
                                           overArtwork: overArtwork, tintStrength: tintStrength,
                                           opaqueFill: opaqueFill))
    }

    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = true,
                            overArtwork: Bool = false, tintStrength: Double = 0.2) -> some View {
        notchGlassSurface(in: Capsule(), tint: tint, interactive: interactive,
                          overArtwork: overArtwork, tintStrength: tintStrength)
    }
}
