import Darwin
import Foundation

@main struct PrivateFileEncryptionTests {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ message: String) {
            precondition(value(), message)
            checks += 1
        }
        func expect(_ expected: PrivateFileEncryption.EncryptionError,
                    _ message: String, _ body: () throws -> Void) {
            do {
                try body()
                preconditionFailure(message)
            } catch let error as PrivateFileEncryption.EncryptionError {
                check(error == expected, message)
            } catch {
                preconditionFailure("\(message): unexpected error \(error)")
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Notchscape-PrivateFileEncryption-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("synthetic-source.txt")
        let ciphertext = root.appendingPathComponent("synthetic-source.nse")
        let plaintext = root.appendingPathComponent("synthetic-restored.txt")
        let fixture = Data("synthetic fixture only — Notchscape encrypted file test".utf8)
        try fixture.write(to: source)

        check(PrivateFileEncryption.maximumFileBytes == 64 * 1024 * 1024, "input size is bounded")
        let batchSources = [
            root.appendingPathComponent("a/report.pdf"),
            root.appendingPathComponent("b/REPORT.pdf"),
            root.appendingPathComponent("c/report.pdf")
        ]
        let batchTargets = PrivateFileEncryption.batchDestinations(for: batchSources, in: root, encrypting: true)
        check(batchTargets.map(\.lastPathComponent) ==
              ["report.pdf.notchlock", "REPORT (2).pdf.notchlock", "report (3).pdf.notchlock"],
              "batch output names are unique on case-insensitive volumes")
        check(PrivateFileEncryption.suggestedOutputName(for: batchTargets[1], encrypting: false) ==
              "REPORT (2) (Decrypted).pdf", "batch decryption keeps the original file extension")
        try PrivateFileEncryption.encrypt(source: source, destination: ciphertext, passphrase: "synthetic-passphrase")
        let preservedOriginal = try Data(contentsOf: source)
        let encryptedBytes = try Data(contentsOf: ciphertext)
        check(preservedOriginal == fixture, "encryption preserves the selected original")
        check(encryptedBytes.prefix(8) == Data("NTSENC01".utf8), "versioned envelope header is present")
        check(permissions(ciphertext) == 0o600, "encrypted output is owner-only")
        try PrivateFileEncryption.decrypt(source: ciphertext, destination: plaintext, passphrase: "synthetic-passphrase")
        let restoredBytes = try Data(contentsOf: plaintext)
        check(restoredBytes == fixture, "authenticated round trip restores exact bytes")
        check(permissions(plaintext) == 0o600, "decrypted output is owner-only")

        let wrongPasswordOutput = root.appendingPathComponent("wrong-password.txt")
        expect(.authenticationFailed, "wrong password does not produce plaintext") {
            try PrivateFileEncryption.decrypt(source: ciphertext, destination: wrongPasswordOutput, passphrase: "incorrect")
        }
        check(!FileManager.default.fileExists(atPath: wrongPasswordOutput.path), "wrong-password output is absent")

        let corrupt = root.appendingPathComponent("corrupt.nse")
        var damaged = try Data(contentsOf: ciphertext)
        damaged[damaged.count - 1] ^= 0x80
        try damaged.write(to: corrupt)
        let corruptOutput = root.appendingPathComponent("corrupt-output.txt")
        expect(.authenticationFailed, "modified tag is rejected") {
            try PrivateFileEncryption.decrypt(source: corrupt, destination: corruptOutput, passphrase: "synthetic-passphrase")
        }
        check(!FileManager.default.fileExists(atPath: corruptOutput.path), "corrupt input never writes plaintext")

        let existing = root.appendingPathComponent("already-exists.nse")
        let sentinel = Data("keep existing destination".utf8)
        try sentinel.write(to: existing)
        expect(.destinationExists, "encryption refuses to replace existing output") {
            try PrivateFileEncryption.encrypt(source: source, destination: existing, passphrase: "synthetic-passphrase")
        }
        let existingBytes = try Data(contentsOf: existing)
        check(existingBytes == sentinel, "collision keeps existing bytes unchanged")

        let emptySource = root.appendingPathComponent("empty")
        let emptyEnvelope = root.appendingPathComponent("empty.nse")
        let emptyOutput = root.appendingPathComponent("empty-restored")
        try Data().write(to: emptySource)
        try PrivateFileEncryption.encrypt(source: emptySource, destination: emptyEnvelope, passphrase: "synthetic-passphrase")
        try PrivateFileEncryption.decrypt(source: emptyEnvelope, destination: emptyOutput, passphrase: "synthetic-passphrase")
        let emptyBytes = try Data(contentsOf: emptyOutput)
        check(emptyBytes.isEmpty, "empty files round trip")

        let symlink = root.appendingPathComponent("source-link")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: source)
        expect(.invalidSource, "symbolic-link input is rejected") {
            try PrivateFileEncryption.encrypt(source: symlink, destination: root.appendingPathComponent("link.nse"), passphrase: "synthetic-passphrase")
        }

        let fifo = root.appendingPathComponent("synthetic-fifo")
        check(mkfifo(fifo.path, mode_t(0o600)) == 0, "synthetic FIFO fixture created")
        expect(.invalidSource, "nonblocking open rejects FIFO input before reading") {
            try PrivateFileEncryption.encrypt(source: fifo, destination: root.appendingPathComponent("fifo.nse"), passphrase: "synthetic-passphrase")
        }

        let oversized = root.appendingPathComponent("sparse-oversized")
        let oversizedFD = oversized.path.withCString { Darwin.open($0, O_CREAT | O_EXCL | O_WRONLY, mode_t(0o600)) }
        check(oversizedFD >= 0, "synthetic sparse file fixture opened")
        check(ftruncate(oversizedFD, off_t(PrivateFileEncryption.maximumFileBytes + 1)) == 0, "synthetic sparse oversized fixture created")
        _ = Darwin.close(oversizedFD)
        expect(.fileTooLarge, "oversized regular file is rejected before reading") {
            try PrivateFileEncryption.encrypt(source: oversized, destination: root.appendingPathComponent("large.nse"), passphrase: "synthetic-passphrase")
        }

        expect(.invalidDestination, "output cannot replace its source") {
            try PrivateFileEncryption.encrypt(source: source, destination: source, passphrase: "synthetic-passphrase")
        }
        expect(.invalidPassphrase, "empty passphrase is rejected") {
            try PrivateFileEncryption.encrypt(source: source, destination: root.appendingPathComponent("empty-password.nse"), passphrase: "")
        }

        let shared = root.appendingPathComponent("shared-output", isDirectory: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o770])
        expect(.unsafeDestinationDirectory, "group-writable output folder is rejected") {
            try PrivateFileEncryption.encrypt(source: source, destination: shared.appendingPathComponent("unsafe.nse"), passphrase: "synthetic-passphrase")
        }

        try testInheritedACL(source: source, directory: root, check: { value, message in check(value, message) })
        print("PASS: \(checks) private file encryption round-trip, authentication, bounds, collision, FIFO/symlink, ACL and permissions checks (synthetic files only)")
    }

    private static func permissions(_ url: URL) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.posixPermissions] as? NSNumber)?.intValue
    }

    private static func testInheritedACL(source: URL, directory: URL,
                                         check: (Bool, String) -> Void) throws {
        let aclDirectory = directory.appendingPathComponent("acl-output", isDirectory: true)
        try FileManager.default.createDirectory(at: aclDirectory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone allow read,file_inherit", aclDirectory.path]
        try chmod.run()
        chmod.waitUntilExit()
        check(chmod.terminationStatus == 0, "synthetic inherited-ACL fixture is installed")

        let output = aclDirectory.appendingPathComponent("acl-cleared.nse")
        try PrivateFileEncryption.encrypt(source: source, destination: output, passphrase: "synthetic-passphrase")
        check(permissions(output) == 0o600, "ACL directory output has owner-only mode")
        let listing = Process()
        listing.executableURL = URL(fileURLWithPath: "/bin/ls")
        listing.arguments = ["-le", output.path]
        let pipe = Pipe()
        listing.standardOutput = pipe
        try listing.run()
        listing.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        check(listing.terminationStatus == 0 && !text.contains("everyone allow"),
              "inherited read ACL is cleared before output is committed")
    }
}
