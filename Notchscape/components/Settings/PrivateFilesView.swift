import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PrivateFilesView: View {
    private enum Operation: String, CaseIterable, Identifiable, Sendable {
        case encrypt = "Encrypt"
        case decrypt = "Decrypt"

        var id: Self { self }
    }

    @State private var operation: Operation = .encrypt
    @State private var source: URL?
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var working = false
    @State private var saved: URL?
    @State private var failure: String?

    private static let encryptedExtension = "notchlock"
    private static let encryptedType = UTType(exportedAs: "com.graden-grech.notchscape.encrypted-file", conformingTo: .data)

    private var canContinue: Bool {
        guard !working, source != nil, !passphrase.isEmpty else { return false }
        return operation == .decrypt || (passphrase.count >= 12 && passphrase == confirmation)
    }

    var body: some View {
        Form {
            Section {
                Picker("Action", selection: $operation) {
                    ForEach(Operation.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("File") {
                    if let source {
                        Text(source.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(source.lastPathComponent)
                    }
                    Button(source == nil ? "Choose File…" : "Change…", action: chooseSource)
                }
                SecureField("Passphrase", text: $passphrase)
                    .textContentType(operation == .encrypt ? .newPassword : .password)
                if operation == .encrypt {
                    SecureField("Confirm Passphrase", text: $confirmation)
                        .textContentType(.newPassword)
                }
                Button("\(operation.rawValue) and Save…", action: chooseDestination)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canContinue)
                if working {
                    ProgressView("Processing file…").controlSize(.small)
                }
            } header: {
                Label("File Encryption", systemImage: "lock.doc")
            } footer: {
                if operation == .encrypt {
                    Text("Use at least 12 characters. You’ll need this passphrase to recover the file. Notchscape doesn’t save it.")
                } else {
                    Text("The file is authenticated before an unlocked copy is written.")
                }
            }
            .disabled(working)

            Section {
                let limit = ByteCountFormatter.string(fromByteCount: Int64(PrivateFileEncryption.maximumFileBytes), countStyle: .memory)
                Text("Files are processed on this Mac. Each action creates a new copy and keeps the original. Files may be up to \(limit).")
                    .foregroundStyle(.secondary)
            }
            if let saved {
                Section("Saved Copy") {
                    LabeledContent(saved.lastPathComponent) {
                        Button("Show in Finder") {
                            guard WorkspaceAccess.privateToolsAllowed else { return }
                            NSWorkspace.shared.activateFileViewerSelecting([saved])
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: operation) { _, _ in
            source = nil
            saved = nil
            clearPassphrase()
        }
        .onDisappear {
            source = nil
            saved = nil
            clearPassphrase()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in
            clearPassphrase()
        }
        .alert("Couldn’t Save the File", isPresented: Binding(
            get: { failure != nil },
            set: { if !$0 { failure = nil } }
        )) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func clearPassphrase() {
        passphrase = ""
        confirmation = ""
    }

    private func chooseSource() {
        guard WorkspaceAccess.privateToolsAllowed else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, WorkspaceAccess.privateToolsAllowed else { return }
        source = panel.url
        saved = nil
    }

    private func chooseDestination() {
        guard WorkspaceAccess.privateToolsAllowed, let source, canContinue else { return }
        let selectedOperation = operation
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = "Choose a new file name. Existing files will be kept."
        if selectedOperation == .encrypt {
            panel.nameFieldStringValue = source.lastPathComponent + "." + Self.encryptedExtension
            panel.allowedContentTypes = [Self.encryptedType]
        } else {
            let inferred = source.pathExtension.lowercased() == Self.encryptedExtension
                ? source.deletingPathExtension()
                : source
            let suffix = inferred.pathExtension
            let name = inferred.deletingPathExtension().lastPathComponent + " (Decrypted)"
            panel.nameFieldStringValue = suffix.isEmpty ? name : "\(name).\(suffix)"
        }
        guard panel.runModal() == .OK, var destination = panel.url,
              WorkspaceAccess.privateToolsAllowed, canContinue else { return }
        if selectedOperation == .encrypt && destination.pathExtension.lowercased() != Self.encryptedExtension {
            destination.appendPathExtension(Self.encryptedExtension)
        }

        let secret = passphrase
        clearPassphrase()
        saved = nil
        failure = nil
        working = true
        let output = destination
        Task {
            defer { working = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    switch selectedOperation {
                    case .encrypt:
                        try PrivateFileEncryption.encrypt(source: source, destination: output, passphrase: secret)
                    case .decrypt:
                        try PrivateFileEncryption.decrypt(source: source, destination: output, passphrase: secret)
                    }
                }.value
                if WorkspaceAccess.privateToolsAllowed { saved = output }
            } catch {
                if WorkspaceAccess.privateToolsAllowed { failure = error.localizedDescription }
            }
        }
    }
}
