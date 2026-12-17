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
    @Default(.homeTileTransparency) private var transparency
    @GestureState private var dragActive = false
    @State private var dragX: CGFloat?
    @State private var pillGlide: PillGlide?
    @State private var settledPillTarget: PillEdges?
    private let trackHeight: CGFloat = 32
    private let trackInset: CGFloat = 2
    private var trackWidth: CGFloat { NotchTabLayoutPolicy.trackWidth(available: availableWidth, count: tabs.count) }
    private var cellWidth: CGFloat { max(0, trackWidth - 2 * trackInset) / CGFloat(tabs.count) }
    private var selectedIndex: Int { tabs.firstIndex(where: { $0.view == coordinator.currentView }) ?? 0 }
    private var allowsPillMotion: Bool { !reduceMotion && !performance.suppressAnimations }
    private var isLifted: Bool { dragX != nil && allowsPillMotion }
    private var glassVisibility: Double { 1 - HomeTileSurfacePolicy.boundedTransparency(transparency) }
    private var bubbleHeight: CGFloat { trackHeight - 2 * trackInset }
    private var iconGlide: Animation? {
        guard dragX == nil, allowsPillMotion else { return nil }
        return .easeOut(duration: 0.13)
    }
    private var liftAnimation: Animation? {
        allowsPillMotion ? .snappy(duration: 0.32, extraBounce: 0.09) : nil
    }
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
                .fill(rendering.usesOpaqueSurfaces ? Color(white: 0.16) : .black.opacity(0.12 * glassVisibility))
                .overlay {
                    Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.42 : 0.12), lineWidth: 1)
                }
                .allowsHitTesting(false)
            selectionIndicator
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
                .updating($dragActive) { _, active, _ in active = true }
                .onChanged { value in
                    let center = trackInset + (CGFloat(selectedIndex) + 0.5) * cellWidth
                    let grabOffset = value.startLocation.x - center
                    dragX = abs(grabOffset) <= cellWidth / 2
                        ? center + value.translation.width : value.location.x
                }
                .onEnded { value in
                    select(at: dragX ?? value.location.x)
                    dragX = nil
                }
        )
        .onChange(of: dragActive) { _, active in
            // GestureState also resets when the window interrupts the drag.
            if !active && dragX != nil { dragX = nil }
        }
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

    private struct PillEdges: Equatable {
        var left: CGFloat
        var right: CGFloat

        var center: CGFloat { (left + right) / 2 }
        var width: CGFloat { max(0, right - left) }
    }

    private struct PillGlide: Equatable {
        static let duration: TimeInterval = 0.30
        let from: PillEdges
        let to: PillEdges
        let started: TimeInterval

        func edges(at time: TimeInterval) -> PillEdges {
            let t = CGFloat(min(1, max(0, (time - started) / Self.duration)))
            guard t > 0 else { return from }
            guard t < 1 else { return to }
            let progress = t * t * t * (t * (6 * t - 15) + 10)
            // Both edges share one easing curve. A limited spread gives the front a
            // head start while keeping both edges moving all the way to the stop.
            let spread = 0.38 * progress * (1 - progress)
            let leading = progress + spread
            let trailing = progress - spread
            let movingRight = to.center >= from.center
            let leftProgress = movingRight ? trailing : leading
            let rightProgress = movingRight ? leading : trailing
            return PillEdges(left: from.left + (to.left - from.left) * leftProgress,
                             right: from.right + (to.right - from.right) * rightProgress)
        }

    }

    private var selectionIndicator: some View {
        let target = PillEdges(left: bubbleCenterX - cellWidth / 2,
                               right: bubbleCenterX + cellWidth / 2)
        let animate = dragX == nil && allowsPillMotion

        // A single clock drives both edges; the glass material only renders the resulting shape.
        return Color.clear.frame(width: trackWidth, height: bubbleHeight)
            .overlay(alignment: .leading) {
                NotchGlassControlGroup(spacing: 0) {
                    TimelineView(.animation(paused: pillGlide == nil || !animate)) { _ in
                        let current = animate ? pillGlide?.edges(at: ProcessInfo.processInfo.systemUptime) : nil
                        // Keep drawing the last committed destination until onChange
                        // starts the glide. Drawing target here can flash the new tab first.
                        pillSurface(edges: current ?? (animate ? settledPillTarget : nil) ?? target)
                    }
                }
            }
            .transaction { $0.animation = nil }
            .onChange(of: target) { previous, next in
                let now = ProcessInfo.processInfo.systemUptime
                let origin = pillGlide?.edges(at: now) ?? settledPillTarget ?? previous
                pillGlide = animate && origin != next ? PillGlide(from: origin, to: next, started: now) : nil
                settledPillTarget = next
            }
            .onChange(of: animate) { _, allowed in
                if !allowed {
                    pillGlide = nil
                    settledPillTarget = target
                }
            }
            .onAppear {
                settledPillTarget = target
            }
            .task(id: pillGlide?.started) {
                guard let glide = pillGlide else { return }
                try? await Task.sleep(for: .seconds(PillGlide.duration))
                if !Task.isCancelled, pillGlide == glide { pillGlide = nil }
            }
    }

    private func pillSurface(edges: PillEdges) -> some View {
        let clearGlass = isLifted && appTheme.hasHomeScene
        let fallback = Color(white: 0.36 + 0.08 * glassVisibility)
        let edgeOpacity = rendering.usesNativeGlass ? 0.26 + 0.12 * glassVisibility : 0.0

        return Color.clear
            .frame(width: edges.width + (isLifted ? 6 : 0), height: bubbleHeight + (isLifted ? 4 : 0))
            .notchGlassSurface(in: Capsule(), tint: .white, interactive: false,
                               overArtwork: clearGlass, tintStrength: clearGlass ? 0.16 : 0.34,
                               opaqueFill: fallback)
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(edgeOpacity), .white.opacity(edgeOpacity * 0.35)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .offset(y: isLifted ? -2 : 0)
            .animation(liftAnimation, value: isLifted)
            .offset(x: edges.left - (isLifted ? 3 : 0))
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
                } label: { Image(systemName: selected ? (allTabs.first { $0.view == coordinator.currentView }?.icon ?? tab.icon) : tab.icon).frame(width: cellWidth, height: trackHeight) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: cellWidth, height: trackHeight)
                .help("More pages").accessibilityLabel("More pages")
                .accessibilityValue(selected ? (allTabs.first { $0.view == coordinator.currentView }?.label ?? "") : "")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            } else {
                TabButton(label: tab.label, icon: tab.icon, selected: selected, onClick: { select(tab) }, width: cellWidth, height: trackHeight)
                    .buttonStyle(.plain)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white.opacity(highlighted || rendering.usesOpaqueSurfaces ? 1 : 0.78))
        .animation(iconGlide, value: highlighted)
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
