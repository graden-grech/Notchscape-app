import AppKit
import Combine
import CryptoKit
import ImageIO
import Network
import SwiftUI
import UniformTypeIdentifiers

enum SBInboundPresentationInput: Sendable, Equatable {
    case move(x: Double, y: Double)
    case button(button: Int, down: Bool)
    /// Wheel movement in Windows WHEEL_DELTA units (120 per detent).
    case scroll(dx: Int, dy: Int)
    /// Windows virtual-key code from the existing macOS key map.
    case key(vk: Int, down: Bool)
    case close
}

@MainActor
final class ScreenBridgePresentationReceiver: ObservableObject {
    static let port: NWEndpoint.Port = 24_873
    nonisolated static let maximumRecordBytes = 2 * 1024 * 1024

    private var displays: [UUID: (CGImage?) -> Void] = [:]
    @Published private(set) var isListening = false

    private struct AuthorizedSource {
        let key: SymmetricKey
        let inputAllowed: Bool
        let onInput: @MainActor (SBInboundPresentationInput) -> Void
    }

    private struct ActiveSession {
        let generation: UUID
        let connection: SBInboundPresentationSession
    }

    private let queue = DispatchQueue(label: "Notchscape.ComputerConnect.PresentationReceiver", qos: .userInteractive)
    private var listener: NWListener?
    private var listenerGeneration = UUID()
    private var authorizedSources: [UUID: AuthorizedSource] = [:]
    private var activeSessions: [UUID: ActiveSession] = [:]
    private var spentTickets = Set<UUID>()

    enum ReceiverError: Error {
        case noAuthorizedSources
        case listenerAlreadyRunning
    }

    /// Authorize exactly one 36-character UUID ticket with its per-source key.
    /// Call only after the user has accepted the incoming presentation offer.
    func registerSource(
        ticket: UUID,
        key: SymmetricKey,
        inputAllowed: Bool = false,
        onInput: @escaping @MainActor (SBInboundPresentationInput) -> Void
    ) -> Bool {
        guard !spentTickets.contains(ticket), authorizedSources[ticket] == nil else { return false }
        activeSessions.removeValue(forKey: ticket)?.connection.stop()
        authorizedSources[ticket] = AuthorizedSource(key: key, inputAllowed: inputAllowed, onInput: onInput)
        return true
    }

    func revokeSource(ticket: UUID) {
        authorizedSources.removeValue(forKey: ticket)
        displays.removeValue(forKey: ticket)?(nil)
        activeSessions.removeValue(forKey: ticket)?.connection.stop()
        if authorizedSources.isEmpty {
            stop()
        }
    }

