import AppKit
import Carbon
import CryptoKit
import ScreenCaptureKit
import SwiftUI

enum SBPresentationKeyboard {
    static func code(for virtualKey: Int, translateControl: Bool) -> CGKeyCode? {
        switch virtualKey {
        case 16: return 56
        case 17: return translateControl ? 55 : 59
        case 18: return 58
        case 91: return translateControl ? 59 : 55
        default: return SBkeyMap.keys.sorted().first(where: { SBkeyMap[$0] == virtualKey }).map(CGKeyCode.init)
        }
    }

    static func flags(for virtualKeys: Set<Int>, translateControl: Bool) -> CGEventFlags {
        var result: CGEventFlags = []
        if virtualKeys.contains(16) { result.insert(.maskShift) }
        if virtualKeys.contains(17) { result.insert(translateControl ? .maskCommand : .maskControl) }
        if virtualKeys.contains(18) { result.insert(.maskAlternate) }
        if virtualKeys.contains(91) { result.insert(translateControl ? .maskControl : .maskCommand) }
        return result
    }
}

@MainActor
final class SBPresentationManager: ObservableObject {
    struct Choice: Identifiable {
        let id: CGWindowID
        let name: String
        fileprivate let pid: pid_t
    }

    struct Item: Identifiable {
        let id: String
        let name: String
        let monitor: String?
        var status = "Waiting for Windows"
        var fps = 0
        var kilobitsPerSecond = 0
    }

    struct Incoming: Identifiable {
        let id: UUID
        let name: String
        fileprivate let key: SymmetricKey
        fileprivate let session: UUID
        let desktop: Bool
        let displayIndex: Int
        let displayCount: Int
        fileprivate let group: UUID?
        fileprivate let input: Bool
    }

    private enum CaptureTarget {
        case window(CGWindowID, pid_t)
        case display(SBVirtualDisplay)
    }

    private final class Source {
        let target: CaptureTarget
        let filter: SCContentFilter
        let key = SymmetricKey(size: .bits256)
        let width: Int
        let height: Int
        let fps: Int
        let quality: Double
        let inputAllowed: Bool
        var sender: SBVideoSender?
        var stream: SCStream?
        var expiry: Task<Void, Never>?
        var buttons = Set<Int>()
        var keys: [Int: CGKeyCode] = [:]
        var lastPoint: CGPoint?
        var inputBudgetAt = ProcessInfo.processInfo.systemUptime
        var inputCount = 0

        init(target: CaptureTarget, filter: SCContentFilter, width: Int, height: Int, fps: Int,
             quality: Double, inputAllowed: Bool) {
            self.target = target; self.filter = filter; self.width = width; self.height = height
            self.fps = fps; self.quality = quality; self.inputAllowed = inputAllowed
        }
    }

    @Published private(set) var windows: [Choice] = []
    @Published private(set) var items: [Item] = []
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var incoming: [Incoming] = []
    private let receiver = ScreenBridgePresentationReceiver()
    private var viewers: [UUID: SBReversePresentationWindow] = [:]
    private var viewerGroups: [UUID: UUID] = [:]
    private var viewerPoints: [UUID: (Double, Double)] = [:]
    private var pendingViewerMoves: [UUID: Task<Void, Never>] = [:]
    private var offerTimeouts: [UUID: Task<Void, Never>] = [:]
    private var sources: [String: Source] = [:]
    private struct ArmedWindow {
        let id: CGWindowID
        let session: UUID
        let expires: TimeInterval
        let fps: Int
        let quality: Double
        let allowInput: Bool
        var initialBounds: CGRect?
    }
    private var armed: ArmedWindow?
    private var lastValidation: TimeInterval = 0
    private weak var bridge: ScreenBridgeManager?

    init(bridge: ScreenBridgeManager) { self.bridge = bridge }

    private func activeSession() -> UUID? {
        guard let bridge, bridge.peerPresentation, !ScreenBridgeManager.sessionLocked else { return nil }
        return bridge.activeSessionID
    }

