import AppKit
import Defaults
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceModesSettings: View {
    @ObservedObject private var modes = WorkspaceModeManager.shared
    @Default(.presentationHiddenAppBundleIDs) private var presentationHiddenAppBundleIDs
    @State private var choice: WorkspaceMode = .work
    @State private var duration: WorkspaceModeDuration = .untilQuit
    @Default(.workspaceModeProfiles) private var profileData
    @State private var profileName = ""

    private var profiles: [WorkspaceModeProfile] { WorkspaceModeProfile.load(profileData) }

    private var profileToSave: WorkspaceModeProfile? {
        let profile = WorkspaceModeProfile(name: profileName, mode: choice, duration: duration,
                                           presentationApps: presentationHiddenAppBundleIDs)
        guard let profile, profiles.count < WorkspaceModeProfile.maximumCount,
              !profiles.contains(where: { $0.name.caseInsensitiveCompare(profile.name) == .orderedSame }) else { return nil }
        return profile
    }

    var body: some View {
        Form {
            if let session = modes.session {
                Section {
                    Label(session.profileName ?? "\(session.mode.title) Mode is active", systemImage: session.mode.symbol).font(.headline)
                    if let expiry = session.expiresAt {
                        LabeledContent("Ends", value: expiry.formatted(date: .omitted, time: .shortened))
                    } else {
                        Text("Ends when you turn it off or quit Notchscape.").foregroundStyle(.secondary)
                    }
                    Button("End Mode and Restore My Settings") { modes.end() }
                } header: { Text("Active Mode") }
            }

            Section {
                Picker("Mode", selection: $choice) {
                    ForEach(WorkspaceMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                if choice.hidesPrivateContent {
                    LabeledContent("Duration", value: "Until ended or app quits")
                    Text("Presentation never ends automatically. End it yourself when sharing is finished.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Duration", selection: $duration) {
                        ForEach(WorkspaceModeDuration.allCases) { Text($0.title).tag($0) }
                    }
                }
                Toggle("Use \(choice.title) Mode", isOn: Binding(
                    get: { modes.active == choice && modes.session?.profileName == nil },
                    set: { if $0 { modes.activate(choice, duration: duration) } else { modes.end() } }))
            } header: { Text("One Switch, One Setup") } footer: {
                Text("Only one Mode runs at a time. Starting another replaces it. Modes are temporary overlays: your saved settings—including changes you make while a Mode is active—return when it ends. Nothing is permanently rewritten.")
            }

            Section {
                KeyboardShortcuts.Recorder("Start Presentation Mode", name: .startPresentationMode)
            } header: {
                Text("Keyboard Shortcut")
            } footer: {
                Text("Starts Presentation from any app using your Apps to Hide list. Pressing the shortcut again leaves Presentation active.")
            }

            if choice == .presentation {
                Section {
                    if presentationHiddenAppBundleIDs.isEmpty {
                        Text("No apps selected.").foregroundStyle(.secondary)
                    } else {
                        ForEach(presentationHiddenAppBundleIDs.sorted(), id: \.self) { bundleIdentifier in
                            HStack {
                                Image(systemName: "app").foregroundStyle(.secondary)
                                Text(applicationName(for: bundleIdentifier)).lineLimit(1)
                                Spacer()
                                Button("Remove", systemImage: "minus.circle") {
                                    presentationHiddenAppBundleIDs.removeAll { $0 == bundleIdentifier }
                                }
                                .labelStyle(.iconOnly)
                                .help("Remove \(applicationName(for: bundleIdentifier))")
                            }
                        }
                    }
                    Button("Choose Apps…", systemImage: "plus") { choosePresentationApps() }
                        .disabled(presentationHiddenAppBundleIDs.count >= PresentationAppHidingPolicy.maximumSelectionCount)
                    Text("When Presentation starts, these visible apps are hidden. Notchscape restores only the same app processes it successfully hid. Apps already hidden stay hidden. This does not redact screen sharing.")
                        .font(.caption).foregroundStyle(.secondary)
                    if modes.active == .presentation {
                        Text("Changes take effect the next time you start Presentation.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text("Apps to Hide") }
            }

            Section {
                ForEach(profiles) { profile in
                    LabeledContent {
                        Button("Start") { modes.activate(profile) }
                            .accessibilityLabel("Start \(profile.name)")
                        Button("Remove", systemImage: "minus.circle") {
                            saveProfiles(profiles.filter { $0.id != profile.id })
                        }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel("Remove \(profile.name)")
                    } label: {
                        Label(profile.name, systemImage: profile.mode.symbol)
                    }
                }
                TextField("Profile name", text: $profileName)
                Button("Save Current Setup") {
                    guard let profile = profileToSave else { return }
                    saveProfiles(profiles + [profile])
                    profileName = ""
                }
                .disabled(profileToSave == nil)
            } header: {
                Text("Saved Profiles")
            } footer: {
                Text("Save up to 12 setups with distinct names. Presentation profiles also save their selected apps.")
            }

            Section {
                ForEach(choice.changes, id: \.self) { change in Label(change, systemImage: "checkmark.circle").font(.callout) }
            } header: { Text("\(choice.title) Preview") }

            Section {
                Text("Modes never enable recording, camera, microphone, location, accounts or cloud sync. Existing feature-off switches and lock-screen privacy always win. Presentation hides this app’s private notch content; it does not redact other apps or secure your screen sharing.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Your Control Comes First") }
        }
        .onAppear { if let active = modes.active { choice = active } }
        .navigationTitle("Modes")
    }

    private func saveProfiles(_ profiles: [WorkspaceModeProfile]) {
        if let encoded = try? JSONEncoder().encode(profiles) {
            profileData = encoded
        }
    }

    private func choosePresentationApps() {
        let panel = NSOpenPanel()
        panel.title = "Choose Apps to Hide During Presentation"
        panel.message = "Choose apps that should be hidden when Presentation Mode starts."
        panel.prompt = "Add Apps"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK else { return }
            var selected = Set(presentationHiddenAppBundleIDs)
            for url in panel.urls {
                guard let bundleIdentifier = Bundle(url: url)?.bundleIdentifier,
                      PresentationAppHidingPolicy.canSelect(
                        bundleIdentifier: bundleIdentifier,
                        ownBundleIdentifier: Bundle.main.bundleIdentifier
                      ) else { continue }
                if selected.contains(bundleIdentifier) ||
                    selected.count < PresentationAppHidingPolicy.maximumSelectionCount {
                    selected.insert(bundleIdentifier)
                }
            }
            presentationHiddenAppBundleIDs = Array(selected.sorted())
        }
    }

    private func applicationName(for bundleIdentifier: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier),
              let bundle = Bundle(url: url) else { return bundleIdentifier }
        return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }
}

struct WorkspaceModeMenu: View {
    @ObservedObject private var modes = WorkspaceModeManager.shared
    @Default(.workspaceModeProfiles) private var profileData
    var body: some View {
        Menu {
            if let active = modes.active {
                Label(modes.session?.profileName ?? "\(active.title) Mode is active", systemImage: active.symbol)
                Button("End Mode / Restore Settings") { modes.end() }
                Divider()
            }
            ForEach(WorkspaceMode.allCases) { mode in
                Button { modes.activate(mode) } label: { Label(mode.title, systemImage: mode.symbol) }
            }
            let profiles = WorkspaceModeProfile.load(profileData)
            if !profiles.isEmpty {
                Divider()
                ForEach(profiles) { profile in
                    Button { modes.activate(profile) } label: { Label(profile.name, systemImage: profile.mode.symbol) }
                }
            }
            Divider()
            Button("Modes Settings…") { SettingsWindowController.shared.showWindow(section: "Modes") }
        } label: {
            Label(modes.active.map { "Mode: \($0.title)" } ?? "Modes", systemImage: modes.active?.symbol ?? "square.stack.3d.up")
        }
    }
}

struct PresentationModePlaceholder: View {
    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: "person.crop.rectangle").font(.title2).foregroundStyle(.secondary)
            Text("Presentation Mode").font(.headline)
            Text("Private notch content is hidden. Your other apps are not redacted.").font(.caption).foregroundStyle(.secondary)
            Button("End Mode and Restore") { WorkspaceModeManager.shared.end() }
                .buttonStyle(.bordered)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