    /// Starts listening only while at least one user-approved source is active.
    func start() throws {
        guard listener == nil else { throw ReceiverError.listenerAlreadyRunning }
        guard !authorizedSources.isEmpty else { throw ReceiverError.noAuthorizedSources }

        let newListener = try NWListener(using: .tcp, on: Self.port)
        let receiveQueue = queue
        let receiverReference = SBPresentationReceiverReference(self)
        let generation = UUID()
        listenerGeneration = generation
        newListener.newConnectionHandler = { [receiverReference] connection in
            connection.start(queue: DispatchQueue(label: "Notchscape.ComputerConnect.VideoSource", qos: .userInteractive))
            connection.receive(minimumIncompleteLength: 36, maximumLength: 36) { data, _, complete, error in
                guard error == nil, !complete, let data, data.count == 36,
                      data.allSatisfy({ $0 < 0x80 }),
                      let text = String(data: data, encoding: .ascii),
                      let ticket = UUID(uuidString: text),
                      ticket.uuidString.caseInsensitiveCompare(text) == .orderedSame
                else {
                    connection.cancel()
                    return
                }
                Task { @MainActor in
                    guard let receiver = receiverReference.value else { connection.cancel(); return }
                    receiver.authorize(ticket: ticket, connection: connection)
                }
            }
        }
        newListener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, listenerGeneration == generation else { return }
                switch state {
                case .ready:
                    isListening = true
                case .failed, .cancelled:
                    stop()
                default:
                    break
                }
            }
        }
        listener = newListener
        newListener.start(queue: receiveQueue)
    }

    func stop() {
        let current = listener
        listener = nil
        listenerGeneration = UUID()
        current?.cancel()
        isListening = false
        closeAllSessions()
        authorizedSources.removeAll()
        displays.values.forEach { $0(nil) }
        displays.removeAll()
    }

    func sendInput(_ input: SBInboundPresentationInput, source ticket: UUID) {
        guard let source = authorizedSources[ticket] else { return }
        if input == .close {
            source.onInput(.close)
            revokeSource(ticket: ticket)
            return
        }
        guard source.inputAllowed else { return }
        source.onInput(input)
    }

    private func authorize(ticket: UUID, connection: NWConnection) {
        guard let source = authorizedSources[ticket],
              activeSessions[ticket] == nil,
              !spentTickets.contains(ticket)
        else {
            connection.cancel()
            return
        }

        // A ticket/key pair is one-shot: the sender starts sequence numbers at
        // one, so reuse would repeat AES-GCM nonces under the same key.
        spentTickets.insert(ticket)
        let generation = UUID()
        let pending = SBLatestPresentationFrame()
        let session = SBInboundPresentationSession(
            source: ticket,
            generation: generation,
            key: source.key,
            connection: connection,
            onFrame: { [weak self] image in
                guard pending.replace(with: image) else { return }
                Task { @MainActor [weak self] in
                    guard let image = pending.take(),
                          let self, activeSessions[ticket]?.generation == generation else { return }
                    displays[ticket]?(image)
                }
            },
            onClose: { [weak self] id in
                Task { @MainActor [weak self] in
                    guard let self, activeSessions[id]?.generation == generation else { return }
                    activeSessions.removeValue(forKey: id)
                    let authorizedSource = authorizedSources.removeValue(forKey: id)
                    displays.removeValue(forKey: id)?(nil)
                    authorizedSource?.onInput(.close)
                }
            }
        )
        activeSessions[ticket] = ActiveSession(generation: generation, connection: session)
        session.start()
    }

    func bindDisplay(_ ticket: UUID, update: @escaping (CGImage?) -> Void) {
        guard authorizedSources[ticket] != nil else { return }
        displays[ticket] = update
    }

    private func closeAllSessions() {
        let sessions = activeSessions.values.map(\.connection)
        activeSessions.removeAll()
        sessions.forEach { $0.stop() }
    }
}

private final class SBInboundPresentationSession: @unchecked Sendable {
    private let source: UUID
    private let generation: UUID
    private let key: SymmetricKey
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "Notchscape.ComputerConnect.VideoDecode", qos: .userInteractive)
    private let onFrame: @Sendable (CGImage) -> Void
    private let onClose: @Sendable (UUID) -> Void
    private var stopped = false
    private var buffer = Data()
    private var pendingBodyLength: Int?
    private var lastSequence: UInt64 = 0

    init(
        source: UUID,
        generation: UUID,
        key: SymmetricKey,
        connection: NWConnection,
        onFrame: @escaping @Sendable (CGImage) -> Void,
        onClose: @escaping @Sendable (UUID) -> Void
    ) {
        self.source = source
        self.generation = generation
        self.key = key
        self.connection = connection
        self.onFrame = onFrame
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                queue.async { [weak self] in self?.finish() }
            default:
                break
            }
        }
        queue.async { [weak self] in self?.receiveNext() }
    }

    func stop() {
        queue.async { [weak self] in self?.finish() }
    }

    private func receiveNext() {
        guard !stopped else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            queue.async { [weak self] in
                guard let self, !stopped else { return }
                if let data, !data.isEmpty { buffer.append(data) }
                guard error == nil else { finish(); return }
                do {
                    while try consumeAvailableRecord() {}
                } catch {
                    finish()
                    return
                }
                guard !complete, buffer.count <= ScreenBridgePresentationReceiver.maximumRecordBytes + 4 else {
                    finish()
                    return
                }
                receiveNext()
            }
        }
    }

    /// Returns true if one record was consumed, false if more bytes are required.
    private func consumeAvailableRecord() throws -> Bool {
        if pendingBodyLength == nil {
            guard buffer.count >= 4 else { return false }
            let length = Int(buffer[0]) << 24 | Int(buffer[1]) << 16 | Int(buffer[2]) << 8 | Int(buffer[3])
            guard (24...ScreenBridgePresentationReceiver.maximumRecordBytes).contains(length) else {
                throw SBPresentationReceiveError.invalidRecord
            }
            buffer.removeSubrange(0..<4)
            pendingBodyLength = length
        }

        guard let length = pendingBodyLength, buffer.count >= length else { return false }
        let record = Data(buffer.prefix(length))
        buffer.removeSubrange(0..<length)
        pendingBodyLength = nil
        let (sequence, jpeg) = try open(record)
        guard let frame = Self.decodeJPEG(jpeg) else { throw SBPresentationReceiveError.invalidImage }
        lastSequence = sequence
        onFrame(frame)
        return true
    }

    private func open(_ record: Data) throws -> (UInt64, Data) {
        guard record.count >= 24 else { throw SBPresentationReceiveError.invalidRecord }
        let sequenceBytes = Data(record.prefix(8))
        let sequence = sequenceBytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard sequence > lastSequence else { throw SBPresentationReceiveError.replay }

        let ciphertext = Data(record.dropFirst(8).dropLast(16))
        let tag = Data(record.suffix(16))
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + sequenceBytes)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        let jpeg = try AES.GCM.open(box, using: key, authenticating: sequenceBytes)
        guard !jpeg.isEmpty else { throw SBPresentationReceiveError.invalidImage }
        return (sequence, jpeg)
    }

    private static func decodeJPEG(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == UTType.jpeg.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= 16_384, height <= 16_384,
              width <= 16_777_216 / height
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private func finish() {
        guard !stopped else { return }
        stopped = true
        buffer.removeAll(keepingCapacity: false)
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose(source)
    }
}

