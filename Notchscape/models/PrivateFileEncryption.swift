import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Security

/// Local, passphrase-based encryption for explicitly selected regular files.
/// Format: magic/version + random salt + random GCM nonce + ciphertext + tag.
/// The complete header is authenticated as AES-GCM associated data.
enum PrivateFileEncryption {
    static let maximumFileBytes = 64 * 1024 * 1024
    static let maximumBatchFiles = 20
    static let fileExtension = "notchlock"

    static func suggestedOutputName(for source: URL, encrypting: Bool) -> String {
        if encrypting { return source.lastPathComponent + "." + fileExtension }
        let original = source.pathExtension.lowercased() == fileExtension ? source.deletingPathExtension() : source
        let suffix = original.pathExtension
        let name = original.deletingPathExtension().lastPathComponent + " (Decrypted)"
        return suffix.isEmpty ? name : name + "." + suffix
    }

    static func batchDestinations(for sources: [URL], in folder: URL, encrypting: Bool) -> [URL] {
        var reserved = Set<String>()
        return sources.map { source in
            let suggested = folder.appendingPathComponent(suggestedOutputName(for: source, encrypting: encrypting))
            let primary = encrypting ? suggested.deletingPathExtension() : suggested
            let base = primary.deletingPathExtension().lastPathComponent
            let suffix = [primary.pathExtension, encrypting ? fileExtension : ""]
                .filter { !$0.isEmpty }.joined(separator: ".")
            var output = suggested
            var copy = 2
            while !reserved.insert(output.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()).inserted {
                let name = base + " (" + String(copy) + ")"
                output = folder.appendingPathComponent(suffix.isEmpty ? name : name + "." + suffix)
                copy += 1
            }
            return output
        }
    }

    private static let magic = Data("NTSENC01".utf8)
    private static let saltBytes = 16
    private static let nonceBytes = 12
    private static let tagBytes = 16
    private static let keyBytes = 32
    private static let rounds: UInt32 = 600_000
    private static let maximumPassphraseBytes = 4_096
    private static let headerBytes = 8 + saltBytes + nonceBytes
    private static let maximumEnvelopeBytes = maximumFileBytes + headerBytes + tagBytes

    enum EncryptionError: LocalizedError, Equatable {
        case invalidSource
        case unsupportedInput
        case invalidDestination
        case invalidPassphrase
        case fileTooLarge
        case destinationExists
        case unsafeDestinationDirectory
        case randomGenerationFailed
        case keyDerivationFailed
        case authenticationFailed
        case fileOperationFailed

        var errorDescription: String? {
            switch self {
            case .invalidSource: "Choose a regular local file, not a symbolic link."
            case .unsupportedInput: "This file is not a supported Notchscape encrypted file."
            case .invalidDestination: "Choose a new output file in an existing folder. Existing files are never replaced."
            case .invalidPassphrase: "Enter a nonempty passphrase of at most 4,096 UTF-8 bytes."
            case .fileTooLarge: "Files must be 64 MB or smaller."
            case .destinationExists: "The output already exists. Choose another name; existing files are never replaced."
            case .unsafeDestinationDirectory: "Choose an output folder that other users cannot modify."
            case .randomGenerationFailed: "Secure random data could not be generated."
            case .keyDerivationFailed: "The encryption key could not be derived."
            case .authenticationFailed: "The passphrase is incorrect or the encrypted file was changed."
            case .fileOperationFailed: "The encrypted file could not be read or safely written."
            }
        }
    }