    private static func eligible(_ window: SCWindow) -> Bool {
        guard window.isOnScreen, window.windowLayer == 0,
              window.frame.width >= 80, window.frame.height >= 60,
              let owner = window.owningApplication, !owner.bundleIdentifier.isEmpty,
              owner.processID != ProcessInfo.processInfo.processIdentifier,
              NSRunningApplication(processIdentifier: owner.processID)?.activationPolicy == .regular else { return false }
        return windowInfo(window.windowID, owner: owner.processID) != nil
    }

    private static func windowInfo(_ id: CGWindowID, owner: pid_t) -> [String: Any]? {
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == owner,
              (info[kCGWindowSharingState as String] as? NSNumber)?.intValue != 0 else { return nil }
        return info
    }

    func refreshWindows() async {
        guard !busy, let session = activeSession() else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            message = "Allow Screen Recording for Notchscape in System Settings, then try again."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard activeSession() == session else { return }
            windows = content.windows.filter(Self.eligible).prefix(80).compactMap {
                guard let owner = $0.owningApplication else { return nil }
                let app = owner.applicationName
                let title = $0.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return Choice(id: $0.windowID, name: String((title.isEmpty ? app : app + " · " + title).prefix(140)),
                              pid: owner.processID)
            }
            message = windows.isEmpty ? "No shareable windows are open." : ""
        } catch { message = "Windows could not be listed. Check Screen Recording permission." }
    }

    func shareWindow(_ id: CGWindowID, fps: Int, quality: Double, allowInput: Bool) async {
        guard !busy, let session = activeSession(), sources.count < 4, CGPreflightScreenCaptureAccess(),
              let choice = windows.first(where: { $0.id == id }),
              !sources.values.contains(where: { if case .window(let other, _) = $0.target { other == id } else { false } })
        else { return }
        busy = true
        defer { busy = false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard activeSession() == session else { return }
            guard let window = content.windows.first(where: { $0.windowID == id && Self.eligible($0) }),
                  let owner = window.owningApplication, owner.processID == choice.pid else {
                message = "That window is no longer available to share."
                return
            }
            let scale = min(2, 1920 / window.frame.width, 1080 / window.frame.height)
            let width = max(2, Int(window.frame.width * scale) & ~1)
            let height = max(2, Int(window.frame.height * scale) & ~1)
            let source = Source(target: .window(id, owner.processID),
                                filter: SCContentFilter(desktopIndependentWindow: window),
                                width: width, height: height, fps: fps, quality: quality, inputAllowed: allowInput)
            offer(source, name: choice.name, monitor: nil)
        } catch { message = "Could not open the selected window for sharing." }
    }

    func armWindow(_ id: CGWindowID, fps: Int, quality: Double, allowInput: Bool) {
        guard let session = activeSession(), windows.contains(where: { $0.id == id }) else { return }
        armed = ArmedWindow(id: id, session: session, expires: ProcessInfo.processInfo.systemUptime + 30,
                            fps: fps, quality: quality, allowInput: allowInput)
        message = "Drag the selected window by its title bar to a Computer Connect edge within 30 seconds."
    }

    func beginWindowDrag(at point: CGPoint) {
        guard let armed, armed.expires > ProcessInfo.processInfo.systemUptime, armed.session == activeSession() else { return }
        guard Self.frontWindow(at: point) == armed.id,
              let bounds = Self.readBounds(armed.id), point.y <= bounds.minY + 36 else { return }
        self.armed?.initialBounds = bounds
    }

    func endWindowDrag() { armed?.initialBounds = nil }

    func crossWindowDrag() {
        guard let armed, let first = armed.initialBounds, armed.expires > ProcessInfo.processInfo.systemUptime,
              armed.session == activeSession(), let current = Self.readBounds(armed.id),
              abs(first.minX - current.minX) + abs(first.minY - current.minY) > 16 else { return }
        self.armed = nil
        Task { await shareWindow(armed.id, fps: armed.fps, quality: armed.quality, allowInput: armed.allowInput) }
    }

    private static func readBounds(_ id: CGWindowID) -> CGRect? {
        let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        guard let raw = windows?.first?[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: raw as CFDictionary)
    }

    func extend(to monitor: SBDisplayInfo, width: Int, height: Int, fps: Int, quality: Double, allowInput: Bool) async {
        guard !busy, let session = activeSession(), sources.count < 4,
              items.compactMap(\.monitor).count < 2, !items.contains(where: { $0.monitor == monitor.id }),
              (640...2560).contains(width), (480...1600).contains(height), [30, 60].contains(fps) else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            message = "Allow Screen Recording for Notchscape in System Settings, then try again."
            return
        }
        let name = "Notchscape · " + String(monitor.name.prefix(48))
        let digest = SHA256.hash(data: Data(monitor.id.utf8))
        let serial = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard let display = SBVirtualDisplay(name: name, width: width, height: height, fps: fps, serial: max(1, serial)) else {
            message = "This macOS version could not create an extended display."
            return
        }
        busy = true
        defer { busy = false }
        do {
            for _ in 0..<10 {
                guard activeSession() == session else { return }
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                guard activeSession() == session else { return }
                if let destination = content.displays.first(where: { $0.displayID == display.id }) {
                    let source = Source(target: .display(display),
                                        filter: SCContentFilter(display: destination, excludingWindows: []),
                                        width: width, height: height, fps: fps, quality: quality, inputAllowed: allowInput)
                    offer(source, name: name, monitor: monitor.id)
                    return
                }
                try await Task.sleep(for: .milliseconds(200))
            }
        } catch {}
        message = "The virtual display did not become available for capture."
    }

    private func offer(_ source: Source, name: String, monitor: String?) {
        let id = UUID().uuidString.lowercased()
        sources[id] = source
        items.append(Item(id: id, name: name, monitor: monitor))
        bridge?.setPresentationIndicator(true)
        message = ""
        var packet: [String: Any] = ["type": "presentation-offer", "id": id, "name": name,
            "key": source.key.withUnsafeBytes { Data($0).base64EncodedString() }, "width": source.width,
            "height": source.height, "mode": monitor == nil ? "window" : "display", "input": source.inputAllowed]
        if let monitor { packet["monitor"] = monitor }
        source.expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            self?.stop(id, reason: "Windows did not accept the share.")
        }
        bridge?.sendPresentation(packet)
    }

    func receive(_ packet: [String: Any], type: String) {
        guard let session = activeSession(), let id = packet["id"] as? String,
              let token = UUID(uuidString: id), id == token.uuidString.lowercased() else { return }
        if type == "presentation-offer" {
            let mode = packet["mode"] as? String
            let desktop = mode == "desktop"
            let index = packet["displayIndex"] as? Int ?? 0
            let count = packet["displayCount"] as? Int ?? 1
            let group = (packet["group"] as? String).flatMap(UUID.init(uuidString:))
            guard mode == "window" || desktop, viewers[token] == nil,
                  desktop ? (1...4).contains(count) && (0..<count).contains(index) && (count == 1 || group != nil) : count == 1 && index == 0 && group == nil,
                  group.map({ id in !viewerGroups.values.contains(id) && incoming.filter { $0.group == id }.allSatisfy {
                      $0.displayCount == count && $0.displayIndex != index && $0.input == (packet["input"] as? Bool == true)
                  } }) ?? true,
                  !incoming.contains(where: { $0.id == token }),
                  let name = packet["name"] as? String, !name.isEmpty, name.utf8.count <= 300,
                  let width = packet["width"] as? Int, let height = packet["height"] as? Int,
                  (2...2560).contains(width), (2...1600).contains(height),
                  let encoded = packet["key"] as? String, encoded.utf8.count == 44,
                  let key = Data(base64Encoded: encoded), key.count == 32,
                  incoming.count + viewers.count < 4 else { return }
            incoming.append(Incoming(id: token, name: name, key: SymmetricKey(data: key),
                                     session: session, desktop: desktop, displayIndex: index, displayCount: count,
                                     group: group, input: packet["input"] as? Bool == true))
            offerTimeouts[token] = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                self?.closeViewer(token)
            }
            return
        }
        if type == "presentation-close", incoming.contains(where: { $0.id == token }) || viewers[token] != nil {
            closeViewer(token, notify: false)
            return
        }
        guard let source = sources[id] else { return }
        switch type {
        case "presentation-ready":
            guard source.sender == nil, let host = bridge?.host else { return }
            let sender = SBVideoSender(host: host, id: id, key: source.key, quality: source.quality,
                onFailure: { [weak self] in Task { @MainActor in self?.stop(id, reason: "Video connection ended.") } },
                onMetrics: { [weak self] fps, bandwidth in
                    Task { @MainActor in
                        guard let self, let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                        self.items[i].fps = fps
                        self.items[i].kilobitsPerSecond = bandwidth
                    }
                })
            source.sender = sender
            Task { [weak self] in
                do {
                    let stream = try await sender.start(filter: source.filter, width: source.width,
                                                        height: source.height, fps: source.fps)
                    guard let self, self.sources[id] === source, self.activeSession() != nil else {
                        sender.stop()
                        try? await stream.stopCapture()
                        return
                    }
                    source.stream = stream
                    source.expiry?.cancel()
                    if let i = self.items.firstIndex(where: { $0.id == id }) { self.items[i].status = "Sharing" }
                } catch { self?.stop(id, reason: "ScreenCaptureKit could not start the stream.") }
            }
        case "presentation-close":
            stop(id, notify: false)
        case "presentation-input":
            guard source.inputAllowed, source.stream != nil else { return }
            if IsSecureEventInputEnabled() { releaseInput(source) }
            else { receiveInput(packet, source: source) }
        default:
            break
        }
    }

    var desktopViewerHasFocus: Bool {
        !viewers.isEmpty && NSApp.isActive && viewers.values.contains { $0.hasDesktopFocus }
    }

    var visibleIncoming: [Incoming] {
        incoming.filter { $0.group == nil || $0.displayIndex == 0 }
    }

    func canAccept(_ offer: Incoming) -> Bool {
        incomingGroup(offer).count == offer.displayCount
    }

    private func incomingGroup(_ offer: Incoming) -> [Incoming] {
        guard let group = offer.group else { return incoming.filter { $0.id == offer.id } }
        return incoming.filter { $0.group == group }.sorted { $0.displayIndex < $1.displayIndex }
    }

    func accept(_ offer: Incoming) {
        let batch = incomingGroup(offer)
        guard activeSession() == offer.session, batch.count == offer.displayCount,
              viewers.count + batch.count <= 4 else { return }
        if offer.desktop { bridge?.returnControl() }
        let reserved = Set(sources.values.compactMap { source -> CGDirectDisplayID? in
            if case .display(let display) = source.target { return display.id }
            return nil
        })
        let screens = NSScreen.screens.filter { !reserved.contains(Self.displayID($0)) }
        let externals = screens.filter { CGDisplayIsBuiltin(Self.displayID($0)) == 0 }
        let destinations = batch.count > 1 && externals.count >= batch.count ? externals : screens
        for member in batch {
            let screen = member.desktop && destinations.count >= batch.count ? destinations[member.displayIndex] : nil
            if let group = member.group { viewerGroups[member.id] = group }
            openViewer(member, on: screen)
            guard viewers[member.id] != nil else {
                closeViewer(offer.id)
                return
            }
        }
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func openViewer(_ offer: Incoming, on screen: NSScreen?) {
        let id = offer.id
        guard receiver.registerSource(ticket: id, key: offer.key, inputAllowed: offer.input, onInput: { [weak self] input in
            guard let self, self.activeSession() == offer.session else { return }
            if case .close = input { self.closeViewer(id); return }
            if offer.input { self.sendViewerInput(input, id: id) }
        }) else {
            closeViewer(id)
            return
        }
        do {
            if !receiver.isListening { try receiver.start() }
        } catch ScreenBridgePresentationReceiver.ReceiverError.listenerAlreadyRunning {
        } catch {
            message = "The Mac video listener could not open."
            closeViewer(offer.id)
            return
        }
        offerTimeouts.removeValue(forKey: id)?.cancel()
        incoming.removeAll { $0.id == id }
        let content = ScreenBridgePresentationViewer(receiver: receiver, source: id, followPointerFocus: screen != nil,
                                                  translateControl: bridge?.translateControl ?? true)
        let native = SBReversePresentationWindow(title: offer.name, content: content, screen: screen) { [weak self] in
            self?.closeViewer(id)
        }
        viewers[id] = native
        native.present()
        bridge?.setPresentationIndicator(true)
        Task { [weak self] in
            for _ in 0..<20 {
                guard let self, self.activeSession() == offer.session, self.viewers[id] != nil else { return }
                if self.receiver.isListening {
                    self.bridge?.sendPresentation(["type": "presentation-ready", "id": id.uuidString.lowercased(), "input": offer.input])
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.closeViewer(id)
        }
    }

    private func sendViewerInput(_ value: SBInboundPresentationInput, id: UUID) {
        guard viewers[id] != nil else { return }
        var message: [String: Any] = ["type": "presentation-input", "id": id.uuidString.lowercased()]
        switch value {
        case .move(let x, let y):
            viewerPoints[id] = (x, y)
            guard pendingViewerMoves[id] == nil else { return }
            pendingViewerMoves[id] = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
                guard let self else { return }
                pendingViewerMoves.removeValue(forKey: id)
                guard viewers[id] != nil, let point = viewerPoints[id] else { return }
                bridge?.sendPresentation(["type": "presentation-input", "id": id.uuidString.lowercased(),
                                          "action": "move", "x": point.0, "y": point.1])
            }
            return
        case .button(let button, let down):
            message["action"] = "button"; message["button"] = button; message["down"] = down
        case .scroll(let dx, let dy):
            message["action"] = "scroll"
            message["dx"] = max(-1200, min(1200, dx))
            message["dy"] = max(-1200, min(1200, dy))
        case .key(let vk, let down):
            message["action"] = "key"; message["key"] = vk; message["down"] = down
        case .close:
            return
        }
        if let point = viewerPoints[id] { message["x"] = point.0; message["y"] = point.1 }
        bridge?.sendPresentation(message)
    }

    func closeViewer(_ id: UUID, notify: Bool = true) {
        let group = viewerGroups[id] ?? incoming.first(where: { $0.id == id })?.group
        let members = group.map { group in
            Set(viewerGroups.filter { $0.value == group }.keys)
                .union(incoming.filter { $0.group == group }.map(\.id))
        } ?? [id]
        for member in members { closeSingleViewer(member, notify: notify || member != id && activeSession() != nil) }
    }

    private func closeSingleViewer(_ id: UUID, notify: Bool) {
        guard viewers[id] != nil || incoming.contains(where: { $0.id == id }) else {
            viewerGroups.removeValue(forKey: id)
            return
        }
        viewerGroups.removeValue(forKey: id)
        offerTimeouts.removeValue(forKey: id)?.cancel()
        incoming.removeAll { $0.id == id }
        pendingViewerMoves.removeValue(forKey: id)?.cancel()
        viewerPoints.removeValue(forKey: id)
        receiver.revokeSource(ticket: id)
        if let window = viewers.removeValue(forKey: id) { window.dismiss() }
        if viewers.isEmpty && receiver.isListening { receiver.stop() }
        bridge?.setPresentationIndicator(!items.isEmpty || !viewers.isEmpty)
        if notify { bridge?.sendPresentation(["type": "presentation-close", "id": id.uuidString.lowercased()]) }
    }

    func validateSources() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastValidation >= 1, !sources.isEmpty else { return }
        lastValidation = now
        guard activeSession() != nil else { stopAll(); return }
        for (id, source) in sources {
            switch source.target {
            case .window(let window, let pid):
                if Self.windowInfo(window, owner: pid) == nil { stop(id, reason: "The shared window closed.") }
            case .display(let display):
                if CGDisplayIsActive(display.id) == 0 { stop(id, reason: "The extended display was removed.") }
            }
        }
    }

    func stop(_ id: String, reason: String = "", notify: Bool = true) {
        guard let source = sources.removeValue(forKey: id) else { return }
        source.expiry?.cancel()
        source.sender?.stop()
        releaseInput(source)
        if let stream = source.stream { Task { try? await stream.stopCapture() } }
        items.removeAll { $0.id == id }
        bridge?.setPresentationIndicator(!items.isEmpty || !viewers.isEmpty)
        if !reason.isEmpty { message = reason }
        if notify { bridge?.sendPresentation(["type": "presentation-close", "id": id]) }
    }

    func stopAll(notify: Bool = false) {
        armed = nil
        for id in Array(sources.keys) { stop(id, notify: notify) }
        for id in Set(viewers.keys).union(incoming.map(\.id)) { closeSingleViewer(id, notify: notify) }
        windows.removeAll()
    }

    private func inputFrame(_ source: Source) -> (CGRect, pid_t?)? {
        switch source.target {
        case .window(let id, let pid):
            guard let info = Self.windowInfo(id, owner: pid),
                  (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
                  let raw = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return nil }
            return (bounds, pid)
        case .display(let display):
            guard CGDisplayIsActive(display.id) != 0 else { return nil }
            return (CGDisplayBounds(display.id), nil)
        }
    }

    private func eventPost(_ event: CGEvent?, pid: pid_t?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: SBmarker)
        if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
    }

    private func receiveInput(_ packet: [String: Any], source: Source) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - source.inputBudgetAt >= 1 { source.inputCount = 0; source.inputBudgetAt = now }
        guard let action = packet["action"] as? String,
              (source.inputCount < 250 || packet["down"] as? Bool == false),
              let (frame, pid) = inputFrame(source), !frame.isEmpty else { return }
        source.inputCount += 1
        if action == "key" {
            let translateControl = bridge?.translateControl ?? true
            guard let vk = packet["key"] as? Int, let down = packet["down"] as? Bool,
                  let mapped = source.keys[vk] ?? SBPresentationKeyboard.code(for: vk, translateControl: translateControl) else { return }
            if down {
                guard let point = source.lastPoint, acceptsFocus(source, frame: frame, point: point) else { return }
                source.keys[vk] = mapped
            } else if source.keys.removeValue(forKey: vk) == nil { return }
            let event = CGEvent(keyboardEventSource: nil, virtualKey: mapped, keyDown: down)
            event?.flags = SBPresentationKeyboard.flags(for: Set(source.keys.keys), translateControl: translateControl)
            eventPost(event, pid: pid)
            return
        }
        guard let x = packet["x"] as? Double, let y = packet["y"] as? Double,
              x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return }
        let point = CGPoint(x: frame.minX + x * max(0, frame.width - 1),
                            y: frame.minY + y * max(0, frame.height - 1))
        let button = action == "button" ? packet["button"] as? Int ?? -1 : source.buttons.min() ?? 0
        guard let mouse = CGMouseButton(rawValue: UInt32(clamping: button)), (0...2).contains(button) else { return }
        switch action {
        case "move":
            let types: [CGEventType] = [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            eventPost(CGEvent(mouseEventSource: nil, mouseType: source.buttons.isEmpty ? .mouseMoved : types[button],
                              mouseCursorPosition: point, mouseButton: mouse), pid: pid)
        case "button":
            guard let down = packet["down"] as? Bool else { return }
            if down {
                if case .window(let window, _) = source.target, Self.frontWindow(at: point) != window { return }
                source.lastPoint = point
                source.buttons.insert(button)
            }
            else if source.buttons.remove(button) == nil { return }
            let types: [[CGEventType]] = [.init([.leftMouseUp, .leftMouseDown]), .init([.rightMouseUp, .rightMouseDown]),
                                         .init([.otherMouseUp, .otherMouseDown])]
            eventPost(CGEvent(mouseEventSource: nil, mouseType: types[button][down ? 1 : 0],
                              mouseCursorPosition: point, mouseButton: mouse), pid: pid)
        case "scroll":
            if case .window(let window, _) = source.target, Self.frontWindow(at: point) != window { return }
            let dx = max(-1200, min(1200, packet["dx"] as? Int ?? 0))
            let dy = max(-1200, min(1200, packet["dy"] as? Int ?? 0))
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                wheel1: Int32(dy / 120), wheel2: Int32(dx / 120), wheel3: 0)
            event?.location = point
            eventPost(event, pid: pid)
        default:
            break
        }
    }

    private static func frontWindow(at point: CGPoint) -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for window in windows {
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let raw = window[kCGWindowBounds as String] as? [String: Any],
                  CGRect(dictionaryRepresentation: raw as CFDictionary)?.contains(point) == true else { continue }
            return (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value
        }
        return nil
    }

    private func acceptsFocus(_ source: Source, frame: CGRect, point: CGPoint) -> Bool {
        guard frame.contains(point), let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let visible = Self.frontWindow(at: point),
              let info = Self.windowInfo(visible, owner: foreground) else { return false }
        let app = AXUIElementCreateApplication(foreground)
        AXUIElementSetMessagingTimeout(app, 0.05)
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focusedValue) == .success,
              let focusedValue, CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else { return false }
        let focused = unsafeBitCast(focusedValue, to: AXUIElement.self)
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(focused, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID(),
              let raw = info[kCGWindowBounds as String] as? [String: Any],
              let visibleFrame = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(positionValue, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeBitCast(sizeValue, to: AXValue.self), .cgSize, &size),
              visibleFrame.insetBy(dx: -1, dy: -1).contains(CGRect(origin: origin, size: size)) else { return false }
        switch source.target {
        case .window(let id, let pid): return id == visible && pid == foreground
        case .display: return frame.contains(visibleFrame) && frame.contains(CGEvent(source: nil)?.location ?? .zero)
        }
    }

    private func releaseInput(_ source: Source) {
        let pid: pid_t?
        if case .window(_, let target) = source.target { pid = target } else { pid = nil }
        if let point = source.lastPoint {
            let types: [CGEventType] = [.leftMouseUp, .rightMouseUp, .otherMouseUp]
            for button in source.buttons {
                eventPost(CGEvent(mouseEventSource: nil, mouseType: types[button], mouseCursorPosition: point,
                                  mouseButton: CGMouseButton(rawValue: UInt32(button)) ?? .left), pid: pid)
            }
        }
        for code in source.keys.values {
            eventPost(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false), pid: pid)
        }
        source.buttons.removeAll(); source.keys.removeAll()
    }
}

