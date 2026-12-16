// Integrated from the user-owned ScreenBridge project; see companions/ScreenBridge/PROVENANCE.md.
import Cocoa
import CoreGraphics

let SBmarker: Int64 = 0x53425247
// Windows position relative to Mac, shared by both apps.
enum SBSide: String, CaseIterable { case right,left,above,below
    var opposite: SBSide { switch self { case .right:return .left; case .left:return .right; case .above:return .below; case .below:return .above } }
}
let SBkeyMap: [Int:Int] = [0:65,1:83,2:68,3:70,4:72,5:71,6:90,7:88,8:67,9:86,11:66,12:81,13:87,14:69,15:82,16:89,17:84,18:49,19:50,20:51,21:52,22:54,23:53,24:187,25:57,26:55,27:189,28:56,29:48,30:221,31:79,32:85,33:219,34:73,35:80,36:13,37:76,38:74,39:222,40:75,41:186,42:220,43:188,44:191,45:78,46:77,47:190,48:9,49:32,50:192,51:8,53:27,65:110,67:106,69:107,71:144,75:111,76:13,78:109,81:187,82:96,83:97,84:98,85:99,86:100,87:101,88:102,89:103,91:104,92:105,96:116,97:117,98:118,99:114,100:119,101:120,103:122,105:124,106:127,107:125,109:121,111:123,113:126,64:128,79:129,80:130,90:131,114:45,115:36,116:33,117:46,118:115,119:35,120:113,121:34,122:112,123:37,124:39,125:40,126:38]
func SBWindowsModifierKeys(_ flags: CGEventFlags, translateControl: Bool) -> Set<Int> {
    var keys = Set<Int>()
    if flags.contains(.maskShift) { keys.insert(16) }
    if flags.contains(.maskControl) { keys.insert(17) }
    if flags.contains(.maskAlternate) { keys.insert(18) }
    if flags.contains(.maskCommand) { keys.insert(translateControl ? 17 : 91) }
    return keys
}

