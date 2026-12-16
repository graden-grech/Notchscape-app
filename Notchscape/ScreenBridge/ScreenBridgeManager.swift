import AppKit
import Combine
import Security
import Darwin
import IOKit.ps
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

protocol ScreenBridgeTransport: AnyObject {
    var onReady: (() -> Void)? { get set }
    var onMessage: (([String: Any]) -> Void)? { get set }
    var onClose: ((String) -> Void)? { get set }
    func connect(host: String, code: String)
    func disconnect()
    func send(_ message: [String: Any])
}
extension SBLink: ScreenBridgeTransport {}
protocol ScreenBridgeInputRouting: AnyObject {
    var direction: ScreenBridgeControlDirection { get set }
    var side: SBSide { get set }
    var displayID: String? { get set }
    var displays: [SBDisplayInfo] { get }
    var send: (([String: Any]) -> Void)? { get set }
    var status: ((String) -> Void)? { get set }
    func refreshDisplays()
    func start() -> Bool
    func stop()
    func returnLocal(notify: Bool, position: Double?)
    func receive(_ message: [String: Any])
}
extension SBInputBridge: ScreenBridgeInputRouting {}
extension ScreenBridgeInputRouting {
    func returnLocal(notify: Bool) { returnLocal(notify: notify, position: nil) }
}

/// Owns only an explicitly requested session. Opening Settings never captures input.
@MainActor
final class ScreenBridgeManager: ObservableObject {
    static let shared = ScreenBridgeManager()
    @Published private(set) var peerPresentation = false
    @Published private(set) var sharingPresentation = false
    lazy var presentation = SBPresentationManager(bridge: self)

    func setPresentationIndicator(_ active: Bool) {
        if sharingPresentation != active { sharingPresentation = active }
    }