@MainActor
private final class SBReversePresentationWindow: NSWindowController, NSWindowDelegate {
    private var onClose: (() -> Void)?
    private let screenNumber: NSNumber?
    var hasDesktopFocus: Bool { screenNumber != nil && window?.isKeyWindow == true }

    init<V: View>(title: String, content: V, screen: NSScreen?, onClose: @escaping () -> Void) {
        let window = SBDesktopViewerWindow(
            contentRect: screen?.frame ?? NSRect(x: 0, y: 0, width: 880, height: 530),
            styleMask: screen == nil ? [.titled, .closable, .miniaturizable, .resizable] : [.borderless],
            backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: content.overlay(alignment: .topTrailing) {
            if screen != nil {
                Button(action: onClose) {
                    Label("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.escape, modifiers: [.control, .option])
                .padding(10)
            }
        })
        if let screen {
            window.setFrame(screen.frame, display: false)
            window.level = .mainMenu + 1
        } else {
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.center()
        }
        window.title = title
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.sharingType = .none
        screenNumber = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        self.onClose = onClose
        super.init(window: window)
        window.delegate = self
        if screen != nil {
            NotificationCenter.default.addObserver(
                self, selector: #selector(screensChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil
            )
        }
    }

    required init?(coder: NSCoder) { return nil }

    @objc private func screensChanged() {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber) == screenNumber }) else {
            onClose?()
            return
        }
        window?.setFrame(screen.frame, display: true)
    }

    func present() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        let action = onClose
        onClose = nil
        action?()
    }

    func dismiss() {
        guard onClose != nil else { return }
        onClose = nil
        close()
    }
}


private final class SBDesktopViewerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

}
