import AppKit
import Auth0
import Combine
import CryptoKit
import Defaults
import JWTDecode
import SimpleKeychain

struct NotchAccountConfiguration {
    let domain: String
    let clientID: String
    let audience: String
    let settingsURL: URL?

    static var bundled: Self? {
        guard AccountFeaturePolicy.enabled,
              let domain = Bundle.main.object(forInfoDictionaryKey: "NotchAccountDomain") as? String,
              !domain.isEmpty, !domain.contains("/"),
              let clientID = Bundle.main.object(forInfoDictionaryKey: "NotchAccountClientID") as? String,
              !clientID.isEmpty,
              let audience = Bundle.main.object(forInfoDictionaryKey: "NotchAccountAudience") as? String,
              !audience.isEmpty else { return nil }
        let raw = Bundle.main.object(forInfoDictionaryKey: "NotchAccountSettingsURL") as? String ?? ""
        let url = URL(string: raw)
        let safeURL = url.flatMap { $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil &&
            $0.query == nil && $0.fragment == nil ? $0 : nil }
        return Self(domain: domain, clientID: clientID, audience: audience, settingsURL: safeURL)
    }
}

@MainActor final class AccountManager: ObservableObject {
    static let shared = AccountManager()
    @Published private(set) var user: UserProfile?
    @Published private(set) var busy = false
    @Published private(set) var signingIn = false
    @Published private(set) var message: String?
    @Published private(set) var automaticSync = false
    @Published private(set) var hasSyncBaseline = false
    @Published private(set) var cloudCopyDetail: String?
    let configuration = NotchAccountConfiguration.bundled
    private var credentials: CredentialsManager?
    private var signInAttempt: AccountSignInAttempt<Credentials>?
    private var observer: NSObjectProtocol?
    private var pendingSync: Task<Void, Never>?
    private var sessionGeneration = UUID()
    private var applying = false
    private var baseline: AccountSettingsDocument?
    private var revision = 0
    private var portableCloudSupported = false

    var signInAvailable: Bool { configuration != nil }
    var googleSignInAvailable: Bool {
        signInAvailable && Bundle.main.object(forInfoDictionaryKey: "NotchGoogleSignInEnabled") as? Bool != false
    }
    var microsoftWorkSignInAvailable: Bool {
        signInAvailable && (Bundle.main.object(forInfoDictionaryKey: "NotchMicrosoftWorkSignInEnabled") as? Bool == true)
    }
    var syncAvailable: Bool { configuration?.settingsURL != nil }
    var sidebarDisplayName: String? {
        guard let user else { return nil }
        let fullName = [user.givenName, user.familyName].compactMap { $0 }.joined(separator: " ")
        return [user.name, fullName, user.nickname].compactMap { candidate -> String? in
            guard let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, !value.contains("@"),
                  value.caseInsensitiveCompare(user.email ?? "") != .orderedSame else { return nil }
            return value
        }.first
    }
    // These are presentation hints, not proof of enrollment or authorization.
    var signInProvider: AccountSignInProvider { AccountSignInProvider(subject: user?.sub ?? "") }

