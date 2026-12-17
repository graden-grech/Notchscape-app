import SwiftUI
import Defaults

private struct HomeTileSurfaceModifier: ViewModifier {
    @Default(.appTheme) private var theme
    @Default(.homeTileStyle) private var style
    @Default(.homeTileTransparency) private var transparency
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if theme == .system {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                let opaque = performance.reduceTransparency || reduceTransparency || contrast == .increased
                shape.fill(opaque ? Color(white: 0.15) : Color.white.opacity(0.12))
                    .overlay {
                        shape.strokeBorder(.white.opacity(contrast == .increased ? 0.44 : 0.16), lineWidth: 1)
                    }
                    .opacity(style == .original ? 1 : HomeTileSurfacePolicy.opacity(
                        style: style, transparency: transparency,
                        reduceTransparency: opaque, increasedContrast: contrast == .increased))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else if style != .original {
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

/// A standard settings slider at rest, with a temporary glass lens while dragging.
struct GlassSettingsSlider<Label: View>: View {
    @Binding private var value: Double
    @State private var dragging = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var performance = AppPerformanceManager.shared
    private let range: ClosedRange<Double>
    private let step: Double?
    private let label: Label

    init<Value: BinaryFloatingPoint>(value: Binding<Value>, in range: ClosedRange<Double>, step: Double? = nil,
                                    @ViewBuilder label: () -> Label) {
        _value = Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Value($0) })
        self.range = range
        self.step = step
        self.label = label()
    }

    var body: some View {
        if #available(macOS 26.0, *), !reduceTransparency, !performance.reduceTransparency,
           !performance.lowImpact, contrast != .increased {
            LabeledContent {
                CustomSlider(value: $value, range: range, color: .accentColor,
                             dragging: $dragging, lastDragged: .constant(.distantPast),
                             usesScrubLens: true, showsRestingThumb: true, step: step)
                    .frame(minWidth: 72, idealWidth: 150, maxWidth: 210, minHeight: 22)
                    .accessibilityRepresentation { nativeSlider }
            } label: {
                label.accessibilityHidden(true)
            }
        } else {
            nativeSlider
        }
    }

    @ViewBuilder private var nativeSlider: some View {
        if let step {
            Slider(value: $value, in: range, step: step) { label }
        } else {
            Slider(value: $value, in: range) { label }
        }
    }
}

extension GlassSettingsSlider where Label == EmptyView {
    init<Value: BinaryFloatingPoint>(value: Binding<Value>, in range: ClosedRange<Double>, step: Double? = nil) {
        self.init(value: value, in: range, step: step) { EmptyView() }
    }
}

struct GlassSegments<Option: Hashable>: View {
    let title: String
    @Binding var selection: Option
    let options: [Option]
    var symbol: (Option) -> String? = { _ in nil }
    var isOptionEnabled: (Option) -> Bool = { _ in true }
    let label: (Option) -> String
    @Namespace private var gestureSpace
    @GestureState private var dragLocation: CGFloat?
    @FocusState private var focused: Bool
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var performance = AppPerformanceManager.shared

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let cell = width / CGFloat(max(1, options.count))
            let selectedIndex = options.firstIndex(of: selection) ?? 0
            let center = dragLocation ?? (CGFloat(visualIndex(selectedIndex)) + 0.5) * cell
            let position = min(max(center - cell / 2, 0), max(0, width - cell))
            let highlighted = dragLocation.flatMap { index(at: $0, width: width) } ?? selectedIndex