func SBdesktopBounds() -> CGRect {
    var displays = [CGDirectDisplayID](repeating:0,count:32); var count:UInt32 = 0
    CGGetActiveDisplayList(32,&displays,&count)
    return displays.prefix(Int(count)).map { CGDisplayBounds($0) }.reduce(CGRect.null) { $0.union($1) }
}
struct SBDisplayInfo {
    let id:String, name:String, bounds:CGRect, primary:Bool
    var message:[String:Any] { ["id":id,"name":name,"x":bounds.minX,"y":bounds.minY,"width":bounds.width,"height":bounds.height,"primary":primary] }
    init(id:String,name:String,bounds:CGRect,primary:Bool) { self.id=id;self.name=name;self.bounds=bounds;self.primary=primary }
    init?(_ message:[String:Any]) {
        guard let id=message["id"] as? String, let name=message["name"] as? String,
              let x=message["x"] as? Double, let y=message["y"] as? Double,
              let width=message["width"] as? Double, let height=message["height"] as? Double,
              [x,y,width,height].allSatisfy({$0.isFinite}), width>0,height>0,width<=32768,height<=32768 else { return nil }
        self.init(id:id,name:name,bounds:CGRect(x:x,y:y,width:width,height:height),primary:message["primary"] as? Bool ?? false)
    }
}
func SBlocalDisplays() -> [SBDisplayInfo] {
    var ids=[CGDirectDisplayID](repeating:0,count:32);var count:UInt32=0
    guard CGGetActiveDisplayList(32,&ids,&count) == .success else { return [] }
    return ids.prefix(Int(count)).enumerated().map { index,id in
        let screen=NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
        return SBDisplayInfo(id:String(id),name:screen?.localizedName ?? "Mac display \(index+1)",bounds:CGDisplayBounds(id),primary:id==CGMainDisplayID())
    }
}
func SBexposedEdge(_ p:CGPoint,_ r:CGRect,_ side:SBSide,_ others:[CGRect]) -> Bool {
    let probe:CGPoint
    switch side {
    case .right:guard p.x>=r.maxX-2,p.y>=r.minY,p.y<r.maxY else{return false};probe=CGPoint(x:r.maxX+1,y:p.y)
    case .left:guard p.x<=r.minX+2,p.y>=r.minY,p.y<r.maxY else{return false};probe=CGPoint(x:r.minX-1,y:p.y)
    case .above:guard p.y<=r.minY+2,p.x>=r.minX,p.x<r.maxX else{return false};probe=CGPoint(x:p.x,y:r.minY-1)
    case .below:guard p.y>=r.maxY-2,p.x>=r.minX,p.x<r.maxX else{return false};probe=CGPoint(x:p.x,y:r.maxY+1) }
    return !others.contains { $0.contains(probe) }
}
func SBdistanceToRect(_ p:CGPoint,_ r:CGRect) -> Double {
    let dx=max(r.minX-p.x,max(0,p.x-(r.maxX-1))),dy=max(r.minY-p.y,max(0,p.y-(r.maxY-1)))
    return dx*dx+dy*dy
}
func SBedgeHit(_ p:CGPoint,_ r:CGRect,_ s:SBSide,_ dx:Double,_ dy:Double) -> Bool {
    switch s { case .right: return p.x>=r.maxX-2 && dx>0
    case .left:return p.x<=r.minX+2 && dx<0
    case .above:return p.y<=r.minY+2 && dy<0
    case .below:return p.y>=r.maxY-2 && dy>0 }
}
func SBfraction(_ p:CGPoint,_ r:CGRect,_ s:SBSide) -> Double {
    let n = s == .left || s == .right ? (p.y-r.minY)/r.height : (p.x-r.minX)/r.width
    return max(0,min(1,n))
}
func SBpointOnEdge(_ n:Double,_ r:CGRect,_ s:SBSide) -> CGPoint {
    let n=max(0,min(1,n))
    switch s { case .left:return CGPoint(x:r.minX+1,y:r.minY+n*(r.height-1))
    case .right:return CGPoint(x:r.maxX-2,y:r.minY+n*(r.height-1))
    case .above:return CGPoint(x:r.minX+n*(r.width-1),y:r.minY+1)
    case .below:return CGPoint(x:r.minX+n*(r.width-1),y:r.maxY-2) }
}
// Carry only the unconsumed perpendicular movement across a display boundary.
let SBcrossingCooldown:TimeInterval = 0.025
func SBcrossingCarry(_ point:CGPoint,_ bounds:CGRect,_ edge:SBSide)->Double {
    let distance:Double
    switch edge {
    case .left:distance=bounds.minX-point.x
    case .right:distance=point.x-(bounds.maxX-1)
    case .above:distance=bounds.minY-point.y
    case .below:distance=point.y-(bounds.maxY-1)
    }
    return distance.isFinite ? min(64,max(0,distance)) : 0
}
func SBarrivalPoint(_ point:CGPoint,_ bounds:CGRect,_ edge:SBSide,_ carry:Double)->CGPoint {
    let d=carry.isFinite ? min(64,max(0,carry)) : 0
    var result=point
    switch edge {
    case .left:result.x+=d
    case .right:result.x-=d
    case .above:result.y+=d
    case .below:result.y-=d
    }
    result.x=max(bounds.minX,min(bounds.maxX-1,result.x))
    result.y=max(bounds.minY,min(bounds.maxY-1,result.y))
    return result
}
// A bounded local preference, with no saved coordinates or movement history.
struct SBEdgeIntent {
    private var pressure:Double=0
    private var last:TimeInterval = -100
    private var location:Double=0
    private(set) var adjustment:Double
    init(adjustment: Double = 0) {
        self.adjustment = adjustment.isFinite ? max(-10,min(20,adjustment)) : 0
    }
    mutating func recordCrossing(duration: TimeInterval) {
        adjustment = max(-10,min(20,adjustment * 0.9 + (duration < 0.65 ? 5 : -2)))
    }
    mutating func allow(x:Double,center:Double,width:Double,dx:Double,dy:Double,time:TimeInterval,open:Bool)->Bool {
        guard abs(x-center)<=width/2+24 else {reset();return true}
        guard dy<0,abs(dy)>=abs(dx)*1.25 else {reset();return false}
        if time-last>0.18 || abs(x-location)>36 {pressure=0}
        last=time;location=x;pressure+=min(18,-dy)
        let threshold=(open ? 75.0 : 48.0)+adjustment
        if pressure>=threshold {reset();return true}
        return false
    }
    mutating func reset(){pressure=0;last = -100}
}

/// Cursor fallback confined to a few pixels of the parked pointer's display.
/// The session tap removes it before local input reaches other windows.
@MainActor
final class SBCursorParkingView: NSView {
    private static let invisible = NSCursor(image: NSImage(size: CGSize(width: 8, height: 8),
        flipped: false, drawingHandler: { _ in true }), hotSpot: .zero)
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.invisible) }
    override func cursorUpdate(with event: NSEvent) { conceal() }
    override func mouseEntered(with event: NSEvent) { conceal() }
    func conceal() { Self.invisible.set() }
}

@MainActor
final class SBCursorParkingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    static let shared = SBCursorParkingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                              backing: .buffered, defer: false)
    func conceal(at point: CGPoint) {
        if contentView as? SBCursorParkingView == nil {
            isOpaque=false; backgroundColor=NSColor.black.withAlphaComponent(0.01)
            hasShadow=false; hidesOnDeactivate=false; isReleasedWhenClosed=false
            collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            level = .statusBar
            contentView=SBCursorParkingView(frame: .zero)
        }
        let y=CGDisplayBounds(CGMainDisplayID()).maxY-point.y
        setFrame(CGRect(x:point.x-4,y:y-4,width:8,height:8),display:false)
        if !isVisible { orderFrontRegardless() }
        (contentView as? SBCursorParkingView)?.conceal()
    }
    func reveal() {
        if isVisible { orderOut(nil); NSCursor.arrow.set() }
    }
}

