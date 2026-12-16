import SwiftUI

/// Full-size Home Assistant workspace. Device state and actions stay owned by
/// `NotchHomeAssistant`; this view only provides the native window shell.
struct HomeAssistantFullWindow: View {
    @ObservedObject var model: NotchHomeAssistant
    let backdrop: AnyView?
    let chooseBackdrop: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            windowBackground

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                Rectangle()
                    .fill(.primary.opacity(0.08))
                    .frame(height: 1)
                    .padding(.horizontal, 24)
                    .accessibilityHidden(true)

                Group {
                    if model.configured {
                        HomeAssistantDashboardView(model: model)
                            .padding(.horizontal, 10)
                    } else {
                        setupEmptyState
                    }
                }
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 640, minHeight: 460)
        // Keep content and semantic materials readable over photo backdrops.
        // A dark appearance is scoped to this themed window only.
        .environment(\.colorScheme, backdrop == nil ? colorScheme : .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Home Assistant workspace")
    }

    @ViewBuilder
    private var windowBackground: some View {
        if let backdrop {
            GeometryReader { proxy in
                ZStack {
                    // The caller owns image fit/fill and aspect-ratio policy.
                    // This container only clips it to the resizable window.
                    backdrop
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()

                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.42), location: 0),
                            .init(color: .black.opacity(0.30), location: 0.42),
                            .init(color: .black.opacity(0.48), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            Rectangle()
                .fill(Color(nsColor: .windowBackgroundColor))
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Home Assistant", systemImage: "house.and.flag.fill")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .labelStyle(.titleAndIcon)

                Text(model.status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityLabel("Connection status: \(model.status)")
            }

            Spacer(minLength: 12)

            HStack(spacing: 9) {
                if model.busy {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 34, height: 34)
                        .accessibilityLabel("Home Assistant is updating")
                }

                Button(action: chooseBackdrop) {
                    Label("Appearance", systemImage: "photo")
                }
                .labelStyle(.iconOnly)
                .notchGlassButton(circular: true, diameter: 36)
                .help("Choose a Notchscape theme background")
                .accessibilityLabel("Choose workspace background")

                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .notchGlassButton(circular: true, diameter: 36)
                .disabled(model.busy || !model.configured)
                .help("Refresh Home Assistant devices")
                .accessibilityLabel("Refresh Home Assistant devices")

                Button {
                    SettingsWindowController.shared.showWindow(section: "HomeAssistant")
                } label: {
                    Image(systemName: "gearshape")
                }
                .notchGlassButton(circular: true, diameter: 36)
                .help("Home Assistant settings")
                .accessibilityLabel("Open Home Assistant settings")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .standardMaterialPanel(tint: .clear, cornerRadius: 22)
        .accessibilityElement(children: .contain)
    }

    private var setupEmptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 20)

            Image(systemName: "house.and.flag")
                .font(.system(size: 38, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Connect your home")
                    .font(.title3.weight(.semibold))
                Text("Add a Home Assistant server to see rooms and control your devices here.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 390)
            }

            Button {
                SettingsWindowController.shared.showWindow(section: "HomeAssistant")
            } label: {
                Label("Open Home Assistant Settings", systemImage: "gearshape")
            }
            .notchGlassButton(prominent: true)

            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Home Assistant is not connected")
    }
}
