//
//  TabSelectionView.swift
//  Notchscape
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    var id: String { label }
    let label: String
    let icon: String
    let view: NotchViews
}

@MainActor private let standardTabs = [
    TabModel(label: "Home", icon: "house.fill", view: .home),
    TabModel(label: "Live", icon: "sparkles", view: .live),
    TabModel(label: "Shelf", icon: "tray.fill", view: .shelf)
]

@MainActor
struct TabSelectionView: View {
    var availableWidth: CGFloat = 228
    @ObservedObject private var performance = AppPerformanceManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var coordinator = NotchscapeCoordinator.shared
    @Default(.systemDashboardEnabled) private var systemDashboardEnabled
    @Default(.showToolsTab) private var showToolsTab
    @Default(.showComputerConnectTab) private var showComputerConnectTab
    @Default(.showHomeAssistantTab) private var showHomeAssistantTab
    @Default(.showWallpapersTab) private var showWallpapersTab
    @Default(.appTheme) private var appTheme
    @Default(.useCustomAccentColor) private var useCustomAccentColor
    @Default(.customAccentColorData) private var customAccentColorData
    @Default(.homeTileTransparency) private var transparency
    @Namespace private var selectionAnimation
    @GestureState private var dragX: CGFloat?
    private let trackHeight: CGFloat = 32
    private let trackInset: CGFloat = 2
    private var trackWidth: CGFloat { NotchTabLayoutPolicy.trackWidth(available: availableWidth, count: tabs.count) }
    private var cellWidth: CGFloat { max(0, trackWidth - 2 * trackInset) / CGFloat(tabs.count) }
    private var selectedIndex: Int { tabs.firstIndex(where: { $0.view == coordinator.currentView }) ?? 0 }
    private var isLifted: Bool { dragX != nil && rendering.allowsDecorativeMotion }
    private var glassOpacity: Double { 1 - HomeTileSurfacePolicy.boundedTransparency(transparency) }
    private var bubbleWidth: CGFloat { cellWidth + (isLifted ? 8 : 0) }
    private var bubbleHeight: CGFloat { trackHeight - 2 * trackInset + (isLifted ? 8 : 0) }
    private var bubbleCenterX: CGFloat {
        let firstCenter = trackInset + cellWidth / 2
        if let dragX {
            return min(max(firstCenter, dragX), max(firstCenter, trackWidth - firstCenter))
        }
        return firstCenter + CGFloat(selectedIndex) * cellWidth
    }
    private var rendering: GlassPresentationPolicy {
        let native: Bool
        if #available(macOS 26.0, *) { native = true } else { native = false }
        return .init(supportsNativeGlass: native,
                     reduceTransparency: performance.reduceTransparency || reduceTransparency,
                     increasedContrast: contrast == .increased, lowImpact: performance.lowImpact,
                     reduceMotion: performance.reduceMotion || reduceMotion)
    }

