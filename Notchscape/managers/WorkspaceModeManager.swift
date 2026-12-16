import AppKit
import Combine
import Defaults

extension Defaults.Keys {
    static let workspaceModeProfiles = Key<Data>("workspaceModeProfiles", default: Data())
    static let presentationHiddenAppBundleIDs = Key<[String]>("presentationHiddenAppBundleIDs", default: [])
}

/// One temporary overlay. Ending a mode reads the latest real preferences;
/// there is no stale snapshot to write back over edits made during the session.
@MainActor
final class WorkspaceModeManager: NSObject, ObservableObject {
    static let shared = WorkspaceModeManager()
    @Published private(set) var session: WorkspaceModeSession?
    private var expirationTask: Task<Void, Never>?
    private var observations = Set<AnyCancellable>()
    private struct HiddenApp {
        let processIdentifier: pid_t
        let bundleIdentifier: String
    }
    private var appsHiddenByPresentation: [pid_t: HiddenApp] = [:]
    var active: WorkspaceMode? { session?.mode }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(applicationWillTerminate(_:)),
                                               name: NSApplication.willTerminateNotification, object: nil)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.scheduleExpiry() }.store(in: &observations)
        NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.scheduleExpiry() }.store(in: &observations)
    }

    func startPresentation() {
        guard active != .presentation else { return }
        activate(.presentation)
    }

    func activate(_ profile: WorkspaceModeProfile) {
        activate(profile.mode, duration: profile.duration, profile: profile)
    }

    func activate(_ mode: WorkspaceMode, duration: WorkspaceModeDuration = .untilQuit) {
        activate(mode, duration: duration, profile: nil)
    }

    private func activate(_ mode: WorkspaceMode, duration: WorkspaceModeDuration, profile: WorkspaceModeProfile?) {
        restoreAppsHiddenByPresentation()
        expirationTask?.cancel()
        let value = WorkspaceModeSession(mode: mode, duration: duration, profileName: profile?.name)
        session = value
        if mode.hidesPrivateContent {
            hideSelectedAppsForPresentation(profileApps: profile?.presentationApps)
            // Privacy must not depend on a visible SwiftUI window receiving onChange.
            WebcamManager.shared.stopSession()
            NotchToolsWindowController.shared.close()
            WorkspaceToolsWindowController.shared.close()
            ShelfWindowController.shared.close()
            AgentUsageWindowController.shared.close()
            HomeAssistantWindowController.shared.close()
            CommandPaletteController.shared.close()
            PinnedScratchpadController.shared.close()
            CaptureStudioController.shared.close()
            WindowToolsController.shared.close()
            DockWorkspaceManager.shared.hide()
            MediaToolsManager.shared.privacyStop()
            NotchscapeCoordinator.shared.currentView = .home
            NotchscapeCoordinator.shared.sneakPeek.show = false
            NotchscapeCoordinator.shared.expandingView.show = false
        }
        scheduleExpiry()
    }

    /// Timed modes follow the displayed wall-clock end, including sleep and clock changes.
    private func scheduleExpiry() {
        expirationTask?.cancel(); expirationTask = nil
        guard let value = session, let expiry = value.expiresAt else { return }
        let seconds = expiry.timeIntervalSinceNow
        guard seconds > 0 else { end(); return }
        expirationTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self, self.session?.id == value.id else { return }
            self.scheduleExpiry()
        }
    }

    func end() {
        expirationTask?.cancel(); expirationTask = nil; session = nil
        restoreAppsHiddenByPresentation()
    }

    @objc private func applicationWillTerminate(_ notification: Notification) {
        end()
    }

    private func hideSelectedAppsForPresentation(profileApps: [String]?) {
        let selected = Set(Defaults[.presentationHiddenAppBundleIDs])
        let activeSelection = profileApps.map { Set($0) } ?? selected
        guard !activeSelection.isEmpty else { return }
        let ownBundleIdentifier = Bundle.main.bundleIdentifier
        for app in NSWorkspace.shared.runningApplications {
            let bundleIdentifier = app.bundleIdentifier
            guard PresentationAppHidingPolicy.shouldHide(
                bundleIdentifier: bundleIdentifier,
                selectedBundleIdentifiers: activeSelection,
                isAlreadyHidden: app.isHidden,
                ownBundleIdentifier: ownBundleIdentifier
            ), let bundleIdentifier else { continue }
            guard app.hide() else { continue }
            appsHiddenByPresentation[app.processIdentifier] = HiddenApp(
                processIdentifier: app.processIdentifier,
                bundleIdentifier: bundleIdentifier
            )
        }
    }

    private func restoreAppsHiddenByPresentation() {
        guard !appsHiddenByPresentation.isEmpty else { return }
        let tracked = Array(appsHiddenByPresentation.values)
        appsHiddenByPresentation.removeAll()
        let running = NSWorkspace.shared.runningApplications
        for hidden in tracked {
            guard let app = running.first(where: {
                $0.processIdentifier == hidden.processIdentifier &&
                $0.bundleIdentifier == hidden.bundleIdentifier
            }), PresentationAppHidingPolicy.shouldRestore(
                wasHiddenByPresentation: true,
                sameProcess: app.processIdentifier == hidden.processIdentifier &&
                    app.bundleIdentifier == hidden.bundleIdentifier,
                isCurrentlyHidden: app.isHidden
            ) else { continue }
            _ = app.unhide()
        }
    }
}
