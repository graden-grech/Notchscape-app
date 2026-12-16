import SwiftUI
import Defaults

struct ScreenBridgeSettingsView: View {
    @ObservedObject private var bridge = ScreenBridgeManager.shared
    @Default(.showComputerConnectTab) private var showComputerConnectTab
    @State private var powerRequest: (action: ScreenBridgeManager.PowerAction, session: UUID, computer: String)?
    @State private var confirmingPower=false
    @State private var armingFileDrag=false
    var body: some View {
        Form {
            Section {
                Toggle("Show Computer Connect in the notch", isOn: $showComputerConnectTab)
                LabeledContent("Connection", value: bridge.connected ? "Connected" : bridge.connecting ? "Connecting…" : "Off")
                Text(bridge.status).foregroundStyle(.secondary).accessibilityLabel("Connection status: \(bridge.status)")
            } header: { Text("Computer Connect") } footer: {
                Text("Use one mouse and keyboard across your Mac and a Windows PC. Connect only to a computer you trust. Discovery does not authorize remote control.")
            }
            SBPresentationSettings(bridge: bridge, presentation: bridge.presentation)
            Section {
                TextField("Windows address", text: $bridge.host, prompt: Text("IP address or computer name"))
                    .textContentType(.none)
                    .disabled(bridge.connected || bridge.connecting)
                Button(bridge.scanning ? "Discovering…" : "Find Windows computers") { bridge.discover() }
                    .disabled(bridge.scanning || bridge.connected || bridge.connecting)
                ForEach(bridge.discovered, id: \.self) { address in
                    Button(address) { bridge.host = address }.disabled(bridge.connected || bridge.connecting)
                }
                if bridge.trusted { Button("Forget trusted computer", role: .destructive) { bridge.forgetTrust() } }
                SecureField("Pairing code", text: $bridge.code, prompt: Text("10 characters from Windows"))
                    .disabled(bridge.connected || bridge.connecting)
                    .onSubmit { bridge.connect() }
                HStack {
                    if bridge.connected || bridge.connecting {
                        Button(bridge.connecting ? "Cancel Connection" : "Disconnect") { bridge.disconnect() }
                    } else {
                        Button("Connect to Windows") { bridge.connect() }.buttonStyle(.borderedProminent)
                    }
                    if bridge.connected { Button("Return Control to Mac") { bridge.returnControl() } }
                }
            } header: { Text("Pair Your Computers") } footer: {
                Text("Open the Windows ScreenBridge companion and use its current address and code. Pair once with the code; a separate trusted credential is saved in Keychain. Leave the code blank when reconnecting to the same address. Clipboard sharing is optional and must be enabled on both computers.")
            }
            Section {
                ForEach(bridge.connectedPeers,id:\.self) { address in
                    HStack {
                        Label(address,systemImage:address==bridge.host ? "desktopcomputer" : "desktopcomputer.and.arrow.down").lineLimit(1)
                        Spacer()
                        if address==bridge.host {Text("Active").foregroundStyle(.green)}
                        else {Button("Switch"){bridge.activateComputer(address)};Button("Remove"){bridge.removeComputer(address)}}
                    }
                }
                ForEach(bridge.pendingPeers,id:\.self){address in
                    HStack{Text(address);Spacer();ProgressView().controlSize(.small);Button("Cancel"){bridge.removeComputer(address)}}
                }
                TextField("Additional Windows address",text:$bridge.additionalHost)
                SecureField("Pairing code (if needed)",text:$bridge.additionalCode)
                Button("Connect another PC"){bridge.addComputer()}.disabled(!bridge.connected || !bridge.peerWorkspace)
                if !bridge.workspaceStatus.isEmpty {Text(bridge.workspaceStatus).foregroundStyle(.secondary)}
            } header:{Text("Connected Computers")} footer:{
                Text("Keep up to four authenticated Windows PCs connected. Switch the active PC here; only the active PC shares input, files, clipboard and audio. All disconnect when the Mac locks or sleeps.")
            }
            Section {
                Toggle("Connect when Notchscape opens", isOn: Binding(
                    get: { bridge.connectOnLaunch }, set: bridge.setConnectOnLaunch))
                Toggle("Reconnect after network interruption",isOn:Binding(get:{bridge.automaticReconnect},set:bridge.setAutomaticReconnect))
                Toggle("Play Windows speaker audio on Mac",isOn:Binding(get:{bridge.receiveWindowsAudio},set:bridge.setReceiveWindowsAudio))
                if !bridge.audioStatus.isEmpty {Text(bridge.audioStatus).foregroundStyle(.secondary)}
                Toggle("Share Mac now playing with Windows",isOn:Binding(get:{bridge.shareNowPlaying},set:bridge.setShareNowPlaying))
                Toggle("Show Mac battery in Windows tray",isOn:Binding(get:{bridge.shareMacBattery},set:bridge.setShareMacBattery))
                Toggle("Share clipboard text and small PNG images",isOn:Binding(get:{bridge.clipboardSharing},set:bridge.setClipboardSharing))
                Toggle("Show connection activity beside the notch",isOn:Binding(get:{bridge.showConnectionActivity},set:bridge.setShowConnectionActivity))
                LabeledContent("Windows clipboard", value: bridge.peerClipboard ? "Enabled" : "Off")
            } header: { Text("Connection and Sharing") } footer: {
                Text("Launch connection uses your saved pairing and requires an unlocked Mac. Reconnection stops after a manual disconnect, lock or sleep. Clipboard sharing requires both computers to allow it and supports text up to 8 KB and PNG images up to 45 KB. Apps that do not mark their clipboard contents as sensitive may share them.")
            }
            Section {
                Toggle("Allow file transfers",isOn:Binding(get:{bridge.fileSharing},set:bridge.setFileSharing))
                Button("Send File…") { bridge.chooseFile() }
                    .disabled(!bridge.connected || !bridge.fileSharing || !bridge.peerFiles)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard bridge.connected,bridge.fileSharing,bridge.peerFiles,urls.count==1,urls[0].isFileURL else{return false}
                        bridge.sendFile(urls[0]);return true
                    }
                    .help("Choose a file or drop one here")
                Button("Prepare File for Edge Drag…"){bridge.chooseDragFile()}
                    .disabled(!bridge.connected || !bridge.fileSharing || !bridge.peerFiles)
                    .dropDestination(for:URL.self){urls,_ in
                        guard urls.count==1,urls[0].isFileURL,bridge.connected,bridge.fileSharing,bridge.peerFiles else{return false}
                        bridge.prepareFileDrag(urls[0]);return true
                    }
                if let name=bridge.preparedDragName {
                    HStack {
                        Label("Drag \(name) across screen",systemImage:"hand.draw")
                            .lineLimit(1).padding(9)
                            .background(.white.opacity(0.12),in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance:1).onChanged{_ in
                                if !armingFileDrag {armingFileDrag=true;bridge.armFileDrag()}
                            }.onEnded{_ in armingFileDrag=false})
                            .help("Hold this handle, move through the configured edge, then release on Windows.")
                        Button("Cancel"){bridge.cancelPreparedDrag()}
                    }
                }
                if let name=bridge.receivedFileName {
                    LabeledContent("Received file",value:name)
                    HStack {Button("Save…"){bridge.saveReceivedFile()};Button("Discard",role:.destructive){bridge.discardReceivedFile()}}
                }
                if !bridge.transferStatus.isEmpty {Text(bridge.transferStatus).foregroundStyle(.secondary)}
            } header: { Text("File Transfers") } footer: {
                Text("Both computers must allow file transfers. Files can be up to 2 MB. Save received files manually.")
            }
            if !bridge.windowsMetrics.isEmpty || !bridge.windowsNetwork.isEmpty
                || !bridge.windowsGPU.isEmpty || !bridge.windowsTemperature.isEmpty {
                Section("Windows Status") {
                    if !bridge.windowsMetrics.isEmpty { LabeledContent("Performance", value: bridge.windowsMetrics) }
                    if !bridge.windowsNetwork.isEmpty { LabeledContent("Network", value: bridge.windowsNetwork) }
                    if !bridge.windowsGPU.isEmpty { LabeledContent("GPU", value: bridge.windowsGPU) }
                    if !bridge.windowsTemperature.isEmpty { LabeledContent("Temperatures", value: bridge.windowsTemperature) }
                }
            }
            Section {
                Toggle("Mirror new Windows notifications",isOn:Binding(get:{bridge.notificationsEnabled},set:bridge.setNotificationsEnabled))
                LabeledContent("Windows permission", value: bridge.peerNotificationStatus.label)
                if !bridge.notices.isEmpty {
                    Button("Clear received notifications"){bridge.clearNotices()}
                    ForEach(bridge.notices){notice in
                        VStack(alignment:.leading,spacing:3){
                            Text(notice.app).font(.caption).foregroundStyle(.secondary)
                            Text(notice.title).font(.headline)
                            if !notice.body.isEmpty{Text(notice.body).font(.caption)}
                        }
                    }
                }
            } header:{Text("Windows Notifications")} footer:{
                Text("Enable on both computers. Only new notifications received during an active session are mirrored. Contents may be sensitive; the list is kept in memory and cleared on disconnect.")
            }
            Section {
                LabeledContent("Windows permission",value:bridge.peerPower ? "Enabled" : "Off")
                HStack {
                    ForEach(ScreenBridgeManager.PowerAction.allCases,id:\.self) { action in
                        Button(action.title) {
                            guard let session = bridge.activeSessionID else { return }
                            powerRequest = (action, session, bridge.host)
                            confirmingPower = true
                        }
                            .disabled(!bridge.connected || !bridge.peerPower)
                    }
                }
                TextField("Windows Ethernet MAC",text:$bridge.wakeMAC,prompt:Text("00:11:22:33:44:55"))
                TextField("Local broadcast IPv4",text:$bridge.wakeAddress,prompt:Text("192.168.1.255"))
                Button("Wake Windows") {bridge.wakeWindows()}
                if !bridge.powerStatus.isEmpty {Text(bridge.powerStatus).foregroundStyle(.secondary)}
            } header:{Text("Remote Power")} footer:{
                Text("Enable remote power on Windows first. Lock, sleep and restart require confirmation. Wake-on-LAN requires compatible hardware, firmware and network settings.")
            }
            Section {
                Toggle("Map Windows Ctrl to Mac Command",isOn:Binding(get:{bridge.translateControl},set:bridge.setTranslateControl))
                Picker("Control direction", selection: Binding(get: { bridge.direction }, set: bridge.setDirection)) {
                    Text("Both computers").tag(ScreenBridgeControlDirection.both)
                    Text("Mac controls Windows").tag(ScreenBridgeControlDirection.macToWindows)
                    Text("Windows controls Mac").tag(ScreenBridgeControlDirection.windowsToMac)
                }
            } header: { Text("Mouse & Keyboard") } footer: {
                Text("Both computers lets either mouse and keyboard cross to the other screen. Choose Windows controls Mac to use the PC’s mouse and keyboard on your Mac. This does not change the display arrangement. Windows must be connected and unlocked; the Mac must be unlocked too.")
            }
            Section {
                Toggle("Bottom-left half + left edge",isOn:Binding(get:{bridge.dualPortal},set:bridge.setDualPortal))
                Picker("Windows is", selection: Binding(get: { bridge.side }, set: bridge.setSide)) {
                    Text("Right of Mac").tag(SBSide.right)
                    Text("Left of Mac").tag(SBSide.left)
                    Text("Above Mac").tag(SBSide.above)
                    Text("Below Mac").tag(SBSide.below)
                }
                .disabled(bridge.dualPortal)
                Picker("Mac bridge display", selection: Binding(get: { bridge.macDisplay }, set: bridge.selectMac)) {
                    ForEach(bridge.macDisplays, id: \.id) { display in Text(display.name).tag(display.id) }
                }
                Picker("Windows bridge display", selection: Binding(get: { bridge.windowsDisplay }, set: bridge.selectWindows)) {
                    if bridge.windowsDisplays.isEmpty { Text("Connect to detect displays").tag("") }
                    ForEach(bridge.windowsDisplays, id: \.id) { display in Text(display.name).tag(display.id) }
                }.disabled(!bridge.connected || bridge.windowsDisplays.isEmpty)
            } header: { Text("Display Arrangement") } footer: {
                Text("Move through the selected display edge to switch computers. Control–Option–Escape returns control. Locking, sleeping, disconnecting or quitting stops sharing.")
            }
            Section {
                Button("Open Accessibility Settings…") { bridge.openPermissions("Privacy_Accessibility") }
                Button("Open Input Monitoring Settings…") { bridge.openPermissions("Privacy_ListenEvent") }
            } header: { Text("Mac Permissions") } footer: {
                Text("Notchscape needs Accessibility and Input Monitoring to share input. You control access in macOS Settings. Restart Notchscape after changing Input Monitoring. This feature does not unlock either computer.")
            }
            Section {
                Text("Windows companion testing is still in progress. A reported issue with control stopping when its window is minimized has not yet been verified as fixed.")
                    .foregroundStyle(.secondary)
            } header: { Text("Preview") }
        }
        .formStyle(.grouped)
        .confirmationDialog("Change Windows power state?",isPresented:$confirmingPower,titleVisibility:.visible,presenting:powerRequest) { request in
            Button(request.action.title + " Windows", role: .destructive) {
                bridge.requestPower(request.action, for: request.session)
            }
            Button("Cancel",role:.cancel){}
        } message: { request in
            Text("This will affect \(request.computer). Save your work on that computer first.")
        }
        .onAppear { bridge.discover() }
    }
}

