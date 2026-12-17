import SwiftUI

struct SBPresentationSettings: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case universal = "Universal Control"
        case handoff = "App Handoff"
        case extended = "Extended Display"
        var id: Self { self }
    }

    @ObservedObject var bridge: ScreenBridgeManager
    @ObservedObject var presentation: SBPresentationManager
    @State private var mode = Mode.universal
    @State private var window: CGWindowID?
    @State private var monitor = ""
    @State private var resolution = 1080
    @State private var refreshRate = 30
    @State private var quality = 0.67
    @State private var allowInput = false

    var body: some View {
        Section {
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            if mode == .universal {
                Text("Share your mouse and keyboard using the display arrangement below.")
                    .foregroundStyle(.secondary)
            } else if bridge.connected && bridge.peerPresentation {
                if mode == .handoff {
                    Button("Find Open Mac Windows") { Task { await presentation.refreshWindows() } }
                    Picker("Mac window", selection: $window) {
                        Text("Select a window").tag(nil as CGWindowID?)
                        ForEach(presentation.windows) { Text($0.name).tag(Optional($0.id)) }
                    }
                } else {
                    Picker("Windows monitor", selection: $monitor) {
                        Text("Select a monitor").tag("")
                        ForEach(bridge.windowsDisplays, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    Picker("Resolution", selection: $resolution) {
                        Text("1280 × 720").tag(720)
                        Text("1920 × 1080").tag(1080)
                        Text("2560 × 1440").tag(1440)
                    }
                }
                Picker("Maximum frame rate", selection: $refreshRate) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                GlassSettingsSlider(value: $quality, in: 0.4...0.85, step: 0.05) { Text("Video quality") }
                Toggle("Allow Windows mouse and keyboard input", isOn: $allowInput)
                Button(mode == .handoff ? "Share Window" : "Extend to Monitor") { beginSharing() }
                    .notchGlassButton(prominent: true)
                    .disabled(presentation.busy || (mode == .handoff ? window == nil : monitor.isEmpty))
                if mode == .handoff, let window {
                    Button("Arm Window Drag") {
                        presentation.armWindow(window, fps: refreshRate, quality: quality, allowInput: allowInput)
                    }
                    .notchGlassButton()
                    .disabled(presentation.busy)
                }
                Text("Windows must accept the share. Stop sharing here or close the viewer on Windows.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Connect to a Windows companion that supports video sharing.")
                    .foregroundStyle(.secondary)
            }
            ForEach(presentation.items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Label(item.name, systemImage: item.monitor == nil ? "macwindow" : "display")
                    Text(item.fps > 0 ? "\(item.status) · \(item.fps) fps · \(item.kilobitsPerSecond) kbps" : item.status)
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Stop Sharing", role: .destructive) { presentation.stop(item.id) }
                }
            }
            ForEach(presentation.visibleIncoming) { offer in
                VStack(alignment: .leading, spacing: 6) {
                    Label(offer.displayCount > 1 ? "Windows Displays" : offer.name, systemImage: "arrow.down.right.tv")
                    HStack {
                        Button(offer.desktop ? (offer.displayCount > 1 ? "Open Both Displays" : "Open Full Screen") : "Open Windows Window") {
                            presentation.accept(offer)
                        }
                        .disabled(!presentation.canAccept(offer))
                        Button("Decline") { presentation.closeViewer(offer.id) }
                    }
                }
            }
            if !presentation.message.isEmpty {
                Text(presentation.message).foregroundStyle(.secondary)
            }
        } header: {
            Text("Sharing & Displays")
        }
    }

    private func beginSharing() {
        let fps = refreshRate
        let quality = quality
        let input = allowInput
        if mode == .handoff, let window {
            Task { await presentation.shareWindow(window, fps: fps, quality: quality, allowInput: input) }
        } else if mode == .extended, let screen = bridge.windowsDisplays.first(where: { $0.id == monitor }) {
            let height = resolution
            Task {
                await presentation.extend(to: screen, width: height * 16 / 9, height: height,
                                          fps: fps, quality: quality, allowInput: input)
            }
        }
    }
}