    private var allTabs: [TabModel] {
        standardTabs
            + (showComputerConnectTab ? [TabModel(label: "Computer Connect", icon: "desktopcomputer", view: .computerConnect)] : [])
            + (showHomeAssistantTab ? [TabModel(label:"Home Assistant",icon:"house.and.flag.fill",view:.homeAssistant)] : [])
            + (showToolsTab ? [TabModel(label: "Tools", icon: "square.grid.2x2", view: .tools)] : [])
            + (systemDashboardEnabled ? [TabModel(label: "System", icon: "gauge.with.dots.needle.50percent", view: .system)] : [])
            + (showWallpapersTab ? [TabModel(label: "Wallpapers", icon: "photo.on.rectangle.angled", view: .wallpapers)] : [])
    }
    private var tabs: [TabModel] {
        guard allTabs.count > 5 else { return allTabs }
        let overflow = Array(allTabs.dropFirst(4))
        let selected = overflow.first { $0.view == coordinator.currentView } ?? overflow[0]
        return Array(allTabs.prefix(4)) + [TabModel(label: "More", icon: "ellipsis", view: selected.view)]
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(rendering.usesOpaqueSurfaces ? Color(white: 0.13) : Color.white.opacity(0.12))
                .overlay { Capsule().strokeBorder(.white.opacity(0.17), lineWidth: 1) }
                .allowsHitTesting(false)
            selectionBubble
                .shadow(color: .black.opacity(isLifted ? 0.38 : 0), radius: 5, y: 4)
                .offset(x: (cellWidth - bubbleWidth) / 2, y: isLifted ? -2 : 0)
                .animation(rendering.allowsDecorativeMotion ? .spring(response: 0.25, dampingFraction: 0.76) : nil,
                           value: isLifted)
                .offset(x: bubbleCenterX - cellWidth / 2)
                .animation(rendering.allowsDecorativeMotion && dragX == nil
                           ? .spring(response: 0.34, dampingFraction: 0.68) : nil, value: bubbleCenterX)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(tabs) { tab in tabControl(tab) }
            }.padding(.horizontal, trackInset)
        }
        .frame(width: trackWidth, height: trackHeight)
        .contentShape(Capsule())
        .simultaneousGesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .local)
                .updating($dragX) { value, position, _ in
                    position = value.location.x
                }
                .onEnded { value in
                    select(at: value.location.x)
                }
        )
        .onChange(of: systemDashboardEnabled) { _, enabled in
            if !enabled && coordinator.currentView == .system {
                coordinator.currentView = .home
            }
        }
        .onChange(of: showComputerConnectTab) { _, enabled in
            if !enabled && coordinator.currentView == .computerConnect { coordinator.currentView = .home }
        }
        .onChange(of: showHomeAssistantTab) { _, enabled in
            if !enabled && coordinator.currentView == .homeAssistant { coordinator.currentView = .home }
        }
        .onChange(of: showToolsTab) { _, enabled in
            if !enabled && coordinator.currentView == .tools { coordinator.currentView = .home }
        }
        .onChange(of: showWallpapersTab) { _, enabled in
            if !enabled && coordinator.currentView == .wallpapers { coordinator.currentView = .home }
        }
        .transaction {
            if !rendering.allowsDecorativeMotion { $0.animation = nil; $0.disablesAnimations = true }
        }
    }

    @ViewBuilder private var selectionBubble: some View {
        if dragX != nil && !rendering.usesOpaqueSurfaces {
            // Clear system glass can still draw an opaque backing in a
            // nonactivating notch panel. Keep the wallpaper visible directly.
            Capsule()
                .fill(.white.opacity(0.02 + 0.10 * glassOpacity))
                .frame(width: bubbleWidth, height: bubbleHeight)
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.54), .white.opacity(0.14)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1
                    )
                }
        } else if #available(macOS 26.0, *), rendering.usesNativeGlass {
            GlassEffectContainer {
                Color.clear
                    .frame(width: bubbleWidth, height: bubbleHeight)
                    .glassEffect(.regular.tint(accent.opacity(0.24))
                        .interactive(rendering.allowsDecorativeMotion), in: Capsule())
                    .glassEffectID("selected-notch-tab", in: selectionAnimation)
            }
            .opacity(0.22 + 0.78 * glassOpacity)
        } else {
            Capsule().fill(rendering.usesOpaqueSurfaces ? Color(white: 0.3) : accent.opacity(0.07 + 0.25 * glassOpacity))
                .frame(width: bubbleWidth, height: bubbleHeight)
                .overlay {
                    if rendering.usesOpaqueSurfaces { Capsule().strokeBorder(accent, lineWidth: 1.5) }
                }
        }
    }
    private var accent: Color {
        Color(nsColor: NSColor.resolvedAccent(theme: appTheme, customEnabled: useCustomAccentColor, customData: customAccentColorData))
    }

    @ViewBuilder private func tabControl(_ tab: TabModel) -> some View {
        let selected = coordinator.currentView == tab.view
        let highlighted = dragX.flatMap { pageIndex(at: $0) }.map { tabs[$0].id == tab.id } ?? selected
        Group {
            if tab.label == "More" {
                Menu {
                    ForEach(Array(allTabs.dropFirst(4))) { extra in
                        Button { select(extra) } label: { Label(extra.label, systemImage: extra.icon) }
                            .accessibilityAddTraits(coordinator.currentView == extra.view ? [.isSelected] : [])
                    }
                } label: { Image(systemName: selected ? (allTabs.first { $0.view == coordinator.currentView }?.icon ?? tab.icon) : tab.icon).frame(width: cellWidth, height: 26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: cellWidth, height: 26)
                .help("More pages").accessibilityLabel("More pages")
                .accessibilityValue(selected ? (allTabs.first { $0.view == coordinator.currentView }?.label ?? "") : "")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            } else {
                TabButton(label: tab.label, icon: tab.icon, selected: selected, onClick: { select(tab) }, width: cellWidth)
                    .buttonStyle(.plain)
            }
        }.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(highlighted ? .white : Color.white.opacity(rendering.usesOpaqueSurfaces ? 0.82 : 0.66))
    }

    private func pageIndex(at x: CGFloat) -> Int? {
        NotchTabLayoutPolicy.index(at: Double(x - trackInset), width: Double(trackWidth - 2 * trackInset), count: tabs.count)
    }

    private func select(at x: CGFloat) {
        guard let index = pageIndex(at: x) else { return }
        guard tabs[index].label != "More" else { return }
        select(tabs[index])
    }

    private func select(_ tab: TabModel) {
        guard coordinator.currentView != tab.view else { return }
        coordinator.currentView = tab.view
    }
}

#Preview {
    NotchscapeHeader().environmentObject(NotchscapeViewModel())
}
