//
//  NotchscapeWindow.swift
//  Notchscape
//
//  Created by Alexander on 2025-10-20.
//

import Cocoa
import SkyLightWindow
import Defaults
import Combine
import ApplicationServices

extension SkyLightOperator {
    func undelegateWindow(_ window: NSWindow) {
        typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32
        
        let handler = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
        guard let SLSRemoveWindowsFromSpaces = unsafeBitCast(
            dlsym(handler, "SLSRemoveWindowsFromSpaces"),
            to: F_SLSRemoveWindowsFromSpaces?.self
        ) else {
            return
        }
        
        // Remove the window from the SkyLight space
        _ = SLSRemoveWindowsFromSpaces(
            connection,
            [window.windowNumber] as CFArray,
            [space] as CFArray
        )
    }
}

class NotchscapeWindow: NSPanel {
    private var isSkyLightEnabled: Bool = false
    
    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )
        
        configureWindow()
        setupObservers()
    }
    
    private func configureWindow() {
        isFloatingPanel = true
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        level = NSWindow.Level(rawValue: NotchWindowLevelPolicy.interactiveNotch)
        hasShadow = false
        isReleasedWhenClosed = false
        
        // Force dark appearance regardless of system setting
        appearance = NSAppearance(named: .darkAqua)
        
        collectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle,
        ]
        
        // Apply initial sharing type setting
        updateSharingType()
    }
    
    private func setupObservers() {
        // Listen for changes to the hideFromScreenRecording setting
        Defaults.publisher(.hideFromScreenRecording)
            .sink { [weak self] _ in
                self?.updateSharingType()
            }
            .store(in: &observers)
    }
    
    private func updateSharingType() {
        if Defaults[.hideFromScreenRecording] {
            sharingType = .none
        } else {
            sharingType = .readWrite
        }
    }
    
    func enableSkyLight() {
        if !isSkyLightEnabled {
            canBecomeVisibleWithoutLogin = true
            acceptsMouseMovedEvents = true
            SkyLightOperator.shared.delegateWindow(self)
            isSkyLightEnabled = true
        }
    }
    
    func disableSkyLight() {
        canBecomeVisibleWithoutLogin = false
        if isSkyLightEnabled {
            SkyLightOperator.shared.undelegateWindow(self)
            isSkyLightEnabled = false
        }
    }
    
    private var observers: Set<AnyCancellable> = []

    override func close() {
        disableSkyLight()
        super.close()
    }
    
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func setNotchLevel(_ newLevel: Int, acceptsPointer: Bool = true) {
        if level.rawValue != newLevel { level = NSWindow.Level(rawValue: newLevel) }
        // The panel's transparent margins still belong to its native window.
        // Give the actual menu-bar item the click while yielding that region.
        let passesPointerThrough = !acceptsPointer
        if ignoresMouseEvents != passesPointerThrough { ignoresMouseEvents = passesPointerThrough }
    }

}

/// On macOS 27 the chevron next to Bartender's revealed items belongs to
/// MenuBarAgent. A raw click dismisses Bartender; the native AX action opens
/// the same overflow without an outside click. Never route any other control.
@MainActor
final class MenuBarOverflowClickRouter {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var region: CGRect?
    private var nextStartAttempt: TimeInterval = 0
    private var capturedPress = false
    private var overflowWatch: Task<Void, Never>?
    var onOverflowChange: ((CGPoint, Bool) -> Void)?
    private var expandedPoint: CGPoint?

    func update(region: CGRect?) {
        self.region = region
        guard #available(macOS 27.0, *), region != nil, tap == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextStartAttempt else { return }
        nextStartAttempt = now + 2
        guard AXIsProcessTrusted(),
              !NSRunningApplication.runningApplications(withBundleIdentifier: "com.surteesstudios.Bartender").isEmpty
        else { return }

        let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
                 | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let router = Unmanaged<MenuBarOverflowClickRouter>.fromOpaque(context).takeUnretainedValue()
                let point = event.location
                let unmodified = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty
                let singleClick = event.getIntegerValueField(.mouseEventClickState) <= 1
                let consumed = MainActor.assumeIsolated {
                    router.consume(type, at: point, unmodified: unmodified, singleClick: singleClick)
                }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else { return }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        setOverflowExpanded(false, at: expandedPoint ?? .zero)
        region = nil
        capturedPress = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    private func consume(_ type: CGEventType, at point: CGPoint, unmodified: Bool, singleClick: Bool) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            capturedPress = false
            return false
        }
        if type == .leftMouseUp && capturedPress {
            capturedPress = false
            return true
        }
        if type == .leftMouseDown { capturedPress = false }
        guard type == .leftMouseDown, unmodified, singleClick,
              region?.contains(point) == true, pressOverflow(at: point) else { return false }
        capturedPress = true
        return true
    }

    private func pressOverflow(at point: CGPoint) -> Bool {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.surteesstudios.Bartender").isEmpty,
              let (button, identifier) = overflowControl(at: point),
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { return false }
        setOverflowExpanded(identifier == "menu-bar-overflow-indicator", at: point)
        return true
    }

    private func setOverflowExpanded(_ expanded: Bool, at point: CGPoint) {
        overflowWatch?.cancel()
        overflowWatch = nil
        guard expanded || expandedPoint != nil else { return }
        expandedPoint = expanded ? point : nil
        onOverflowChange?(point, expanded)
        guard expanded else { return }
        overflowWatch = Task { @MainActor [weak self] in
            var misses = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self else { return }
                let stillExpanded = [0.0, -8.0, 8.0].contains { dx in
                    self.overflowControl(at: CGPoint(x: point.x + dx, y: point.y))?.1 == "menu-bar-overflow-indicator-expanded"
                }
                misses = stillExpanded ? 0 : misses + 1
                if misses == 2 {
                    self.setOverflowExpanded(false, at: point)
                    return
                }
            }
        }
    }

    private func overflowControl(at point: CGPoint) -> (AXUIElement, String)? {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first
        else { return nil }
        let root = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.04)
        var button: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &button) == .success,
              let button else { return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(button, &owner) == .success, owner == agent.processIdentifier else { return nil }
        AXUIElementSetMessagingTimeout(button, 0.04)
        var identifier: CFTypeRef?
        guard AXUIElementCopyAttributeValue(button, kAXIdentifierAttribute as CFString, &identifier) == .success,
              let identifier = identifier as? String,
              identifier == "menu-bar-overflow-indicator" || identifier == "menu-bar-overflow-indicator-expanded"
        else { return nil }
        return (button, identifier)
    }
}