    private init() {
        if let config = configuration {
            let key = SHA256.hash(data: Data("\(config.domain)|\(config.clientID)".utf8))
                .map { String(format: "%02x", $0) }.joined()
            credentials = CredentialsManager(authentication: Auth0.authentication(clientId: config.clientID, domain: config.domain),
                                             storeKey: "notch-account-\(key)",
                                             storage: AccountCredentialStorage(base: SimpleKeychain(
                                                service: "theboringteam.boringnotch.accounts.\(key)",
                                                accessibility: .whenUnlockedThisDeviceOnly)))
            // Reading the cached profile is only for display, never authorization.
            user = try? credentials?.userProfile()
        }
        // Keep existing Keychain entries untouched during the public release
        // hold. No preference observation or account work runs while disabled.
        guard configuration != nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.preferencesChanged() }
        }
    }

    func signIn(with flow: AccountSignInFlow) async {
        guard !busy, user == nil else { return }
        guard (flow != .microsoftWork || microsoftWorkSignInAvailable),
              (flow != .google || googleSignInAvailable) else {
            message = AccountSettingsError.notConfigured.localizedDescription
            return
        }
        guard let config = configuration, let credentials else { message = AccountSettingsError.notConfigured.localizedDescription; return }
        busy = true; signingIn = true; message = nil
        defer { busy = false; signingIn = false; signInAttempt = nil }
        do {
            // Auth0 owns the password form. PKCE, state, nonce and ID-token
            // validation are handled by its maintained SDK, not a home-grown flow.
            var login = Auth0.webAuth(clientId: config.clientID, domain: config.domain)
                .scope("openid profile email offline_access read:settings write:settings")
                .audience(config.audience)
                .connection(flow.connection)
                .useEphemeralSession()
            if !flow.parameters.isEmpty { login = login.parameters(flow.parameters) }
            if let window = NSApp.keyWindow { login = login.presentationWindow(window) }
            let attempt = AccountSignInAttempt<Credentials> { WebAuthentication.cancel() }
            signInAttempt = attempt
            let result = try await attempt.run { completion in
                login.start { completion($0.mapError { $0 as any Error }) }
            }
            // The SDK validates this ID token. Check the selected provider before saving it.
            let claims = try decode(jwt: result.idToken)
            guard let profile = UserProfile(json: claims.body) else { throw AccountSettingsError.signedOut }
            guard flow.matchesProvider(of: profile.sub) else { throw AccountSignInError.unexpectedProvider }

            // Keep the previous storage intact until the browser login succeeds.
            try credentials.clear()
            try credentials.store(credentials: result)
            user = profile
            sessionGeneration = UUID()
            baseline = nil; revision = 0; automaticSync = false; hasSyncBaseline = false
            message = "Signed in. Choose whether to save this Mac’s appearance or restore your cloud copy."
        } catch let error as AccountSignInError {
            message = error.localizedDescription
        } catch is CancellationError {
            message = AccountSignInError.cancelled.localizedDescription
        } catch WebAuthError.userCancelled {
            message = "Sign-in was canceled. You can try again whenever you’re ready."
        } catch WebAuthError.idTokenValidationFailed {
            message = "The sign-in response couldn’t be verified. Nothing was saved; please try again."
        } catch WebAuthError.codeExchangeFailed {
            message = "The secure sign-in exchange couldn’t be completed. Please try again."
        } catch let error as SimpleKeychainError {
            // An OSStatus is safe diagnostic information; never print tokens or
            // OAuth response bodies when handling credential failures.
            NSLog("Notchscape: account Keychain operation failed (status %d)", error.status)
            message = AccountSettingsError.keychain.localizedDescription
        } catch {
            // Do not log OAuth responses, tokens, profile contents or raw errors.
            message = "Sign-in wasn’t completed. Your local settings are unchanged."
        }
    }

    func cancelSignIn() { signInAttempt?.cancel() }

    func continueWithoutAccount() {
        cancelSignIn()
        pendingSync?.cancel(); pendingSync = nil
        automaticSync = false
        // Guest use never clears an existing login or changes cloud settings.
    }

    func signOut() {
        guard !busy else { return }
        do { try credentials?.clear() }
        catch { message = AccountSettingsError.keychain.localizedDescription; return }
        sessionGeneration = UUID()
        cloudCopyDetail = nil
        pendingSync?.cancel(); pendingSync = nil
        user = nil; baseline = nil; revision = 0; automaticSync = false; hasSyncBaseline = false
        message = "Signed out on this Mac. Local settings are unchanged."
    }

    func refreshAccountStatus() async { await operation {
        guard self.user != nil, let credentials = self.credentials else { throw AccountSettingsError.signedOut }
        // The SDK renews and persists credentials. This cached profile is for
        // display; the settings service independently validates access tokens.
        _ = try await credentials.renew()
        self.user = try credentials.userProfile()
        self.message = self.user?.emailVerified == true ? "Email verified. Your account is ready to sync." :
            "Please follow the verification link in your email, then refresh again."
    }}

    func setAutomaticSync(_ enabled: Bool) {
        guard hasSyncBaseline, user != nil else { return }
        automaticSync = enabled
        if enabled { preferencesChanged() } else { pendingSync?.cancel(); pendingSync = nil }
    }

    func checkCloudCopy() async { await operation {
        let result: CloudSettings = try await self.request("GET")
        if let document = result.settings {
            let timestamp = result.updatedAt
                .flatMap { (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0)) ?? (try? Date.ISO8601FormatStyle().parse($0)) }
                .map { $0.formatted(date: .abbreviated, time: .shortened) }
            let count = "\(document.values.count) saved preferences"
            self.cloudCopyDetail = timestamp.map { "\(count) · \($0)" } ?? count
            self.message = nil
        } else {
            self.cloudCopyDetail = "No copy saved for this sign-in"
        }
    }}

    /// Both first-time choices are explicit. No cloud copy is silently applied on login.
    func saveThisMac() async { await operation {
        let cloud: CloudSettings = try await self.request("GET")
        let snapshot = try self.capture().validated()
        let result: CloudSettings = try await self.request("PUT", document: snapshot, expected: cloud.revision)
        self.acceptBaseline(snapshot, revision: result.revision)
        self.message = self.portableCloudSupported
            ? "This Mac’s portable app settings are saved."
            : "Appearance and layout saved. The cloud service doesn’t support the expanded profile yet."
    }}

    func restoreCloud() async { await operation {
        let result: CloudSettings = try await self.request("GET")
        guard let document = result.settings else { self.message = "No cloud settings yet. Save this Mac first."; return }
        try self.apply(document)
        self.acceptBaseline(try self.capture(), revision: result.revision)
        self.message = "Cloud appearance and layout restored. HUD permissions and private data stayed local."
    }}

    func deleteCloudSettings() async { await operation {
        let cloud: CloudSettings = try await self.request("GET")
        let _: CloudSettings = try await self.request("DELETE", expected: cloud.revision)
        self.automaticSync = false; self.baseline = nil; self.hasSyncBaseline = false; self.revision = 0
        self.message = "Cloud settings deleted. Your account and local settings were not deleted."
    }}

    private func operation(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true; message = nil
        defer { busy = false }
        do { try await work() }
        catch let error as AccountSettingsError { message = error.localizedDescription }
        catch { message = "Couldn’t reach the settings service. Your local settings are unchanged." }
    }

    private func preferencesChanged() {
        guard automaticSync, !applying, let baseline, let current = try? capture(), current != baseline else { return }
        pendingSync?.cancel()
        pendingSync = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, !Task.isCancelled, self.automaticSync else { return }
            await self.syncIfSafe()
        }
    }

    func syncIfSafe() async { await operation {
        guard self.automaticSync, let baseline = self.baseline else { return }
        let cloud: CloudSettings = try await self.request("GET")
        // A user may change a preference while the request is in flight. Compare
        // the current copy, not a pre-request snapshot, before applying cloud data.
        let local = try self.capture()
        if cloud.revision != self.revision {
            guard local == baseline, let document = cloud.settings else {
                self.automaticSync = false
                throw AccountSettingsError.conflict
            }
            try self.apply(document)
            self.acceptBaseline(try self.capture(), revision: cloud.revision)
        } else if local != baseline {
            let result: CloudSettings = try await self.request("PUT", document: local, expected: self.revision)
            self.acceptBaseline(local, revision: result.revision)
        }
        self.message = "Settings are up to date."
    }}

    private func acceptBaseline(_ document: AccountSettingsDocument, revision: Int) {
        self.baseline = document; self.revision = revision; hasSyncBaseline = true
        // If another local edit arrived during a network call, keep it queued.
        preferencesChanged()
    }

    private struct CloudSettings: Decodable {
        var revision: Int
        var updatedAt: String?
        var profile: String?
        var settings: AccountSettingsDocument?
    }

    private func request(_ method: String, document: AccountSettingsDocument? = nil, expected: Int? = nil) async throws -> CloudSettings {
        guard user != nil, let credentials else { throw AccountSettingsError.signedOut }
        guard let config = configuration, let url = config.settingsURL else { throw AccountSettingsError.cloudNotConfigured }
        let generation = sessionGeneration
        let auth = try await credentials.credentials(minTTL: 60)
        var request = URLRequest(url: url.appendingPathComponent("v1/me/settings"))
        request.httpMethod = method; request.timeoutInterval = 20
        request.setValue("Bearer \(auth.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("portable", forHTTPHeaderField: "Notchscape-Profile")
        if let expected { request.setValue("\"\(expected)\"", forHTTPHeaderField: "If-Match") }
        if let document {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var compatible = document
            if !portableCloudSupported {
                compatible.values = compatible.values.filter { !AccountSettingsPolicy.portableFields.contains($0.key) }
            }
            request.httpBody = try compatible.encoded()
        }
        // An ephemeral session avoids cookie/cache persistence. The delegate
        // refuses redirects so a bearer token never follows a changed endpoint.
        let network = URLSessionConfiguration.ephemeral
        network.timeoutIntervalForRequest = 20
        network.timeoutIntervalForResource = 30
        network.httpShouldSetCookies = false
        let session = URLSession(configuration: network, delegate: NoAccountRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard generation == sessionGeneration else { throw AccountSettingsError.signedOut }
        guard let http = response as? HTTPURLResponse else { throw AccountSettingsError.rejected }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 16_384 else { throw AccountSettingsError.invalidDocument }
            data.append(byte)
        }
        guard generation == sessionGeneration else { throw AccountSettingsError.signedOut }
        guard http.statusCode == 200 else {
            let reason = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            if http.statusCode == 400, reason == "invalid_document" {
                throw AccountSettingsError.serviceDocumentRejected
            }
            if http.statusCode == 409 { automaticSync = false; throw AccountSettingsError.conflict }
            if http.statusCode == 401 { automaticSync = false; throw AccountSettingsError.signedOut }
            if http.statusCode == 403, reason == "verify_email" {
                throw AccountSettingsError.verifyEmail
            }
            throw AccountSettingsError.rejected
        }
        let result = try JSONDecoder().decode(CloudSettings.self, from: data)
        guard result.revision >= 0, result.revision <= 10_000_000_000,
              (result.revision == 0) == (result.settings == nil) else { throw AccountSettingsError.invalidDocument }
        _ = try result.settings?.validated()
        if method == "GET" { portableCloudSupported = result.profile == "portable" }
        return result
    }

    private var syncedBooleanKeys: [Defaults.Key<Bool>] {
        [.appIconFollowsTheme, .automaticSeasonalThemes, .seasonalHalloween, .seasonalChristmas, .seasonalEaster, .seasonalSpring, .seasonalSummer,
         .weatherOnLiveTab, .tileShowLabels, .playerColorTinting, .useMusicVisualizer, .showShuffleAndRepeat,
         .coloredSpectrogram, .showBatteryIndicator, .showBatteryPercentage, .showPowerStatusIcons,
         .hideBatteryWhenAbsent, .hideCompletedReminders,
         .showToolsTab, .showComputerConnectTab, .showHomeAssistantTab, .showWallpapersTab,
         .openNotchOnHover, .enableHaptics, .weatherEnabled, .showCalendar,
         .liveActivitiesEnabled, .agentUsageEnabled, .lightsaberMusicBar, .useCustomAccentColor,
         .showDockIcon, .menubarIcon, .extendHoverArea,
         .showOnLockScreen, .hideFromScreenRecording, .showEmojis,
         .showMirror, .systemDashboardEnabled, .settingsIconInNotch, .lightingEffect,
         .enableShadow, .cornerRadiusScaling, .themeDetailsEnabled, .showNotHumanFace,
         .enableGestures, .closeGestureEnabled, .enableSneakPeek, .enableLyrics,
         .showPowerStatusNotifications, .batteryAlert20, .batteryAlert10, .batteryAlertFull,
         .batteryHistoryEnabled, .enableDownloadListener, .enableSafariDownloads, .hudReplacement,
         .inlineHUD, .enableGradient, .systemEventIndicatorShadow, .systemEventIndicatorUseAccent,
         .showOpenNotchHUD, .showOpenNotchHUDPercentage, .showClosedNotchHUDPercentage, .boringShelf,
         .openShelfByDefault, .shelfTapToOpen, .copyOnDrag, .autoRemoveShelfItems,
         .expandedDragDetection, .hideAllDayEvents, .showFullEventTitles, .autoScrollToNextEvent,
         .calendarAlertsEnabled, .musicActivityOverride, .privacyActivitiesEnabled, .weatherAlertsEnabled,
         .timerActivitiesEnabled, .agentStatusEnabled, .sportsActivitiesEnabled, .sportsScoreNotificationsEnabled,
         .sportsShowUpcoming, .weatherUseCurrentLocation, .weatherUseCelsius, .hideTitleBar,
         .settingsSidebarAlwaysMulticolor, .desktopSnowEnabled, .desktopSnowFullBottom, .desktopSnowHomeWidgets,
         .desktopSnowHomeSnowman, .desktopSnowDesktopSnowman, .desktopSnowPointerSweep, .desktopSnowAccumulation,
         .desktopSnowWindowEdges, .desktopWeatherFollowsForecast]
    }

    private func capture() throws -> AccountSettingsDocument {
        var values: [String: AccountSettingValue] = [:]
        func addNumber(_ name: String, _ value: Double) {
            guard value.isFinite, let range = AccountSettingsPolicy.numericRanges[name] else { return }
            values[name] = .number(min(range.upperBound, max(range.lowerBound, value)))
        }
        func add(_ key: Defaults.Key<Bool>) { values[key.name] = .bool(Defaults[key]) }
        syncedBooleanKeys.forEach(add)
        let coordinator = NotchscapeCoordinator.shared
        values["alwaysShowTabs"] = .bool(coordinator.alwaysShowTabs)
        values["openLastTabByDefault"] = .bool(coordinator.openLastTabByDefault)
        values["appTheme"] = .string(Defaults[.appTheme].rawValue)
        values["appIconVariant"] = .string(Defaults[.appIconVariant].rawValue)
        values["seasonHemisphere"] = .string(Defaults[.seasonHemisphere].rawValue)
        values["batteryPresentation"] = .string(Defaults[.batteryPresentation].rawValue)
        values["batteryIndicatorDisplay"] = .string(Defaults[.batteryIndicatorDisplay].rawValue)
        values["homeWidgetOrder"] = .strings(Defaults[.homeWidgetOrder].map(\.rawValue))
        values["hiddenHomeWidgets"] = .strings(Defaults[.hiddenHomeWidgets].map(\.rawValue).sorted())
        values["nonNotchPresentation"] = .string(Defaults[.nonNotchPresentation].rawValue)
        values["homeTileStyle"] = .string(Defaults[.homeTileStyle].rawValue)
        values["performanceMode"] = .string(Defaults[.performanceMode].rawValue)
        values["homeTileTransparency"] = .number(HomeTileSurfacePolicy.boundedTransparency(Defaults[.homeTileTransparency]))
        values["mirrorShape"] = .string(Defaults[.mirrorShape].rawValue)
        values["notchHeightMode"] = .string(Defaults[.notchHeightMode].rawValue)
        values["nonNotchHeightMode"] = .string(Defaults[.nonNotchHeightMode].rawValue)
        values["sliderUseAlbumArtColor"] = .string(Defaults[.sliderColor].rawValue)
        values["mediaController"] = .string(Defaults[.mediaController].rawValue)
        values["sneakPeekStyles"] = .string(Defaults[.sneakPeekStyles].rawValue)
        values["optionKeyAction"] = .string(Defaults[.optionKeyAction].rawValue)
        values["selectedDownloadIndicatorStyle"] = .string(Defaults[.selectedDownloadIndicatorStyle].rawValue)
        values["selectedDownloadIconStyle"] = .string(Defaults[.selectedDownloadIconStyle].rawValue)
        values["weatherTilePosition"] = .string(Defaults[.weatherTilePosition].rawValue)
        values["hideNotchOption"] = .string(Defaults[.hideNotchOption].rawValue)
        values["liveActivityPriority"] = .string(Defaults[.liveActivityPriority].rawValue)
        values["activityProfile"] = .string(Defaults[.activityProfile].rawValue)
        values["sportsLeague"] = .string(Defaults[.sportsLeague].rawValue)
        values["starWarsVaderArtwork"] = .string(Defaults[.starWarsVaderArtwork].rawValue)
        values["lightsaberColorMode"] = .string(Defaults[.lightsaberColorMode].rawValue)
        values["desktopChristmasLights"] = .string(Defaults[.desktopChristmasLights].rawValue)
        values["desktopSnowSeason"] = .string(Defaults[.desktopSnowSeason])
        values["dockReplacementOverflow"] = .string(Defaults[.dockReplacementOverflow])
        addNumber("minimumHoverDuration", Double(Defaults[.minimumHoverDuration]))
        addNumber("nonNotchHeight", Double(Defaults[.nonNotchHeight]))
        addNumber("notchHeight", Double(Defaults[.notchHeight]))
        addNumber("gestureSensitivity", Double(Defaults[.gestureSensitivity]))
        addNumber("waitInterval", Double(Defaults[.waitInterval]))
        addNumber("musicControlSlotLimit", Double(Defaults[.musicControlSlotLimit]))
        addNumber("calendarAlertLeadMinutes", Double(Defaults[.calendarAlertLeadMinutes]))
        addNumber("dockReplacementIconSize", Double(Defaults[.dockReplacementIconSize]))
        addNumber("desktopSnowIntensity", Double(Defaults[.desktopSnowIntensity]))
        addNumber("desktopSnowSpeed", Double(Defaults[.desktopSnowSpeed]))
        addNumber("desktopSnowWind", Double(Defaults[.desktopSnowWind]))
        addNumber("desktopSnowMoundHeight", Double(Defaults[.desktopSnowMoundHeight]))
        addNumber("desktopSnowMoundWidth", Double(Defaults[.desktopSnowMoundWidth]))
        addNumber("desktopSnowMoundSpacing", Double(Defaults[.desktopSnowMoundSpacing]))
        values["musicControlSlots"] = .strings(Defaults[.musicControlSlots].map(\.rawValue))
        values["sportsEnabledLeagues"] = .strings(Defaults[.sportsEnabledLeagues].map(\.rawValue).sorted())
        if let data = Defaults[.customAccentColorData],
           let color = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data),
           let rgb = color.usingColorSpace(.sRGB) {
            let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            if channels.allSatisfy(\.isFinite) {
                let hex = channels.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
                values["customAccentHex"] = .string("#" + hex + "FF")
            }
        }
        if values["customAccentHex"] == nil { values["useCustomAccentColor"] = .bool(false) }
        return try AccountSettingsDocument(values: values).validated()
    }

    private func apply(_ document: AccountSettingsDocument) throws {
        _ = try document.validated() // Validate everything before applying anything.
        let accentData: Data?
        if case .string(let hex) = document.values["customAccentHex"], let packed = UInt32(hex.dropFirst(), radix: 16) {
            let color = NSColor(srgbRed: CGFloat((packed >> 24) & 255) / 255,
                                green: CGFloat((packed >> 16) & 255) / 255,
                                blue: CGFloat((packed >> 8) & 255) / 255, alpha: 1)
            accentData = try NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true)
        } else { accentData = nil }
        let previousMediaController = Defaults[.mediaController]
        applying = true
        defer { applying = false }
        func applyBool(_ key: Defaults.Key<Bool>) {
            if case .bool(let value) = document.values[key.name] { Defaults[key] = value }
        }
        syncedBooleanKeys.forEach(applyBool)
        let coordinator = NotchscapeCoordinator.shared
        if case .bool(let value) = document.values["alwaysShowTabs"] { coordinator.alwaysShowTabs = value }
        if case .bool(let value) = document.values["openLastTabByDefault"] {
            coordinator.openLastTabByDefault = value && coordinator.alwaysShowTabs
        }
        if case .string(let raw) = document.values["appTheme"], let value = AppTheme(rawValue: raw) {
            Defaults[.appTheme] = value
            if let variant = value.whiteHouseVariant { Defaults[.whiteHousePreferredVariant] = variant }
        }
        if case .string(let raw) = document.values["appIconVariant"], let value = AppIconVariant(rawValue: raw) { Defaults[.appIconVariant] = value }
        if case .string(let raw) = document.values["seasonHemisphere"], let value = SeasonHemisphere(rawValue: raw) { Defaults[.seasonHemisphere] = value }
        if case .string(let raw) = document.values["batteryPresentation"], let value = BatteryPresentationStyle(rawValue: raw) { Defaults[.batteryPresentation] = value }
        if case .string(let raw) = document.values["batteryIndicatorDisplay"], let value = BatteryIndicatorDisplay(rawValue: raw) { Defaults[.batteryIndicatorDisplay] = value }
        if case .string(let raw) = document.values["nonNotchPresentation"], let value = NonNotchPresentation(rawValue: raw) { Defaults[.nonNotchPresentation] = value }
        if case .string(let raw) = document.values["homeTileStyle"], let value = HomeTileStyle(rawValue: raw) { Defaults[.homeTileStyle] = value }
        if case .string(let raw) = document.values["performanceMode"], let value = AppPerformanceMode(rawValue: raw) { Defaults[.performanceMode] = value }
        if case .number(let value) = document.values["homeTileTransparency"] { Defaults[.homeTileTransparency] = value }
        if case .string(let raw) = document.values["mirrorShape"], let value = MirrorShapeEnum(rawValue: raw) { Defaults[.mirrorShape] = value }
        if case .string(let raw) = document.values["notchHeightMode"], let value = WindowHeightMode(rawValue: raw) { Defaults[.notchHeightMode] = value }
        if case .string(let raw) = document.values["nonNotchHeightMode"], let value = WindowHeightMode(rawValue: raw) { Defaults[.nonNotchHeightMode] = value }
        if case .string(let raw) = document.values["sliderUseAlbumArtColor"], let value = SliderColorEnum(rawValue: raw) { Defaults[.sliderColor] = value }
        if case .string(let raw) = document.values["mediaController"], let value = MediaControllerType(rawValue: raw) { Defaults[.mediaController] = value }
        if case .string(let raw) = document.values["sneakPeekStyles"], let value = SneakPeekStyle(rawValue: raw) { Defaults[.sneakPeekStyles] = value }
        if case .string(let raw) = document.values["optionKeyAction"], let value = OptionKeyAction(rawValue: raw) { Defaults[.optionKeyAction] = value }
        if case .string(let raw) = document.values["selectedDownloadIndicatorStyle"], let value = DownloadIndicatorStyle(rawValue: raw) { Defaults[.selectedDownloadIndicatorStyle] = value }
        if case .string(let raw) = document.values["selectedDownloadIconStyle"], let value = DownloadIconStyle(rawValue: raw) { Defaults[.selectedDownloadIconStyle] = value }
        if case .string(let raw) = document.values["weatherTilePosition"], let value = WeatherTilePosition(rawValue: raw) { Defaults[.weatherTilePosition] = value }
        if case .string(let raw) = document.values["hideNotchOption"], let value = HideNotchOption(rawValue: raw) { Defaults[.hideNotchOption] = value }
        if case .string(let raw) = document.values["liveActivityPriority"], let value = LiveActivityPriority(rawValue: raw) { Defaults[.liveActivityPriority] = value }
        if case .string(let raw) = document.values["activityProfile"], let value = ActivityProfile(rawValue: raw) { Defaults[.activityProfile] = value }
        if case .string(let raw) = document.values["sportsLeague"], let value = SportsLeague(rawValue: raw) { Defaults[.sportsLeague] = value }
        if case .string(let raw) = document.values["starWarsVaderArtwork"], let value = StarWarsCharacterArtwork(rawValue: raw) { Defaults[.starWarsVaderArtwork] = value }
        if case .string(let raw) = document.values["lightsaberColorMode"], let value = LightsaberColorMode(rawValue: raw) { Defaults[.lightsaberColorMode] = value }
        if case .string(let raw) = document.values["desktopChristmasLights"], let value = DesktopChristmasLights(rawValue: raw) { Defaults[.desktopChristmasLights] = value }
        if case .string(let raw) = document.values["desktopSnowSeason"] { Defaults[.desktopSnowSeason] = raw }
        if case .string(let raw) = document.values["dockReplacementOverflow"] { Defaults[.dockReplacementOverflow] = raw }
        if case .number(let value) = document.values["minimumHoverDuration"] { Defaults[.minimumHoverDuration] = Double(value) }
        if case .number(let value) = document.values["nonNotchHeight"] { Defaults[.nonNotchHeight] = CGFloat(value) }
        if case .number(let value) = document.values["notchHeight"] { Defaults[.notchHeight] = CGFloat(value) }
        if case .number(let value) = document.values["gestureSensitivity"] { Defaults[.gestureSensitivity] = CGFloat(value) }
        if case .number(let value) = document.values["waitInterval"] { Defaults[.waitInterval] = Double(value) }
        if case .number(let value) = document.values["musicControlSlotLimit"] { Defaults[.musicControlSlotLimit] = Int(value) }
        if case .number(let value) = document.values["calendarAlertLeadMinutes"] { Defaults[.calendarAlertLeadMinutes] = Int(value) }
        if case .number(let value) = document.values["dockReplacementIconSize"] { Defaults[.dockReplacementIconSize] = Double(value) }
        if case .number(let value) = document.values["desktopSnowIntensity"] { Defaults[.desktopSnowIntensity] = Double(value) }
        if case .number(let value) = document.values["desktopSnowSpeed"] { Defaults[.desktopSnowSpeed] = Double(value) }
        if case .number(let value) = document.values["desktopSnowWind"] { Defaults[.desktopSnowWind] = Double(value) }
        if case .number(let value) = document.values["desktopSnowMoundHeight"] { Defaults[.desktopSnowMoundHeight] = Double(value) }
        if case .number(let value) = document.values["desktopSnowMoundWidth"] { Defaults[.desktopSnowMoundWidth] = Double(value) }
        if case .number(let value) = document.values["desktopSnowMoundSpacing"] { Defaults[.desktopSnowMoundSpacing] = Double(value) }
        if case .strings(let entries) = document.values["musicControlSlots"] {
            Defaults[.musicControlSlots] = entries.compactMap(MusicControlButton.init(rawValue:))
        }
        if case .strings(let entries) = document.values["sportsEnabledLeagues"] {
            Defaults[.sportsEnabledLeagues] = Set(entries.compactMap(SportsLeague.init(rawValue:)))
        }
        if previousMediaController != Defaults[.mediaController] {
            NotificationCenter.default.post(name: .mediaControllerChanged, object: nil)
        }
        if let accentData { Defaults[.customAccentColorData] = accentData }
        if case .strings(let raw) = document.values["homeWidgetOrder"] { Defaults[.homeWidgetOrder] = raw.compactMap(HomeWidget.init(rawValue:)) }
        if case .strings(let raw) = document.values["hiddenHomeWidgets"] { Defaults[.hiddenHomeWidgets] = Set(raw.compactMap(HomeWidget.init(rawValue:))) }
    }
}

private final class NoAccountRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
