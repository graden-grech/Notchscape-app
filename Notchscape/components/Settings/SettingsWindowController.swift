//
//  SettingsWindowController.swift
//  Notchscape
//
//  Created by Alexander on 2025-06-14.
//

import AppKit
import SwiftUI
import Defaults
import Sparkle

enum NotchSettingsPanel: String, Identifiable {
    case tools = "Tools"
    case workspace = "Workspace Tools"
    case wallpapers = "Wallpaper Library"
    case usage = "AI Usage"
    case home = "Home Dashboard"
    case windows = "Windows & Workspaces"
    case capture = "Capture Studio"
    case tour = "Settings Tour"
    case shelf = "Shelf"
    case commands = "Commands"
    case display = "Display Compatibility"
    var id: Self { self }
}

/// Retains navigation requests before the first hosting view has mounted.
/// Sending only a notification can lose the first request at cold launch.
@MainActor
final class NotchSettingsNavigation: ObservableObject {
    static let shared = NotchSettingsNavigation()
    @Published private(set) var selection = "General"
    @Published var panel: NotchSettingsPanel?
    private init() {}
    func select(_ section: String) {
        guard NotchSettingsDestination.all.contains(where: { $0.id == section }),
              section != "Account" || AccountFeaturePolicy.enabled,
              section != "PrivacyProtection" || Defaults[.privacyProtectionEnabled] else { return }
        selection = section
    }
}

class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    private var updaterController: SPUStandardUpdaterController?
    private var windowChromeConfigured = false

    func showPanel(_ panel: NotchSettingsPanel) {
        let navigation = NotchSettingsNavigation.shared
        if window?.isVisible != true { showWindow() }
        else {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
        window?.sharingType = .none
        navigation.panel = panel
    }

    func isPanelVisible(_ panel: NotchSettingsPanel) -> Bool {
        window?.isVisible == true && NotchSettingsNavigation.shared.panel == panel
    }

    func restorePanelSharing() {
        if NotchSettingsNavigation.shared.panel == nil { window?.sharingType = .readOnly }
    }

    func dismissPanel(_ panel: NotchSettingsPanel) {
        let navigation = NotchSettingsNavigation.shared
        if navigation.panel == panel { navigation.panel = nil }
    }
    
    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        
        super.init(window: window)
        
        setupWindow()

        // AppKit restores the last usable frame and owns subsequent autosaving.
        // Configure this once; rebuilding the hosting view must not move a window.
        let frameName = NSWindow.FrameAutosaveName("NotchscapeSettingsWindow")
        if !window.setFrameUsingName(frameName) { window.center() }
        window.setFrameAutosaveName(frameName)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func setUpdaterController(_ controller: SPUStandardUpdaterController) {
        self.updaterController = controller
        // Recreate the content view with the proper updater controller
        setupWindow()
    }
    
    private func setupWindow() {
        guard let window = window else { return }

        if !windowChromeConfigured {
            configureWindowChrome(window)
            windowChromeConfigured = true
        }

        // The updater arrives after the controller is initialized. Replace
        // only the SwiftUI root when that dependency is ready; rebuilding the
        // native toolbar or titlebar here can cause unnecessary chrome churn.
        let settingsView = SettingsView(updaterController: updaterController)
        window.contentView = NSHostingView(rootView: settingsView)
    }

    private func configureWindowChrome(_ window: NSWindow) {
        window.title = "Notchscape Settings"
        window.titlebarAppearsTransparent = true
        // Keep the native title visible so the active Settings destination can
        // participate in the unified titlebar instead of leaving the detail
        // pane without a heading.
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        // A real system toolbar gives traffic lights their native inset and
        // height. Do not draw content over the title bar or move button frames.
        let toolbar = NSToolbar(identifier: "NotchSettingsToolbar")
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.minSize = NSSize(width: 760, height: 560)
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .windowBackgroundColor
        window.isOpaque = true
        window.animationBehavior = .documentWindow
        window.isMovableByWindowBackground = false
        
        // Make it behave like a regular app window with proper Spaces support
        window.collectionBehavior = [.managed, .participatesInCycle, .fullScreenAuxiliary]
        
        // Ensure proper window behavior
        window.hidesOnDeactivate = false
        window.isExcludedFromWindowsMenu = false
        
        // Configure window to be a standard document-style window
        window.isRestorable = true
        window.identifier = NSUserInterfaceItemIdentifier("NotchscapeSettingsWindow")

        // Handle window closing
        window.delegate = self
    }
    
    func showWindow(section: String? = nil) {
        NotchSettingsNavigation.shared.panel = nil
        let opensWeatherSheet = section == "Weather" || section == "DesktopWeather"
        NotchSettingsNavigation.shared.select(opensWeatherSheet ? "Appearance" : section ?? "General")
        // If window is already visible, bring it to front properly
        if window?.isVisible == true {
            NSApp.activate(ignoringOtherApps: true)
            window?.orderFrontRegardless()
            window?.makeKeyAndOrderFront(nil)
            if opensWeatherSheet { requestWeatherSettingsPresentation(section: section ?? "Weather") }
            return
        }
        
        // Show the window with proper ordering
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        
        // Activate the app and ensure window gets focus
        NSApp.activate(ignoringOtherApps: true)
        
        // Force window to front after activation
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeKeyAndOrderFront(nil)
            if opensWeatherSheet { self?.requestWeatherSettingsPresentation(section: section ?? "Weather") }
        }
    }

    private func requestWeatherSettingsPresentation(section: String) {
        NotificationCenter.default.post(name: .notchSettingsSectionRequested, object: section)
    }
    
    override func close() {
        NotchSettingsNavigation.shared.panel = nil
        super.close()
        relinquishFocus()
    }
    
    private func relinquishFocus() {
        window?.orderOut(nil)
        
        // Dock visibility is owned by AppPresentationManager, not window focus.
    }
}

extension Notification.Name {
    static let notchSettingsSectionRequested = Notification.Name("NotchSettingsSectionRequested")
}

extension SettingsWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        NotchSettingsNavigation.shared.panel = nil
        relinquishFocus()
    }
    
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return true
    }
    
    func windowDidResignKey(_ notification: Notification) {
    }
    
}