    static func encrypt(source: URL, destination: URL, passphrase: String) throws {
        guard !passphrase.isEmpty, passphrase.utf8.count <= maximumPassphraseBytes else {
            throw EncryptionError.invalidPassphrase
        }
        let plaintext = try readRegularFile(source, maximumBytes: maximumFileBytes)
        let output = try openOutputTarget(destination, source: source)

        var random = Data(count: saltBytes + nonceBytes)
        let randomStatus = random.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, bytes.count, bytes.baseAddress!)
        }
        guard randomStatus == errSecSuccess else { throw EncryptionError.randomGenerationFailed }

        let salt = Data(random.prefix(saltBytes))
        let nonceData = Data(random.suffix(nonceBytes))
        random.resetBytes(in: 0..<random.count)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let header = magic + salt + nonceData
        let key = try deriveKey(passphrase, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: header)
        let envelope = header + sealed.ciphertext + sealed.tag
        try writeAtomicallyWithoutReplacement(envelope, to: output)
    }

    static func decrypt(source: URL, destination: URL, passphrase: String) throws {
        guard !passphrase.isEmpty, passphrase.utf8.count <= maximumPassphraseBytes else {
            throw EncryptionError.invalidPassphrase
        }
        let envelope = try readRegularFile(source, maximumBytes: maximumEnvelopeBytes)
        let output = try openOutputTarget(destination, source: source)
        guard envelope.count >= headerBytes + tagBytes,
              Data(envelope.prefix(magic.count)) == magic else {
            throw EncryptionError.unsupportedInput
        }

        let saltStart = magic.count
        let nonceStart = saltStart + saltBytes
        let payloadStart = headerBytes
        let tagStart = envelope.count - tagBytes
        let header = Data(envelope.prefix(headerBytes))
        let salt = Data(envelope[saltStart..<nonceStart])
        let nonceData = Data(envelope[nonceStart..<payloadStart])
        let ciphertext = Data(envelope[payloadStart..<tagStart])
        let tag = Data(envelope[tagStart...])
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let key = try deriveKey(passphrase, salt: salt)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)

        // Authenticate before creating any destination or writing plaintext.
        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(box, using: key, authenticating: header)
        } catch {
            throw EncryptionError.authenticationFailed
        }
        guard plaintext.count <= maximumFileBytes else { throw EncryptionError.fileTooLarge }
        try writeAtomicallyWithoutReplacement(plaintext, to: output)
    }

    private static func deriveKey(_ passphrase: String, salt: Data) throws -> SymmetricKey {
        var password = Data(passphrase.utf8)
        defer { password.resetBytes(in: 0..<password.count) }
        var keyData = Data(repeating: 0, count: keyBytes)
        defer { keyData.resetBytes(in: 0..<keyData.count) }

        let status = password.withUnsafeBytes { passwordBuffer in
            salt.withUnsafeBytes { saltBuffer in
                keyData.withUnsafeMutableBytes { outputBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress!.assumingMemoryBound(to: Int8.self),
                        passwordBuffer.count,
                        saltBuffer.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        saltBuffer.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        rounds,
                        outputBuffer.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        keyBytes
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw EncryptionError.keyDerivationFailed }
        return SymmetricKey(data: keyData)
    }

    private static func readRegularFile(_ url: URL, maximumBytes: Int) throws -> Data {
        guard url.isFileURL, !url.path.isEmpty else { throw EncryptionError.invalidSource }
        // O_NONBLOCK makes opening a FIFO safe; fstat then rejects it before
        // any potentially blocking read. It has no effect on regular files.
        let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard descriptor >= 0 else { throw EncryptionError.invalidSource }
        defer { _ = Darwin.close(descriptor) }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              metadata.st_size >= 0 else {
            throw EncryptionError.invalidSource
        }
        guard metadata.st_size <= off_t(maximumBytes) else { throw EncryptionError.fileTooLarge }

        var result = Data()
        result.reserveCapacity(Int(metadata.st_size))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress!, bytes.count)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw EncryptionError.fileOperationFailed }
            if count == 0 { break }
            guard result.count <= maximumBytes - count else { throw EncryptionError.fileTooLarge }
            result.append(contentsOf: buffer.prefix(count))
        }
        return result
    }

    private final class OutputTarget {
        let directory: Int32
        let name: String
        init(directory: Int32, name: String) { self.directory = directory; self.name = name }
        deinit { _ = Darwin.close(directory) }
    }

    private static func openOutputTarget(_ destination: URL, source: URL) throws -> OutputTarget {
        let name = destination.lastPathComponent
        guard destination.isFileURL, !destination.path.isEmpty,
              !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              destination.standardizedFileURL != source.standardizedFileURL else {
            throw EncryptionError.invalidDestination
        }
        let parent = destination.deletingLastPathComponent()
        let directory = parent.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directory >= 0 else { throw EncryptionError.invalidDestination }

        var metadata = stat()
        guard fstat(directory, &metadata) == 0, (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            _ = Darwin.close(directory)
            throw EncryptionError.invalidDestination
        }
        let writableByOthers = metadata.st_mode & mode_t(S_IWGRP | S_IWOTH) != 0
        let stickyDirectory = metadata.st_mode & mode_t(S_ISVTX) != 0
        let trustedOwner = metadata.st_uid == 0 || metadata.st_uid == geteuid()
        guard trustedOwner, !writableByOthers || stickyDirectory else {
            _ = Darwin.close(directory)
            throw EncryptionError.unsafeDestinationDirectory
        }
        return OutputTarget(directory: directory, name: name)
    }

    private static func writeAtomicallyWithoutReplacement(_ data: Data, to output: OutputTarget) throws {
        let temporaryName = ".notchscape-\(UUID().uuidString).tmp"
        var descriptor = temporaryName.withCString {
            Darwin.openat(output.directory, $0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                          mode_t(S_IRUSR | S_IWUSR))
        }
        guard descriptor >= 0 else { throw EncryptionError.fileOperationFailed }

        var shouldRemoveTemporary = true
        defer {
            if descriptor >= 0 { _ = Darwin.close(descriptor) }
            if shouldRemoveTemporary { _ = temporaryName.withCString { Darwin.unlinkat(output.directory, $0, 0) } }
        }

        // A new file can inherit parent ACL entries despite mode 0600. Remove
        // those entries before writing a single encrypted or plaintext byte.
        guard clearInheritedACL(descriptor) else { throw EncryptionError.fileOperationFailed }

        let writeStatus = data.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return data.isEmpty }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        guard writeStatus, fchmod(descriptor, mode_t(S_IRUSR | S_IWUSR)) == 0,
              fsync(descriptor) == 0 else {
            throw EncryptionError.fileOperationFailed
        }
        let closeStatus = Darwin.close(descriptor)
        descriptor = -1
        guard closeStatus == 0 else { throw EncryptionError.fileOperationFailed }

        let renameStatus = temporaryName.withCString { sourceName in
            output.name.withCString { destinationName in
                renameatx_np(output.directory, sourceName, output.directory, destinationName, UInt32(RENAME_EXCL))
            }
        }
        guard renameStatus == 0 else {
            if errno == EEXIST { throw EncryptionError.destinationExists }
            throw EncryptionError.fileOperationFailed
        }
        shouldRemoveTemporary = false

        _ = fsync(output.directory)
    }

    private static func clearInheritedACL(_ descriptor: Int32) -> Bool {
        guard let emptyACL = acl_init(0) else { return false }
        defer { _ = acl_free(UnsafeMutableRawPointer(emptyACL)) }
        if acl_set_fd_np(descriptor, emptyACL, ACL_TYPE_EXTENDED) == 0 { return true }
        // On filesystems without ACL support, the exclusive 0600 create mode
        // remains the access-control boundary. Unexpected ACL errors fail closed.
        return errno == ENOTSUP || errno == EOPNOTSUPP
    }
}
