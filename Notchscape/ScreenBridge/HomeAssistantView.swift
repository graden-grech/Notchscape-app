import SwiftUI
import AppKit
import Defaults
import Security
import Foundation

private final class HARejectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

@MainActor
final class NotchHomeAssistant: ObservableObject {
    static let shared=NotchHomeAssistant()
    private static let service="Notchscape.HomeAssistant.Token"
    private let defaults=UserDefaults.standard
    private let session:URLSession
    @Published var server=""
    @Published var fallbackServers: [String] = []
    @Published private(set) var activeServer: String?
    @Published var token=""
    @Published private(set) var configured=false
    @Published private(set) var entities:[HAEntity]=[]
    @Published private(set) var roomNames: [String: String] = [:]
    @Published private(set) var favoriteIDs: Set<String> = []
    @Published private(set) var status="Configure your Home Assistant server in Settings."
    @Published private(set) var busy=false
    private var savedServer=""
    private var savedFallbackServers: [String] = []
    private var lastDiscovery: ContinuousClock.Instant?
    private static let favoritesKey = "notchHAFavoriteIDs"

    static func preserveExistingTab() {
        let defaults = UserDefaults.standard
        guard let bundleID = Bundle.main.bundleIdentifier,
              defaults.persistentDomain(forName: bundleID)?["showHomeAssistantTab"] == nil,
              let savedAddress = defaults.string(forKey: "notchHAURL"),
              validServer(savedAddress) != nil else { return }
        Defaults[.showHomeAssistantTab] = true
    }

