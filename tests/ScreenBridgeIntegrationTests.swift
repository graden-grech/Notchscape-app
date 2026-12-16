import AppKit
import CryptoKit

final class FakeBridgeTransport: ScreenBridgeTransport {
    var onReady: (() -> Void)?
    var onMessage: (([String: Any]) -> Void)?
    var onClose: ((String) -> Void)?
    var connections = 0, disconnects = 0
    var lastConnection: (host: String, code: String)?
    var sent: [[String:Any]] = []
    func connect(host: String, code: String) {
        connections += 1
        lastConnection = (host, code)
    }
    func disconnect() { disconnects += 1 }
    func send(_ message: [String: Any]) { sent.append(message) }
}
final class FakeBridgeInput: ScreenBridgeInputRouting {
    var direction = ScreenBridgeControlDirection.both
    var side = SBSide.right
    var displayID: String?
    var displays: [SBDisplayInfo] = []
    var send: (([String: Any]) -> Void)?
    var status: ((String) -> Void)?
    var starts = 0, stops = 0, returns = 0
    var received:[[String:Any]]=[]
    var succeeds = true
    func refreshDisplays() {}
    func start() -> Bool { starts += 1; return succeeds }
    func stop() { stops += 1 }
    func returnLocal(notify: Bool, position: Double?) { returns += 1 }
    func receive(_ message: [String: Any]) { received.append(message) }
}

