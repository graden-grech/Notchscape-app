import AppKit
import Defaults
import SwiftUI

/// Provider-separated usage rings. Compact mode is sized for the System tile;
/// expanded mode is suitable for the standalone AI Usage window.
struct AgentUsageWheelsView: View {
    let compact: Bool

    @ObservedObject private var insights = AgentInsightsManager.shared
    @Default(.agentUsageEnabled) private var usageEnabled

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 12) {
                    compactWheel(for: .codex)
                    compactWheel(for: .claude)
                }
                .padding(.horizontal, 4)
                .accessibilityElement(children: .contain)
            } else if !usageEnabled {
                disabledContent
            } else {
                expandedContent
            }
        }
        .task(id: usageEnabled) {
            guard usageEnabled else { return }
            await insights.refreshLocalUsage()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                guard usageEnabled, !Task.isCancelled else { return }
                await insights.refreshLocalUsage()
            }
        }
    }

    private var disabledContent: some View {
        ContentUnavailableView {
            Label("AI Usage Is Off", systemImage: "chart.donut")
        } description: {
            Text("Enable local AI usage in Settings → AI Agents to view the available readings.")
        } actions: {
            Button("Open AI Agent Settings") {
                SettingsWindowController.shared.showWindow(section: "Agents")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var expandedContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AI Usage").font(.title2.weight(.semibold))
                        Text("Local readings reported by Codex and Claude Code.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await insights.refreshLocalUsage() }
                    } label: {
                        if insights.refreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(insights.refreshing)
                    .help("Read the latest locally available Codex usage event")
                }

                HStack(alignment: .top, spacing: 14) {
                    providerCard(for: .codex)
                    providerCard(for: .claude)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Label("Missing values are shown as unavailable. Notchscape does not estimate limits or read account credentials.",
                      systemImage: "lock.shield")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(LiquidGlassSettingsBackground())
    }

    private func compactWheel(for provider: UsageProvider) -> some View {
        let reading = reading(for: provider)
        let codex = provider == .codex ? CodexUsageWindows(reading) : nil
        let percentage = provider == .codex ? codex?.fiveHour.percent : displayPercentage(for: reading)
        return VStack(spacing: 3) {
            UsageRing(percent: percentage, maxDiameter: 78, color: provider.color, weekly: codex?.weekly)
            Text(provider.title)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(codex?.summary ?? accessibilitySummary(provider: provider, reading: reading))
        .help(codex?.summary ?? accessibilitySummary(provider: provider, reading: reading))
    }

    private func providerCard(for provider: UsageProvider) -> some View {
        let reading = reading(for: provider)
        let codex = provider == .codex ? CodexUsageWindows(reading) : nil
        let reportedPrimary = reading?.remainingPercent.flatMap(Self.validPercentage)
        let reportedSecondary = reading?.secondaryRemainingPercent.flatMap(Self.validPercentage)
        let usesSecondaryAsPrimary = reportedPrimary == nil && reportedSecondary != nil
        let primary = reportedPrimary ?? reportedSecondary
        let secondary = reportedPrimary == nil ? nil : reportedSecondary
        let primaryReset = usesSecondaryAsPrimary ? reading?.secondaryResetsAt : reading?.resetsAt
        let primaryWindow = usesSecondaryAsPrimary ? reading?.secondaryWindowMinutes : reading?.primaryWindowMinutes

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: provider.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(provider.color)
                    .frame(width: 34, height: 34)
                    .background(provider.color.opacity(0.13), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.title).font(.headline)
                    if let reading {
                        Text("Last reported \(reading.date, style: .relative)")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Waiting for a report").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            if let codex {
                UsageRing(percent: codex.fiveHour.percent, maxDiameter: 290, color: provider.color, weekly: codex.weekly)
                    .frame(maxWidth: .infinity)

                HStack(alignment: .top, spacing: 10) {
                    codexWindowDetail("5-hour", reset: codex.fiveHour.reset)
                    codexWindowDetail("Weekly", reset: codex.weekly.reset)
                }
            } else {
                VStack(spacing: 8) {
                    UsageRing(percent: primary, maxDiameter: 290, color: provider.color)
                        .accessibilityLabel(percentLabel(primary, provider: provider))
                    Text(windowTitle(primaryWindow, fallback: usesSecondaryAsPrimary ? "Additional window" : "Current window"))
                        .font(.subheadline.weight(.semibold))
                    if let reset = primaryReset {
                        resetLabel(reset)
                    } else {
                        Text("Reset time unavailable")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

                if let reading, secondary != nil || reading.secondaryResetsAt != nil {
                    Divider()
                    HStack(alignment: .center, spacing: 14) {
                        UsageRing(percent: secondary, maxDiameter: 76, color: provider.color.opacity(0.72))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(windowTitle(reading.secondaryWindowMinutes, fallback: "Additional window"))
                                .font(.subheadline.weight(.medium))
                            Text(secondary.map { "\(Int($0.rounded()))% remaining" } ?? "Percentage unavailable")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if let reset = reading.secondaryResetsAt { resetLabel(reset) }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }

            if let remaining = reading?.remainingTokens {
                Text("\(remaining, format: .number) tokens remaining")
                    .font(.caption.monospacedDigit())
            } else if codex?.fiveHour.percent == 0 || codex?.weekly.percent == 0
                        || (codex == nil && (primary == 0 || secondary == 0)) {
                Text("Remaining token count unavailable")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let reading {
                if let recorded = reading.tokens {
                    Text("\(recorded, format: .number) recorded tokens")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(reading.source).lineLimit(1)
                    if reading.date < Date().addingTimeInterval(-15 * 60) {
                        Label("May be stale", systemImage: "clock.badge.exclamationmark")
                    }
                }
                .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(provider.color.opacity(0.13), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
    }

    private func codexWindowDetail(_ title: String, reset: Date?) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            if let reset {
                resetLabel(reset)
            } else {
                Text("Reset time unavailable").font(.caption).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func resetLabel(_ date: Date) -> some View {
        Group {
            if date <= Date() {
                Text("Reset time passed; waiting for a new report")
            } else {
                Text("Resets \(date.formatted(date: .abbreviated, time: .shortened))")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func reading(for provider: UsageProvider) -> AgentUsageReading? {
        guard usageEnabled else { return nil }
        return insights.readings.first { reading in
            provider == .claude
                ? AgentProviderStyle.isClaude(reading.provider)
                : reading.provider.localizedCaseInsensitiveContains("codex")
        }
    }

    private func accessibilitySummary(provider: UsageProvider, reading: AgentUsageReading?) -> String {
        guard let value = displayPercentage(for: reading) else {
            return "\(provider.title) usage percentage unavailable"
        }
        return "\(provider.title), \(Int(value.rounded())) percent remaining"
    }

    private func displayPercentage(for reading: AgentUsageReading?) -> Double? {
        reading?.remainingPercent.flatMap(Self.validPercentage)
            ?? reading?.secondaryRemainingPercent.flatMap(Self.validPercentage)
    }

    private func percentLabel(_ value: Double?, provider: UsageProvider) -> String {
        guard let value else { return "\(provider.title) percentage unavailable" }
        return "\(provider.title), \(Int(value.rounded())) percent remaining"
    }

    private func windowTitle(_ minutes: Int?, fallback: String) -> String {
        guard let minutes else { return fallback }
        if minutes <= 12 * 60 { return "Session" }
        if minutes >= 5 * 24 * 60 { return "Weekly" }
        return "Usage window"
    }

    private static func validPercentage(_ value: Double) -> Double? {
        value.isFinite && (0...100).contains(value) ? value : nil
    }
}

private enum UsageProvider: Equatable {
    case codex, claude

    var title: String { self == .codex ? "Codex" : "Claude Code" }
    var symbol: String { AgentProviderStyle.symbol(for: self == .codex ? "Codex" : "Claude Code") }
    var color: Color { AgentProviderStyle.accent(for: self == .codex ? "Codex" : "Claude Code") }
}

private struct CodexUsageWindows {
    struct Window {
        var percent: Double?
        var reset: Date?
        var minutes: Int?

        var spoken: String { percent.map { "\(Int($0.rounded())) percent remaining" } ?? "unavailable" }
    }

    let fiveHour: Window
    let weekly: Window

    init(_ reading: AgentUsageReading?) {
        let primary = Window(percent: reading?.remainingPercent, reset: reading?.resetsAt, minutes: reading?.primaryWindowMinutes)
        let secondary = Window(percent: reading?.secondaryRemainingPercent, reset: reading?.secondaryResetsAt, minutes: reading?.secondaryWindowMinutes)
        let windows = [primary, secondary]
        fiveHour = windows.first { $0.minutes == 300 } ?? (primary.minutes == nil ? primary : Window())
        weekly = windows.first { $0.minutes == 10_080 } ?? (secondary.minutes == nil ? secondary : Window())
    }

    var summary: String { "Codex, 5-hour \(fiveHour.spoken), weekly \(weekly.spoken)" }
}

private struct UsageRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let percent: Double?
    let maxDiameter: CGFloat
    let color: Color
    var weekly: CodexUsageWindows.Window?


    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let lineWidth = max(2, diameter * 0.085)
            Group {
                if let weekly {
                    ZStack {
                        segment(0.022...0.478, percent: percent, color: color, width: lineWidth)
                        segment(0.522...0.978, percent: weekly.percent, color: color.opacity(0.66), width: lineWidth)
                        VStack(spacing: diameter * 0.045) {
                            quotaCaption("5h", percent: percent, diameter: diameter)
                            quotaCaption("Wk", percent: weekly.percent, diameter: diameter)
                        }
                    }
                } else {
                    ZStack {
                        Circle().strokeBorder(.secondary.opacity(0.28), lineWidth: lineWidth)
                        if let percent {
                            Circle()
                                .inset(by: lineWidth / 2)
                                .trim(from: 0, to: min(1, max(0, percent / 100)))
                                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: percent)
                        }
                        percentageText(percent, size: diameter * 0.24)
                    }
                }
            }
            .frame(width: diameter, height: diameter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: maxDiameter, maxHeight: maxDiameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weekly.map {
            "5-hour \(percent.map { "\(Int($0.rounded())) percent remaining" } ?? "unavailable"), weekly \($0.spoken)"
        } ?? (percent.map { "\(Int($0.rounded())) percent remaining" } ?? "Usage percentage unavailable"))
    }

    private func segment(_ range: ClosedRange<CGFloat>, percent: Double?, color: Color, width: CGFloat) -> some View {
        let style = StrokeStyle(lineWidth: width, lineCap: .round)
        let circle = Circle().inset(by: width / 2)
        return ZStack {
            circle.trim(from: range.lowerBound, to: range.upperBound)
                .stroke(.secondary.opacity(0.28), style: style)
            if let percent, percent > 0 {
                let end = range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(percent / 100)
                circle.trim(from: range.lowerBound, to: end)
                    .stroke(color.gradient, style: style)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: percent)
            }
        }
        .rotationEffect(.degrees(180))
    }

    private func quotaCaption(_ label: String, percent: Double?, diameter: CGFloat) -> some View {
        HStack(spacing: diameter * 0.045) {
            Text(label)
                .font(.system(size: max(8, diameter * 0.105), weight: .medium))
                .foregroundStyle(.secondary)
            percentageText(percent, size: diameter * 0.165)
                .fixedSize(horizontal: true, vertical: false)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .frame(width: diameter * (diameter < 95 ? 0.74 : 0.67))
        .accessibilityHidden(true)
    }

    private func percentageText(_ percent: Double?, size: CGFloat) -> some View {
        Text(percent.map { "\(Int($0.rounded()))%" } ?? "—")
            .font(.system(size: max(9, size), weight: .semibold, design: .rounded).monospacedDigit())
            .contentTransition(.numericText())
            .minimumScaleFactor(0.7)
            .lineLimit(1)
            .accessibilityHidden(true)
    }
}

@MainActor
final class AgentUsageWindowController: NSWindowController, NSWindowDelegate {
    static let shared = AgentUsageWindowController()

    private init() {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 700, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AI Usage"
        window.isReleasedWhenClosed = false
        window.minSize = .init(width: 560, height: 400)
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.sharingType = .none
        window.contentView = NSHostingView(rootView: AgentUsageWheelsView(compact: false))
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    func show() {
        guard WorkspaceAccess.privateToolsAllowed else { return }
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    override func close() { super.close() }
}