    func sendPresentation(_ message: [String: Any]) {
        guard connected, peerPresentation, !isLocked() else { return }
        link.send(message)
    }
    @Published var host: String
    @Published var code = ""
    @Published private(set) var discovered: [String] = []
    @Published private(set) var scanning = false
    @Published private(set) var trusted = false
    private var trustHost: String { defaults.string(forKey: "screenBridgeTrustedHost") ?? "" }
    private func trustQuery(_ host: String) -> [String: Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"Notchscape.ScreenBridge.Trust", kSecAttrAccount as String:host]
    }
    private func savedKey(_ host: String) -> String? {
        if let trustedCredentialLookup { return trustedCredentialLookup(host) }
        var query = trustQuery(host)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count == 32 else { return nil }
        return data.base64EncodedString()
    }
    private func saveTrust(_ data:Data) {
        if storeTrust(data,for:host) {defaults.set(host,forKey:"screenBridgeTrustedHost");trusted=true}
    }
    @discardableResult private func storeTrust(_ data: Data,for address:String)->Bool {
        guard data.count == 32 else { return false }
        let query = trustQuery(address)
        let update = [kSecValueData as String:data]
        let result = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        var success = result == errSecSuccess
        if result == errSecItemNotFound {
            var add = query; add[kSecValueData as String] = data
            success = SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return success
    }
    func forgetTrust() {
        disconnect()
        SecItemDelete(trustQuery(trustHost) as CFDictionary)
        defaults.removeObject(forKey:"screenBridgeTrustedHost"); trusted = false
    }
    func discover() {
        guard !scanning else { return }
        scanning = true; discovered = []
        DispatchQueue.global(qos:.userInitiated).async {
            let results = SBDiscoverWindows()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.discovered = results; self.scanning = false
                if !self.connected && !self.connecting && results.count == 1 {
                    self.host = results[0]
                }
            }
        }
    }
    @Published private(set) var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var status = "Not connected"
    @Published private(set) var side: SBSide
    @Published private(set) var direction: ScreenBridgeControlDirection
    @Published private(set) var macDisplays: [SBDisplayInfo] = []
    @Published private(set) var windowsDisplays: [SBDisplayInfo] = []
    @Published private(set) var macDisplay: String = ""
    @Published private(set) var windowsDisplay: String = ""
    @Published private(set) var portalOffset: Double = 0.5
    @Published private(set) var dualPortal = false
    @Published private(set) var clipboardSharing = false
    @Published private(set) var fileSharing = false
    @Published private(set) var peerFiles = false
    struct MirroredNotice:Identifiable {
        let id:String,app:String,title:String,body:String
    }
    @Published private(set) var notificationsEnabled=false
    @Published private(set) var peerNotifications=false
    @Published private(set) var peerNotificationStatus: NotificationStatus = .disconnected
    enum NotificationStatus: String {
        case disconnected, unsupported, off, denied, enabled

        var label: String {
            switch self {
            case .disconnected: "Connect a PC"
            case .unsupported: "Unavailable in this Windows build"
            case .off: "Off on Windows"
            case .denied: "Access not granted"
            case .enabled: "Enabled"
            }
        }
    }
    @Published private(set) var notices:[MirroredNotice]=[]
    @Published private(set) var windowsTemperature=""
    @Published private(set) var peerPower = false
    @Published private(set) var receiveWindowsAudio = false
    @Published private(set) var peerAudio = false
    @Published private(set) var audioStatus = ""
    private let audioPlayer=SBWindowsAudioPlayer()
    @Published private(set) var shareNowPlaying = false
    @Published private(set) var powerStatus = ""
    @Published private(set) var windowsNetwork = ""
    @Published private(set) var windowsGPU = ""
    @Published var wakeAddress = "" { didSet { defaults.set(wakeAddress,forKey:"screenBridgeWakeAddress") } }
    @Published var wakeMAC = "" { didSet { defaults.set(wakeMAC,forKey:"screenBridgeWakeMAC") } }
    var nowPlayingProvider: (() -> (title:String,artist:String,playing:Bool))?
    private var lastTrack = ""
    private var pendingPower: String?
    private var powerRequestedAt = Date.distantPast
    enum PowerAction: String,CaseIterable {
        case lock,sleep,restart
        var title:String { rawValue.capitalized }
    }
    nonisolated static func magicPacket(_ mac:String) -> Data? {
        let hex=mac.replacingOccurrences(of:":",with:"").replacingOccurrences(of:"-",with:"")
        guard hex.utf8.count==12,hex.unicodeScalars.allSatisfy({ "0123456789abcdefABCDEF".unicodeScalars.contains($0) }) else{return nil}
        var bytes=Data()
        for offset in stride(from:0,to:12,by:2) {
            let start=hex.index(hex.startIndex,offsetBy:offset)
            guard let value=UInt8(hex[start..<hex.index(start,offsetBy:2)],radix:16) else{return nil}
            bytes.append(value)
        }
        guard bytes.first.map({ $0 & 1 == 0 })==true,bytes.contains(where:{$0 != 0}) else{return nil}
        return Data(repeating:255,count:6)+Data((0..<16).flatMap{_ in Array(bytes)})
    }
    @Published private(set) var peerImages = false
    @Published private(set) var transferStatus = ""
    @Published private(set) var receivedFileName: String?
    @Published private(set) var preparedDragName:String?
    private var preparedDragURL:URL?
    private var armedDragToken:UUID?
    private var armedDragGeneration:UUID?
    func prepareFileDrag(_ url:URL) {
        guard connected,fileSharing,peerFiles,url.isFileURL,Self.validFileName(url.lastPathComponent) else{return}
        guard let values=try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),values.isRegularFile==true,
              let size=values.fileSize,size<=Self.maxFileBytes else{transferStatus="Choose a regular file up to 2 MB.";return}
        preparedDragURL=url;preparedDragName=url.lastPathComponent
        transferStatus="Hold the drag handle, cross the connected edge, then release on the other screen."
    }
    func chooseDragFile() {
        chooseFile(prepareForDrag: true)
    }
    func armFileDrag() {
        guard connected,fileSharing,peerFiles,preparedDragURL != nil,let bridge=input as? SBInputBridge else{return}
        let token=UUID();armedDragToken=token;armedDragGeneration=sessionGeneration
        bridge.armFileDrag(token)
    }
    func cancelPreparedDrag() {
        preparedDragURL=nil;preparedDragName=nil;armedDragToken=nil;armedDragGeneration=nil
        (input as? SBInputBridge)?.cancelFileDrag()
    }
    private func completeFileDrag(_ token:UUID) {
        guard connected,fileSharing,peerFiles,token==armedDragToken,armedDragGeneration==sessionGeneration,
              let url=preparedDragURL else{return}
        cancelPreparedDrag();sendFile(url)
    }
    @Published private(set) var showConnectionActivity = true
    private var pendingFile: (id:String,name:String,size:Int,data:Data,updated:Date)?
    private var receivedFile: Data?
    private var fileSendTask: Task<Void,Never>?
    private var sessionGeneration = UUID()
    var activeSessionID: UUID? { connected ? sessionGeneration : nil }
    nonisolated static let maxFileBytes = 2_000_000
    nonisolated static let maxImageBytes = 45_000
    static func validFileName(_ name:String) -> Bool {
        !name.isEmpty && name.utf8.count<=180 && name != "." && name != ".." &&
        !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
        !name.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)})
    }
    @Published private(set) var translateControl = true
    @Published private(set) var shareMacBattery = false
    private var statsTick = 0
    @Published private(set) var automaticReconnect = false
    @Published private(set) var connectOnLaunch = false
    private var didAttemptLaunchConnection = false
    @Published private(set) var peerClipboard = false
    @Published private(set) var peerStats = false
    @Published private(set) var windowsMetrics: String = ""
    private var featureTimer: Timer?
    private var clipboardChange = NSPasteboard.general.changeCount
    private var clipboardBaseline = false
    private var reconnectAllowed = false
    private var retryAfter = Date.distantPast
    private var retryDelay: Double = 3
    private var link: ScreenBridgeTransport
    private let makeStandbyTransport:()->ScreenBridgeTransport
    private struct StandbyPeer {
        let transport: ScreenBridgeTransport
        var ready=false
        var capable=false
    }
    private var standby:[String:StandbyPeer]=[:]
    @Published private(set) var connectedPeers:[String]=[]
    @Published private(set) var pendingPeers:[String]=[]
    @Published private(set) var workspaceStatus=""
    @Published private(set) var peerWorkspace=false
    @Published var additionalHost=""
    @Published var additionalCode=""
    private func updatePeers() {
        connectedPeers=([connected ? host : nil].compactMap{$0}+standby.filter{$0.value.ready && $0.value.capable}.keys.sorted())
        pendingPeers=standby.filter{!$0.value.ready || !$0.value.capable}.keys.sorted()
    }
    func addComputer() {
        let address=additionalHost.trimmingCharacters(in:.whitespacesAndNewlines)
        guard connected,peerWorkspace,!isLocked(),ScreenBridgeConnectionPolicy.validHost(address),
              address.caseInsensitiveCompare(host) != .orderedSame,
              !standby.keys.contains(where:{$0.caseInsensitiveCompare(address) == .orderedSame}),standby.count<3 else {
            workspaceStatus="Connect a compatible PC first; choose a distinct address (up to four PCs).";return
        }
        let credential=additionalCode.isEmpty ? savedKey(address).map{"trusted:"+$0}:additionalCode
        guard let credential,credential.hasPrefix("trusted:") || ScreenBridgeConnectionPolicy.validCode(credential) else {
            workspaceStatus="Enter this computer's pairing code.";return
        }
        let transport=makeStandbyTransport()
        standby[address]=StandbyPeer(transport:transport)
        bindStandby(address,transport:transport)
        additionalCode="";workspaceStatus="Connecting another PC…";updatePeers()
        transport.connect(host:address,code:credential)
    }
    private func bindStandby(_ address:String,transport:ScreenBridgeTransport) {
        transport.onReady={ [weak self,weak transport] in
            guard let self,let transport,self.standby[address]?.transport === transport,!self.isLocked() else {transport?.disconnect();return}
            self.standby[address]?.ready=true
            transport.send(["type":"input-active","active":false])
            transport.send(["type":"features","clipboard":false,"files":false,"audio":false,"battery":false,"nowPlaying":false,"notifications":false])
            self.updatePeers()
        }
        transport.onMessage={ [weak self,weak transport] message in
            guard let self,let transport,self.standby[address]?.transport === transport,!self.isLocked() else{return}
            if message["type"] as? String=="features" {
                guard message["workspace"] as? Bool==true else{
                    self.removeComputer(address);self.workspaceStatus="That PC needs the latest ScreenBridge companion.";return
                }
                self.standby[address]?.capable=true;self.updatePeers();self.workspaceStatus="Additional PC connected in standby."
            } else if message["type"] as? String=="trusted-key",let encoded=message["key"] as? String,let data=Data(base64Encoded:encoded) {
                self.storeTrust(data,for:address)
            } else if message["type"] as? String=="enter" {
                transport.send(["type":"reject"])
            }
        }
        transport.onClose={ [weak self,weak transport] reason in
            guard let self,let transport,self.standby[address]?.transport === transport else{return}
            self.standby.removeValue(forKey:address);self.updatePeers();self.workspaceStatus="Additional PC disconnected."
        }
    }
    func removeComputer(_ address:String) {
        guard let peer=standby.removeValue(forKey:address) else{return}
        peer.transport.disconnect();updatePeers()
    }
    private func closeStandbys() {
        let peers=standby.values.map(\.transport);standby.removeAll()
        for peer in peers {peer.disconnect()}
        updatePeers()
    }
    func activateComputer(_ address:String) {
        guard connected,peerWorkspace,!isLocked(),let target=standby[address],target.ready,target.capable else{return}
        let previous=host,old=link
        input.returnLocal(notify:true)
        old.send(["type":"input-active","active":false])
        old.send(["type":"features","clipboard":false,"files":false,"audio":false,"battery":false,"nowPlaying":false,"notifications":false])
        standby.removeValue(forKey:address)
        standby[previous]=StandbyPeer(transport:old,ready:true,capable:true)
        bindStandby(previous,transport:old)
        finish("Switching computers…")
        link=target.transport;host=address;defaults.set(address,forKey:"screenBridgeHost")
        if savedKey(address) != nil {defaults.set(address,forKey:"screenBridgeTrustedHost");trusted=true} else {trusted=false}
        bindActiveTransport()
        connecting=true
        link.onReady?()
        workspaceStatus="Switched active computer.";updatePeers()
    }
    private let input: ScreenBridgeInputRouting
    private let defaults: UserDefaults
    private let isLocked: () -> Bool
    private let canCapture: () -> Bool
    private let otherClientRunning: () -> Bool
    private let trustedCredentialLookup: ((String) -> String?)?
    private var screenObserver: NSObjectProtocol?
    private var sleepObservers: [NSObjectProtocol] = []

    init(link: ScreenBridgeTransport? = nil, input: ScreenBridgeInputRouting? = nil,
         defaults: UserDefaults = .standard,
         makeStandbyTransport: @escaping ()->ScreenBridgeTransport = { SBLink() },
         isLocked: @escaping () -> Bool = { ScreenBridgeManager.sessionLocked },
         canCapture: @escaping () -> Bool = { AXIsProcessTrusted() && CGPreflightListenEventAccess() },
         otherClientRunning: @escaping () -> Bool = {
            NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.graden.screenbridge" || $0.bundleURL?.lastPathComponent == "ScreenBridge.app" }
         }, trustedCredentialLookup: ((String) -> String?)? = nil) {
        self.link = link ?? SBLink()
        self.input = input ?? SBInputBridge(associateCursor: { CGAssociateMouseAndMouseCursorPosition(boolean_t($0 ? 1 : 0)) == .success },
                                           edgeDefaults: defaults, parkingFallback: { point in
            MainActor.assumeIsolated {
                if let point { SBCursorParkingPanel.shared.conceal(at: point) }
                else { SBCursorParkingPanel.shared.reveal() }
            }
        }, backgroundCursorControl: SBBackgroundCursorControl())
        self.defaults = defaults; self.isLocked = isLocked; self.canCapture = canCapture;self.makeStandbyTransport=makeStandbyTransport
        self.otherClientRunning = otherClientRunning
        self.trustedCredentialLookup = trustedCredentialLookup
        host = defaults.string(forKey: "screenBridgeHost") ?? ""
        side = SBSide(rawValue: defaults.string(forKey: "screenBridgeSide") ?? "") ?? .right
        direction = ScreenBridgeControlDirection(rawValue: defaults.string(forKey: "screenBridgeDirection") ?? "") ?? .both
        portalOffset = defaults.object(forKey:"screenBridgePortalOffset") == nil ? 0.5 : max(0,min(1,defaults.double(forKey:"screenBridgePortalOffset")))
        dualPortal=defaults.bool(forKey:"screenBridgeDualPortal")
        clipboardSharing=defaults.bool(forKey:"screenBridgeClipboardSharing")
        fileSharing=defaults.bool(forKey:"screenBridgeFileSharing")
        shareNowPlaying=defaults.bool(forKey:"screenBridgeShareNowPlaying")
        receiveWindowsAudio=defaults.bool(forKey:"screenBridgeReceiveAudio")
        notificationsEnabled=defaults.bool(forKey:"screenBridgeNotifications")
        wakeMAC=defaults.string(forKey:"screenBridgeWakeMAC") ?? ""
        wakeAddress=defaults.string(forKey:"screenBridgeWakeAddress") ?? ""
        showConnectionActivity=defaults.object(forKey:"screenBridgeConnectionActivity") as? Bool ?? true
        translateControl=defaults.object(forKey:"screenBridgeTranslateControl") as? Bool ?? true
        shareMacBattery=defaults.bool(forKey:"screenBridgeShareBattery")
        (self.input as? SBInputBridge)?.translateControl=translateControl
        automaticReconnect=defaults.bool(forKey:"screenBridgeAutomaticReconnect")
        connectOnLaunch = defaults.bool(forKey: "screenBridgeConnectOnLaunch")
        self.input.direction = direction
        self.input.side = side
        macDisplay = defaults.string(forKey: "screenBridgeMacDisplay") ?? ""
        windowsDisplay = defaults.string(forKey: "screenBridgeWindowsDisplay") ?? ""
        refreshDisplays()
        trusted = !trustHost.isEmpty && savedKey(trustHost) != nil
        self.input.send = { [weak self] in self?.link.send($0) }
        self.input.status = { [weak self] in self?.status = $0 }
        (self.input as? SBInputBridge)?.fileDropped = { [weak self] token in self?.completeFileDrag(token) }
        (self.input as? SBInputBridge)?.desktopViewerHasFocus = { [weak self] in
            self?.presentation.desktopViewerHasFocus == true
        }
        (self.input as? SBInputBridge)?.onEmergencyRelease = { [weak self] in self?.presentation.stopAll(notify: true) }
        (self.input as? SBInputBridge)?.onPresentationDragStart = { [weak self] in self?.presentation.beginWindowDrag(at: $0) }
        (self.input as? SBInputBridge)?.onPresentationDragEnd = { [weak self] in self?.presentation.endWindowDrag() }
        (self.input as? SBInputBridge)?.onPresentationPortalCrossing = { [weak self] in self?.presentation.crossWindowDrag() }
        bindActiveTransport()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.input.returnLocal(notify: true); self.refreshDisplays()
                if self.connected {
                    self.link.send(["type": "displays", "displays": self.macDisplays.map(\.message)])
                    self.syncLayout()
                }
            }
        }
        // No network or clipboard access from this timer until explicitly opted in.
        featureTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.featureTick() }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            sleepObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.disconnect("Session ended. Connect again when you’re ready.") }
            })
        }
    }

    private func bindActiveTransport() {
        let transport=link
        transport.onReady = { [weak self,weak transport] in
            guard let self,let transport,self.link === transport,self.connecting else { return }
            guard !self.isLocked() else { self.disconnect("Mac locked. Remote control stopped."); return }
            guard self.input.start() else {
                self.disconnect("Allow Accessibility and Input Monitoring for Notchscape, then try again.")
                return
            }
            self.connected = true; self.connecting = false; self.code = ""
            self.status = "Connected · controlling this Mac"
            self.retryDelay=3
            self.reconnectAllowed=self.automaticReconnect
            self.clipboardChange=NSPasteboard.general.changeCount
            self.link.send(["type":"input-active","active":true])
            self.sendFeatures()
            self.refreshDisplays()
            self.link.send(["type": "displays", "displays": self.macDisplays.map(\.message)])
            self.updatePeers()
        }
        transport.onClose = { [weak self,weak transport] message in
            guard let self,let transport,self.link === transport else { return }
            if message.localizedCaseInsensitiveContains("authentication") || message.localizedCaseInsensitiveContains("pairing") { self.reconnectAllowed=false }
            self.retryAfter=Date().addingTimeInterval(self.retryDelay)
            self.retryDelay=min(60,self.retryDelay*2)
            self.finish(message);self.closeStandbys()
        }
        transport.onMessage = { [weak self,weak transport] message in
            guard let self,let transport,self.link === transport else{return};self.receive(message)
        }
    }

    nonisolated static var sessionLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool == true
    }
    var permissionsReady: Bool { canCapture() }

    func connect() {
        guard !connected, !connecting else { return }
        guard !isLocked() else { status = "Unlock this Mac before connecting."; return }
        let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ScreenBridgeConnectionPolicy.validHost(address) else {
            status = "Enter the Windows computer’s address without a URL or port."; return
        }
        let credential = code.isEmpty ? savedKey(address).map { "trusted:" + $0 } : code
        guard let credential, credential.hasPrefix("trusted:") || ScreenBridgeConnectionPolicy.validCode(credential) else { status = "Enter the 10-character code shown on Windows."; return }
        guard permissionsReady else { status = "Allow Accessibility and Input Monitoring for Notchscape before connecting."; return }
        // A separate standalone client must not capture the same hardware twice.
        guard !otherClientRunning() else {
            status = "Quit the separate ScreenBridge app before connecting here."; return
        }
        host = address; defaults.set(address, forKey: "screenBridgeHost")
        connecting = true; status = "Connecting…"
        link.connect(host: address, code: credential)
        code = ""
    }
    func disconnect(_ reason: String = "Not connected") {
        reconnectAllowed=false
        finish(reason); closeStandbys(); link.disconnect()
    }
    private func finish(_ reason: String) {
        presentation.stopAll()
        peerPresentation = false
        cancelPreparedDrag();audioPlayer.stop();peerAudio=false;audioStatus="";notices=[];peerNotifications=false;windowsTemperature=""
        peerNotificationStatus = .disconnected
        input.stop(); connected = false; connecting = false; code = ""
        windowsDisplays = []; status = reason
        peerWorkspace=false; peerClipboard=false; peerStats=false; peerImages=false; peerFiles=false; peerPower=false; windowsMetrics=""; windowsNetwork=""; windowsGPU=""; clipboardBaseline=false;lastTrack="";pendingPower=nil
        sessionGeneration=UUID(); fileSendTask?.cancel(); fileSendTask=nil; pendingFile=nil
        receivedFile=nil; receivedFileName=nil; transferStatus=""
    }
    func setTranslateControl(_ enabled: Bool) {
        input.returnLocal(notify:true)
        translateControl=enabled; defaults.set(enabled,forKey:"screenBridgeTranslateControl")
        (input as? SBInputBridge)?.translateControl=enabled
    }
    func setShareMacBattery(_ enabled: Bool) {
        shareMacBattery=enabled; defaults.set(enabled,forKey:"screenBridgeShareBattery")
        sendFeatures()
    }
    private func macBatteryPercent() -> Int? {
        guard let info=IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list=IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            if let data=IOPSGetPowerSourceDescription(info,source)?.takeUnretainedValue() as? [String:Any],
               data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
               let current=data[kIOPSCurrentCapacityKey] as? Int,
               let maximum=data[kIOPSMaxCapacityKey] as? Int,maximum>0 {
                return max(0,min(100,Int((Double(current)*100/Double(maximum)).rounded())))
            }
        }
        return nil
    }
    func setNotificationsEnabled(_ enabled:Bool) {
        notificationsEnabled=enabled;defaults.set(enabled,forKey:"screenBridgeNotifications")
        if !enabled{notices=[]}
        sendFeatures()
    }
    func clearNotices(){notices=[]}
    func setReceiveWindowsAudio(_ enabled:Bool) {
        receiveWindowsAudio=enabled;defaults.set(enabled,forKey:"screenBridgeReceiveAudio")
        if !enabled {audioPlayer.stop();audioStatus=""}
        else {audioStatus=peerAudio ? "Waiting for Windows audio…" : "Enable audio sharing in Windows first."}
        sendFeatures()
    }
    func setShareNowPlaying(_ enabled:Bool) {
        shareNowPlaying=enabled; defaults.set(enabled,forKey:"screenBridgeShareNowPlaying")
        lastTrack="";sendFeatures()
    }
    func requestPower(_ action: PowerAction, for session: UUID) {
        guard activeSessionID == session,peerPower,!isLocked(),pendingPower==nil else{return}
        input.returnLocal(notify:true)
        let id=UUID().uuidString
        pendingPower=id;powerRequestedAt=Date();powerStatus="Requested Windows \(action.rawValue)."
        reconnectAllowed=false
        link.send(["type":"power-request","id":id,"action":action.rawValue])
    }
    func wakeWindows() {
        guard !isLocked(),let packet=Self.magicPacket(wakeMAC) else {powerStatus="Enter a valid Windows Ethernet MAC address.";return}
        var destination=sockaddr_in()
        destination.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);destination.sin_family=sa_family_t(AF_INET)
        destination.sin_port=UInt16(9).bigEndian
        let address=wakeAddress.trimmingCharacters(in:.whitespacesAndNewlines)
        guard inet_pton(AF_INET,address,&destination.sin_addr)==1 else {powerStatus="Enter the local subnet broadcast IPv4 address.";return}
        let ip=UInt32(bigEndian:destination.sin_addr.s_addr)
        // Only explicit private IPv4 destinations, not public addresses or multicast.
        guard ip == 0xffffffff || ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 else {powerStatus="Use a local private-network broadcast address.";return}
        let fd=socket(AF_INET,SOCK_DGRAM,IPPROTO_UDP)
        guard fd>=0 else{powerStatus="Could not open wake socket.";return}
        defer{close(fd)}
        var yes:Int32=1
        guard setsockopt(fd,SOL_SOCKET,SO_BROADCAST,&yes,socklen_t(MemoryLayout<Int32>.size))==0 else{powerStatus="Could not enable local broadcast.";return}
        let sent=packet.withUnsafeBytes { bytes in
            withUnsafePointer(to:&destination) { ptr in
                ptr.withMemoryRebound(to:sockaddr.self,capacity:1) { addr in
                    sendto(fd,bytes.baseAddress,bytes.count,0,addr,socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        powerStatus=sent==packet.count ? "Wake packet sent. Windows must support Wake-on-LAN." : "Could not send wake packet."
    }
    func setShowConnectionActivity(_ enabled:Bool) {
        showConnectionActivity=enabled; defaults.set(enabled,forKey:"screenBridgeConnectionActivity")
    }
    func setFileSharing(_ enabled:Bool) {
        fileSharing=enabled; defaults.set(enabled,forKey:"screenBridgeFileSharing")
        if !enabled {
            cancelPreparedDrag();fileSendTask?.cancel();fileSendTask=nil;pendingFile=nil;receivedFile=nil;receivedFileName=nil
        }
        sendFeatures()
    }
    func chooseFile(prepareForDrag: Bool = false) {
        guard let session = activeSessionID,fileSharing,peerFiles else { return }
        let panel=NSOpenPanel();panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.begin { [weak self] result in
            guard let self, self.activeSessionID == session, result == .OK, let url = panel.url else { return }
            if prepareForDrag {
                self.prepareFileDrag(url)
            } else {
                self.sendFile(url, for: session)
            }
        }
    }
    func sendFile(_ url:URL) {
        guard let session = activeSessionID else { return }
        sendFile(url, for: session)
    }

    func sendFile(_ url: URL, for session: UUID) {
        guard activeSessionID == session,fileSharing,peerFiles,fileSendTask==nil,url.isFileURL,
              Self.validFileName(url.lastPathComponent) else { return }
        let id=UUID().uuidString,generation=session
        let name=url.lastPathComponent
        transferStatus="Preparing file…"
        fileSendTask=Task { [weak self] in
            let bytes=await Task.detached(priority:.utility) { () -> Data? in
                guard let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
                      values.isRegularFile==true,let size=values.fileSize,size<=Self.maxFileBytes,
                      let handle=try? FileHandle(forReadingFrom:url) else{return nil}
                defer { try? handle.close() }
                return try? handle.read(upToCount:Self.maxFileBytes+1) ?? Data()
            }.value
            guard let self,self.sessionGeneration==generation,!Task.isCancelled else{return}
            defer {self.fileSendTask=nil}
            guard let bytes,bytes.count<=Self.maxFileBytes else {self.transferStatus="Choose a regular file up to 2 MB.";return}
            self.link.send(["type":"file-start","id":id,"name":name,"size":bytes.count])
            for offset in stride(from:0,to:bytes.count,by:24000) {
                guard !Task.isCancelled,self.connected,self.fileSharing,self.peerFiles,self.sessionGeneration==generation else{return}
                self.link.send(["type":"file-chunk","id":id,"offset":offset,"data":bytes.subdata(in:offset..<min(offset+24000,bytes.count)).base64EncodedString()])
                try? await Task.sleep(for:.milliseconds(35))
            }
            guard !Task.isCancelled,self.connected,self.sessionGeneration==generation else{return}
            self.link.send(["type":"file-end","id":id]);self.transferStatus="Transfer sent. Save the file on Windows."
        }
    }
    func discardReceivedFile() { receivedFile=nil;receivedFileName=nil;transferStatus="File discarded." }
    func saveReceivedFile() {
        guard let name=receivedFileName,let bytes=receivedFile else{return}
        let panel=NSSavePanel();panel.nameFieldStringValue=name
        let generation=sessionGeneration
        panel.begin { [weak self] result in
            guard let self,self.sessionGeneration==generation,self.fileSharing,result == .OK,let url=panel.url else{return}
            do {try bytes.write(to:url,options:.atomic);self.receivedFile=nil;self.receivedFileName=nil;self.transferStatus="File saved."}
            catch {self.transferStatus="Could not save file."}
        }
    }
    private func receiveFileMessage(_ message:[String:Any],_ type:String) {
        guard fileSharing,peerFiles,let id=message["id"] as? String,UUID(uuidString:id) != nil else{return}
        if type=="file-start" {
            guard pendingFile==nil,receivedFile==nil,let name=message["name"] as? String,Self.validFileName(name),
                  let size=message["size"] as? Int,(0...Self.maxFileBytes).contains(size) else{return}
            pendingFile=(id,name,size,Data(),Date());transferStatus="Receiving file…"
        } else if type=="file-chunk" {
            guard var file=pendingFile,file.id==id,let offset=message["offset"] as? Int,offset==file.data.count,
                  let encoded=message["data"] as? String,encoded.utf8.count<=32000,
                  let chunk=Data(base64Encoded:encoded),chunk.count>0,chunk.count<=24000,
                  file.data.count+chunk.count<=file.size else{return}
            file.data.append(chunk);file.updated=Date();pendingFile=file
        } else if type=="file-end",let file=pendingFile,file.id==id {
            pendingFile=nil
            guard file.data.count==file.size else {transferStatus="Incomplete file discarded.";return}
            receivedFile=file.data;receivedFileName=file.name;transferStatus="File received. Choose Save or Discard."
        }
    }
    func setClipboardSharing(_ enabled: Bool) {
        clipboardSharing=enabled; defaults.set(enabled,forKey:"screenBridgeClipboardSharing")
        clipboardChange=NSPasteboard.general.changeCount
        clipboardBaseline=false
        sendFeatures()
    }
    func setAutomaticReconnect(_ enabled: Bool) {
        automaticReconnect=enabled; defaults.set(enabled,forKey:"screenBridgeAutomaticReconnect")
        reconnectAllowed=enabled && (connected || connecting)
    }

    func setConnectOnLaunch(_ enabled: Bool) {
        connectOnLaunch = enabled
        defaults.set(enabled, forKey: "screenBridgeConnectOnLaunch")
    }

    func connectAtLaunchIfEnabled() {
        guard !didAttemptLaunchConnection else { return }
        didAttemptLaunchConnection = true
        guard connectOnLaunch, code.isEmpty, !host.isEmpty, host == trustHost,
              savedKey(host) != nil, !isLocked(), permissionsReady, !otherClientRunning() else { return }
        reconnectAllowed = automaticReconnect
        connect()
    }
    private func sendFeatures() {
        guard connected else { return }
        link.send(["type":"features","clipboard":clipboardSharing,"battery":shareMacBattery,"images":clipboardSharing,"files":fileSharing,"nowPlaying":shareNowPlaying,"audio":receiveWindowsAudio,"notifications":notificationsEnabled,"presentation":true,"presentationDesktop":true])
    }
    private func featureTick() {
        presentation.validateSources()
        if !connected {
            guard reconnectAllowed, automaticReconnect, !connecting, code.isEmpty, !isLocked(), Date()>=retryAfter,
                  host==trustHost, savedKey(host) != nil, permissionsReady, !otherClientRunning() else { return }
            retryAfter=Date().addingTimeInterval(retryDelay)
            connect()
            return
        }
        guard !isLocked() else { disconnect("Mac locked. Remote control stopped."); return }
        if let file=pendingFile,Date().timeIntervalSince(file.updated)>15 {pendingFile=nil;transferStatus="Incomplete file discarded."}
        if pendingPower != nil,Date().timeIntervalSince(powerRequestedAt)>15 {pendingPower=nil;powerStatus="No power response received."}
        if shareNowPlaying,let track=nowPlayingProvider?() {
            let title=String(track.title.prefix(100)),artist=String(track.artist.prefix(100))
            let signature=title+"|"+artist+"|"+String(track.playing)
            if signature != lastTrack {
                lastTrack=signature;link.send(["type":"mac-now-playing","title":title,"artist":artist,"playing":track.playing])
            }
        }
        statsTick=(statsTick+1)%5
        if statsTick==0 && shareMacBattery,let percent=macBatteryPercent() { link.send(["type":"mac-battery","percent":percent]) }
        guard clipboardSharing && peerClipboard else { clipboardBaseline=false; return }
        let board=NSPasteboard.general
        if !clipboardBaseline { clipboardChange=board.changeCount; clipboardBaseline=true; return }
        guard clipboardChange != board.changeCount else { return }
        clipboardChange=board.changeCount
        let types=board.types ?? []
        // Respect password-manager and transient pasteboard hints; never send files.
        let excluded=["org.nspasteboard.ConcealedType","org.nspasteboard.TransientType","org.nspasteboard.AutoGeneratedType","com.agilebits.onepassword"]
        guard !types.contains(where:{ type in excluded.contains(where:{type.rawValue.localizedCaseInsensitiveContains($0)}) }),
              !types.contains(.fileURL) else{return}
        if peerImages,let png=Self.clipboardPNG(board),Self.validPNG(png) {
            link.send(["type":"clipboard-image","data":png.base64EncodedString()])
        } else if let value=board.string(forType:.string),!value.isEmpty,value.utf8.count<=8_000 {
            link.send(["type":"clipboard-text","text":value])
        }
    }
    private static func clipboardPNG(_ board:NSPasteboard)->Data? {
        if let png=board.data(forType:.png),png.count<=maxImageBytes{return png}
        guard let tiff=board.data(forType:.tiff),tiff.count<=2_000_000,
              let source=CGImageSourceCreateWithData(tiff as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              (1...2048).contains(w),(1...2048).contains(h),
              let image=CGImageSourceCreateImageAtIndex(source,0,nil) else{return nil}
        let data=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else{return nil}
        CGImageDestinationAddImage(dest,image,nil)
        guard CGImageDestinationFinalize(dest),data.length<=maxImageBytes else{return nil}
        return data as Data
    }
    static func validPNG(_ data:Data) -> Bool {
        guard data.count>=24,data.count<=maxImageBytes,data.prefix(8)==Data([137,80,78,71,13,10,26,10]),
              let image=CGImageSourceCreateWithData(data as CFData,nil),
              let properties=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let width=properties[kCGImagePropertyPixelWidth] as? Int,
              let height=properties[kCGImagePropertyPixelHeight] as? Int,
              (1...2048).contains(width),(1...2048).contains(height) else{return false}
        return CGImageSourceCreateImageAtIndex(image,0,nil) != nil
    }
    func returnControl() { input.returnLocal(notify: true) }
    func updateNotchProtection(width:Double,open:Bool) {
        guard let bridge=input as? SBInputBridge else{return}
        bridge.notchProtectionEnabled=true;bridge.notchWidth=max(100,min(1600,width));bridge.notchOpen=open
    }

    func setDirection(_ value: ScreenBridgeControlDirection) {
        guard direction != value else { return }
        // Release remote keys/buttons before changing which handoffs are allowed.
        // The authenticated socket and physical display layout stay unchanged.
        input.returnLocal(notify: true)
        input.direction = value; direction = value
        defaults.set(value.rawValue, forKey: "screenBridgeDirection")
    }
    func setDualPortal(_ value:Bool) {
        input.returnLocal(notify:true); dualPortal=value
        if value { side = .above; input.side = .above; portalOffset=0.25 }
        defaults.set(dualPortal,forKey:"screenBridgeDualPortal")
        defaults.set(side.rawValue,forKey:"screenBridgeSide")
        refreshDisplays(); syncLayout()
    }
    func setSide(_ value: SBSide) {
        dualPortal=false; defaults.set(false,forKey:"screenBridgeDualPortal")
        input.returnLocal(notify: true); portalOffset = 0.5; side = value; input.side = value
        defaults.set(value.rawValue, forKey: "screenBridgeSide")
        refreshDisplays(); syncLayout()
    }
    func selectMac(_ id: String) {
        guard macDisplays.contains(where: { $0.id == id }) else { return }
        input.returnLocal(notify: true); portalOffset = 0.5; macDisplay = id; input.displayID = id
        defaults.set(id, forKey: "screenBridgeMacDisplay"); syncLayout()
    }
    func selectWindows(_ id: String) {
        guard windowsDisplays.contains(where: { $0.id == id }) else { return }
        input.returnLocal(notify: true); portalOffset = 0.5; windowsDisplay = id
        defaults.set(id, forKey: "screenBridgeWindowsDisplay"); syncLayout()
    }
    private func refreshDisplays() {
        input.refreshDisplays(); macDisplays = input.displays
        if !macDisplays.contains(where: { $0.id == macDisplay }) { macDisplay = macDisplays.first?.id ?? "" }
        if !windowsDisplays.contains(where: { $0.id == windowsDisplay }) { windowsDisplay = windowsDisplays.first?.id ?? "" }
        input.displayID = macDisplay
        updatePortal()
    }
    private func updatePortal() {
        guard let bridge = input as? SBInputBridge else { return }
        bridge.dualPortal=dualPortal
        if dualPortal { bridge.portalStart=0; bridge.portalEnd=1; return }
        guard let win=windowsDisplays.first(where:{$0.id==windowsDisplay}),
              let mac=macDisplays.first(where:{$0.id==macDisplay}) else {
            bridge.portalStart=0; bridge.portalEnd=1; return
        }
        let horizontal = side == .above || side == .below
        let ratio=max(0.01,min(100,(horizontal ? mac.bounds.width : mac.bounds.height)/max(1,horizontal ? win.bounds.width : win.bounds.height)))
        let left=max(-ratio+min(0.1,ratio/2),min(1-min(0.1,ratio/2),portalOffset-ratio/2))
        bridge.portalStart=(max(0,left)-left)/ratio
        bridge.portalEnd=(min(1,left+ratio)-left)/ratio
    }
    private func syncLayout() {
        guard connected else { return }
        input.returnLocal(notify: true)
        updatePortal(); defaults.set(portalOffset,forKey:"screenBridgePortalOffset")
        link.send(["type": "layout", "side": side.rawValue, "macDisplay": macDisplay, "windowsDisplay": windowsDisplay, "offset":portalOffset,"dualPortal":dualPortal])
    }
    private func receive(_ message: [String: Any]) {
        guard connected, !isLocked() else {
            if connected { disconnect("Mac locked. Remote control stopped.") }; return
        }
        if let type = message["type"] as? String, type.hasPrefix("presentation-") {
            presentation.receive(message, type: type)
            return
        }
        if message["type"] as? String == "features" {
            peerPresentation = message["presentation"] as? Bool == true
            if !peerPresentation { presentation.stopAll() }
            peerClipboard=message["clipboard"] as? Bool == true
            peerImages=message["images"] as? Bool == true
            peerFiles=message["files"] as? Bool == true
            if !peerFiles {cancelPreparedDrag();fileSendTask?.cancel();fileSendTask=nil;pendingFile=nil;receivedFile=nil;receivedFileName=nil}
            peerStats=message["stats"] as? Bool == true
            peerPower=message["power"] as? Bool == true
            peerWorkspace=message["workspace"] as? Bool == true
            peerNotifications=message["notifications"] as? Bool == true
            let status = (message["notificationsStatus"] as? String).flatMap(NotificationStatus.init(rawValue:))
            if peerNotifications {
                peerNotificationStatus = .enabled
            } else if let status, [.unsupported, .denied].contains(status) {
                peerNotificationStatus = status
            } else {
                peerNotificationStatus = .off
            }
            if !peerNotifications {notices=[]}
            peerAudio=message["audio"] as? Bool == true
            if !peerAudio {audioPlayer.stop();audioStatus=receiveWindowsAudio ? "Windows audio sharing is off." : ""}
            if !peerStats { windowsMetrics="";windowsNetwork="";windowsGPU="";windowsTemperature="" }
            clipboardBaseline=false
        } else if message["type"] as? String == "windows-notification" {
            guard notificationsEnabled,peerNotifications,let id=message["id"] as? String,id.utf8.count<=80,!id.isEmpty,
                  !notices.contains(where:{$0.id==id}),let app=message["app"] as? String,app.utf8.count<=512,
                  let title=message["title"] as? String,title.utf8.count<=1200,
                  let body=message["body"] as? String,body.utf8.count<=2400 else{return}
            notices.insert(MirroredNotice(id:id,app:app,title:title,body:body),at:0)
            if notices.count>20 {notices.removeLast(notices.count-20)}
        } else if message["type"] as? String == "audio-state" {
            guard receiveWindowsAudio,peerAudio else{return}
            if message["active"] as? Bool == true {audioStatus="Windows audio streaming"}
            else {audioPlayer.stop();audioStatus="Windows audio stopped or unavailable."}
        } else if message["type"] as? String == "audio-frame" {
            guard receiveWindowsAudio,peerAudio,let rate=message["rate"] as? Int,let channels=message["channels"] as? Int,
                  let encoded=message["data"] as? String,encoded.utf8.count<=22000,
                  let bytes=Data(base64Encoded:encoded),SBWindowsAudioPlayer.validFrame(bytes,rate:rate,channels:channels) else{return}
            audioPlayer.play(bytes,rate:rate,channels:channels)
        } else if message["type"] as? String == "power-result" {
            guard let id=message["id"] as? String,id==pendingPower,
                  let accepted=message["accepted"] as? Bool else{return}
            pendingPower=nil;powerStatus=accepted ? "Windows accepted the request." : "Windows declined or could not perform the request."
            return
        } else if let type=message["type"] as? String,["file-start","file-chunk","file-end"].contains(type) {
            receiveFileMessage(message,type)
        } else if message["type"] as? String == "clipboard-image" {
            guard clipboardSharing,peerClipboard,peerImages,let encoded=message["data"] as? String,
                  encoded.utf8.count<=60000,let data=Data(base64Encoded:encoded),Self.validPNG(data) else{return}
            let board=NSPasteboard.general;board.clearContents();board.setData(data,forType:.png)
            clipboardChange=board.changeCount;clipboardBaseline=true
        } else if message["type"] as? String == "clipboard-text" {
            guard clipboardSharing,peerClipboard,let value=message["text"] as? String,!value.isEmpty,value.utf8.count<=8_000 else { return }
            let board=NSPasteboard.general
            board.clearContents(); board.setString(value,forType:.string)
            clipboardChange=board.changeCount; clipboardBaseline=true
        } else if message["type"] as? String == "computer-stats" {
            guard peerStats,let cpu=message["cpu"] as? Double,let ram=message["ram"] as? Double,
                  cpu.isFinite,ram.isFinite,(0...100).contains(cpu),(0...100).contains(ram) else { return }
            windowsMetrics="CPU \(Int(cpu.rounded()))% · RAM \(Int(ram.rounded()))%"
            if let rx=message["rx"] as? Double,let tx=message["tx"] as? Double,rx.isFinite,tx.isFinite,(0...1e12).contains(rx),(0...1e12).contains(tx) {
                windowsNetwork=String(format:"↓ %.1f Mbps · ↑ %.1f Mbps",rx*8/1e6,tx*8/1e6)
            } else {windowsNetwork=""}
            if let gpu=message["gpu"] as? Double,gpu.isFinite,(0...100).contains(gpu) {
                windowsGPU="GPU \(Int(gpu.rounded()))%"
            } else {windowsGPU=""}
            if let values=message["temperatures"] as? [[String:Any]],values.count<=8 {
                let labels=values.compactMap{item -> String? in
                    guard let label=item["Label"] as? String,label.utf8.count<=100,
                          let c=item["Celsius"] as? Double,c.isFinite,(-20...150).contains(c) else{return nil}
                    return "\(label) \(Int(c.rounded()))°C"
                }
                windowsTemperature=labels.isEmpty ? "No readable temperature sensors" : labels.joined(separator:" · ")
            } else {windowsTemperature=""}
        } else if message["type"] as? String == "trusted-key", let key = message["key"] as? String, let data = Data(base64Encoded:key) {
            saveTrust(data)
        } else if message["type"] as? String == "displays", let values = message["displays"] as? [[String: Any]], values.count <= 32 {
            windowsDisplays = values.compactMap(SBDisplayInfo.init); refreshDisplays()
        } else if message["type"] as? String == "layout", let value = message["side"] as? String, let side = SBSide(rawValue: value) {
            input.returnLocal(notify: false); self.side = side; input.side = side
            if let id = message["macDisplay"] as? String { macDisplay = id }
            if let id = message["windowsDisplay"] as? String { windowsDisplay = id }
            if let dual=message["dualPortal"] as? Bool { dualPortal=dual; defaults.set(dual,forKey:"screenBridgeDualPortal") }
            if let offset=message["offset"] as? Double, offset.isFinite { portalOffset=max(0,min(1,offset)) }
            defaults.set(portalOffset,forKey:"screenBridgePortalOffset")
            defaults.set(side.rawValue,forKey:"screenBridgeSide")
            defaults.set(macDisplay,forKey:"screenBridgeMacDisplay")
            defaults.set(windowsDisplay,forKey:"screenBridgeWindowsDisplay")
            refreshDisplays()
        } else { input.receive(message) }
    }
    func openPermissions(_ pane: String) {
        guard ["Privacy_Accessibility", "Privacy_ListenEvent"].contains(pane),
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

// Discovery returns addresses only; the encrypted challenge still authenticates the selected peer.
private func SBDiscoverWindows() -> [String] {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { return [] }
    defer { close(fd) }
    var yes: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
    var timeout = timeval(tv_sec: 0, tv_usec: 250000)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var target = sockaddr_in()
    target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    target.sin_family = sa_family_t(AF_INET)
    target.sin_port = UInt16(24873).bigEndian
    target.sin_addr.s_addr = INADDR_BROADCAST
    let payload = Array("ScreenBridge-discover-v1".utf8)
    var found = Set<String>()
    for _ in 0..<5 {
        _ = withUnsafePointer(to:&target) { ptr in ptr.withMemoryRebound(to:sockaddr.self, capacity:1) { addr in
            payload.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, 0, addr, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }}
        var bytes = [UInt8](repeating:0,count:256)
        var sender = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to:&sender) { ptr in ptr.withMemoryRebound(to:sockaddr.self,capacity:1) { addr in
            bytes.withUnsafeMutableBytes { recvfrom(fd,$0.baseAddress,$0.count,0,addr,&len) }
        }}
        if count > 0, String(decoding:bytes.prefix(count),as:UTF8.self).hasPrefix("ScreenBridge-v1|") {
            var ip = [CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
            if inet_ntop(AF_INET,&sender.sin_addr,&ip,socklen_t(INET_ADDRSTRLEN)) != nil {
                found.insert(String(cString:ip))
            }
        }
    }
    return found.sorted()
}