private enum SBPresentationReceiveError: Error {
    case invalidRecord
    case invalidImage
    case replay
}

private final class SBPresentationReceiverReference: @unchecked Sendable {
    weak var value: ScreenBridgePresentationReceiver?
    init(_ value: ScreenBridgePresentationReceiver) { self.value = value }
}

/// Each stream may schedule only one main-thread delivery. New frames replace any
/// frame waiting for display while AppKit is busy, keeping delay bounded.
private final class SBLatestPresentationFrame: @unchecked Sendable {
    private let lock = NSLock()
    private var image: CGImage?

    func replace(with frame: CGImage) -> Bool {
        lock.withLock {
            let shouldSchedule = image == nil
            image = frame
            return shouldSchedule
        }
    }

    func take() -> CGImage? {
        lock.withLock {
            let frame = image
            image = nil
            return frame
        }
    }
}

@MainActor
struct ScreenBridgePresentationViewer: NSViewRepresentable {
    let receiver: ScreenBridgePresentationReceiver
    let source: UUID
    let followPointerFocus: Bool
    let translateControl: Bool

    func makeNSView(context: Context) -> SBPresentationImageView {
        let view = SBPresentationImageView(frame: .zero)
        view.followPointerFocus = followPointerFocus
        view.translateControl = translateControl
        view.onInput = { [weak receiver] input in
            receiver?.sendInput(input, source: source)
        }
        receiver.bindDisplay(source) { [weak view] image in
            view?.updateFrame(image)
        }
        return view
    }

    func updateNSView(_ view: SBPresentationImageView, context: Context) {}
}

@MainActor
final class SBPresentationImageView: NSView {
    var onInput: ((SBInboundPresentationInput) -> Void)?
    private var imageSize = CGSize.zero
    private var heldButtons = Set<Int>()
    private var heldKeys = Set<Int>()
    var followPointerFocus = false
    var translateControl = true
    private var heldModifiers = Set<Int>()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { return nil }