    init() {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=8
        config.timeoutIntervalForResource=12
        config.waitsForConnectivity = false
        config.httpShouldSetCookies = false
        config.urlCache = nil
        session=URLSession(configuration:config,delegate:HARejectRedirects(),delegateQueue:nil)
        savedServer=defaults.string(forKey:"notchHAURL") ?? ""
        savedFallbackServers = defaults.stringArray(forKey: "notchHAFallbackURLs") ?? []
        fallbackServers = savedFallbackServers
        favoriteIDs = Set((defaults.stringArray(forKey: Self.favoritesKey)
                           ?? defaults.stringArray(forKey: "notchHAEntities") ?? []).filter(HAHomeCatalog.validEntity))
        server=savedServer
        configured=Self.validServer(savedServer) != nil && readToken(savedServer) != nil
        if configured {status="Ready to discover your devices."}
    }
    nonisolated static func validServer(_ input:String)->String? {
        HomeAssistantEndpointPolicy.normalize(input)
    }
    private func keyQuery(_ host:String)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:Self.service,kSecAttrAccount as String:host]
    }
    private func readToken(_ host:String)->String? {
        var query=keyQuery(host);query[kSecReturnData as String]=true;query[kSecMatchLimit as String]=kSecMatchLimitOne
        var value:CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&value)==errSecSuccess,let data=value as? Data else{return nil}
        return String(data:data,encoding:.utf8)
    }
    func connect() async {
        guard !busy else { return }
        guard let endpoints = HomeAssistantEndpointPolicy.candidates(primary: server, fallbacks: fallbackServers),
              let address = endpoints.first else {
            status = "Enter distinct server URLs without /api or another path. Use HTTPS for public addresses."
            return
        }
        let entered=token.trimmingCharacters(in:.whitespacesAndNewlines)
        guard entered.utf8.count<=8192,!entered.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else {status="Invalid token.";return}
        guard let credential = entered.isEmpty ? (readToken(savedServer) ?? readToken(address)) : entered else {
            status = "Enter a long-lived access token from your Home Assistant profile."
            return
        }
        busy = true
        defer { busy = false }
        status = "Checking connection…"
        let reachable: String
        do {
            reachable = try await chooseReachableServer(endpoints, credential: credential)
            try Task.checkCancellation()
        } catch RequestFailure.unauthorized {
            status = "Home Assistant rejected this token. Create a new token on this server and try again."
            return
        } catch {
            status = "Couldn’t reach Home Assistant at any saved address. Check that the connection opens in your browser."
            return
        }
        if !entered.isEmpty || address != savedServer {
            let query=keyQuery(address),data=Data(credential.utf8)
            var result=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
            if result==errSecItemNotFound {var add=query;add[kSecValueData as String]=data;result=SecItemAdd(add as CFDictionary,nil)}
            guard result==errSecSuccess else {status="Could not save the credential in Keychain.";return}
        }
        if !savedServer.isEmpty && savedServer != address {SecItemDelete(keyQuery(savedServer) as CFDictionary)}
        token="";savedServer=address;server=address
        savedFallbackServers = Array(endpoints.dropFirst())
        fallbackServers = savedFallbackServers
        activeServer = reachable
        defaults.set(savedServer,forKey:"notchHAURL")
        defaults.set(savedFallbackServers, forKey: "notchHAFallbackURLs")
        configured = true
        entities = []
        roomNames = [:]
        lastDiscovery = nil
        do {
            try await discover(address: reachable, credential: credential)
        } catch {
            if !Task.isCancelled { status = "Connected. Refresh to retry device discovery." }
        }
    }
    func forget() {
        guard !busy else{return}
        if !savedServer.isEmpty {SecItemDelete(keyQuery(savedServer) as CFDictionary)}
        savedServer="";server="";token="";entities=[];configured=false
        favoriteIDs = []
        roomNames = [:]
        lastDiscovery = nil
        defaults.removeObject(forKey: Self.favoritesKey)
        savedFallbackServers = []
        fallbackServers = []
        activeServer = nil
        defaults.removeObject(forKey:"notchHAURL");defaults.removeObject(forKey:"notchHAEntities")
        defaults.removeObject(forKey: "notchHAFallbackURLs")
        status="Home Assistant disconnected."
    }

    private enum RequestFailure: Error { case configuration, response, unauthorized }

    private func chooseReachableServer(_ endpoints: [String], credential: String) async throws -> String {
        var rejectedCredential = false
        let selected = try await HomeAssistantEndpointPolicy.firstReachable(endpoints) { address in
            do {
                let data = try await request("/api/", address: address, credential: credential, timeout: 2.5)
                let reply = try JSONDecoder().decode(HealthReply.self, from: data)
                return reply.message == "API running."
            } catch RequestFailure.unauthorized {
                rejectedCredential = true
                return false
            } catch {
                try Task.checkCancellation()
                return false
            }
        }
        if let selected { return selected }
        throw rejectedCredential ? RequestFailure.unauthorized : RequestFailure.response
    }

    private struct HealthReply: Decodable { let message: String }

    private func connectionForOperation() async throws -> (address: String, credential: String) {
        guard let endpoints = HomeAssistantEndpointPolicy.candidates(primary: savedServer, fallbacks: savedFallbackServers),
              let credential = readToken(savedServer) else { throw RequestFailure.configuration }
        do {
            // Probe in configured order on every operation so Local wins
            // immediately when both routes answer again.
            let address = try await chooseReachableServer(endpoints, credential: credential)
            activeServer = address
            return (address, credential)
        } catch {
            activeServer = nil
            throw error
        }
    }

    private func request(_ path: String, address: String, credential: String,
                         body: [String: Any]? = nil, timeout: TimeInterval = 8,
                         maximumBytes: Int = 2_000_000) async throws -> Data {
        guard var components = URLComponents(string: address) else { throw RequestFailure.configuration }
        components.path=path
        guard let url=components.url else{throw RequestFailure.configuration}
        var request=URLRequest(url:url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
        if let body {
            request.httpMethod="POST";request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody=try JSONSerialization.data(withJSONObject:body)
        }
        let (data,response)=try await session.data(for:request)
        guard let http=response as? HTTPURLResponse else { throw RequestFailure.response }
        if http.statusCode == 401 || http.statusCode == 403 { throw RequestFailure.unauthorized }
        guard (200..<300).contains(http.statusCode),data.count <= maximumBytes else{throw RequestFailure.response}
        return data
    }
    private func loadEntity(_ id: String, address: String, credential: String) async throws -> HAEntity {
        let data=try await request("/api/states/"+id, address: address, credential: credential)
        let entity=try JSONDecoder().decode(HAEntity.self,from:data)
        guard entity.id==id else{throw RequestFailure.response}
        return entity
    }
    private func discover(address: String, credential: String) async throws {
        let data = try await request("/api/states", address: address, credential: credential,
                                     maximumBytes: 8_000_000)
        let decodeDevices = Task.detached(priority: .userInitiated) { try HAHomeCatalog.decodeDevices(data) }
        let roomData = try? await request("/api/template", address: address, credential: credential,
                                          body: ["template": HAHomeCatalog.areaTemplate], timeout: 4)
        let discovered = try await decodeDevices.value
        try Task.checkCancellation()
        let roomIndex = await Task.detached(priority: .userInitiated) {
            roomData.flatMap { try? HAHomeCatalog.decodeRooms($0, devices: discovered) }
        }.value
        try Task.checkCancellation()
        if entities != discovered { entities = discovered }
        if let roomIndex {
            if roomNames != roomIndex { roomNames = roomIndex }
        }
        else {
            let deviceIDs = Set(discovered.map(\.id))
            let retained = roomNames.filter { deviceIDs.contains($0.key) }
            if roomNames != retained { roomNames = retained }
        }
        lastDiscovery = .now
        status = discovered.isEmpty ? "No compatible devices were discovered." : "Devices are up to date."
    }

    func refresh(quiet: Bool = false) async {
        guard configured, !busy else { return }
        if quiet, let lastDiscovery, lastDiscovery.duration(to: .now) < .seconds(8) { return }
        busy = true
        defer { busy = false }
        if !quiet { status = "Refreshing…" }
        do {
            let route = try await connectionForOperation()
            try await discover(address: route.address, credential: route.credential)
        } catch {
            if !Task.isCancelled { status = "Couldn’t load devices. Refresh to try again." }
        }
    }

    func toggleFavorite(_ id: String) {
        guard entities.contains(where: { $0.id == id }) else { return }
        if !favoriteIDs.insert(id).inserted { favoriteIDs.remove(id) }
        defaults.set(favoriteIDs.sorted(), forKey: Self.favoritesKey)
    }

    private func send(_ entity: HAEntity, service: String, parameters: [String: Any] = [:]) async {
        guard configured, !busy, entity.isAvailable, WorkspaceAccess.privateToolsAllowed,
              HAHomeCatalog.validEntity(entity.id), entities.contains(where: { $0.id == entity.id }) else { return }
        busy = true
        defer { busy = false }
        do {
            let route = try await connectionForOperation()
            guard WorkspaceAccess.privateToolsAllowed else { return }
            var body = parameters
            body["entity_id"] = entity.id
            // Send once. A timeout is ambiguous, so failover must not replay it.
            _ = try await request("/api/services/" + entity.domain + "/" + service, address: route.address,
                                  credential: route.credential, body: body)
            if let fresh = try? await loadEntity(entity.id, address: route.address, credential: route.credential),
               let index = entities.firstIndex(where: { $0.id == entity.id }) { entities[index] = fresh }
            status = "Command accepted."
        } catch {
            status = "Couldn’t confirm the command. Refresh before trying again."
        }
    }

    func activate(_ entity: HAEntity) async {
        if entity.domain == "scene" {
            await send(entity, service: "turn_on")
        } else if entity.canToggle {
            await send(entity, service: entity.state == "on" ? "turn_off" : "turn_on")
        }
    }

    func changeTemperature(_ entity: HAEntity, increment: Bool) async {
        guard entity.domain == "climate",
              let value = entity.attributes.temperature,
              let minimum = entity.attributes.min_temp,
              let maximum = entity.attributes.max_temp,
              value.isFinite, minimum.isFinite, maximum.isFinite, minimum <= maximum else { return }
        let step = entity.attributes.target_temp_step ?? 1
        guard step.isFinite, step > 0, step <= 10 else { return }
        let target = min(maximum, max(minimum, value + (increment ? step : -step)))
        await send(entity, service: "set_temperature", parameters: ["temperature": target])
    }

    func setCover(_ entity: HAEntity, open: Bool) async {
        guard entity.domain == "cover" else { return }
        await send(entity, service: open ? "open_cover" : "close_cover")
    }

    func setLock(_ entity: HAEntity, locked: Bool) async {
        guard entity.domain == "lock" else { return }
        await send(entity, service: locked ? "lock" : "unlock")
    }

    func setMediaPlayback(_ entity: HAEntity, playing: Bool) async {
        guard entity.domain == "media_player" else { return }
        await send(entity, service: playing ? "media_play" : "media_pause")
    }
}