            ZStack(alignment: .center) {
                selectionPill
                    .frame(width: max(0, cell - 2), height: 26)
                    .position(x: position + cell / 2, y: 13)
                    .animation(reduceMotion || performance.suppressAnimations || dragLocation != nil
                               ? nil : NotchscapeMotion.selection, value: position)
                    .allowsHitTesting(false)

                HStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { index in
                        let option = options[index]
                        Button { selection = option } label: {
                            HStack(spacing: 4) {
                                if let image = symbol(option) {
                                    Image(systemName: image)
                                }
                                Text(label(option))
                            }
                            .font(.callout.weight(index == highlighted ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!isOptionEnabled(option))
                        .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                    }
                }
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: gestureSpace)
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(gestureSpace))
                    .updating($dragLocation) { value, location, _ in
                        guard isEnabled else { return }
                        location = value.location.x
                    }
                    .onEnded { value in
                        if isEnabled, let index = index(at: value.location.x, width: width),
                           isOptionEnabled(options[index]) {
                            selection = options[index]
                        }
                    }
            )
        }
        .frame(height: 26)
        .padding(3)
        .background(.quaternary, in: Capsule())
        .opacity(isEnabled ? 1 : 0.5)
        .focusable(isEnabled)
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            guard isEnabled, let index = options.firstIndex(of: selection),
                  direction == .left || direction == .right else { return }
            let movingForward = (direction == .right) == (layoutDirection == .leftToRight)
            let candidates = movingForward
                ? Array(options.dropFirst(index + 1))
                : Array(options.prefix(index).reversed())
            if let next = candidates.first(where: isOptionEnabled) { selection = next }
        }
        .accessibilityRepresentation { nativePicker }
    }

    private var selectionPill: some View {
        let showsFocus = focused && dragLocation == nil
        return Capsule()
            .fill(Color.accentColor.opacity(contrast == .increased ? 0.38 : 0.25))
            .overlay {
                Capsule().strokeBorder(showsFocus ? Color.accentColor : Color.primary.opacity(0.18),
                                       lineWidth: showsFocus ? 1.5 : 1)
            }
    }

    private func visualIndex(_ index: Int) -> Int {
        layoutDirection == .rightToLeft ? options.count - 1 - index : index
    }

    private func index(at x: CGFloat, width: CGFloat) -> Int? {
        guard !options.isEmpty, x.isFinite, width.isFinite, width > 0 else { return nil }
        let offset = min(max(0, x), width)
        return visualIndex(min(options.count - 1, Int(offset / width * CGFloat(options.count))))
    }

    private var nativePicker: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { option in
                Text(label(option)).disabled(!isOptionEnabled(option)).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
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
        } else {
            styled(label).buttonBorderShape(.capsule)
        }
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

/// Feedback for icon buttons that draw their own surface.
struct FullWidthDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @ObservedObject private var performance = AppPerformanceManager.shared

    func makeBody(configuration: Configuration) -> some View {
        let motion = !reduceMotion && !performance.suppressAnimations
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(motion ? NotchscapeMotion.selection : nil) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: layoutDirection == .rightToLeft ? "chevron.left" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(configuration.isExpanded ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
                        .frame(width: 11)
                        .accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(NotchPressFeedback())
            .accessibilityValue(configuration.isExpanded ? Text("Expanded") : Text("Collapsed"))
            if configuration.isExpanded {
                configuration.content
                    .transition(motion ? .opacity : .identity)
            }
        }
    }
}

struct NotchPressFeedback: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var performance = AppPerformanceManager.shared

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        let motion = !reduceMotion && !performance.suppressAnimations
        configuration.label
            .scaleEffect(pressed && motion ? 0.93 : 1)
            .opacity(!isEnabled ? 0.42 : pressed ? 0.84 : 1)
            .animation(motion ? NotchscapeMotion.feedback : nil, value: pressed)
    }
}

extension View {
    func compactMenuHitTarget(width: CGFloat = 32, height: CGFloat = 32) -> some View {
        frame(minWidth: width, minHeight: height)
            .contentShape(.interaction, Rectangle())
    }

    func glassArrowTarget() -> some View {
        frame(width: 26, height: 26)
            .notchGlassSurface(in: Circle())
            .compactMenuHitTarget()
    }

    func glassMenuLabel(width: CGFloat = 28, height: CGFloat = 28) -> some View {
        frame(width: width, height: height)
            .notchGlassSurface(in: Capsule(), tint: .white, tintStrength: 0.12)
            .compactMenuHitTarget(width: width, height: height)
    }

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