/// WindowServer normally reserves cursor visibility for the foreground app.
/// Probe this optional process-only capability, with a public-API fallback.
final class SBBackgroundCursorControl {
    private typealias ConnectionID = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFBoolean) -> Int32
    private var enabled = false
    private let framework = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL)

    func setEnabled(_ value: Bool) -> Bool {
        if enabled == value { return enabled }
        guard let framework,
              let connection = dlsym(framework, "SLSMainConnectionID") ?? dlsym(framework, "_CGSDefaultConnection"),
              let setter = dlsym(framework, "SLSSetConnectionProperty") ?? dlsym(framework, "CGSSetConnectionProperty") else { return false }
        let id = unsafeBitCast(connection, to: ConnectionID.self)()
        guard id != 0, unsafeBitCast(setter, to: SetProperty.self)(id, id, "SetsCursorInBackground" as CFString,
                                                                 value ? kCFBooleanTrue : kCFBooleanFalse) == 0 else { return false }
        enabled = value
        return enabled
    }
}

// Convert precise pixel deltas into high-resolution Windows wheel units.
// Keep fractional remainder per axis; discrete mice retain their original detents.
struct SBScrollAccumulator {
    private var remainderX=0.0, remainderY=0.0
    mutating func convert(x:Double,y:Double,continuous:Bool)->(dx:Int,dy:Int) {
        if !continuous {reset();return (Int(max(-960,min(960,x*120))),Int(max(-960,min(960,y*120))))}
        func axis(_ value:Double,_ remainder:inout Double)->Int {
            guard value.isFinite else {remainder=0;return 0}
            let scaled=max(-960,min(960,value*4))+remainder
            let units=Int(scaled.rounded(.towardZero));remainder=scaled-Double(units);return units
        }
        return (axis(x,&remainderX),axis(y,&remainderY))
    }
    mutating func reset(){remainderX=0;remainderY=0}
}
final class SBInputBridge {
    var onEmergencyRelease: (() -> Void)?
    var desktopViewerHasFocus: (() -> Bool)?
    var onPresentationDragStart: ((CGPoint) -> Void)?
    var onPresentationDragEnd: (() -> Void)?
    var onPresentationPortalCrossing: (() -> Void)?
    // Injectable cursor/event effects let regression tests exercise the real routing
    // state machine without moving the user's mouse or typing into an application.
    private let warpCursor: (CGPoint) -> Void
    private let hideCursor: () -> Bool
    private let showCursor: () -> Void
    private let postEvent: (CGEvent) -> Void
    private let associateCursor: ((Bool) -> Bool)?
    private let edgeDefaults: UserDefaults?
    private let parkingFallback: ((CGPoint?) -> Void)?
    private let backgroundCursorControl: SBBackgroundCursorControl?
    init(warpCursor: @escaping (CGPoint) -> Void = { CGWarpMouseCursorPosition($0) },
         hideCursor: @escaping () -> Bool = { CGDisplayHideCursor(CGMainDisplayID()) == .success },
         showCursor: @escaping () -> Void = { CGDisplayShowCursor(CGMainDisplayID()) },
         postEvent: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) },
         associateCursor: ((Bool) -> Bool)? = nil, edgeDefaults: UserDefaults? = nil,
         parkingFallback: ((CGPoint?) -> Void)? = nil, backgroundCursorControl: SBBackgroundCursorControl? = nil) {
        self.warpCursor=warpCursor;self.hideCursor=hideCursor;self.showCursor=showCursor;self.postEvent=postEvent
        self.associateCursor=associateCursor;self.edgeDefaults=edgeDefaults
        self.parkingFallback=parkingFallback
        self.backgroundCursorControl=backgroundCursorControl
        edgeIntent = SBEdgeIntent(adjustment: edgeDefaults?.double(forKey: "screenBridgeNotchEdgeAdjustment") ?? 0)
    }
    var direction: ScreenBridgeControlDirection = .both
    var side:SBSide = .right
    var displayID:String?
    var portalStart:Double = 0
    var portalEnd:Double = 1
    var dualPortal = false
    var translateControl = true
    var notchProtectionEnabled=false
    var notchWidth:Double=220
    var notchOpen=false
    private var edgeIntent: SBEdgeIntent
    private var measuredCrossing: Date?
    private func permitsCrossing(_ p:CGPoint,_ r:CGRect,_ edge:SBSide,_ dx:Double,_ dy:Double)->Bool {
        guard notchProtectionEnabled,edge == .above else {edgeIntent.reset();return true}
        return edgeIntent.allow(x:p.x,center:r.midX,width:notchWidth,dx:dx,dy:dy,time:ProcessInfo.processInfo.systemUptime,open:notchOpen)
    }

    private var scrollAccumulator=SBScrollAccumulator()
    private var activeEdge:SBSide?
    var displays:[SBDisplayInfo]=SBlocalDisplays()
    func refreshDisplays() { displays=SBlocalDisplays() }
    var connected = false
    var remote = false // our physical input controls peer
    var receiving = false // peer physical input controls us
    private(set) var keyboardReceiving = false // Windows keyboard follows physical Mac pointer locally
    private func claimWindowsKeyboard() {
        guard connected,!remote,direction.allowsWindowsToMac,!receiving,!keyboardReceiving else{return}
        keyboardReceiving=true
        send?(["type":"keyboard-focus","mac":true])
    }
    private func clearWindowsKeyboard() {
        keyboardReceiving=false
        for key in Array(injectedKeys) { injectKey(key,false) }
    }
    var send: (([String:Any])->Void)?
    var status: ((String)->Void)?
    private var tap:CFMachPort?
    private var source:CFRunLoopSource?
    private var enteredAt = Date.distantPast
    // Keep the target position synchronously instead of repeatedly querying
    // WindowServer before the preceding asynchronous mouse event has landed.
    private var receivedPosition:CGPoint?
    private lazy var injectionSource:CGEventSource? = {
        let source=CGEventSource(stateID:.combinedSessionState)
        source?.localEventsSuppressionInterval=0
        source?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents,.permitLocalKeyboardEvents,.permitSystemDefinedEvents],state:.eventSuppressionStateSuppressionInterval)
        return source
    }()
    private var remoteModifiers:Set<Int> = []
    private var injectedKeys:Set<Int> = []
    private var injectedButtons:Set<Int> = []
    private var outgoingButtons:Set<Int> = []
    private var armedFileDrag: (UUID,Date)?
    private var crossedFileDrag:UUID?
    var fileDropped:((UUID)->Void)?
    func armFileDrag(_ token:UUID) {
        guard connected,!remote,!receiving,outgoingButtons==Set([0]) else{return}
        armedFileDrag=(token,Date().addingTimeInterval(20))
    }
    func cancelFileDrag() {armedFileDrag=nil;crossedFileDrag=nil}
    private var canCrossFileDrag:Bool {
        guard let armed=armedFileDrag,Date()<armed.1,outgoingButtons==Set([0]) else{return false}
        return true
    }
    private var hiddenCursor=false
    private var pointerDetached=false
    private var localPointerOwner: Bool?
    // Ownership epochs reject delayed handoff messages, while the session epoch
    // binds pointer traffic to the specific crossing that created it.
    private var ownershipEpoch:Int64=0
    private var peerOwnershipEpoch:Int64=0
    private var peerUsesOwnershipEpoch=false
    private var outboundPointerSession:Int64?
    private var inboundPointerSession:Int64?
    private func nextOwnershipEpoch()->Int64 {
        ownershipEpoch = ownershipEpoch == Int64.max ? 1 : ownershipEpoch + 1
        return ownershipEpoch
    }
    @discardableResult private func sendOwnership(_ message:[String:Any], session:Int64?=nil)->Int64 {
        let epoch=nextOwnershipEpoch();var payload=message;payload["ownerEpoch"]=epoch
        let type=message["type"] as? String
        if type == "enter" { payload["sessionEpoch"]=session ?? epoch }
        else if let session { payload["sessionEpoch"]=session }
        send?(payload);return epoch
    }
    private func acceptOwnership(_ message:[String:Any])->Bool {
        guard let number=message["ownerEpoch"] as? NSNumber else { return !peerUsesOwnershipEpoch }
        let epoch=number.int64Value
        guard number.doubleValue == Double(epoch), epoch > peerOwnershipEpoch else { return false }
        peerOwnershipEpoch=epoch;peerUsesOwnershipEpoch=true;return true
    }
    private func matchesPeerSession(_ message:[String:Any], expected:Int64?)->Bool {
        guard let expected else { return true }
        guard let number=message["sessionEpoch"] as? NSNumber else { return !peerUsesOwnershipEpoch }
        return number.int64Value == expected && number.doubleValue == Double(expected)
    }
    private func matchesCurrentSession(_ message:[String:Any])->Bool {
        if remote { return matchesPeerSession(message,expected:outboundPointerSession) }
        if receiving { return matchesPeerSession(message,expected:inboundPointerSession) }
        return true
    }
    private func showLocalPointer() {
        parkingFallback?(nil)
        if pointerDetached { _ = associateCursor?(true); pointerDetached=false }
        if hiddenCursor { showCursor();hiddenCursor=false }
        _ = backgroundCursorControl?.setEnabled(false)
    }
    private func hideLocalPointer() {
        let backgroundAllowed = backgroundCursorControl?.setEnabled(true) == true
        if !hiddenCursor { hiddenCursor=hideCursor() }
        if !backgroundAllowed || !hiddenCursor, let point = remote ? parkedAt : CGEvent(source:nil)?.location {
            parkingFallback?(point)
        }
    }
    private func claimLocalPointer() {
        guard localPointerOwner != true else { return }
        localPointerOwner=true
        showLocalPointer()
        sendOwnership(["type":"cursor-owner","owner":"mac"])
    }
    private var parkedAt=CGPoint.zero
    private var selectedBounds:CGRect { displays.first(where:{$0.id==displayID})?.bounds ?? CGDisplayBounds(CGMainDisplayID()) }
    private func span(_ edge:SBSide) -> (Double,Double) {
        dualPortal ? (0,1) : (portalStart,portalEnd)
    }
    private func allowed(_ edge:SBSide) -> Bool {
        dualPortal ? edge == .above || edge == .right : edge == side
    }
    private func crossing(_ p:CGPoint,_ r:CGRect,_ dx:Double,_ dy:Double) -> SBSide? {
        let edges:[SBSide] = dualPortal ? (abs(dx)>abs(dy) ? [.right,.above] : [.above,.right]) : [side]
        for edge in edges {
            let f=SBfraction(p,r,edge), (start,end)=span(edge)
            if f>=start && f<=end && SBedgeHit(p,r,edge,dx,dy) && SBexposedEdge(p,r,edge,displays.filter{$0.bounds != r}.map{$0.bounds}) { return edge }
        }
        return nil
    }
    private func portalFraction(_ p:CGPoint,_ r:CGRect,_ edge:SBSide) -> Double {
        let (start,end)=span(edge)
        return max(0,min(1,(SBfraction(p,r,edge)-start)/max(0.00001,end-start)))
    }
    private func portalPoint(_ n:Double,_ r:CGRect,_ edge:SBSide) -> CGPoint {
        let (start,end)=span(edge)
        return SBpointOnEdge(start+max(0,min(1,n))*(end-start),r,edge)
    }
    private func messageEdge(_ message:[String:Any]) -> SBSide {
        if let raw=message["edge"] as? String, let edge=SBSide(rawValue:raw), allowed(edge) { return edge }
        return activeEdge ?? (dualPortal ? .above : side)
    }
    func start() -> Bool {
        if tap != nil { connected = true; return true }
        ownershipEpoch=0;peerOwnershipEpoch=0;peerUsesOwnershipEpoch=false
        outboundPointerSession=nil;inboundPointerSession=nil
        let types:[CGEventType] = [.mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged,.leftMouseDown,.leftMouseUp,.rightMouseDown,.rightMouseUp,.otherMouseDown,.otherMouseUp,.keyDown,.keyUp,.flagsChanged,.scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1)<<$1.rawValue) }
        let callback:CGEventTapCallBack = { _,type,event,info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let bridge = Unmanaged<SBInputBridge>.fromOpaque(info).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                bridge.returnLocal(notify:true)
                if let tap=bridge.tap { CGEvent.tapEnable(tap:tap,enable:true) }
                return Unmanaged.passUnretained(event)
            }
            return bridge.handle(type,event) ? nil : Unmanaged.passUnretained(event)
        }
        let info=Unmanaged.passUnretained(self).toOpaque()
        // Quartz reserves the HID location for root on some macOS versions.
        // The ordinary accessibility-authorized session tap must still work.
        let earlyTap=CGEvent.tapCreate(tap:.cghidEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:callback,userInfo:info)
        guard let tap=earlyTap ?? CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:callback,userInfo:info) else { return false }
        self.tap=tap; source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0)
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true); connected=true; return true
    }
    func stop() {
        returnLocal(notify:true); connected=false
        if let tap { CGEvent.tapEnable(tap:tap,enable:false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        tap=nil; source=nil
    }
    func returnLocal(notify:Bool, position:Double?=nil) {
        returnLocal(notify:notify,position:position,carry:0)
    }
    private func returnLocal(notify:Bool,position:Double?,carry:Double) {
        let releaseSession=remote ? outboundPointerSession : (receiving ? inboundPointerSession : nil)
        if remote {
            remote=false
            let n=position ?? 0.5,edge=activeEdge ?? side,bounds=selectedBounds
            warpCursor(SBarrivalPoint(portalPoint(n,bounds,edge),bounds,edge,carry))
        }
        showLocalPointer()
        localPointerOwner=nil
        measuredCrossing=nil
        cancelFileDrag();scrollAccumulator.reset();edgeIntent.reset();activeEdge=nil; receivedPosition=nil; receiving=false; keyboardReceiving=false; remoteModifiers.removeAll(); outgoingButtons.removeAll()
        releaseInjected()
        if notify && connected { sendOwnership(["type":"release"],session:releaseSession) }
        outboundPointerSession=nil;inboundPointerSession=nil
        status?(connected ? "Connected · controlling this Mac" : "Disconnected")
    }
    func handle(_ type:CGEventType,_ event:CGEvent) -> Bool {
        guard connected, event.getIntegerValueField(.eventSourceUserData) != SBmarker else { return false }
        let key=Int(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown && key == 53 && event.flags.contains(.maskControl) && event.flags.contains(.maskAlternate) {
            returnLocal(notify:true); onEmergencyRelease?(); return true
        }
        // A focused desktop viewer controls Windows via its own normalized input.
        // Do not take the Mac pointer away through the independent portal.
        guard desktopViewerHasFocus?() != true else { return false }
        // Physical Mac input coexists with Windows input inside the Mac.
        // An intentional outbound edge crossing can also take ownership back
        // from a Windows-to-Mac session; merely moving or clicking locally cannot.
        let canSendMouse=direction.allowsMacToWindows
        let moves = [.mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged].contains(type)
        if moves {
            let dx=Double(event.getIntegerValueField(.mouseEventDeltaX)), dy=Double(event.getIntegerValueField(.mouseEventDeltaY))
            if remote {
                event.location=parkedAt
                if !pointerDetached, let current = CGEvent(source:nil)?.location,
                   abs(current.x-parkedAt.x)>1 || abs(current.y-parkedAt.y)>1 {
                    warpCursor(parkedAt)
                    parkingFallback?(parkedAt)
                }
                var message:[String:Any] = ["type":"move","dx":dx,"dy":dy]
                if let outboundPointerSession { message["sessionEpoch"]=outboundPointerSession }
                send?(message);return true
            }
            let r=selectedBounds
            let explicitFileDrag = type == .leftMouseDragged && canCrossFileDrag
            if type == .leftMouseDragged, !explicitFileDrag, canSendMouse,
               r.insetBy(dx: -2, dy: -2).contains(event.location), crossing(event.location, r, dx, dy) != nil {
                onPresentationPortalCrossing?()
            }
            let canLeave = (type == .mouseMoved && outgoingButtons.isEmpty) || explicitFileDrag
            if canSendMouse && Date().timeIntervalSince(enteredAt)>SBcrossingCooldown && canLeave && injectedButtons.isEmpty &&
                r.insetBy(dx:-2,dy:-2).contains(event.location), let edge=crossing(event.location,r,dx,dy), (explicitFileDrag || permitsCrossing(event.location,r,edge,dx,dy)) {
                var localFlags=event.flags
                if receiving || keyboardReceiving {
                    // The peer's injected modifiers are not physical Mac modifiers.
                    // Clear them before changing direction, and send only the enter
                    // message: Windows atomically returns its old outbound session
                    // locally when it handles enter, then accepts Mac input.
                    localFlags.subtract(flags())
                    receiving=false;keyboardReceiving=false;receivedPosition=nil
                    releaseInjected()
                }
                if explicitFileDrag,let armed=armedFileDrag {
                    crossedFileDrag=armed.0;armedFileDrag=nil
                    // End the source-side UI drag without clicking the receiving app.
                    post(CGEvent(mouseEventSource:injectionSource,mouseType:.leftMouseUp,mouseCursorPosition:event.location,mouseButton:.left))
                }
                // The active event tap consumes local movement while forwarding deltas.
                // Foreground-only cursor association would require stealing app focus.
                activeEdge=edge
                parkedAt=portalPoint(portalFraction(event.location,r,edge),r,edge)
                warpCursor(parkedAt)
                scrollAccumulator.reset();remote=true; enteredAt=Date()
                if edge == .above && notchProtectionEnabled && !explicitFileDrag { measuredCrossing=enteredAt }
                localPointerOwner=false
                hideLocalPointer()
                pointerDetached=associateCursor?(false) == true
                outboundPointerSession=nextOwnershipEpoch();inboundPointerSession=nil
                sendOwnership(["type":"enter","position":portalFraction(event.location,r,edge),"edge":edge.rawValue,"keyboardFollows":direction.allowsWindowsToMac],session:outboundPointerSession)
                syncModifiers(localFlags)
                status?("Connected · controlling Windows"); return true
            }
            if dx != 0 || dy != 0 {
                if receiving {receivedPosition=event.location}
                claimLocalPointer()
                claimWindowsKeyboard()
            }
            return false
        }
        if [.leftMouseDown,.leftMouseUp,.rightMouseDown,.rightMouseUp,.otherMouseDown,.otherMouseUp].contains(type) {
            if !remote, type == .leftMouseDown { onPresentationDragStart?(event.location) }
            if type == .leftMouseUp { onPresentationDragEnd?() }
            let button=Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let down=[.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(type)
            if down { outgoingButtons.insert(button) } else { outgoingButtons.remove(button) }
            if button==0 && !down {
                armedFileDrag=nil
                if let token=crossedFileDrag {
                    crossedFileDrag=nil
                    if remote {fileDropped?(token);return true}
                }
            }
            if remote {
                var message:[String:Any] = ["type":"button","button":button,"down":down]
                if let outboundPointerSession { message["sessionEpoch"]=outboundPointerSession }
                send?(message);return true
            }
            if down {
                claimLocalPointer()
                claimWindowsKeyboard()
            }
        }
        if type == .scrollWheel && !remote {claimLocalPointer();claimWindowsKeyboard()}
        guard remote else { return false }
        if type == .flagsChanged { syncModifiers(event.flags); return true }
        if type == .keyDown || type == .keyUp {
            if let vk=SBkeyMap[key] { send?(["type":"key","key":vk,"down":type == .keyDown]) }
            return true
        }
        if type == .scrollWheel {
            let continuous=event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            let x=continuous ? event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) : event.getDoubleValueField(.scrollWheelEventDeltaAxis2)
            let y=continuous ? event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) : event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
            let wheel=scrollAccumulator.convert(x:x,y:y,continuous:continuous)
            if wheel.dx != 0 || wheel.dy != 0 {
                var message:[String:Any] = ["type":"scroll","dy":wheel.dy,"dx":wheel.dx]
                if let outboundPointerSession { message["sessionEpoch"]=outboundPointerSession }
                send?(message)
            }
            return true
        }
        return true
    }
    private func syncModifiers(_ flags:CGEventFlags) {
        let keys = SBWindowsModifierKeys(flags, translateControl: translateControl)
        for key in remoteModifiers.subtracting(keys) { send?(["type":"key","key":key,"down":false]) }
        for key in keys.subtracting(remoteModifiers) { send?(["type":"key","key":key,"down":true]) }
        remoteModifiers=keys
    }
    func receive(_ msg:[String:Any]) {
        guard connected, let type=msg["type"] as? String else { return }
        if ["reject","release","return"].contains(type), !matchesCurrentSession(msg) { return }
        if ["cursor-owner","enter","reject","release","return"].contains(type), !acceptOwnership(msg) { return }
        if desktopViewerHasFocus?() == true {
            if type == "enter" { sendOwnership(["type":"reject"],session:(msg["sessionEpoch"] as? NSNumber)?.int64Value); return }
            if type == "cursor-owner" { return }
        }
        let r=selectedBounds
        switch type {
        case "cursor-owner":
            guard msg["owner"] as? String == "windows", !remote, !receiving else { return }
            localPointerOwner=false
            hideLocalPointer()
        case "keyboard-focus":
            // A physical Windows pointer movement reclaimed its own keyboard.
            if msg["mac"] as? Bool == false && !remote && !receiving {clearWindowsKeyboard()}
        case "enter":
            guard direction.allowsWindowsToMac else { sendOwnership(["type":"reject"],session:(msg["sessionEpoch"] as? NSNumber)?.int64Value); return }
            // Mac wins a simultaneous crossing; the loser resumes local control.
            if remote { sendOwnership(["type":"reject"],session:(msg["sessionEpoch"] as? NSNumber)?.int64Value); return }
            localPointerOwner=true
            showLocalPointer()
            receiving=true; inboundPointerSession=(msg["sessionEpoch"] as? NSNumber)?.int64Value
            keyboardReceiving=false; enteredAt=Date(); releaseInjected()
            let edge=messageEdge(msg); activeEdge=edge
            let point=SBarrivalPoint(portalPoint(msg["position"] as? Double ?? 0.5,r,edge),r,edge,msg["carry"] as? Double ?? 0)
            receivedPosition=point;warpCursor(point)
            status?("Connected · Windows input controls this Mac")
        case "reject":
            if remote { returnLocal(notify:false); enteredAt=Date() }
        case "release","return":
            let returnedPhysicalMacMouse = type == "return" && remote
            if returnedPhysicalMacMouse, let measuredCrossing {
                edgeIntent.recordCrossing(duration:Date().timeIntervalSince(measuredCrossing))
                edgeDefaults?.set(edgeIntent.adjustment,forKey:"screenBridgeNotchEdgeAdjustment")
            }
            if remote { activeEdge=messageEdge(msg) }
            returnLocal(notify:false,position:msg["position"] as? Double,carry:type=="return" ? msg["carry"] as? Double ?? 0 : 0); enteredAt=Date()
            // Windows already changes its keyboard destination when it sends return.
            // Do not send an extra claim that could race a physical Windows mouse reclaim.
            if returnedPhysicalMacMouse {
                localPointerOwner=true
                keyboardReceiving=direction.allowsWindowsToMac
                if !keyboardReceiving {send?(["type":"keyboard-focus","mac":false])}
            }
        case "move":
            guard receiving, matchesPeerSession(msg,expected:inboundPointerSession) else { return }
            let dx=msg["dx"] as? Double ?? 0, dy=msg["dy"] as? Double ?? 0
            let current=receivedPosition ?? CGEvent(source:nil)?.location ?? .zero
            var p=CGPoint(x:current.x+dx,y:current.y+dy)
            if injectedButtons.isEmpty && Date().timeIntervalSince(enteredAt)>SBcrossingCooldown && r.contains(current)  , let edge=crossing(p,r,dx,dy), permitsCrossing(p,r,edge,dx,dy) {
                sendOwnership(["type":"return","position":portalFraction(p,r,edge),"edge":edge.rawValue],session:inboundPointerSession)
                inboundPointerSession=nil;activeEdge=nil;receivedPosition=nil;receiving=false;keyboardReceiving=false;localPointerOwner=false;hideLocalPointer();releaseInjected();status?("Connected · controlling Windows");return
            }
            if !displays.contains(where:{$0.bounds.contains(p)}),let nearest=displays.min(by:{SBdistanceToRect(p,$0.bounds)<SBdistanceToRect(p,$1.bounds)}) {
                p.x=max(nearest.bounds.minX,min(nearest.bounds.maxX-1,p.x));p.y=max(nearest.bounds.minY,min(nearest.bounds.maxY-1,p.y))
            }
            receivedPosition=p
            let button=injectedButtons.first ?? 0
            let eventType:CGEventType = injectedButtons.isEmpty ? .mouseMoved : (button==0 ? .leftMouseDragged : button==1 ? .rightMouseDragged : .otherMouseDragged)
            post(CGEvent(mouseEventSource:injectionSource,mouseType:eventType,mouseCursorPosition:p,mouseButton:CGMouseButton(rawValue:UInt32(button)) ?? .left))
        case "key":
            guard !remote,direction.allowsWindowsToMac,(receiving || keyboardReceiving), let key=msg["key"] as? Int, let down=msg["down"] as? Bool else { return }
            injectKey(key,down)
        case "button":
            guard receiving, matchesPeerSession(msg,expected:inboundPointerSession), let button=msg["button"] as? Int, (0...4).contains(button), let down=msg["down"] as? Bool else { return }
            injectButton(button,down)
        case "scroll":
            guard receiving, matchesPeerSession(msg,expected:inboundPointerSession) else { return }
            let dy=(msg["dy"] as? Int ?? 0)/120, dx=(msg["dx"] as? Int ?? 0)/120
            post(CGEvent(scrollWheelEvent2Source:injectionSource,units:.line,wheelCount:2,wheel1:Int32(clamping:dy),wheel2:Int32(clamping:dx),wheel3:0))
        default:break
        }
    }
    private func flags() -> CGEventFlags {
        var flags:CGEventFlags=[]
        if injectedKeys.contains(16) { flags.insert(.maskShift) }
        if injectedKeys.contains(17) { flags.insert(translateControl ? .maskCommand : .maskControl) }
        if injectedKeys.contains(18) { flags.insert(.maskAlternate) }
        if injectedKeys.contains(91) { flags.insert(translateControl ? .maskControl : .maskCommand) }
        return flags
    }
    private func injectKey(_ vk:Int,_ down:Bool) {
        let modifiers=[16:56,17:translateControl ? 55 : 59,18:58,91:translateControl ? 59 : 55]
        guard let code=modifiers[vk] ?? SBkeyMap.sorted(by:{$0.key<$1.key}).first(where:{$0.value==vk})?.key else { return }
        if down { injectedKeys.insert(vk) } else { injectedKeys.remove(vk) }
        let event=CGEvent(keyboardEventSource:injectionSource,virtualKey:CGKeyCode(code),keyDown:down)
        event?.flags=flags(); post(event)
    }
    private func injectButton(_ button:Int,_ down:Bool) {
        if down { injectedButtons.insert(button) } else { injectedButtons.remove(button) }
        let type:CGEventType=button==0 ? (down ? .leftMouseDown:.leftMouseUp) : button==1 ? (down ? .rightMouseDown:.rightMouseUp) : (down ? .otherMouseDown:.otherMouseUp)
        let event=CGEvent(mouseEventSource:injectionSource,mouseType:type,mouseCursorPosition:receivedPosition ?? CGEvent(source:nil)?.location ?? .zero,mouseButton:CGMouseButton(rawValue:UInt32(button)) ?? .left)
        post(event)
    }
    private func post(_ event:CGEvent?) { guard let event else{return};event.setIntegerValueField(.eventSourceUserData,value:SBmarker);postEvent(event) }
    private func releaseInjected() {
        for key in Array(injectedKeys) { injectKey(key,false) }
        for button in Array(injectedButtons) { injectButton(button,false) }
    }
}
