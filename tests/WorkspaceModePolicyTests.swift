import Foundation

@main
struct WorkspaceModePolicyTests {
    static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ message: String) {
        precondition(value(), message); checks += 1
    }
    static func main() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let saved = WorkspaceModeProfile(name: "  Demo  ", mode: .presentation, duration: .oneHour,
                                         presentationApps: ["example.demo"])!
        let roundTrip = WorkspaceModeProfile.load(try! JSONEncoder().encode([saved]))
        check(roundTrip.count == 1 && roundTrip.first?.id == saved.id, "Saved profiles retain stable identities")
        check(roundTrip.first?.name == "Demo", "Only the trimmed name is saved")
        check(roundTrip.first?.presentationApps == ["example.demo"], "Presentation app selection survives reload")
        check(roundTrip.first?.duration == .untilQuit, "A saved presentation never expires on a timer")
        let work = WorkspaceModeProfile(name: "Desk", mode: .work, duration: .oneHour, presentationApps: ["example.demo"])!
        check(work.presentationApps.isEmpty && work.duration == .oneHour, "Other modes keep their duration and never hide saved apps")
        check(WorkspaceModeProfile(name: "  ", mode: .work, duration: .untilQuit, presentationApps: []) == nil,
              "Blank names cannot be saved")
        check(WorkspaceModeProfile.load(Data()).isEmpty, "Older installs start with no saved profiles")
        check(WorkspaceModeProfile.load(Data("invalid".utf8)).isEmpty, "Invalid profile data does not prevent opening Settings")
        let namedSession = WorkspaceModeSession(mode: saved.mode, duration: saved.duration, now: now, profileName: saved.name)
        check(namedSession.profileName == "Demo" && namedSession.expiresAt == nil, "The active session displays its profile name")
        let visible = ["music", "calendar", "weather", "quickActions"]
        for mode in WorkspaceMode.allCases {
            for activity in WorkspaceActivity.allCases {
                check(!WorkspaceModePolicy.allowed(base: false, mode: mode, activity: activity), "Feature-off always wins")
                check(WorkspaceModePolicy.allowed(base: true, mode: mode, activity: activity) == mode.allows(activity), "Only restrict existing activity")
            }
            check(!WorkspaceModePolicy.hover(base: false, mode: mode), "Never enable hover")
            check(WorkspaceModePolicy.lowImpact(base: true, mode: mode), "Never turn off the user's low-impact choice")
            check(WorkspaceModePolicy.lowImpact(base: false, mode: mode) == mode.lowImpact, "Effective low-impact mode")
            let order = WorkspaceModePolicy.homeOrder(visible, mode: mode)
            check(Set(order) == Set(visible) && order.count == visible.count, "No hidden tile becomes enabled or duplicated")
            check(WorkspaceModePolicy.homeOrder(["weather"], mode: mode) == ["weather"], "Only reorder existing visible tiles")
            for duration in WorkspaceModeDuration.allCases {
                let session = WorkspaceModeSession(mode: mode, duration: duration, now: now)
                check(!session.isExpired(at: now), "Starts active")
                if mode == .presentation || duration == .untilQuit {
                    check(session.expiresAt == nil, "Manual-end sessions have no expiry")
                    check(!session.isExpired(at: now.addingTimeInterval(100_000)), "Presentation must never reveal private content on a timer")
                } else {
                    let seconds = duration.seconds!
                    check(session.expiresAt == now.addingTimeInterval(seconds), "Exact visible wall-clock expiry")
                    check(!session.isExpired(at: now.addingTimeInterval(seconds - 1)), "Not early")
                    check(session.isExpired(at: now.addingTimeInterval(seconds)), "Expires at boundary")
                }
            }
        }
        for activity in WorkspaceActivity.allCases {
            check(WorkspaceModePolicy.allowed(base: true, mode: nil, activity: activity), "Ending a mode returns current base settings")
            check(!WorkspaceModePolicy.allowed(base: false, mode: nil, activity: activity), "Ending never undoes an off preference")
            check(!WorkspaceMode.presentation.allows(activity), "Presentation quiets all live activities")
        }
        check(WorkspaceModePolicy.homeOrder(visible, mode: nil) == visible, "Ending restores current manual order")
        check(WorkspaceModePolicy.homeOrder(visible, mode: .work).first == "calendar", "Work prioritizes Calendar")
        check(WorkspaceModePolicy.homeOrder(visible, mode: .creative).first == "music", "Creative prioritizes Music")
        check(WorkspaceMode.presentation.pauseWallpapers && WorkspaceMode.travel.pauseWallpapers, "Privacy and travel pause automatic rotation")
        check(WorkspaceMode.allCases.filter(\.hidesPrivateContent) == [.presentation], "Only Presentation hides private content")
        check(WorkspaceMode.developer.preferredActivity == "agentOnly" && WorkspaceMode.creative.preferredActivity == "musicOnly", "Existing priority values")
        let selectedApps: Set<String> = ["com.example.editor", "com.example.browser"]
        check(PresentationAppHidingPolicy.shouldHide(
            bundleIdentifier: "com.example.editor", selectedBundleIdentifiers: selectedApps,
            isAlreadyHidden: false, ownBundleIdentifier: "com.graden-grech.Notchscape"
        ), "Selected visible app is hidden")
        check(!PresentationAppHidingPolicy.shouldHide(
            bundleIdentifier: "com.example.other", selectedBundleIdentifiers: selectedApps,
            isAlreadyHidden: false, ownBundleIdentifier: "com.graden-grech.Notchscape"
        ), "Unselected apps remain untouched")
        check(!PresentationAppHidingPolicy.shouldHide(
            bundleIdentifier: "com.example.editor", selectedBundleIdentifiers: selectedApps,
            isAlreadyHidden: true, ownBundleIdentifier: "com.graden-grech.Notchscape"
        ), "Apps already hidden remain hidden")
        check(!PresentationAppHidingPolicy.shouldHide(
            bundleIdentifier: "com.graden-grech.Notchscape", selectedBundleIdentifiers: ["com.graden-grech.Notchscape"],
            isAlreadyHidden: false, ownBundleIdentifier: "com.graden-grech.Notchscape"
        ), "Notchscape cannot hide itself")
        check(!PresentationAppHidingPolicy.canSelect(
            bundleIdentifier: "com.apple.dock", ownBundleIdentifier: "com.graden-grech.Notchscape"
        ), "Critical system shell apps cannot be selected")
        check(PresentationAppHidingPolicy.shouldRestore(
            wasHiddenByPresentation: true, sameProcess: true, isCurrentlyHidden: true
        ), "Restore the same process if it remains hidden")
        check(!PresentationAppHidingPolicy.shouldRestore(
            wasHiddenByPresentation: false, sameProcess: true, isCurrentlyHidden: true
        ), "Never restore an app this mode did not hide")
        check(!PresentationAppHidingPolicy.shouldRestore(
            wasHiddenByPresentation: true, sameProcess: false, isCurrentlyHidden: true
        ), "Do not unhide a replacement process with a reused bundle ID")
        check(!PresentationAppHidingPolicy.shouldRestore(
            wasHiddenByPresentation: true, sameProcess: true, isCurrentlyHidden: false
        ), "Do not override the user's manual unhide")

        print("PASS: \(checks) temporary Mode and privacy policy checks")
    }
}
