//
//  sizeMatters.swift
//  Notchscape
//
//  Created by Harsh Vardhan  Goswami  on 05/08/24.
//

import Defaults
import Foundation
import SwiftUI

let downloadSneakSize: CGSize = .init(width: 65, height: 1)
let batterySneakSize: CGSize = .init(width: 160, height: 1)

let shadowPadding: CGFloat = 20
let standardOpenNotchSize: CGSize = .init(width: 640, height: 190)
let weatherHomeOpenNotchSize: CGSize = .init(width: 768, height: 190)
// The transparent NSWindow stays at the maximum size; the visible notch is
// sized independently so it can animate back to the original width.
let openNotchSize: CGSize = .init(width: weatherHomeOpenNotchSize.width + 288, height: weatherHomeOpenNotchSize.height)
private let usageDashboardOpenHeight: CGFloat = 230
let windowSize: CGSize = .init(width: openNotchSize.width, height: usageDashboardOpenHeight + shadowPadding)
let cornerRadiusInsets: (opened: (top: CGFloat, bottom: CGFloat), closed: (top: CGFloat, bottom: CGFloat)) = (opened: (top: 19, bottom: 24), closed: (top: 6, bottom: 14))

@MainActor func getOpenNotchSize(for view: NotchViews = .home) -> CGSize {
    let hidden = Defaults[.hiddenHomeWidgets]
    let base = Defaults[.weatherEnabled] && !Defaults[.weatherOnLiveTab] && !hidden.contains(.weather)
        ? weatherHomeOpenNotchSize
        : standardOpenNotchSize
    let quickActionsWidth: CGFloat = !Defaults[.quickActions].isEmpty && !hidden.contains(.quickActions) ? 144 : 0
    let showsUsage = view == .system || (view == .live && Defaults[.agentUsageEnabled])
    return CGSize(width: base.width + (Defaults[.appTheme].reservesHomeArtworkSpace ? 144 : 0) + quickActionsWidth,
                  height: showsUsage ? usageDashboardOpenHeight : base.height)
}

enum MusicPlayerImageSizes {
    static let cornerRadiusInset: (opened: CGFloat, closed: CGFloat) = (opened: 13.0, closed: 4.0)
    static let size = (opened: CGSize(width: 90, height: 90), closed: CGSize(width: 20, height: 20))
}

@MainActor func getScreenFrame(_ screenUUID: String? = nil) -> CGRect? {
    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }
    
    if let screen = selectedScreen {
        return screen.frame
    }
    
    return nil
}

@MainActor func getClosedNotchSize(screenUUID: String? = nil) -> CGSize {
    // Default notch size, to avoid using optionals
    var notchHeight: CGFloat = Defaults[.nonNotchHeight]
    var notchWidth: CGFloat = 185

    var selectedScreen = NSScreen.main

    if let uuid = screenUUID {
        selectedScreen = NSScreen.screen(withUUID: uuid)
    }

    // Check if the screen is available
    if let screen = selectedScreen {
        let geometry = NSScreenDisplayGeometryAdapter.snapshot(for: screen)
        // Calculate and set the exact width of the notch
        if let gap = geometry?.reportedTopGap {
            notchWidth = CGFloat(gap.width)
        }

        // Preserve the established layout for a system-reported top safe inset.
        // This does not infer a new floating camera from a product name.
        if geometry?.usesLegacyNotchLayout == true {
            // This is a display WITH a notch - use notch height settings
            notchHeight = Defaults[.notchHeight]
            if Defaults[.notchHeightMode] == .matchRealNotchSize {
                notchHeight = geometry?.systemTopSafeInset ?? notchHeight
            } else if Defaults[.notchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        } else {
            // This is a display WITHOUT a notch - use non-notch height settings
            notchHeight = Defaults[.nonNotchHeight]
            if Defaults[.nonNotchHeightMode] == .matchMenuBar {
                notchHeight = screen.frame.maxY - screen.visibleFrame.maxY
            }
        }
    }

    return .init(width: notchWidth, height: notchHeight)
}