// Compact controls share the existing authenticated connection; opening the tab
// does not discover, pair, request permissions or start an input session.
@MainActor
struct ComputerConnectNotchView: View {
    @ObservedObject private var bridge = ScreenBridgeManager.shared

    private var heading: String {
        bridge.connected ? "Connected" : bridge.connecting ? "Connecting…" : "Not connected"
    }
    private var statusColor: Color {
        bridge.connected ? .green : bridge.connecting ? .orange : .secondary
    }

    var body: some View {
        // The notch has a fixed 190-point expanded frame. A scroll container
        // keeps the header anchored even at larger custom hardware row heights.
        ScrollView(.vertical) {
            panelContent
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Computer Connect")
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.blue)
                    .frame(width: 34, height: 34)
                    .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Computer Connect").font(.headline)
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        Text(heading).font(.caption.weight(.medium))
                        if !bridge.host.isEmpty {
                            Text("· " + bridge.host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 4)
                Button { SettingsWindowController.shared.showWindow(section: "ScreenBridge") } label: {
                    Image(systemName: "gearshape").font(.system(size: 15, weight: .medium))
                }
                .notchGlassButton(circular: true, brighter: true)
                .help("Computer Connect settings")
                .accessibilityLabel("Computer Connect settings")
            }
            HStack(spacing: 8) {
                Label("Mac", systemImage: "laptopcomputer").frame(maxWidth: .infinity)
                Image(systemName: bridge.connected ? "arrow.left.arrow.right" : "link")
                    .foregroundStyle(bridge.connected ? .green : .secondary)
                Label("Windows", systemImage: "desktopcomputer").frame(maxWidth: .infinity)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            Text(bridge.windowsMetrics.isEmpty ? bridge.status : bridge.windowsMetrics + " · " + bridge.status)
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if bridge.sharingPresentation {
                Button("End Screen Sharing", systemImage: "rectangle.on.rectangle.slash") {
                    bridge.presentation.stopAll(notify: true)
                }
                .buttonStyle(.bordered)
            }
            if !bridge.notices.isEmpty {
                Button {SettingsWindowController.shared.showWindow(section:"ScreenBridge")} label:{Label("\(bridge.notices.count) Windows notifications",systemImage:"bell")}
                    .notchGlassButton(brighter:true)
            }
            NotchGlassControlGroup {
              HStack(spacing: 8) {
                if bridge.connected {
                    Button("Return control") { bridge.returnControl() }.notchGlassButton(brighter: true)
                    Button("Disconnect") { bridge.disconnect() }.notchGlassButton(brighter: true)
                    if bridge.fileSharing && bridge.peerFiles {
                        Button { bridge.chooseFile() } label: { Image(systemName:"paperclip") }
                            .notchGlassButton(circular: true, brighter: true)
                            .accessibilityLabel("Send file")
                            .help("Send file or drop a file here")
                            .dropDestination(for: URL.self) { urls,_ in
                                guard urls.count==1,urls[0].isFileURL else{return false}
                                bridge.sendFile(urls[0]);return true
                            }
                    }
                } else if bridge.connecting {
                    Button("Cancel") { bridge.disconnect() }.notchGlassButton(brighter: true)
                } else {
                    Button(bridge.trusted ? "Connect" : "Set Up") {
                        if bridge.trusted && !bridge.host.isEmpty && bridge.permissionsReady { bridge.connect() }
                        else { SettingsWindowController.shared.showWindow(section: "ScreenBridge") }
                    }.notchGlassButton(brighter: true)
                }
                Spacer(minLength: 0)
              }
            }
            .controlSize(.small)
            .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 10).padding(.bottom, 3)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
