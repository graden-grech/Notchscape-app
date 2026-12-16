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
    @State private var sources: [URL] = []
    @State private var passphrase = ""
    @State private var confirmation = ""
    @State private var working = false
    @State private var saved: [URL] = []
    @State private var failures: [String] = []
    @State private var completed = 0
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    private static let encryptedExtension = PrivateFileEncryption.fileExtension
    private static let encryptedType = UTType(exportedAs: "com.graden-grech.notchscape.encrypted-file", conformingTo: .data)

    private var canContinue: Bool {
        guard !working, !sources.isEmpty, !passphrase.isEmpty else { return false }
        return operation == .decrypt || (passphrase.count >= 12 && passphrase == confirmation)
    }

    var body: some View {
        Form {
            Section {
                Picker("Action", selection: $operation) {
                    ForEach(Operation.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Files") {
                    if let first = sources.first {
                        Text(sources.count == 1 ? first.lastPathComponent : "\(sources.count) files selected")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Button(sources.isEmpty ? "Choose Files…" : "Change…", action: chooseSource)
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

            if working {
                Section {
                    ProgressView(value: Double(completed), total: Double(max(1, sources.count))) {
                        Text("Processed \(completed) of \(sources.count)")
                    }
                    Button("Stop After Current File") { work?.cancel() }
                }
            }
            Section {
                let limit = ByteCountFormatter.string(fromByteCount: Int64(PrivateFileEncryption.maximumFileBytes), countStyle: .memory)
                Text("Process up to \(PrivateFileEncryption.maximumBatchFiles) files at a time, each up to \(limit). Notchscape creates separate copies and keeps your originals.")
                    .foregroundStyle(.secondary)
            }
            if !saved.isEmpty || !failures.isEmpty {
                Section("Results") {
                    LabeledContent("Copies saved", value: saved.count.formatted())
                    if !saved.isEmpty {
                        Button("Show in Finder") {
                            guard WorkspaceAccess.privateToolsAllowed else { return }
                            NSWorkspace.shared.activateFileViewerSelecting(saved)
                        }
                    }
                    if !failures.isEmpty {
                        LabeledContent("Files skipped", value: failures.count.formatted())
                        ForEach(failures.indices, id: \.self) { index in
                            Text(failures[index]).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: operation) { _, _ in
            sources = []
            saved = []
            failures = []
            clearPassphrase()
        }
        .onDisappear {
            work?.cancel()
            sources = []
            saved = []
            failures = []
            clearPassphrase()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in
            work?.cancel()
            clearPassphrase()
        }
        .alert("Check the File Selection", isPresented: Binding(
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
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, WorkspaceAccess.privateToolsAllowed else { return }
        guard panel.urls.count <= PrivateFileEncryption.maximumBatchFiles else {
            failure = "Choose up to \(PrivateFileEncryption.maximumBatchFiles) files at a time."
            return
        }
        sources = panel.urls
        saved = []
        failures = []
    }

    private func chooseDestination() {
        guard WorkspaceAccess.privateToolsAllowed, canContinue else { return }
        let selectedOperation = operation
        let encrypting = selectedOperation == .encrypt
        let selectedSources = sources
        let outputs: [URL]
        if selectedSources.count == 1, let source = selectedSources.first {
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            panel.message = "Choose a new file name. Existing files will be kept."
            panel.nameFieldStringValue = PrivateFileEncryption.suggestedOutputName(for: source, encrypting: encrypting)
            if encrypting { panel.allowedContentTypes = [Self.encryptedType] }
            guard panel.runModal() == .OK, var destination = panel.url else { return }
            if encrypting && destination.pathExtension.lowercased() != Self.encryptedExtension {
                destination.appendPathExtension(Self.encryptedExtension)
            }
            outputs = [destination]
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.resolvesAliases = false
            panel.prompt = "Save Copies Here"
            panel.message = "Choose a folder for the new copies. Existing files will be kept."
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            outputs = PrivateFileEncryption.batchDestinations(for: selectedSources, in: folder, encrypting: encrypting)
        }

        guard WorkspaceAccess.privateToolsAllowed, canContinue else { return }
        let secret = passphrase
        clearPassphrase()
        saved = []
        failures = []
        completed = 0
        working = true
        work = Task {
            defer { working = false; work = nil }
            for (source, output) in zip(selectedSources, outputs) {
                guard !Task.isCancelled, WorkspaceAccess.privateToolsAllowed else { break }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        switch selectedOperation {
                        case .encrypt:
                            try PrivateFileEncryption.encrypt(source: source, destination: output, passphrase: secret)
                        case .decrypt:
                            try PrivateFileEncryption.decrypt(source: source, destination: output, passphrase: secret)
                        }
                    }.value
                    if WorkspaceAccess.privateToolsAllowed { saved.append(output) }
                } catch {
                    if WorkspaceAccess.privateToolsAllowed {
                        failures.append(source.lastPathComponent + " — " + error.localizedDescription)
                    }
                }
                completed += 1
            }
        }
    }
}