@main struct ScreenBridgeIntegrationTests {
    @MainActor static func testPhysicalMacTakeover() {
        let bounds=CGRect(x:0,y:0,width:1600,height:900)
        var sent:[[String:Any]]=[], posted:[CGEvent]=[], warped:[CGPoint]=[]
        var hideCount=0,showCount=0
        let bridge=SBInputBridge(warpCursor:{warped.append($0)},hideCursor:{hideCount+=1;return true},
            showCursor:{showCount+=1},postEvent:{posted.append($0)})
        bridge.displays=[SBDisplayInfo(id:"test",name:"Test display",bounds:bounds,primary:true)]
        bridge.displayID="test";bridge.dualPortal=true;bridge.connected=true
        bridge.send={sent.append($0)}
        func motion(_ point:CGPoint,_ dx:Int64,_ dy:Int64,_ type:CGEventType = .mouseMoved,_ flags:CGEventFlags = [])->Bool {
            let event=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.left)!
            event.setIntegerValueField(.eventSourceUserData,value:0)
            event.setIntegerValueField(.mouseEventDeltaX,value:dx);event.setIntegerValueField(.mouseEventDeltaY,value:dy)
            event.flags=flags
            return bridge.handle(type,event)
        }
        bridge.desktopViewerHasFocus = { true }
        bridge.receive(["type":"enter","position":0.5,"edge":"above"])
        precondition(!bridge.receiving && sent.last?["type"] as? String == "reject")
        precondition(!motion(CGPoint(x:800,y:1),0,-10) && !bridge.remote)
        bridge.desktopViewerHasFocus = nil
        sent.removeAll()
        bridge.receive(["type":"enter","position":0.5,"edge":"above"])
        bridge.receive(["type":"key","key":17,"down":true])
        precondition(bridge.receiving && !bridge.remote)
        Thread.sleep(forTimeInterval:0.14)
        precondition(!motion(CGPoint(x:800,y:400),0,-5) && bridge.receiving && sent.isEmpty,
            "Moving the physical Mac mouse inside its display must not steal the Windows keyboard")
        bridge.receive(["type":"button","button":0,"down":true])
        precondition(!motion(CGPoint(x:800,y:1),0,-5) && bridge.receiving,
            "A Windows mouse drag must not be interrupted")
        bridge.receive(["type":"button","button":0,"down":false])
        precondition(!motion(CGPoint(x:800,y:1),0,-5,.leftMouseDragged) && bridge.receiving,
            "An ordinary Mac drag must not cross the portal")
        let down=CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:CGPoint(x:800,y:400),mouseButton:.left)!
        down.setIntegerValueField(.eventSourceUserData,value:0)
        precondition(!bridge.handle(.leftMouseDown,down))
        precondition(!motion(CGPoint(x:800,y:1),0,-5) && bridge.receiving,"Physical mouse button held")
        let up=CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:CGPoint(x:800,y:400),mouseButton:.left)!
        up.setIntegerValueField(.eventSourceUserData,value:0)
        precondition(!bridge.handle(.leftMouseUp,up))
        precondition(motion(CGPoint(x:800,y:1),0,-5,.mouseMoved,.maskCommand),
            "Mac physical pointer could not take over an existing Windows keyboard session")
        precondition(bridge.remote && !bridge.receiving && hideCount==1)
        precondition(sent.count==1 && sent[0]["type"] as? String=="enter" && sent[0]["edge"] as? String=="above",
            "Takeover must send only enter, not a stale release or injected Windows modifier")
        precondition(posted.contains{($0.type == .flagsChanged || $0.type == .keyUp) && $0.getIntegerValueField(.keyboardEventKeycode)==55 && !$0.flags.contains(.maskCommand)},
            "The old Windows Command modifier must be released on the Mac")
        precondition(motion(CGPoint(x:800,y:1),5,2) && sent.last?["type"] as? String=="move")
        bridge.receive(["type":"return","position":0.5,"edge":"above"])
        precondition(!bridge.remote && !bridge.receiving && showCount==1)
        bridge.receive(["type":"enter","position":0.5,"edge":"right"])
        Thread.sleep(forTimeInterval:0.14)
        precondition(motion(CGPoint(x:1598,y:450),5,0) && bridge.remote && sent.last?["edge"] as? String=="right")
        bridge.receive(["type":"return","position":0.5,"edge":"right"])
        bridge.direction = .windowsToMac
        bridge.receive(["type":"enter","position":0.5,"edge":"above"])
        Thread.sleep(forTimeInterval:0.14)
        precondition(!motion(CGPoint(x:800,y:1),0,-5) && bridge.receiving && !bridge.remote,
            "Windows-to-Mac only mode must still block outbound crossings")
        bridge.returnLocal(notify:false)
        print("PASS: physical Mac takeover during Windows keyboard control, both dual portals, held-button safeguards, modifier release, and direction restrictions (no physical input injected)")
    }
    @MainActor static func testKeyboardFollowsPointer() {
        var sent:[[String:Any]]=[],posted:[CGEvent]=[]
        var visibility:[Bool]=[]
        let bridge=SBInputBridge(warpCursor:{_ in},hideCursor:{visibility.append(false);return true},
                                 showCursor:{visibility.append(true)},postEvent:{posted.append($0)})
        bridge.displays=[SBDisplayInfo(id:"test",name:"Test",bounds:CGRect(x:0,y:0,width:1600,height:900),primary:true)]
        bridge.displayID="test";bridge.dualPortal=true;bridge.connected=true;bridge.send={sent.append($0)}
        func mouse(_ type:CGEventType,_ x:Double,_ y:Double,_ dx:Int64=0,_ dy:Int64=0,_ marker:Int64=0)->Bool {
            let e=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:CGPoint(x:x,y:y),mouseButton:.left)!
            e.setIntegerValueField(.eventSourceUserData,value:marker)
            e.setIntegerValueField(.mouseEventDeltaX,value:dx);e.setIntegerValueField(.mouseEventDeltaY,value:dy)
            return bridge.handle(type,e)
        }
        func peerKey(){bridge.receive(["type":"key","key":65,"down":true]);bridge.receive(["type":"key","key":65,"down":false])}
        peerKey();precondition(posted.isEmpty,"No unsolicited keyboard capture")
        _=mouse(.mouseMoved,500,400,3,1,SBmarker)
        precondition(sent.isEmpty,"Synthetic pointer events must not claim focus")
        _=mouse(.leftMouseDown,500,400);_=mouse(.leftMouseUp,500,400)
        precondition(bridge.keyboardReceiving && sent.count==2 && sent.last?["mac"] as? Bool==true)
        precondition(sent.first?["owner"] as? String == "mac" && visibility.isEmpty)
        peerKey();precondition(posted.count==2 && posted[0].getIntegerValueField(.keyboardEventKeycode)==0)
        _=mouse(.mouseMoved,505,400,5,0)
        precondition(sent.count==2,"Do not flood ownership messages for each pointer movement")
        bridge.receive(["type":"keyboard-focus","mac":false])
        precondition(!bridge.keyboardReceiving);let count=posted.count;peerKey();precondition(posted.count==count)
        precondition(visibility.isEmpty,"Keyboard routing must never control cursor visibility")
        bridge.receive(["type":"cursor-owner","owner":"windows"])
        precondition(visibility == [false])
        _=mouse(.mouseMoved,510,400,5,0)
        precondition(bridge.keyboardReceiving && sent.count==4 && visibility == [false,true])
        precondition(mouse(.mouseMoved,800,1,0,-5) && bridge.remote && !bridge.keyboardReceiving)
        precondition(sent.last?["type"] as? String=="enter" && sent.last?["keyboardFollows"] as? Bool==true)
        peerKey();precondition(posted.count==count,"Do not inject Windows keys while Mac mouse is on Windows")
        bridge.receive(["type":"return","position":0.5,"edge":"above"])
        precondition(!bridge.remote && bridge.keyboardReceiving && sent.last?["type"] as? String=="enter")
        peerKey();precondition(posted.count==count+2,"Keyboard must follow return without any click")
        bridge.receive(["type":"keyboard-focus","mac":false])
        bridge.direction = .macToWindows
        _=mouse(.leftMouseDown,500,400);_=mouse(.leftMouseUp,500,400)
        precondition(!bridge.keyboardReceiving,"Mac-to-Windows only mode must not claim Windows keyboard")
        bridge.direction = .windowsToMac
        _=mouse(.leftMouseDown,500,400);_=mouse(.leftMouseUp,500,400)
        precondition(bridge.keyboardReceiving,"Windows-to-Mac mode permits keyboard-only focus")
        bridge.returnLocal(notify:true);precondition(!bridge.keyboardReceiving && sent.last?["type"] as? String=="release")
        print("PASS: keyboard follows physical Mac mouse movement/click, follows return, ignores injected motion, releases on Windows reclaim and respects input direction")
    }
    @MainActor static func testSmoothCrossing() {
        let r=CGRect(x:0,y:0,width:1600,height:900)
        for (edge,point) in [(SBSide.above,CGPoint(x:800,y:-14)),(.below,CGPoint(x:800,y:913)),(.left,CGPoint(x:-14,y:450)),(.right,CGPoint(x:1613,y:450))] {
            precondition(SBcrossingCarry(point,r,edge)==14)
            let edgePoint=SBpointOnEdge(0.5,r,edge)
            let arrival=SBarrivalPoint(edgePoint,r,edge,14)
            precondition(r.contains(arrival))
            precondition(abs(arrival.x-edgePoint.x)+abs(arrival.y-edgePoint.y)==14)
            precondition(SBarrivalPoint(edgePoint,r,edge,-5)==edgePoint)
            precondition(SBarrivalPoint(edgePoint,r,edge,.infinity)==edgePoint)
        }
        var events:[CGEvent]=[],warps:[CGPoint]=[]
        let bridge=SBInputBridge(warpCursor:{warps.append($0)},hideCursor:{true},showCursor:{},postEvent:{events.append($0)})
        bridge.displays=[SBDisplayInfo(id:"test",name:"Test",bounds:r,primary:true)]
        bridge.displayID="test";bridge.dualPortal=true;bridge.connected=true
        bridge.receive(["type":"enter","edge":"above","position":0.5,"carry":14.0])
        precondition(warps.last?.y==15)
        for _ in 0..<20 {bridge.receive(["type":"move","dx":2.0,"dy":3.0])}
        precondition(events.count==20 && events.last?.location.y==75 && events.last?.location.x==warps[0].x+40,
                     "Fast mouse frames must accumulate rather than sample a stale cursor")
        bridge.receive(["type":"button","button":0,"down":true])
        precondition(events.last?.location==events[events.count-2].location)
        bridge.receive(["type":"button","button":0,"down":false])
        bridge.returnLocal(notify:false)
        print("PASS: bounded edge momentum, rapid move accumulation and click-position consistency")
    }
    @MainActor static func testFastRoundTripRejectsStaleOwnership() {
        let bounds=CGRect(x:0,y:0,width:1600,height:900)
        var sent:[[String:Any]]=[],shows=0
        let bridge=SBInputBridge(warpCursor:{_ in},hideCursor:{true},showCursor:{shows+=1},postEvent:{_ in})
        bridge.displays=[SBDisplayInfo(id:"test",name:"Test",bounds:bounds,primary:true)]
        bridge.displayID="test";bridge.connected=true;bridge.send={sent.append($0)}
        func crossToWindows() {
            Thread.sleep(forTimeInterval:0.04)
            let event=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:CGPoint(x:1598,y:450),mouseButton:.left)!
            event.setIntegerValueField(.mouseEventDeltaX,value:5);event.setIntegerValueField(.mouseEventDeltaY,value:0)
            _=bridge.handle(.mouseMoved,event)
        }
        crossToWindows()
        guard let first=sent.last,first["type"] as? String=="enter",let firstSession=(first["sessionEpoch"] as? NSNumber)?.int64Value else { preconditionFailure("First portal crossing did not create a pointer session") }
        bridge.receive(["type":"return","ownerEpoch":1,"sessionEpoch":firstSession,"position":0.5,"edge":"right"])
        precondition(!bridge.remote && shows==1,"A matching peer return must restore local ownership")
        crossToWindows()
        guard let second=sent.last,second["type"] as? String=="enter",let secondSession=(second["sessionEpoch"] as? NSNumber)?.int64Value else { preconditionFailure("Immediate reverse crossing did not start a new pointer session") }
        precondition(firstSession != secondSession,"Each crossing must have a distinct session epoch")
        bridge.receive(["type":"release","ownerEpoch":2,"sessionEpoch":firstSession])
        precondition(bridge.remote && shows==1,"A delayed release from the previous session must not reveal the Mac cursor")
        bridge.receive(["type":"return","ownerEpoch":1,"sessionEpoch":secondSession,"position":0.5,"edge":"right"])
        precondition(bridge.remote,"A duplicate old owner epoch must not override the current session")
        bridge.returnLocal(notify:false)
        print("PASS: rapid round-trip ignores previous-session release and duplicate ownership epochs")
    }
    @MainActor static func testConnectOnLaunch() {
        let domain = "Notchscape.ScreenBridge.launch.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let address = "192.0.2.1"
        defaults.set(address, forKey: "screenBridgeHost")
        defaults.set(address, forKey: "screenBridgeTrustedHost")

        for (enabled, unlocked, permissions, keyExists, sameHost, competingApp) in [
            (true, true, true, true, true, false),
            (false, true, true, true, true, false),
            (true, false, true, true, true, false),
            (true, true, false, true, true, false),
            (true, true, true, false, true, false),
            (true, true, true, true, false, false),
            (true, true, true, true, true, true)
        ] {
            defaults.set(enabled, forKey: "screenBridgeConnectOnLaunch")
            defaults.set(sameHost ? address : "192.0.2.2", forKey: "screenBridgeHost")
            let transport = FakeBridgeTransport()
            let bridge = ScreenBridgeManager(link: transport, input: FakeBridgeInput(), defaults: defaults,
                isLocked: { !unlocked }, canCapture: { permissions }, otherClientRunning: { competingApp },
                trustedCredentialLookup: { keyExists && $0 == address ? "test-session-key" : nil })
            precondition(transport.connections == 0)
            bridge.connectAtLaunchIfEnabled()
            let expected = enabled && unlocked && permissions && keyExists && sameHost && !competingApp
            precondition(transport.connections == (expected ? 1 : 0))
            if expected {
                precondition(transport.lastConnection?.host == address)
                precondition(transport.lastConnection?.code == "trusted:test-session-key")
            }
            bridge.disconnect()
            bridge.connectAtLaunchIfEnabled()
            precondition(transport.connections == (expected ? 1 : 0))
        }
        print("PASS: launch connection requires explicit opt-in, trusted pairing, permissions and an unlocked session")
    }

    @MainActor static func main() {
        testConnectOnLaunch()
        let key = SymmetricKey(data: Data(repeating: 0x5A, count: 32))
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let record = try! SBVideoFrame.seal(bytes, sequence: 1, key: key)!
        let sequence = Data([0, 0, 0, 0, 0, 0, 0, 1])
        let nonce = try! AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + sequence)
        precondition(Array(record.prefix(4)) == [0, 0, 0, 28])
        precondition(record[4..<12].elementsEqual(sequence))
        let box = try! AES.GCM.SealedBox(nonce: nonce, ciphertext: record[12..<16], tag: record.suffix(16))
        let opened = try! AES.GCM.open(box, using: key, authenticating: sequence)
        precondition(opened == bytes)
        precondition((try? AES.GCM.open(box, using: key, authenticating: Data(repeating: 0, count: 8))) == nil)
        precondition((try? SBVideoFrame.seal(Data(repeating: 0, count: SBVideoFrame.maximumRecord), sequence: 2, key: key)) == nil)
        precondition((try? SBVideoFrame.seal(bytes, sequence: 0, key: key)) == nil)
        print("PASS: bounded authenticated video framing and tamper rejection")
        precondition(SBPresentationKeyboard.code(for: 17, translateControl: true) == 55)
        precondition(SBPresentationKeyboard.flags(for: [16, 17, 18], translateControl: true) == [.maskShift, .maskCommand, .maskAlternate])
        precondition(SBPresentationKeyboard.flags(for: [17, 91], translateControl: false) == [.maskControl, .maskCommand])
        precondition(SBPresentationKeyboard.flags(for: [], translateControl: true).isEmpty)
        precondition(SBWindowsModifierKeys([.maskCommand, .maskShift], translateControl: true) == [17, 16])
        precondition(SBWindowsModifierKeys([.maskCommand, .maskControl], translateControl: false) == [91, 17])
        print("PASS: presentation keyboard modifiers respect the Computer Connect shortcut mapping")
        var intent=SBEdgeIntent()
        precondition(!intent.allow(x:800,center:800,width:220,dx:0,dy:-10,time:1,open:false))
        precondition(!intent.allow(x:800,center:800,width:220,dx:15,dy:-2,time:1.01,open:false))
        precondition(intent.allow(x:300,center:800,width:220,dx:0,dy:-3,time:1.02,open:false))
        for i in 0..<2 {precondition(!intent.allow(x:800,center:800,width:220,dx:0,dy:-18,time:2+Double(i)*0.01,open:false))}
        precondition(intent.allow(x:800,center:800,width:220,dx:0,dy:-18,time:2.03,open:false))
        intent.recordCrossing(duration: 0.2)
        let penalty=intent.adjustment
        precondition(penalty>0)
        intent.recordCrossing(duration: 2)
        precondition(intent.adjustment<penalty && SBEdgeIntent(adjustment:.infinity).adjustment==0)
        print("PASS: notch approach protection and deliberate crossing override")
        var scroll=SBScrollAccumulator()
        precondition(scroll.convert(x:0,y:1,continuous:true).dy==4)
        precondition(scroll.convert(x:0,y:0.125,continuous:true).dy==0)
        precondition(scroll.convert(x:0,y:0.125,continuous:true).dy==1)
        precondition(scroll.convert(x:-1,y:1,continuous:false).dx == -120)
        precondition(scroll.convert(x:0,y:0,continuous:true).dy==0)
        print("PASS: high resolution wheel conversion, fractional accumulation and discrete detents")
        testSmoothCrossing()
        testFastRoundTripRejectsStaleOwnership()
        testKeyboardFollowsPointer()
        testPhysicalMacTakeover()
        for address in ["192.0.2.1", "example.local", "100.64.0.2", "::1"] {
            precondition(ScreenBridgeConnectionPolicy.validHost(address))
        }
        for address in ["", "https://example.com", "a/b", "a@b", "a b", "a\n", String(repeating: "a", count: 254)] {
            precondition(!ScreenBridgeConnectionPolicy.validHost(address))
        }
        for code in ["ABCDE-FGHJK", "abcde fghjk", "OIL23-45678"] { precondition(ScreenBridgeConnectionPolicy.validCode(code)) }
        for code in ["", "123456", "ABCDE-FGHIU", "ABCDE-FGHJKX"] { precondition(!ScreenBridgeConnectionPolicy.validCode(code)) }
        precondition(ScreenBridgeControlDirection.both.allowsMacToWindows && ScreenBridgeControlDirection.both.allowsWindowsToMac)
        precondition(ScreenBridgeControlDirection.macToWindows.allowsMacToWindows && !ScreenBridgeControlDirection.macToWindows.allowsWindowsToMac)
        precondition(!ScreenBridgeControlDirection.windowsToMac.allowsMacToWindows && ScreenBridgeControlDirection.windowsToMac.allowsWindowsToMac)
        var before: UInt32 = 0
        CGGetEventTapList(0, nil, &before)
        let bridge = ScreenBridgeManager()
        precondition(!bridge.connected && !bridge.connecting && bridge.code.isEmpty)
        bridge.host = ""; bridge.code = "ABCDE-FGHJK"; bridge.connect()
        precondition(!bridge.connected && !bridge.connecting)
        bridge.disconnect()
        precondition(!bridge.connected && !bridge.connecting && bridge.code.isEmpty && bridge.windowsDisplays.isEmpty)
        var after: UInt32 = 0
        CGGetEventTapList(0, nil, &after)
        precondition(after == before, "Opening or cancelling must never install an event tap")
        let domain = "Notchscape.ScreenBridge.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let transport = FakeBridgeTransport(), routing = FakeBridgeInput()
        var locked = false
        let simulated = ScreenBridgeManager(link: transport, input: routing, defaults: defaults,
            isLocked: { locked }, canCapture: { true }, otherClientRunning: { false })
        func connect() { simulated.host = "192.0.2.1"; simulated.code = "ABCDE-FGHJK"; simulated.connect() }
        connect(); precondition(simulated.connecting && transport.connections == 1 && routing.starts == 0)
        locked = true; transport.onReady?()
        precondition(!simulated.connecting && !simulated.connected && routing.starts == 0 && transport.disconnects == 1)
        locked = false; connect(); simulated.disconnect(); transport.onReady?()
        precondition(!simulated.connected && routing.starts == 0)
        connect(); transport.onReady?()
        precondition(simulated.connected && !simulated.connecting && routing.starts == 1 && simulated.code.isEmpty)
        precondition(transport.sent.contains { $0["type"] as? String == "features"
            && $0["presentation"] as? Bool == true && $0["presentationDesktop"] as? Bool == true })
        if !ScreenBridgeManager.sessionLocked {
            transport.onMessage?(["type": "features", "presentation": true])
            let first = UUID(), second = UUID(), group = UUID()
            func offer(_ id: UUID, index: Int, input: Bool = true) {
                transport.onMessage?(["type": "presentation-offer", "id": id.uuidString.lowercased(),
                    "mode": "desktop", "group": group.uuidString.lowercased(), "displayCount": 2,
                    "displayIndex": index, "name": "Test display", "width": 640, "height": 480,
                    "key": Data(repeating: 24, count: 32).base64EncodedString(), "input": input])
            }
            offer(first, index: 0)
            let incoming = simulated.presentation.visibleIncoming
            precondition(incoming.count == 1 && !simulated.presentation.canAccept(incoming[0]))
            offer(UUID(), index: 0)
            offer(UUID(), index: 2)
            offer(UUID(), index: 1, input: false)
            precondition(simulated.presentation.incoming.count == 1)
            offer(second, index: 1)
            precondition(simulated.presentation.visibleIncoming.count == 1 && simulated.presentation.canAccept(incoming[0]))
            simulated.presentation.closeViewer(first)
            precondition(simulated.presentation.incoming.isEmpty)
            precondition(transport.sent.filter { $0["type"] as? String == "presentation-close" }.count == 2)
            print("PASS: display offers group atomically, reject inconsistent peers and close together")
        }
        precondition(!simulated.clipboardSharing && !simulated.automaticReconnect && !simulated.shareMacBattery)
        precondition(transport.sent.contains { $0["type"] as? String == "features" && $0["clipboard"] as? Bool == false })
        let clipboardCount = NSPasteboard.general.changeCount
        transport.onMessage?(["type":"features","clipboard":true,"stats":true])
        transport.onMessage?(["type":"clipboard-text","text":"not authorized"])
        precondition(NSPasteboard.general.changeCount == clipboardCount)
        transport.onMessage?(["type":"computer-stats","cpu":42.0,"ram":61.0])
        precondition(simulated.windowsMetrics == "CPU 42% · RAM 61%")
        transport.onMessage?(["type":"computer-stats","cpu":101.0,"ram":61.0])
        precondition(simulated.windowsMetrics == "CPU 42% · RAM 61%")
        transport.onMessage?(["type":"features","clipboard":false,"stats":false])
        precondition(simulated.windowsMetrics.isEmpty)
        simulated.setClipboardSharing(true)
        precondition(defaults.bool(forKey:"screenBridgeClipboardSharing"))
        precondition(transport.sent.last?["clipboard"] as? Bool == true)
        simulated.setClipboardSharing(false)
        simulated.setAutomaticReconnect(true)
        precondition(defaults.bool(forKey:"screenBridgeAutomaticReconnect"))
        simulated.setAutomaticReconnect(false)
        simulated.setShareMacBattery(true)
        precondition(transport.sent.last?["battery"] as? Bool == true)
        simulated.setShareMacBattery(false)
        simulated.setTranslateControl(false)
        precondition(!simulated.translateControl && !defaults.bool(forKey:"screenBridgeTranslateControl"))
        simulated.setTranslateControl(true)
        print("PASS: feature consent, disabled clipboard protection, metrics validation, preference persistence and negotiated battery sharing")
        precondition(!simulated.fileSharing && simulated.showConnectionActivity)
        precondition(!ScreenBridgeManager.validFileName("../outside") && !ScreenBridgeManager.validFileName("a/b") && !ScreenBridgeManager.validFileName("a\\b"))
        precondition(ScreenBridgeManager.validFileName("report.pdf"))
        let sampleID=UUID().uuidString
        transport.onMessage?(["type":"features","files":true,"images":true,"clipboard":true])
        transport.onMessage?(["type":"file-start","id":sampleID,"name":"report.pdf","size":3])
        transport.onMessage?(["type":"file-end","id":sampleID])
        precondition(simulated.receivedFileName==nil)
        simulated.setFileSharing(true)
        transport.onMessage?(["type":"file-start","id":sampleID,"name":"../outside","size":3])
        transport.onMessage?(["type":"file-start","id":sampleID,"name":"oversize","size":2_000_001])
        transport.onMessage?(["type":"file-start","id":sampleID,"name":"report.pdf","size":3])
        transport.onMessage?(["type":"file-chunk","id":sampleID,"offset":1,"data":"YWJj"])
        transport.onMessage?(["type":"file-end","id":sampleID])
        precondition(simulated.receivedFileName==nil)
        transport.onMessage?(["type":"file-start","id":sampleID,"name":"report.pdf","size":3])
        transport.onMessage?(["type":"file-chunk","id":sampleID,"offset":0,"data":"YWJj"])
        transport.onMessage?(["type":"file-end","id":sampleID])
        precondition(simulated.receivedFileName=="report.pdf")
        simulated.discardReceivedFile();precondition(simulated.receivedFileName==nil)
        simulated.setFileSharing(false)
        precondition(!ScreenBridgeManager.validPNG(Data([1,2,3])))
        precondition(!ScreenBridgeManager.validPNG(Data(repeating:0,count:45001)))
        simulated.setShowConnectionActivity(false)
        precondition(!defaults.bool(forKey:"screenBridgeConnectionActivity"))
        print("PASS: file consent, unsafe name rejection, size and offset validation, receive/discard, image limits and indicator preference")
        precondition(!simulated.shareNowPlaying && !simulated.peerPower)
        let packet=ScreenBridgeManager.magicPacket("00:11:22:33:44:55")!
        precondition(packet.count==102 && packet.prefix(6)==Data(repeating:255,count:6))
        precondition(packet.dropFirst(6)==Data((0..<16).flatMap{_ in [UInt8(0),17,34,51,68,85]}))
        precondition(ScreenBridgeManager.magicPacket("FF:FF:FF:FF:FF:FF")==nil)
        precondition(ScreenBridgeManager.magicPacket("not a mac")==nil)
        simulated.requestPower(.restart, for: simulated.activeSessionID!)
        precondition(!transport.sent.contains{ $0["type"] as? String=="power-request" })
        transport.onMessage?(["type":"features","power":true,"stats":true])
        simulated.requestPower(.lock, for: simulated.activeSessionID!)
        let request=transport.sent.last!
        precondition(request["type"] as? String=="power-request" && request["action"] as? String=="lock")
        transport.onMessage?(["type":"power-result","id":request["id"]!,"accepted":false])
        precondition(simulated.powerStatus.contains("declined"))
        transport.onMessage?(["type":"computer-stats","cpu":32.0,"ram":60.0,"rx":125000.0,"tx":250000.0,"gpu":44.0])
        precondition(simulated.windowsNetwork.contains("1.0 Mbps") && simulated.windowsNetwork.contains("2.0 Mbps"))
        precondition(simulated.windowsGPU=="GPU 44%")
        simulated.setShareNowPlaying(true)
        precondition(transport.sent.last?["nowPlaying"] as? Bool == true)
        simulated.setShareNowPlaying(false)
        print("PASS: power opt-in, request correlation, wake packet, network/GPU validation and now-playing consent")
        precondition(!simulated.receiveWindowsAudio && !simulated.peerAudio)
        precondition(SBWindowsAudioPlayer.validFrame(Data(repeating:0,count:3840),rate:48000,channels:2))
        precondition(!SBWindowsAudioPlayer.validFrame(Data(repeating:0,count:3841),rate:48000,channels:2))
        precondition(!SBWindowsAudioPlayer.validFrame(Data(repeating:0,count:8193),rate:48000,channels:2))
        precondition(!SBWindowsAudioPlayer.validFrame(Data(repeating:0,count:3840),rate:48000,channels:8))
        precondition(!SBWindowsAudioPlayer.validFrame(Data(repeating:0,count:4),rate:999999,channels:2))
        simulated.setReceiveWindowsAudio(true)
        precondition(transport.sent.last?["audio"] as? Bool==true)
        simulated.setReceiveWindowsAudio(false)
        print("PASS: audio frame bounds and explicit opt-in")
        let returnsBeforeDirectionChange = routing.returns
        simulated.setDirection(.windowsToMac)
        precondition(simulated.connected && routing.direction == .windowsToMac && routing.returns == returnsBeforeDirectionChange + 1)
        precondition(defaults.string(forKey: "screenBridgeDirection") == "windowsToMac")
        let restored = ScreenBridgeManager(link: FakeBridgeTransport(), input: FakeBridgeInput(), defaults: defaults,
            isLocked: { false }, canCapture: { true }, otherClientRunning: { false })
        precondition(restored.direction == .windowsToMac && !restored.connected && !restored.connecting)
        locked = true; transport.onMessage?(["type": "move", "dx": 1, "dy": 1])
        precondition(!simulated.connected && routing.stops > 0)
        locked = false; routing.succeeds = false; connect(); transport.onReady?()
        precondition(!simulated.connected && !simulated.connecting)
        precondition(defaults.string(forKey: "code") == nil && defaults.string(forKey: "screenBridgeCode") == nil)
        print("PASS: validation, dormant setup, cancel, ready-after-lock, ready-after-cancel, reconnect, permission failure and locked-message cleanup; fake routing only")
        let workspaceDomain="Notchscape.ScreenBridge.workspace.tests."+UUID().uuidString
        let workspaceDefaults=UserDefaults(suiteName:workspaceDomain)!
        defer {workspaceDefaults.removePersistentDomain(forName:workspaceDomain)}
        let primary=FakeBridgeTransport(),secondary=FakeBridgeTransport(),workspaceInput=FakeBridgeInput()
        var workspaceLocked=false
        let workspace=ScreenBridgeManager(link:primary,input:workspaceInput,defaults:workspaceDefaults,
            makeStandbyTransport:{secondary},isLocked:{workspaceLocked},canCapture:{true},otherClientRunning:{false})
        workspace.host="192.0.2.50";workspace.code="ABCDE-FGHJK";workspace.connect();primary.onReady?()
        primary.onMessage?(["type":"features","workspace":true,"stats":true,"notifications":true])
        precondition(workspace.connectedPeers==["192.0.2.50"] && workspaceInput.starts==1)
        let notice:[String:Any]=["type":"windows-notification","id":"test-1","app":"Test app","title":"Example","body":"Example body"]
        primary.onMessage?(notice);precondition(workspace.notices.isEmpty)
        workspace.setNotificationsEnabled(true);primary.onMessage?(notice);primary.onMessage?(notice)
        precondition(workspace.notices.count==1)
        for i in 2...25 {
            primary.onMessage?(["type":"windows-notification","id":"test-\(i)","app":"Test","title":"Example","body":""])
        }
        precondition(workspace.notices.count==20)
        primary.onMessage?(["type":"computer-stats","cpu":40.0,"ram":60.0,"temperatures":[["Label":"CPU package","Celsius":42.0],["Label":"Invalid","Celsius":999.0]]])
        precondition(workspace.windowsTemperature=="CPU package 42°C")
        primary.onMessage?(["type":"computer-stats","cpu":40.0,"ram":60.0,"temperatures":[]])
        precondition(workspace.windowsTemperature=="No readable temperature sensors")
        workspace.additionalHost="192.0.2.51";workspace.additionalCode="ABCDE-FGHJK";workspace.addComputer()
        precondition(workspace.pendingPeers==["192.0.2.51"] && secondary.connections==1)
        secondary.onReady?()
        precondition(secondary.sent.contains{$0["type"] as? String=="input-active" && $0["active"] as? Bool==false})
        precondition(secondary.sent.contains{$0["type"] as? String=="features" && $0["notifications"] as? Bool==false})
        secondary.onMessage?(["type":"features","workspace":true,"notifications":true])
        precondition(workspace.connectedPeers==["192.0.2.50","192.0.2.51"] && workspace.pendingPeers.isEmpty)
        let count=workspaceInput.received.count
        secondary.onMessage?(["type":"enter"]);secondary.onMessage?(["type":"move","dx":1,"dy":1])
        precondition(secondary.sent.last?["type"] as? String=="reject" && workspaceInput.received.count==count)
        let originalSession = workspace.activeSessionID!
        workspace.activateComputer("192.0.2.51")
        precondition(workspace.host=="192.0.2.51" && workspace.connected && workspaceInput.starts==2 && workspace.notices.isEmpty)
        precondition(primary.sent.contains{$0["type"] as? String=="input-active" && $0["active"] as? Bool==false})
        precondition(secondary.sent.contains{$0["type"] as? String=="input-active" && $0["active"] as? Bool==true})
        primary.onMessage?(["type":"move","dx":5,"dy":5])
        precondition(workspaceInput.received.count==count)
        workspace.setFileSharing(true)
        secondary.onMessage?(["type":"features","workspace":true,"notifications":false,"notificationsStatus":"unsupported","power":true,"files":true])
        precondition(workspace.peerNotificationStatus == .unsupported && !workspace.peerNotifications)
        precondition(workspace.activeSessionID != originalSession)
        workspace.sendFile(URL(fileURLWithPath: "/tmp/stale-transfer.txt"), for: originalSession)
        workspace.requestPower(.restart, for: originalSession)
        precondition(workspace.transferStatus.isEmpty && workspace.powerStatus.isEmpty)
        precondition(!secondary.sent.contains { $0["type"] as? String == "power-request" || $0["type"] as? String == "file-start" })
        secondary.onMessage?(["type":"features","workspace":true,"notifications":true])
        precondition(workspace.peerNotificationStatus == .enabled)
        secondary.onMessage?(notice);precondition(workspace.notices.count==1)
        workspaceLocked=true;secondary.onMessage?(["type":"move","dx":1,"dy":1])
        precondition(!workspace.connected && workspace.connectedPeers.isEmpty && workspace.notices.isEmpty && primary.disconnects==1 && secondary.disconnects==1)
        print("PASS: four-PC workspace policy, standby isolation, active switch, lock cleanup, notification consent/deduplication/bounds and sensor validation (simulated peers)")
    }
}
