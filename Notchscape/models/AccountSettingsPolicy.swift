import Foundation
import CoreFoundation

/// Release hold, not an authentication/authorization boundary. Missing or
/// malformed configuration must never enable the unfinished account feature.
enum AccountFeaturePolicy {
    static let enabled = isEnabled(Bundle.main.object(forInfoDictionaryKey: "NotchAccountsEnabled"))

    static func isEnabled(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }
}

/// This is deliberately not a dump of UserDefaults. Permissions, files, commands,
/// display IDs, credentials, locations and AI/calendar contents never enter sync.
enum AccountSettingValue: Codable, Equatable {
    case bool(Bool), string(String), strings([String]), number(Double)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else { self = .strings(try container.decode([String].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .strings(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        }
    }
}

struct AccountSettingsDocument: Codable, Equatable {
    var schemaVersion: Int = 1
    var values: [String: AccountSettingValue]

    init(schemaVersion: Int = 1, values: [String: AccountSettingValue]) {
        self.schemaVersion = schemaVersion
        self.values = values
    }

    // Validate nested API documents too, not only standalone import files.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Field.self)
        guard Set(container.allKeys.map(\.stringValue)) == ["schemaVersion", "values"] else {
            throw AccountSettingsError.invalidDocument
        }
        schemaVersion = try container.decode(Int.self, forKey: Field("schemaVersion"))
        values = try container.decode([String: AccountSettingValue].self, forKey: Field("values"))
        _ = try validated()
    }

    private struct Field: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ value: String) { stringValue = value }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    func validated() throws -> Self {
        guard schemaVersion == 1, values.count <= 160 else { throw AccountSettingsError.invalidDocument }
        for (key, value) in values {
            if AccountSettingsPolicy.booleans.contains(key), case .bool = value { continue }
            if let options = AccountSettingsPolicy.choices[key], case .string(let text) = value,
               options.contains(text) { continue }
            if let range = AccountSettingsPolicy.numericRanges[key], case .number(let number) = value,
               range.contains(number), (!AccountSettingsPolicy.integerFields.contains(key) || number.rounded() == number) { continue }
            if let choices = AccountSettingsPolicy.sequenceChoices[key], case .strings(let items) = value,
               items.count <= 10, items.allSatisfy(choices.contains),
               (key == "musicControlSlots" || Set(items).count == items.count) { continue }
            if key == "customAccentHex", case .string(let hex) = value,
               hex.range(of: "^#[A-Fa-f0-9]{8}$", options: .regularExpression) != nil { continue }
            if AccountSettingsPolicy.lists.contains(key), case .strings(let items) = value,
               items.count <= 4, Set(items).count == items.count,
               items.allSatisfy(AccountSettingsPolicy.widgets.contains) { continue }
            throw AccountSettingsError.invalidDocument
        }
        return self
    }

    func encoded() throws -> Data {
        _ = try validated()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= 8_192 else { throw AccountSettingsError.invalidDocument }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 8_192,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["schemaVersion", "values"]
        else { throw AccountSettingsError.invalidDocument }
        return try JSONDecoder().decode(Self.self, from: data).validated()
    }
}