struct HomeAssistantSettingsView:View {
    private enum Connection: String, CaseIterable, Identifiable {
        case local = "Local"
        case cloud = "Nabu Casa"
        case tailscale = "Tailscale"

        var id: Self { self }

        var example: String {
            switch self {
            case .local: "http://homeassistant.local:8123"
            case .cloud: "https://your-home.ui.nabu.casa"
            case .tailscale: "http://100.64.0.10:8123"
            }
        }

        var steps: [String] {
            switch self {
            case .local:
                ["Connect your Mac to the same network as Home Assistant.",
                 "Open your Home Assistant address in a browser first, then copy the base URL. Use the port shown there."]
            case .cloud:
                ["In Home Assistant, open Settings → Home Assistant Link (or Cloud) and sign in to Nabu Casa there.",
                 "Turn on Remote access and copy the Remote address into a backup address below."]
            case .tailscale:
                ["Install Tailscale on your Mac and on the Home Assistant host, or use the Tailscale app for Home Assistant OS. Join the same tailnet.",
                 "Use the Home Assistant host’s Tailscale IP and the port Home Assistant listens on. If you use Tailscale Serve, use its HTTPS address instead.",
                 "Open that address from your Mac, then add it as a backup below. Keep Tailscale connected away from home."]
            }
        }