    func updateFrame(_ image: CGImage?) {
        imageSize = image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        CATransaction.commit()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(releaseHeldInput),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func resignFirstResponder() -> Bool {
        releaseHeldInput()
        return super.resignFirstResponder()
    }

    @objc private func releaseHeldInput() {
        for key in heldKeys.union(heldModifiers) { onInput?(.key(vk: key, down: false)) }
        for button in heldButtons { onInput?(.button(button: button, down: false)) }
        heldKeys.removeAll()
        heldModifiers.removeAll()
        heldButtons.removeAll()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: followPointerFocus
                ? [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect]
                : [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        guard followPointerFocus, NSEvent.pressedMouseButtons == 0,
              let window, !window.isKeyWindow else { return }
        window.makeKey()
        window.makeFirstResponder(self)
        sendMove(for: event)
    }

    override func mouseMoved(with event: NSEvent) {
        guard window?.isKeyWindow == true else { return }
        sendMove(for: event)
    }
    override func mouseDragged(with event: NSEvent) { sendMove(for: event) }
    override func rightMouseDragged(with event: NSEvent) { sendMove(for: event) }
    override func otherMouseDragged(with event: NSEvent) { sendMove(for: event) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard sendMove(for: event) else { return }
        heldButtons.insert(0)
        onInput?(.button(button: 0, down: true))
    }

    override func mouseUp(with event: NSEvent) {
        _ = sendMove(for: event)
        guard heldButtons.remove(0) != nil else { return }
        onInput?(.button(button: 0, down: false))
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard sendMove(for: event) else { return }
        heldButtons.insert(1)
        onInput?(.button(button: 1, down: true))
    }

    override func rightMouseUp(with event: NSEvent) {
        _ = sendMove(for: event)
        guard heldButtons.remove(1) != nil else { return }
        onInput?(.button(button: 1, down: false))
    }

    override func otherMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard sendMove(for: event) else { return }
        heldButtons.insert(2)
        onInput?(.button(button: 2, down: true))
    }

    override func otherMouseUp(with event: NSEvent) {
        _ = sendMove(for: event)
        guard heldButtons.remove(2) != nil else { return }
        onInput?(.button(button: 2, down: false))
    }

    override func scrollWheel(with event: NSEvent) {
        guard sendMove(for: event) else { return }
        let scale = event.hasPreciseScrollingDeltas ? 12.0 : 120.0
        let dx = Int((event.scrollingDeltaX * scale).rounded())
        let dy = Int((event.scrollingDeltaY * scale).rounded())
        if dx != 0 || dy != 0 { onInput?(.scroll(dx: dx, dy: dy)) }
    }

    override func keyDown(with event: NSEvent) {
        if isEmergencyRelease(event) {
            onInput?(.close)
            return
        }
        syncModifiers(event)
        if let vk = SBkeyMap[Int(event.keyCode)] {
            heldKeys.insert(vk)
            onInput?(.key(vk: vk, down: true))
        } else {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if let vk = SBkeyMap[Int(event.keyCode)] {
            if heldKeys.remove(vk) != nil { onInput?(.key(vk: vk, down: false)) }
        } else {
            super.keyUp(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) { syncModifiers(event) }

    private func syncModifiers(_ event: NSEvent) {
        let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
        let keys = SBWindowsModifierKeys(flags, translateControl: translateControl)
        for key in heldModifiers.subtracting(keys) { onInput?(.key(vk: key, down: false)) }
        for key in keys.subtracting(heldModifiers) { onInput?(.key(vk: key, down: true)) }
        heldModifiers = keys
    }

    private func isEmergencyRelease(_ event: NSEvent) -> Bool {
        event.keyCode == 53 && event.modifierFlags.contains([.control, .option])
    }

    @discardableResult
    private func sendMove(for event: NSEvent) -> Bool {
        guard let point = normalizedPoint(for: event) else { return false }
        onInput?(.move(x: point.x, y: point.y))
        return true
    }

    private func normalizedPoint(for event: NSEvent) -> CGPoint? {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }

        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let contentWidth = imageSize.width * scale
        let contentHeight = imageSize.height * scale
        let contentRect = CGRect(
            x: bounds.midX - contentWidth / 2,
            y: bounds.midY - contentHeight / 2,
            width: contentWidth,
            height: contentHeight
        )
        let location = convert(event.locationInWindow, from: nil)
        guard contentRect.contains(location) || !heldButtons.isEmpty else { return nil }
        let x = min(1, max(0, (location.x - contentRect.minX) / contentRect.width))
        let y = min(1, max(0, 1 - (location.y - contentRect.minY) / contentRect.height))
        return CGPoint(x: x, y: y)
    }
}
