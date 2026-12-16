//
//  ShelfItemView.swift
//  Notchscape
//
//  Created by Alexander on 2025-09-24.
//

import SwiftUI
import AppKit

struct ShelfView: View {
    @EnvironmentObject var vm: NotchscapeViewModel
    @StateObject var tvm = ShelfStateViewModel.shared
    @StateObject var selection = ShelfSelectionModel.shared
    @StateObject private var quickLookService = QuickLookService()
    private let spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: 12) {
            FileShareView()
                .frame(width: 132)
                .frame(maxHeight: .infinity)
                .environmentObject(vm)
            panel
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
                    handleDrop(providers: providers)
                }
        }
        // Bind Quick Look to shelf selection
        .onChange(of: selection.selectedIDs) {
            updateQuickLookSelection()
        }
        .quickLookPresenter(using: quickLookService)
    }
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !selection.isDragging else { return false }
        vm.dropEvent = true
        ShelfStateViewModel.shared.load(providers)
        return true
    }
    
    private func updateQuickLookSelection() {
        guard quickLookService.isQuickLookOpen && !selection.selectedIDs.isEmpty else { return }
        
        let selectedItems = selection.selectedItems(in: tvm.items)
        let urls: [URL] = selectedItems.compactMap { item in
            if let fileURL = item.fileURL {
                return fileURL
            }
            if case .link(let url) = item.kind {
                return url
            }
            return nil
        }
        
        if !urls.isEmpty {
            quickLookService.updateSelection(urls: urls)
        }
    }

    var panel: some View {
        VStack(spacing: spacing) {
            HStack(spacing: spacing) {
                Button("Add Files…", systemImage: "plus", action: tvm.chooseFiles)
                    .disabled(tvm.filePickerOpen)
                Button("Open Shelf Window", systemImage: "macwindow") {
                    ShelfWindowController.shared.show()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .standardMaterialPanel(tint: .clear, cornerRadius: 14)
        .overlay {
            if vm.dragDetectorTargeting {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 4]))
                    .allowsHitTesting(false)
            }
        }
        .transaction { transaction in
            transaction.animation = vm.animation
        }
        .contentShape(Rectangle())
        .onTapGesture { selection.clear() }
    }

    var content: some View {
        Group {
            if tvm.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down")
                        .symbolVariant(.fill)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .font(.title2)
                        .accessibilityHidden(true)
                    
                    Text("Drop files, links or text")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: spacing) {
                        ForEach(tvm.items) { item in
                            ShelfItemView(item: item) { vm.dragDetectorTargeting = $0 }
                                .environmentObject(quickLookService)
                        }
                    }
                }
                .padding(-spacing)
                .scrollIndicators(.never)
                .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
                    handleDrop(providers: providers)
                }
            }
        }
        .onAppear {
            ShelfStateViewModel.shared.cleanupInvalidItems()
        }
    }
}

@MainActor
final class ShelfWindowController: NSWindowController, NSWindowDelegate {
    static let shared = ShelfWindowController(window: nil)
    private let quickLook = QuickLookService()

    func show() {
        guard WorkspaceAccess.privateToolsAllowed else { return }
        if window == nil {
            let shelfWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 305),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            shelfWindow.title = "Shelf"
            shelfWindow.minSize = NSSize(width: 360, height: 260)
            shelfWindow.sharingType = .none
            shelfWindow.autorecalculatesKeyViewLoop = true
            shelfWindow.isReleasedWhenClosed = false
            shelfWindow.delegate = self
            shelfWindow.contentView = NSHostingView(rootView: ShelfWindowContent(quickLook: quickLook))
            shelfWindow.center()
            window = shelfWindow
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    override func close() {
        ShelfStateViewModel.shared.cancelFilePicker()
        super.close()
    }

    func windowWillClose(_ notification: Notification) {
        quickLook.hide()
    }
}

private struct ShelfWindowContent: View {
    @ObservedObject private var shelf = ShelfStateViewModel.shared
    @ObservedObject var quickLook: QuickLookService
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Add Files…", systemImage: "plus", action: shelf.chooseFiles)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(shelf.filePickerOpen)
            if shelf.items.isEmpty {
                ContentUnavailableView("Shelf is empty", systemImage: "tray",
                                       description: Text("Drop files, links or text."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                        ForEach(shelf.items) { item in
                            ShelfItemView(item: item)
                                .environmentObject(quickLook)
                        }
                    }
                    .padding(2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $dropTargeted) { providers in
            guard !ShelfSelectionModel.shared.isDragging, WorkspaceAccess.privateToolsAllowed else { return false }
            shelf.load(providers)
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .quickLookPresenter(using: quickLook)
    }
}