        var guide: (title: String, url: URL) {
            switch self {
            case .local:
                ("Home Assistant networking guide", URL(string: "https://www.home-assistant.io/docs/configuration/remote/")!)
            case .cloud:
                ("Nabu Casa remote access guide", URL(string: "https://support.nabucasa.com/hc/en-us/articles/26474279202973-Enabling-remote-access-to-Home-Assistant")!)
            case .tailscale:
                ("Tailscale Serve setup for Home Assistant", URL(string: "https://github.com/hassio-addons/app-tailscale/blob/main/tailscale/DOCS.md#option-share_homeassistant")!)
            }
        }
    }

    @ObservedObject private var model = NotchHomeAssistant.shared
    @Default(.showHomeAssistantTab) private var showTab
    @State private var connection: Connection = .local

    private var profileURL: URL? {
        guard let server = NotchHomeAssistant.validServer(model.server) else { return nil }
        return URL(string: server + "/profile/security")
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show Home Assistant in the notch", isOn: $showTab)
            }

            Section("Connection setup") {
                Picker("Connect using", selection: $connection) {
                    ForEach(Connection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                ForEach(Array(connection.steps.enumerated()), id: \.offset) { index, step in
                    LabeledContent("Step \(index + 1)") {
                        Text(step).multilineTextAlignment(.leading)
                    }
                }
                Link(connection.guide.title, destination: connection.guide.url)
                if connection == .tailscale {
                    Text("Private Serve works on Tailscale’s free Personal plan. It keeps access inside your tailnet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                TextField("Preferred address", text: $model.server,
                          prompt: Text(Connection.local.example))
                ForEach(model.fallbackServers.indices, id: \.self) { index in
                    LabeledContent("Backup \(index + 1)") {
                        TextField("Backup address", text: Binding(
                            get: { model.fallbackServers.indices.contains(index) ? model.fallbackServers[index] : "" },
                            set: { if model.fallbackServers.indices.contains(index) { model.fallbackServers[index] = $0 } }
                        ), prompt: Text(connection == .local ? Connection.tailscale.example : connection.example))
                            .labelsHidden()
                            .accessibilityLabel("Backup address \(index + 1)")
                        Button("Remove", systemImage: "minus.circle") {
                            if model.fallbackServers.indices.contains(index) { model.fallbackServers.remove(at: index) }
                        }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel("Remove backup address \(index + 1)")
                    }
                }
                Button("Add Backup Address", systemImage: "plus") { model.fallbackServers.append("") }
                    .disabled(model.fallbackServers.count >= HomeAssistantEndpointPolicy.maximumFallbacks)
                if let active = model.activeServer {
                    LabeledContent("Last Connected Address", value: active)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Server Addresses")
            } footer: {
                Text("Put your local address first, then add backups for the same Home Assistant server. Use HTTP only on a trusted local network or your tailnet. Public addresses require HTTPS.")
            }
            .disabled(model.busy)

            Section("Home Assistant account") {
                if let profileURL {
                    Link("Open Home Assistant Profile", destination: profileURL)
                }
                Text("Sign in on your Home Assistant server. Under Profile → Security → Long-lived access tokens, create a token named Notchscape and paste it here. Your Mac stores the token in Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
                SecureField("Long-lived access token", text: $model.token)
                    .disabled(model.busy)
                HStack {
                    Button(model.configured ? "Update Connection" : "Connect") {
                        Task { await model.connect() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || profileURL == nil)
                    if model.configured {
                        Button("Forget Server", role: .destructive) { model.forget() }
                            .disabled(model.busy)
                    }
                }
                Text(model.status)
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Device Discovery") {
                Text("After connecting, Notchscape finds devices and rooms automatically. Choose favorites from the Home Assistant tab.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Home Dashboard", systemImage: "house") {
                    HomeAssistantWindowController.shared.show()
                }
                if model.configured, !model.entities.isEmpty {
                    LabeledContent("Discovered devices", value: model.entities.count.formatted())
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            let host = URL(string: model.server)?.host?.lowercased() ?? ""
            if host.hasSuffix(".nabu.casa") { connection = .cloud }
            if host.hasSuffix(".ts.net") { connection = .tailscale }
        }
    }
}

@MainActor
final class HomeAssistantWindowController: NSWindowController {
    static let shared = HomeAssistantWindowController(window: nil)

    func show() {
        guard WorkspaceAccess.privateToolsAllowed else { return }
        if window == nil {
            let dashboard = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 790, height: 570),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            dashboard.title = "Home Dashboard"
            dashboard.minSize = NSSize(width: 640, height: 460)
            dashboard.sharingType = .none
            dashboard.isReleasedWhenClosed = false
            dashboard.contentView = NSHostingView(
                rootView: HomeAssistantWindowContent(model: .shared)
            )
            dashboard.center()
            window = dashboard
        }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct HomeAssistantNotchView: View {
    @ObservedObject private var model = NotchHomeAssistant.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("Home Assistant", systemImage: "house.and.flag.fill").font(.headline)
                Spacer()
                if model.configured {
                    Button {
                        HomeAssistantWindowController.shared.show()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .notchGlassButton(circular: true, brighter: true)
                    .help("Open Home Dashboard")
                    .accessibilityLabel("Open Home Dashboard")
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .notchGlassButton(circular: true, brighter: true)
                    .disabled(model.busy)
                    .help("Refresh devices")
                    .accessibilityLabel("Refresh devices")
                }
                Button {
                    SettingsWindowController.shared.showWindow(section: "HomeAssistant")
                } label: {
                    Image(systemName: "gearshape")
                }
                .notchGlassButton(circular: true, brighter: true)
                .help("Home Assistant settings")
                .accessibilityLabel("Home Assistant settings")
            }
            .padding(.horizontal, 10)
            Text(model.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                .padding(.horizontal, 10)
            if model.configured {
                HomeAssistantDashboardView(model: model)
            } else {
                Button("Set Up") {
                    SettingsWindowController.shared.showWindow(section: "HomeAssistant")
                }
                .notchGlassButton(brighter: true)
                .padding(.horizontal, 10)
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await model.refresh(quiet: true) }
    }
}
