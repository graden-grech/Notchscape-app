import AppKit
import Defaults
import SwiftUI

private extension Defaults.Keys {
    static let homeAssistantWallpaper = Key<String>("homeAssistantWallpaper", default: "none")
    static let homeAssistantWallpaperFit = Key<Bool>("homeAssistantWallpaperFit", default: false)
}

struct HomeAssistantWindowContent: View {
    let model: NotchHomeAssistant
    @Default(.appTheme) private var theme
    @Default(.starWarsVaderArtwork) private var vaderArtwork
    @Default(.homeAssistantWallpaper) private var wallpaper
    @Default(.homeAssistantWallpaperFit) private var fitsWallpaper
    @State private var choosingWallpaper = false

    private var selectedTheme: AppTheme? {
        if wallpaper == "followTheme" { return theme.hasHomeScene ? theme : nil }
        return AppTheme(rawValue: wallpaper).flatMap { $0.hasHomeScene ? $0 : nil }
    }

    private var backdrop: AnyView? {
        guard let selectedTheme else { return nil }
        if let original = selectedTheme.homeBackdrop(
            characterArtwork: vaderArtwork,
            characterArtworkAvailable: StarWarsArtworkAvailability.vaderSceneAvailable
        ) {
            let expanded = "HomeExpanded" + original
            if let expandedImage = NSImage(named: NSImage.Name(expanded)) {
                return AnyView(GeometryReader { geometry in
                    Image(nsImage: expandedImage)
                        .resizable()
                        .aspectRatio(contentMode: fitsWallpaper ? .fit : .fill)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }.allowsHitTesting(false).accessibilityHidden(true))
            }
        }
        return AnyView(HomeThemeScene(
            theme: selectedTheme, vaderArtwork: vaderArtwork,
            detailsOverride: false, preserveEntirePhoto: fitsWallpaper
        ))
    }

    var body: some View {
        HomeAssistantFullWindow(model: model, backdrop: backdrop) { choosingWallpaper = true }
            .task { await model.refresh(quiet: true) }
            .sheet(isPresented: $choosingWallpaper) {
                NavigationStack {
                    Form {
                        Picker("Wallpaper", selection: $wallpaper) {
                            Text("None").tag("none")
                            Text("Follow Notchscape Theme").tag("followTheme")
                            Section("Seasonal & Appearance") {
                                themeOptions { !$0.isWhiteHouse && !$0.isCityscape && !$0.isStarWars }
                            }
                            Section("Cities & Landmarks") {
                                themeOptions { $0.isCityscape }
                            }
                            Section("White House") {
                                themeOptions { $0.isWhiteHouse }
                            }
                            Section("Star Wars") {
                                themeOptions { $0.isStarWars }
                            }
                        }
                        Picker("Photo framing", selection: $fitsWallpaper) {
                            Text("Fit Entire Photo").tag(true)
                            Text("Fill Window").tag(false)
                        }
                        .disabled(selectedTheme?.homeBackdrop == nil)
                        if let backdrop {
                            backdrop
                                .frame(height: 170)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityHidden(true)
                        }
                    }
                    .formStyle(.grouped)
                    .navigationTitle("Dashboard Wallpaper")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { choosingWallpaper = false }
                                .keyboardShortcut(.defaultAction)
                        }
                    }
                }
                .frame(width: 490, height: 345)
            }
    }

    private func themeOptions(where predicate: (AppTheme) -> Bool) -> some View {
        ForEach(AppTheme.allCases.filter { $0.hasHomeScene && predicate($0) }) { theme in
            Label(theme.title, systemImage: theme.symbol).tag(theme.rawValue)
        }
    }
}
