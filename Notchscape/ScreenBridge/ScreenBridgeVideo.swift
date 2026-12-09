import CoreImage
import CoreMedia
import CryptoKit
import Network
import ScreenCaptureKit

enum SBVideoFrame {
    static let maximumRecord = 2 * 1024 * 1024

    static func seal(_ bytes: Data, sequence: UInt64, key: SymmetricKey) throws -> Data? {
        let overhead = 8 + 16
        guard !bytes.isEmpty, bytes.count <= maximumRecord - overhead, sequence > 0 else { return nil }
        var counter = sequence.bigEndian
        let sequenceBytes = Data(bytes: &counter, count: MemoryLayout<UInt64>.size)
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + sequenceBytes)
        let sealed = try AES.GCM.seal(bytes, using: key, nonce: nonce, authenticating: sequenceBytes)
        var length = UInt32(bytes.count + overhead).bigEndian
        return Data(bytes: &length, count: MemoryLayout<UInt32>.size) + sequenceBytes + sealed.ciphertext + sealed.tag
    }
}

/// One pending write per presentation. ScreenCaptureKit delivers on the same
/// serial queue as the socket so copying and encoding never back up control input.
final class SBVideoSender: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Notchscape.ComputerConnect.Video", qos: .userInitiated)
    private let connection: NWConnection
    private let key: SymmetricKey
    private let ticket: Data
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let qualityCeiling: Double
    private var quality: Double
    private let onFailure: @Sendable () -> Void
    private let onMetrics: @Sendable (Int, Int) -> Void
    private var stopped = false
    private var ready = false
    private var sending = false
    private var sequence: UInt64 = 0
    private var sampleStarted = ProcessInfo.processInfo.systemUptime
    private var frameCount = 0
    private var byteCount = 0
    private var droppedCount = 0
    private var writeTimeout: DispatchWorkItem?

    init(host: String, id: String, key: SymmetricKey, quality: Double,
         onFailure: @escaping @Sendable () -> Void, onMetrics: @escaping @Sendable (Int, Int) -> Void) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: 24873, using: .tcp)
        self.key = key
        qualityCeiling = quality.isFinite ? max(0.4, min(0.85, quality)) : 0.67
        self.quality = qualityCeiling
        ticket = Data(id.utf8)
        self.onFailure = onFailure
        self.onMetrics = onMetrics
    }

    func start(filter: SCContentFilter, width: Int, height: Int, fps: Int) async throws -> SCStream {
        let handshakeDeadline = DispatchWorkItem { [weak self] in
            guard let self, !ready, !stopped else { return }
            fail()
        }
        queue.asyncAfter(deadline: .now() + 5, execute: handshakeDeadline)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !stopped else { return }
            switch state {
            case .ready:
                connection.send(content: ticket, completion: .contentProcessed { [weak self] error in
                    guard let self, !stopped else { return }
                    if error != nil { fail(); return }
                    ready = true
                    handshakeDeadline.cancel()
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in
                        self?.fail()
                    }
                })
            case .failed, .cancelled:
                fail()
            default:
                break
            }
        }
        connection.start(queue: queue)
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(fps))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        return stream
    }

    func stop() {
        // Cancellation is thread-safe and stops egress even if an encode is running.
        connection.cancel()
        queue.async { [self] in stopped = true; writeTimeout?.cancel() }
    }

    private func fail() {
        guard !stopped else { return }
        stopped = true
        writeTimeout?.cancel()
        connection.cancel()
        onFailure()
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        queue.async { [weak self] in self?.fail() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, ready, !stopped, let image = sampleBuffer.imageBuffer,
              sequence < .max else { return }
        if sending { droppedCount += 1; return }
        let status = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                      as? [[SCStreamFrameInfo: Any]])?.first?[.status] as? Int
        guard status == SCFrameStatus.complete.rawValue else { return }
        let option = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let jpeg = context.jpegRepresentation(of: CIImage(cvPixelBuffer: image), colorSpace: colorSpace,
                                                   options: [option: quality]),
              let record = try? SBVideoFrame.seal(jpeg, sequence: sequence + 1, key: key) else { return }
        sequence += 1
        sending = true
        let deadline = DispatchWorkItem { [weak self] in self?.fail() }
        writeTimeout = deadline
        queue.asyncAfter(deadline: .now() + 2, execute: deadline)
        connection.send(content: record, completion: .contentProcessed { [weak self] error in
            guard let self, !stopped else { return }
            deadline.cancel()
            writeTimeout = nil
            sending = false
            if error != nil { fail(); return }
            frameCount += 1
            byteCount += record.count
            let now = ProcessInfo.processInfo.systemUptime
            let interval = now - sampleStarted
            if interval >= 1 {
                onMetrics(Int(Double(frameCount) / interval), Int(Double(byteCount) * 8 / interval / 1000))
                if droppedCount > max(2, frameCount / 4) {
                    quality = max(0.4, quality - 0.07)
                } else if droppedCount == 0 {
                    quality = min(qualityCeiling, quality + 0.02)
                }
                sampleStarted = now
                frameCount = 0
                byteCount = 0
                droppedCount = 0
            }
        })
    }
}