enum AccountSettingsPolicy {
    static let portableFields: Set<String> = Set(portableBooleans).union(portableChoices.keys)
        .union(numericRanges.keys).union(sequenceChoices.keys).union(["customAccentHex"])
    private static let portableBooleans: Set<String> = [
        "showDockIcon", "menubarIcon", "extendHoverArea", "openLastTabByDefault",
        "showOnLockScreen", "hideFromScreenRecording", "showEmojis", "alwaysShowTabs",
        "showMirror", "systemDashboardEnabled", "settingsIconInNotch", "lightingEffect",
        "enableShadow", "cornerRadiusScaling", "themeDetailsEnabled", "showNotHumanFace",
        "enableGestures", "closeGestureEnabled", "enableSneakPeek", "enableLyrics",
        "showPowerStatusNotifications", "batteryAlert20", "batteryAlert10", "batteryAlertFull",
        "batteryHistoryEnabled", "enableDownloadListener", "enableSafariDownloads", "hudReplacement",
        "inlineHUD", "enableGradient", "systemEventIndicatorShadow", "systemEventIndicatorUseAccent",
        "showOpenNotchHUD", "showOpenNotchHUDPercentage", "showClosedNotchHUDPercentage", "boringShelf",
        "openShelfByDefault", "shelfTapToOpen", "copyOnDrag", "autoRemoveShelfItems",
        "expandedDragDetection", "hideAllDayEvents", "showFullEventTitles", "autoScrollToNextEvent",
        "calendarAlertsEnabled", "musicActivityOverride", "privacyActivitiesEnabled", "weatherAlertsEnabled",
        "timerActivitiesEnabled", "agentStatusEnabled", "sportsActivitiesEnabled", "sportsScoreNotificationsEnabled",
        "sportsShowUpcoming", "weatherUseCurrentLocation", "weatherUseCelsius", "hideTitleBar",
        "settingsSidebarAlwaysMulticolor", "desktopSnowEnabled", "desktopSnowFullBottom", "desktopSnowHomeWidgets",
        "desktopSnowHomeSnowman", "desktopSnowDesktopSnowman", "desktopSnowPointerSweep", "desktopSnowAccumulation",
        "desktopSnowWindowEdges", "desktopWeatherFollowsForecast",
        "showToolsTab", "showComputerConnectTab", "showHomeAssistantTab", "showWallpapersTab",
        "openNotchOnHover", "enableHaptics", "weatherEnabled", "showCalendar",
        "liveActivitiesEnabled", "agentUsageEnabled", "lightsaberMusicBar", "useCustomAccentColor",
    ]
    static let numericRanges: [String: ClosedRange<Double>] = [
        "homeTileTransparency": 0...1,
        "minimumHoverDuration": 0...1,
        "nonNotchHeight": 0...40,
        "notchHeight": 15...45,
        "gestureSensitivity": 100...300,
        "waitInterval": 0...10,
        "musicControlSlotLimit": 3...5,
        "calendarAlertLeadMinutes": 5...30,
        "dockReplacementIconSize": 32...64,
        "desktopSnowIntensity": 0.15...1,
        "desktopSnowSpeed": 0.5...1.8,
        "desktopSnowWind": -1...1,
        "desktopSnowMoundHeight": 0.4...2,
        "desktopSnowMoundWidth": 0.5...2,
        "desktopSnowMoundSpacing": 0.5...2,
    ]
    static let integerFields: Set<String> = ["musicControlSlotLimit", "calendarAlertLeadMinutes"]
    static let sequenceChoices: [String: Set<String>] = [
        "musicControlSlots": ["shuffle", "previous", "playPause", "next", "repeatMode", "volume", "favorite", "goBackward", "goForward", "none"],
        "sportsEnabledLeagues": ["nba", "nfl", "mlb", "nhl", "mls", "wnba", "collegeFootball", "collegeBasketball"],
    ]
    private static let portableChoices: [String: Set<String>] = [
        "mirrorShape": ["Rectangular", "Circular", "Rounded Rectangle", "Squircle", "Capsule"],
        "notchHeightMode": ["Match menubar height", "Match real notch height", "Custom height"],
        "nonNotchHeightMode": ["Match menubar height", "Match real notch height", "Custom height"],
        "sliderUseAlbumArtColor": ["White", "Match album art", "Accent color"],
        "mediaController": ["Now Playing", "Apple Music", "Spotify", "YouTube Music"],
        "sneakPeekStyles": ["Default", "Inline"],
        "optionKeyAction": ["Open System Settings", "Show HUD", "No Action"],
        "selectedDownloadIndicatorStyle": ["Progress", "Percentage"],
        "selectedDownloadIconStyle": ["Only app icon", "Only download icon", "Icon and app icon"],
        "weatherTilePosition": ["front", "afterMusic", "end"],
        "hideNotchOption": ["always", "nowPlayingOnly", "never"],
        "liveActivityPriority": ["combined", "musicOnly", "agentOnly"],
        "activityProfile": ["everything", "focus", "minimal", "entertainment"],
        "sportsLeague": ["nba", "nfl", "mlb", "nhl", "mls", "wnba", "collegeFootball", "collegeBasketball"],
        "starWarsVaderArtwork": ["lightsaber", "character"],
        "lightsaberColorMode": ["theme", "albumArtwork", "custom"],
        "desktopChristmasLights": ["off", "multicolor", "warmWhite", "redAndGreen", "blueAndWhite"],
        "desktopSnowSeason": ["winterDawn", "holidayNight", "mapleAir", "blossomLight", "rainGarden", "woodlandBreeze", "coastalDrizzle"],
        "dockReplacementOverflow": ["pages", "stack"],
        "nonNotchPresentation": ["dynamicIsland", "notch"],
        "homeTileStyle": ["original", "native"],
        "performanceMode": ["balanced", "lowImpact", "automatic"]
    ]
    private static let legacyBooleans: Set<String> = [
        "appIconFollowsTheme", "automaticSeasonalThemes", "seasonalHalloween", "seasonalChristmas",
        "seasonalEaster", "seasonalSpring", "seasonalSummer",
        "weatherOnLiveTab", "tileShowLabels", "playerColorTinting", "useMusicVisualizer",
        "showShuffleAndRepeat", "coloredSpectrogram", "showBatteryIndicator", "showBatteryPercentage",
        "showPowerStatusIcons", "hideBatteryWhenAbsent", "hideCompletedReminders",
    ]
    static var booleans: Set<String> { legacyBooleans.union(portableBooleans) }
    static let choices: [String: Set<String>] = portableChoices.merging([

        "appTheme": ["system", "autumn", "halloween", "christmas", "winter", "easter",
                     "springBloom", "summerCoast", "nightSky", "botanical", "desertDusk", "graphite",
                     "starWars", "starWarsDarkSide", "starWarsLuke", "starWarsObiWan", "starWarsAhsoka",
                     "starWarsYoda", "starWarsMaceWindu", "starWarsRey", "starWarsVader", "starWarsMaul",
                     "whiteHouse", "whiteHouseOvalOffice", "whiteHouseEastRoom", "whiteHouseBlueRoom",
                     "whiteHouseRepublican", "whiteHouseRepublicanOvalOffice", "whiteHouseRepublicanEastRoom", "whiteHouseRepublicanBlueRoom",
                     "whiteHouseDemocrat", "whiteHouseDemocratOvalOffice", "whiteHouseDemocratEastRoom", "whiteHouseDemocratBlueRoom",
                     "whiteHouseChristmas", "whiteHouseChristmasOvalOffice", "whiteHouseChristmasEastRoom", "whiteHouseChristmasBlueRoom",
                     "whiteHouseRepublicanChristmas", "whiteHouseRepublicanChristmasOvalOffice", "whiteHouseRepublicanChristmasEastRoom", "whiteHouseRepublicanChristmasBlueRoom",
                     "whiteHouseDemocratChristmas", "whiteHouseDemocratChristmasOvalOffice", "whiteHouseDemocratChristmasEastRoom", "whiteHouseDemocratChristmasBlueRoom",
                     "cityNewYork", "cityChicago", "cityDetroit", "cityBoston", "cityPhiladelphia", "cityWashingtonDC",
                     "cityLosAngeles", "citySanFrancisco", "citySeattle", "cityLasVegas", "cityMiami", "cityNewOrleans",
                     "landmarkCapitol", "landmarkLincolnMemorial", "landmarkWashingtonMonument", "landmarkJeffersonMemorial",
                     "landmarkSmithsonianCastle", "landmarkLibraryOfCongress", "landmarkSupremeCourt", "landmarkNationalCathedral",
                     "landmarkStatueOfLiberty", "landmarkIndependenceHall", "landmarkOldStateHouse", "landmarkAlamo"],
        "appIconVariant": ["standard", "autumn", "halloween", "christmas", "winter", "easter", "whiteHouse",
                           "whiteHouseRepublican", "whiteHouseDemocrat", "whiteHouseRepublicanChristmas", "whiteHouseDemocratChristmas"],
        "seasonHemisphere": ["northern", "southern"],
        "batteryPresentation": ["original", "enhanced"],
        "batteryIndicatorDisplay": ["iconOnly", "percentageOnly", "both"]
    ]) { _, legacy in legacy }
    static let lists: Set<String> = ["homeWidgetOrder", "hiddenHomeWidgets"]
    static let widgets: Set<String> = ["music", "calendar", "weather", "quickActions"]
}

enum AccountSettingsError: LocalizedError {
    case invalidDocument, notConfigured, signedOut, cloudNotConfigured, conflict, rejected, keychain, verifyEmail
    case serviceDocumentRejected

    var errorDescription: String? {
        switch self {
        case .invalidDocument: "The saved settings are invalid or from an unsupported version. Nothing was applied."
        case .notConfigured: "Account sign-in has not been configured for this build."
        case .signedOut: "Please sign in again. Your local settings are unchanged."
        case .cloudNotConfigured: "Cloud settings are not available in this build yet. Local settings still work."
        case .conflict: "Settings changed on another Mac. Choose which copy to keep before syncing again."
        case .rejected: "The account service could not complete this request. Please try again later."
        case .serviceDocumentRejected: "The cloud service rejected this settings format. Your local settings are unchanged."
        case .keychain: "The session could not be saved securely in Keychain. Please try again."
        case .verifyEmail: "Verify your email, then refresh your account status before syncing. Your local settings are unchanged."
        }
    }
}
