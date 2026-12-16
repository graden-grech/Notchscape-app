//
//  Constants.swift
//  Notchscape
//
//  Created by Richard Kunkli on 16/08/2024.
//

import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let clipboardHistoryPanel = Self("clipboardHistoryPanel", default: .init(.c, modifiers: [.shift, .command]))
    // Opt-in assignment: don't steal Xcode's Open Quickly or another app's key.
    static let captureNotchText = Self("captureNotchText")
    static let startPresentationMode = Self("startPresentationMode")
    // Opt-in assignment: no default key, so this does not take over another app's shortcut.
    static let dockWorkspaceQuickLaunch = Self("dockWorkspaceQuickLaunch")
    static let toggleMicrophone = Self("toggleMicrophone", default: .init(.f5, modifiers: [.function]))
    static let decreaseBacklight = Self("decreaseBacklight", default: .init(.f1, modifiers: [.command]))
    static let increaseBacklight = Self("increaseBacklight", default: .init(.f2, modifiers: [.command]))
    static let toggleSneakPeek = Self("toggleSneakPeek", default: .init(.h, modifiers: [.command, .shift]))
    static let toggleNotchOpen = Self("toggleNotchOpen", default: .init(.i, modifiers: [.command, .shift]))
}
