using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace ScreenBridge;

public enum Side { right, left, above, below }

internal enum LocalMouseMove { Suppress, PassThrough, TrackCrossing }

internal static class PointerReclaimPolicy {
    internal const uint InjectedMarker = 0x53425247;
    internal static bool IsPhysicalMotion(IntPtr device, ushort flags, int dx, int dy, uint extra = 0) =>
        device != IntPtr.Zero && extra != InjectedMarker && (flags & 1) == 0 && (dx != 0 || dy != 0);

    internal static LocalMouseMove RouteLocalMove(bool forwarding, bool receiving, bool keyboardRemote, bool? localPointerOwner) {
        if (forwarding) return LocalMouseMove.Suppress;
        return receiving || keyboardRemote || localPointerOwner == false
            ? LocalMouseMove.PassThrough : LocalMouseMove.TrackCrossing;
    }
}

internal sealed class PointerOwnershipEpochs {
    long next,latestPeer;
    bool peerUsesEpochs;
    internal long Next()=>next=next==long.MaxValue?1:next+1;
    internal void ResetPeer(){latestPeer=0;peerUsesEpochs=false;}
    internal bool Accept(JsonElement message) {
        if(!message.TryGetProperty("ownerEpoch",out var value)||!value.TryGetInt64(out var epoch))return !peerUsesEpochs;
        if(epoch<=latestPeer)return false;
        latestPeer=epoch;peerUsesEpochs=true;return true;
    }
    internal bool MatchesSession(JsonElement message,long? expected) {
        if(expected is not long session)return true;
        if(!message.TryGetProperty("sessionEpoch",out var value)||!value.TryGetInt64(out var actual))return !peerUsesEpochs;
        return actual==session;
    }
}

internal static class DisplayPortal {
    internal const int CrossingCooldownMs=25;
    internal static int Carry(Point point,Rectangle bounds,Side edge) {
        long distance=edge switch {
            Side.left => (long)bounds.Left-point.X,
            Side.right => (long)point.X-(bounds.Right-1),
            Side.above => (long)bounds.Top-point.Y,
            _ => (long)point.Y-(bounds.Bottom-1)
        };
        return (int)Math.Clamp(distance,0,64);
    }
    internal static int SelectExtremeIndex(IReadOnlyList<Rectangle> displays, Side edge) {
        if (displays.Count == 0) return -1;
        var indices = Enumerable.Range(0, displays.Count);
        return edge switch {
            Side.left => indices.OrderBy(index => displays[index].Left).ThenBy(index => displays[index].Top).ThenBy(index => index).First(),
            Side.right => indices.OrderByDescending(index => displays[index].Right).ThenBy(index => displays[index].Top).ThenBy(index => index).First(),
            Side.above => indices.OrderBy(index => displays[index].Top).ThenBy(index => displays[index].Left).ThenBy(index => index).First(),
            _ => indices.OrderByDescending(index => displays[index].Bottom).ThenBy(index => displays[index].Left).ThenBy(index => index).First()
        };
    }

    static bool Edge(Point point, Rectangle selected, Side side, int dx, int dy) {
        return side switch {
            Side.right => point.Y >= selected.Top && point.Y < selected.Bottom && point.X >= selected.Right - 2 && dx > 0,
            Side.left => point.Y >= selected.Top && point.Y < selected.Bottom && point.X <= selected.Left + 1 && dx < 0,
            Side.above => point.X >= selected.Left && point.X < selected.Right && point.Y <= selected.Top + 1 && dy < 0,
            _ => point.X >= selected.Left && point.X < selected.Right && point.Y >= selected.Bottom - 2 && dy > 0
        };
    }

    static bool BoundaryBlocked(Point point, Rectangle selected, IReadOnlyList<Rectangle> displays, Side side) {
        var outside = side switch {
            Side.right => new Point(selected.Right, Math.Clamp(point.Y, selected.Top, selected.Bottom - 1)),
            Side.left => new Point(selected.Left - 1, Math.Clamp(point.Y, selected.Top, selected.Bottom - 1)),
            Side.above => new Point(Math.Clamp(point.X, selected.Left, selected.Right - 1), selected.Top - 1),
            _ => new Point(Math.Clamp(point.X, selected.Left, selected.Right - 1), selected.Bottom)
        };
        return displays.Any(display => display != selected && display.Contains(outside));
    }

    internal static bool CanCross(Point point, Rectangle selected, IReadOnlyList<Rectangle> displays, Side side, int dx, int dy) =>
        Edge(point, selected, side, dx, dy) && !BoundaryBlocked(point, selected, displays, side);

    internal static bool CanStartCross(Point physicalPoint, Rectangle selected, IReadOnlyList<Rectangle> displays, Side side, int dx, int dy) =>
        selected.Contains(physicalPoint) && CanCross(physicalPoint, selected, displays, side, dx, dy);
}

// Keyboard ownership is independent of mouse transport. Track key-down ownership
// so a focus change releases the old destination without leaking a held key.
enum KeyboardRoute { Local, Mac, Suppress, MacAndLocal }
sealed class KeyboardFocusRouter {
    readonly HashSet<int> forwarded=[];
    readonly HashSet<int> localDown=[];
    readonly HashSet<int> suppressed=[];
    public bool TargetMac {get;private set;}
    public void SetTarget(bool mac,Action<int,bool> send) {
        if(TargetMac==mac)return;
        TargetMac=mac;
        if(mac)return;
        foreach(var key in forwarded) {
            send(key,false);
            if(!localDown.Contains(key))suppressed.Add(key);
        }
        forwarded.Clear();
    }
    public void AdoptModifier(int key,Action<int,bool> send) {
        if(TargetMac && !suppressed.Contains(key) && forwarded.Add(key)) {
            localDown.Add(key);send(key,true);
        }
    }
    public KeyboardRoute Route(int key,bool down) {
        if(down) {
            if(suppressed.Contains(key))return KeyboardRoute.Suppress;
            if(forwarded.Contains(key))return KeyboardRoute.Mac;
            if(localDown.Contains(key))return TargetMac?KeyboardRoute.Suppress:KeyboardRoute.Local;
            if(TargetMac){forwarded.Add(key);return KeyboardRoute.Mac;}
            localDown.Add(key);return KeyboardRoute.Local;
        }
        var local=localDown.Remove(key);
        if(forwarded.Remove(key))return local?KeyboardRoute.MacAndLocal:KeyboardRoute.Mac;
        if(suppressed.Remove(key))return local?KeyboardRoute.Local:KeyboardRoute.Suppress;
        return KeyboardRoute.Local;
    }
}
public sealed class InputBridge : IDisposable {
    const ulong Marker = PointerReclaimPolicy.InjectedMarker;
    const int RawInputMessage = 0x00FF;
    const int CommandMessage = 0x8001;
    const int MessageOnlyWindow = -3;

    readonly ConcurrentQueue<InputCommand> commands = new();
    readonly ManualResetEventSlim ready = new(false);
    readonly Thread inputThread;
    readonly HookProc mouseProc;
    readonly HookProc keyProc;
    readonly HashSet<int> injectedKeys = [];
    readonly HashSet<int> injectedButtons = [];
    readonly HashSet<int> outgoingButtons = [];
    Guid? armedFileDrag,crossedFileDrag;
    DateTime armedFileUntil;
    public Action<Guid>? FileDropped;
    public void ArmFileDrag(Guid token) => Observe(Post(()=>{
        if(connected && !remote && !receiving && outgoingButtons.SetEquals(new[]{0})) {
            armedFileDrag=token;armedFileUntil=DateTime.UtcNow.AddSeconds(20);
        }
    }),"arm-file-drag");
    public void CancelFileDrag()=>Observe(Post(()=>{armedFileDrag=null;crossedFileDrag=null;}),"cancel-file-drag");
    bool CanCrossFileDrag=>armedFileDrag.HasValue && DateTime.UtcNow<armedFileUntil && outgoingButtons.SetEquals(new[]{0});
    readonly HashSet<int> physicalKeys = [];

    InputWindow? window;
    ApplicationContext? context;
    Exception? startupException;
    IntPtr mouseHook;
    IntPtr keyHook;
    int disposeRequested;
    bool connected;
    bool remote;
    bool receiving;
    bool keyboardRemote;
    bool keyboardFollowsReturn;
    readonly KeyboardFocusRouter keyboardFocus=new();
    bool traceNextKeyboardRoute=true;
    void SendKey(int key,bool down)=>Send?.Invoke(new {type="key",key,down});
    void SetKeyboardTarget(bool mac) {
        if(keyboardFocus.TargetMac==mac)return;
        keyboardFocus.SetTarget(mac,SendKey);
        traceNextKeyboardRoute=true;
        Diagnostics.Write("keyboard-target", mac ? "Mac" : "Windows");
        if(mac)foreach(var key in new[]{16,17,18,91})
            if(physicalKeys.Contains(key))keyboardFocus.AdoptModifier(key,SendKey);
    }
    void ReclaimLocalKeyboard() {
        if(!keyboardRemote)return;
        keyboardRemote=false;SetKeyboardTarget(false);
        Send?.Invoke(new {type="keyboard-focus",mac=false});
    }
    void SendOwnership(Dictionary<string,object> message,long? session=null) {
        message["ownerEpoch"]=outgoingEpochs.Next();
        if(session is long epoch)message["sessionEpoch"]=epoch;
        Send?.Invoke(message);
    }
    (double Start,double End) portalSpan=(0,1);
    bool dualPortal;
    Side? activeExit;
    bool? localPointerOwner;
    readonly PointerOwnershipEpochs outgoingEpochs=new();
    readonly PointerOwnershipEpochs incomingEpochs=new();
    long? outgoingPointerSession,incomingPointerSession;
    CursorConcealer? cursorConcealer;
    DateTime entered = DateTime.MinValue;
    Side side = Side.right;
    Rectangle bridgeBounds = Screen.PrimaryScreen?.Bounds ?? SystemInformation.VirtualScreen;
    Rectangle[] localDisplayBounds = Screen.AllScreens.Select(screen => screen.Bounds).ToArray();

    public Action<object>? Send;
    public Action<string>? Status;

    public InputBridge() {
        mouseProc = MouseHook;
        keyProc = KeyHook;
        inputThread = new Thread(InputThreadMain) {
            IsBackground = false,
            Name = "ScreenBridge input"
        };
        inputThread.SetApartmentState(ApartmentState.STA);
        inputThread.Start();
        if (!ready.Wait(TimeSpan.FromSeconds(5))) {
            Interlocked.Exchange(ref disposeRequested, 1);
            throw new TimeoutException("Timed out starting the input service");
        }
        if (startupException != null) throw new InvalidOperationException("Could not start the input service", startupException);
    }

    void InputThreadMain() {
        try {
            window = new InputWindow(this);
            window.Create();
            mouseHook = SetWindowsHookEx(14, mouseProc, GetModuleHandle(null), 0);
            keyHook = SetWindowsHookEx(13, keyProc, GetModuleHandle(null), 0);
            if (mouseHook == IntPtr.Zero || keyHook == IntPtr.Zero) throw new InvalidOperationException("Could not install input hooks");
            var device = new RAWINPUTDEVICE { UsagePage = 1, Usage = 2, Flags = 0x100, Target = window.Handle };
            if (!RegisterRawInputDevices([device], 1, (uint)Marshal.SizeOf<RAWINPUTDEVICE>()))
                throw new InvalidOperationException("Could not register mouse input");
            context = new ApplicationContext();
            ready.Set();
            Application.Run(context);
        } catch (Exception exception) {
            startupException = exception;
            Diagnostics.Write("input-thread", exception: exception);
            ready.Set();
        } finally {
            try {
                ReturnLocalCore(false);
                connected = false;
            } catch (Exception exception) {
                Diagnostics.Write("input-thread-release", exception: exception);
            }
            cursorConcealer?.Dispose();
            if (mouseHook != IntPtr.Zero) UnhookWindowsHookEx(mouseHook);
            if (keyHook != IntPtr.Zero) UnhookWindowsHookEx(keyHook);
            mouseHook = keyHook = IntPtr.Zero;
            window?.Destroy();
            window = null;
            CompletePending(new ObjectDisposedException(nameof(InputBridge)));
        }
    }

    Task Post(Action action, bool allowDuringDispose = false) {
        if ((!allowDuringDispose && Volatile.Read(ref disposeRequested) != 0) || window == null)
            return Task.FromException(new ObjectDisposedException(nameof(InputBridge)));
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        commands.Enqueue(new InputCommand(action, completion));
        if (!PostMessage(window.Handle, CommandMessage, IntPtr.Zero, IntPtr.Zero)) {
            completion.TrySetException(new InvalidOperationException("Could not post to the input service"));
        }
        return completion.Task;
    }

    void DrainCommands() {
        while (commands.TryDequeue(out var command)) {
            try {
                if(command.Completion.Task.IsCompleted)continue; command.Action();
                command.Completion.TrySetResult();
            } catch (Exception exception) {
                command.Completion.TrySetException(exception);
            }
        }
    }

    void CompletePending(Exception exception) {
        while (commands.TryDequeue(out var command)) command.Completion.TrySetException(exception);
    }

    public Task ConfigureAsync(Side selectedSide, Rectangle selected, IEnumerable<Rectangle> displays, (double Start,double End)? span=null, bool dual=false) {
        var displaySnapshot = displays.Distinct().ToArray();
        return Post(() => {
            var geometryChanged=side != selectedSide || bridgeBounds != selected ||
                portalSpan != (span ?? (0d,1d)) || dualPortal != dual;
            // A monitor-layout exchange only invalidates an in-flight pointer
            // crossing. Keyboard-only ownership has no display geometry.
            if (geometryChanged && (remote || receiving)) ReturnLocalCore(notify: connected);
            portalSpan=span ?? (0,1);
            dualPortal=dual;
            side = selectedSide;
            bridgeBounds = selected;
            localDisplayBounds = displaySnapshot;
        });
    }

    public void Configure(Side selectedSide, Rectangle selected, IEnumerable<Rectangle> displays) =>
        Observe(ConfigureAsync(selectedSide, selected, displays), "configure-input");

    public void SetConnected(bool value) => Observe(Post(() => {
        connected = value;
        if (!value) { ReturnLocalCore(false);incomingEpochs.ResetPeer(); }
    }), "set-connected");

    public Task ReceiveAsync(JsonElement message) => Post(() => { if (connected) ReceiveCore(message); });

    public void ReturnLocal(bool notify, double? position = null) =>
        Observe(Post(() => ReturnLocalCore(notify, position)), "return-local");

    static async void Observe(Task task, string operation) {
        try { await task.ConfigureAwait(false); }
        catch (ObjectDisposedException) { }
        catch (Exception exception) { Diagnostics.Write(operation, exception: exception); }
    }

    Side Exit => side switch { Side.right => Side.left, Side.left => Side.right, Side.above => Side.below, _ => Side.above };

    static double Fraction(Point point, Rectangle bounds, Side edge) => Math.Clamp(
        edge is Side.right or Side.left
            ? (point.Y - bounds.Top) / (double)bounds.Height
            : (point.X - bounds.Left) / (double)bounds.Width,
        0,
        1);

    static Point EdgePoint(double fraction, Rectangle bounds, Side edge) {
        fraction = Math.Clamp(fraction, 0, 1);
        return edge switch {
            Side.left => new(bounds.Left + 1, bounds.Top + (int)(fraction * (bounds.Height - 1))),
            Side.right => new(bounds.Right - 2, bounds.Top + (int)(fraction * (bounds.Height - 1))),
            Side.above => new(bounds.Left + (int)(fraction * (bounds.Width - 1)), bounds.Top + 1),
            _ => new(bounds.Left + (int)(fraction * (bounds.Width - 1)), bounds.Bottom - 2)
        };
    }

    static Side OppositeEdge(Side edge) => edge switch { Side.left=>Side.right, Side.right=>Side.left, Side.above=>Side.below, _=>Side.above };
    (double Start,double End) SpanFor(Side edge) => dualPortal ? (edge==Side.below ? (0d,.5d) : (0d,1d)) : portalSpan;
    bool AllowedEdge(Side edge) => dualPortal ? edge is Side.left or Side.below : edge==Exit;
    Side? Crossing(Point point,int dx,int dy,bool physical) {
        var candidates=dualPortal ? (Math.Abs((long)dx)>Math.Abs((long)dy) ? new[]{Side.left,Side.below} : new[]{Side.below,Side.left}) : new[]{Exit};
        foreach(var edge in candidates) {
            var f=Fraction(point,bridgeBounds,edge);var span=SpanFor(edge);
            if(f>=span.Start && f<=span.End && (physical ? DisplayPortal.CanStartCross(point,bridgeBounds,localDisplayBounds,edge,dx,dy) : DisplayPortal.CanCross(point,bridgeBounds,localDisplayBounds,edge,dx,dy))) return edge;
        }
        return null;
    }
    double PortalFraction(Point point,Side edge) {
        var span=SpanFor(edge);
        return Math.Clamp((Fraction(point,bridgeBounds,edge)-span.Start)/Math.Max(.00001,span.End-span.Start),0,1);
    }
    Point PortalPoint(double fraction,Side edge) {
        var span=SpanFor(edge);
        return EdgePoint(span.Start+Math.Clamp(fraction,0,1)*(span.End-span.Start),bridgeBounds,edge);
    }
    Side MessageExit(JsonElement message) {
        if(message.TryGetProperty("edge",out var value) && value.ValueKind==JsonValueKind.String && Enum.TryParse<Side>(value.GetString(),out var macEdge)) {
            var edge=OppositeEdge(macEdge);if(AllowedEdge(edge))return edge;
        }
        return activeExit ?? (dualPortal ? Side.below : Exit);
    }

    void Warp(Point point) {
        var desktop = SystemInformation.VirtualScreen;
        Inject(new INPUT {
            Type = 0,
            Data = new INPUTUNION {
                Mouse = new MOUSEINPUT {
                    Dx = (int)((point.X - desktop.Left) * 65535.0 / Math.Max(1, desktop.Width - 1)),
                    Dy = (int)((point.Y - desktop.Top) * 65535.0 / Math.Max(1, desktop.Height - 1)),
                    Flags = 0x8000 | 0x4000 | 1,
                    ExtraInfo = (UIntPtr)Marker
                }
            }
        });
    }

    void HideCursor() {
        cursorConcealer ??= new CursorConcealer();
        if(cursorConcealer.Visible)return;
        var point=Cursor.Position;
        var screen=Screen.FromPoint(point).WorkingArea;
        var insetX=Math.Min(24,Math.Max(0,(screen.Width-1)/2));
        var insetY=Math.Min(24,Math.Max(0,(screen.Height-1)/2));
        var parked=new Point(Math.Clamp(point.X,screen.Left+insetX,screen.Right-1-insetX),
                             Math.Clamp(point.Y,screen.Top+insetY,screen.Bottom-1-insetY));
        cursorConcealer.Conceal(parked);
        if(parked!=point)Warp(parked);
    }

    void RestoreCursor() {
        if(cursorConcealer?.Visible==true) {
            cursorConcealer.Reveal();
            Cursor.Current=Cursors.Default;
        }
    }

    void ClaimLocalPointer() {
        if(localPointerOwner==true)return;
        localPointerOwner=true;
        RestoreCursor();
        SendOwnership(new Dictionary<string,object>{{"type","cursor-owner"},{"owner","windows"}});
    }

    void ReturnLocalCore(bool notify, double? position = null, Side? edge = null) {
        var releaseSession=remote?outgoingPointerSession:receiving?incomingPointerSession:null;
        if (remote) {
            remote = false;
            RestoreCursor();
            Warp(PortalPoint(position ?? 0.5,edge ?? activeExit ?? Exit));
        } else RestoreCursor();
        localPointerOwner=null;
        armedFileDrag=null;crossedFileDrag=null;
        activeExit=null;
        receiving = false;keyboardRemote=false;keyboardFollowsReturn=false;SetKeyboardTarget(false);
        outgoingButtons.Clear();
        ReleaseInjected();
        entered = DateTime.UtcNow;
        if (notify && connected) SendOwnership(new Dictionary<string,object>{{"type","release"}},releaseSession);
        outgoingPointerSession=null;incomingPointerSession=null;
        Status?.Invoke(connected ? "Connected · controlling this Windows PC" : "Not connected");
    }

    void RawInputCore(IntPtr handle) {
        try {
            uint length = 0;
            var header = (uint)Marshal.SizeOf<RAWINPUTHEADER>();
            GetRawInputData(handle, 0x10000003, IntPtr.Zero, ref length, header);
            if (length < header + 24 || length > 4096) return;
            var buffer = Marshal.AllocHGlobal((int)length);
            try {
                if (GetRawInputData(handle, 0x10000003, buffer, ref length, header) == uint.MaxValue) return;
                var rawHeader = Marshal.PtrToStructure<RAWINPUTHEADER>(buffer);
                if (rawHeader.Type != 0) return;
                var mouse = Marshal.PtrToStructure<RAWMOUSE>(buffer + (int)header);
                if (!connected || !PointerReclaimPolicy.IsPhysicalMotion(rawHeader.Device, mouse.Flags, mouse.LastX, mouse.LastY, mouse.Extra)) return;
                if(receiving && injectedButtons.Count==0) {
                    ReturnLocalCore(true);
                    ClaimLocalPointer();
                    return;
                }
                if(!remote && !receiving) { ClaimLocalPointer(); ReclaimLocalKeyboard(); }
                if (remote) {
                    Send?.Invoke(new Dictionary<string,object>{{"type","move"},{"dx",mouse.LastX},{"dy",mouse.LastY},{"sessionEpoch",outgoingPointerSession ?? 0}});
                } else if (!receiving && (outgoingButtons.Count == 0 || CanCrossFileDrag) && (DateTime.UtcNow - entered).TotalMilliseconds > DisplayPortal.CrossingCooldownMs) {
                    ReclaimLocalKeyboard();
                    GetCursorPos(out var cursor);
                    var point = new Point(cursor.X, cursor.Y);
                    if (Crossing(point,mouse.LastX,mouse.LastY,true) is Side edge)
                        BeginRemote(point,edge,DisplayPortal.Carry(new Point(point.X+Math.Clamp(mouse.LastX,-64,64),point.Y+Math.Clamp(mouse.LastY,-64,64)),bridgeBounds,edge));
                }
            } finally {
                Marshal.FreeHGlobal(buffer);
            }
        } catch (Exception exception) {
            Diagnostics.Write("raw-input", exception: exception);
        }
    }

    void BeginRemote(Point point,Side edge,int carry=0) {
        if (remote || receiving || !connected) return;
        if(CanCrossFileDrag) {
            crossedFileDrag=armedFileDrag;armedFileDrag=null;
            // Release only the local source drag; never inject a click on the peer.
            Button(0,false);
        }
        var fraction = PortalFraction(point,edge);
        activeExit=edge;
        remote = true;
        localPointerOwner=false;
        entered = DateTime.UtcNow;
        outgoingPointerSession=outgoingEpochs.Next();incomingPointerSession=null;
        SendOwnership(new Dictionary<string,object>{{"type","enter"},{"position",fraction},{"edge",OppositeEdge(edge).ToString()},{"carry",carry}},outgoingPointerSession);
        keyboardRemote=false;SetKeyboardTarget(true);
        HideCursor();
        Status?.Invoke("Connected · controlling Mac");
    }

    IntPtr MouseHook(int code, IntPtr message, IntPtr info) {
        try { return MouseHookCore(code, message, info); }
        catch (Exception exception) {
            Diagnostics.Write("mouse-hook", $"code={code};message={message.ToInt64()}", exception);
            return CallNextHookEx(mouseHook, code, message, info);
        }
    }

    IntPtr MouseHookCore(int code, IntPtr message, IntPtr info) {
        if (code < 0 || !connected) return CallNextHookEx(mouseHook, code, message, info);
        var mouse = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(info);
        if (mouse.ExtraInfo.ToUInt64() == Marker) return CallNextHookEx(mouseHook, code, message, info);
        var kind = message.ToInt32();
        if ((mouse.Flags & 1) != 0) return CallNextHookEx(mouseHook, code, message, info);
        // The cursor parking window can make Windows synthesize WM_MOUSEMOVE.
        // Only device-backed Raw Input may reclaim an inactive pointer on motion;
        // buttons and wheel events still reclaim immediately through this hook.
        if (kind == 0x200) {
            var route = PointerReclaimPolicy.RouteLocalMove(remote, receiving, keyboardRemote, localPointerOwner);
            if (route == LocalMouseMove.Suppress) return (IntPtr)1;
            if (route == LocalMouseMove.PassThrough) return CallNextHookEx(mouseHook, code, message, info);
        }
        if (receiving && injectedButtons.Count==0) {
            ReturnLocalCore(true);
            ClaimLocalPointer();
            return CallNextHookEx(mouseHook, code, message, info);
        }
        if (!remote && !receiving) { ClaimLocalPointer(); ReclaimLocalKeyboard(); }
        if (kind == 0x200) {
            GetCursorPos(out var cursor);
            var dx = mouse.Point.X - cursor.X;
            var dy = mouse.Point.Y - cursor.Y;
            var point = new Point(mouse.Point.X, mouse.Point.Y);
            if ((outgoingButtons.Count == 0 || CanCrossFileDrag) && (DateTime.UtcNow - entered).TotalMilliseconds > DisplayPortal.CrossingCooldownMs &&
                Crossing(point,dx,dy,true) is Side edge) {
                BeginRemote(point,edge,DisplayPortal.Carry(new Point(cursor.X+dx,cursor.Y+dy),bridgeBounds,edge));
                return (IntPtr)1;
            }
        }
        var button = kind switch {
            0x201 or 0x202 => 0,
            0x204 or 0x205 => 1,
            0x207 or 0x208 => 2,
            0x20B or 0x20C => ((mouse.MouseData >> 16) & 0xffff) == 1 ? 3 : 4,
            _ => -1
        };
        if (button >= 0) {
            var down = kind is 0x201 or 0x204 or 0x207 or 0x20B;
            if (down) outgoingButtons.Add(button); else outgoingButtons.Remove(button);
            if(button==0 && !down) {
                armedFileDrag=null;
                if(crossedFileDrag is Guid token) {
                    crossedFileDrag=null;
                    if(remote) {FileDropped?.Invoke(token);return (IntPtr)1;}
                }
            }
            if (remote) {
                Send?.Invoke(new Dictionary<string,object>{{"type","button"},{"button",button},{"down",down},{"sessionEpoch",outgoingPointerSession ?? 0}});
                return (IntPtr)1;
            }
        }
        if (remote && kind is 0x20A or 0x20E) {
            var delta = unchecked((short)(mouse.MouseData >> 16));
            Send?.Invoke(new Dictionary<string,object>{{"type","scroll"},{"dy",kind==0x20A?delta:0},{"dx",kind==0x20E?delta:0},{"sessionEpoch",outgoingPointerSession ?? 0}});
            return (IntPtr)1;
        }
        return CallNextHookEx(mouseHook, code, message, info);
    }

    static int Normalize(int key) => key switch { 160 or 161 => 16, 162 or 163 => 17, 164 or 165 => 18, 92 => 91, _ => key };

    IntPtr KeyHook(int code, IntPtr message, IntPtr info) {
        try { return KeyHookCore(code, message, info); }
        catch (Exception exception) {
            Diagnostics.Write("key-hook", $"code={code};message={message.ToInt64()}", exception);
            return CallNextHookEx(keyHook, code, message, info);
        }
    }

    IntPtr KeyHookCore(int code, IntPtr message, IntPtr info) {
        if (code < 0) return CallNextHookEx(keyHook, code, message, info);
        var key = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(info);
        if (key.ExtraInfo.ToUInt64() == Marker || (key.Flags & 0x10) != 0) return CallNextHookEx(keyHook, code, message, info);
        var down = message.ToInt32() is 0x100 or 0x104;
        var normalized = Normalize((int)key.Key);
        if (down) physicalKeys.Add(normalized); else physicalKeys.Remove(normalized);
        if (!connected) {
            var inactive=keyboardFocus.Route(normalized,down);
            return inactive==KeyboardRoute.Suppress?(IntPtr)1:CallNextHookEx(keyHook,code,message,info);
        }
        if (down && key.Key == 27 &&
            (physicalKeys.Contains(17) || (GetAsyncKeyState(17) & 0x8000) != 0) &&
            (physicalKeys.Contains(18) || (GetAsyncKeyState(18) & 0x8000) != 0)) {
            ReturnLocalCore(true);
            return (IntPtr)1;
        }
        var route=keyboardFocus.Route(normalized,down);
        if(down && traceNextKeyboardRoute) {
            traceNextKeyboardRoute=false;
            Diagnostics.Write("keyboard-route", route.ToString());
        }
        if(route is KeyboardRoute.Mac or KeyboardRoute.MacAndLocal)SendKey(normalized,down);
        if(route is KeyboardRoute.Mac or KeyboardRoute.Suppress)return (IntPtr)1;
        return CallNextHookEx(keyHook, code, message, info);
    }

    void ReceiveCore(JsonElement message) {
        var type = message.GetProperty("type").GetString();
        if(type is "cursor-owner" or "enter" or "reject" or "release" or "return") {
            if(type is "reject" or "release" or "return") {
                var session=remote?outgoingPointerSession:receiving?incomingPointerSession:null;
                if(!incomingEpochs.MatchesSession(message,session))return;
            }
            if(!incomingEpochs.Accept(message))return;
        }
        var position = message.TryGetProperty("position",out var positionValue) && positionValue.TryGetDouble(out var n) && double.IsFinite(n) ? Math.Clamp(n,0,1) : 0.5;
        switch (type) {
            case "cursor-owner":
                if(!remote && !receiving && message.TryGetProperty("owner",out var owner) &&
                   owner.ValueKind==JsonValueKind.String && owner.GetString()=="mac") {
                    localPointerOwner=false;
                    HideCursor();
                }
                break;
            case "keyboard-focus":
                if(message.TryGetProperty("mac",out var mac) && mac.ValueKind is JsonValueKind.True or JsonValueKind.False) {
                    keyboardRemote=mac.GetBoolean() && !receiving && !remote;
                    SetKeyboardTarget(remote || keyboardRemote);
                }
                break;
            case "enter":
                if (remote) ReturnLocalCore(false);
                keyboardRemote=false;RestoreCursor();SetKeyboardTarget(false);
                ReleaseInjected();
                localPointerOwner=true;
                receiving = true;
                incomingPointerSession=message.TryGetProperty("sessionEpoch",out var incomingSession) && incomingSession.TryGetInt64(out var incomingEpoch) ? incomingEpoch : null;
                outgoingPointerSession=null;
                keyboardFollowsReturn=message.TryGetProperty("keyboardFollows",out var follows) && follows.ValueKind==JsonValueKind.True;
                entered = DateTime.UtcNow;
                activeExit=MessageExit(message);
                Warp(PortalPoint(position,activeExit.Value));
                Status?.Invoke("Connected · Mac input controls Windows");
                break;
            case "reject":
                if (remote) ReturnLocalCore(false, position, MessageExit(message));
                break;
            case "release":
                ReturnLocalCore(false, position, MessageExit(message));
                break;
            case "return":
                var cameBack=remote;
                ReturnLocalCore(false, position, MessageExit(message));
                if(cameBack)localPointerOwner=true;
                break;
            case "move": {
                if (!receiving || !incomingEpochs.MatchesSession(message,incomingPointerSession)) break;
                var dx = (int)Math.Clamp(message.GetProperty("dx").GetDouble(), -32768, 32767);
                var dy = (int)Math.Clamp(message.GetProperty("dy").GetDouble(), -32768, 32767);
                GetCursorPos(out var cursor);
                var current = new Point(cursor.X, cursor.Y);
                var target = new Point(current.X + dx, current.Y + dy);
                if (injectedButtons.Count == 0 && bridgeBounds.Contains(current) &&
                    (DateTime.UtcNow - entered).TotalMilliseconds > DisplayPortal.CrossingCooldownMs &&
                    Crossing(target,dx,dy,false) is Side edge) {
                    var endedSession=incomingPointerSession;
                    var handoff=new Dictionary<string,object>{{"type","return"},{"position",PortalFraction(target,edge)},{"edge",OppositeEdge(edge).ToString()},{"carry",DisplayPortal.Carry(target,bridgeBounds,edge)}};
                    activeExit=null;
                    receiving = false;keyboardRemote=keyboardFollowsReturn;keyboardFollowsReturn=false;
                    ReleaseInjected();SetKeyboardTarget(keyboardRemote);
                    localPointerOwner=false;HideCursor();
                    SendOwnership(handoff,endedSession);incomingPointerSession=null;
                    Status?.Invoke("Connected · controlling Mac");
                    break;
                }
                Inject(new INPUT { Type = 0, Data = new INPUTUNION { Mouse = new MOUSEINPUT { Dx = dx, Dy = dy, Flags = 1, ExtraInfo = (UIntPtr)Marker } } });
                break;
            }
            case "key":
                if (receiving && message.TryGetProperty("key",out var key) && key.TryGetInt32(out var vk) && vk is >=1 and <=255 && message.TryGetProperty("down",out var kd) && kd.ValueKind is JsonValueKind.True or JsonValueKind.False) Key(vk,kd.GetBoolean());
                break;
            case "button":
                if (receiving && incomingEpochs.MatchesSession(message,incomingPointerSession)) {
                    var down = message.GetProperty("down").GetBoolean();
                    Button(message.GetProperty("button").GetInt32(), down);
                }
                break;
            case "scroll":
                if (!receiving || !incomingEpochs.MatchesSession(message,incomingPointerSession)) break;
                var vertical = message.GetProperty("dy").GetInt32();
                var horizontal = message.GetProperty("dx").GetInt32();
                if (vertical != 0) Wheel(vertical, 0x800);
                if (horizontal != 0) Wheel(horizontal, 0x1000);
                break;
        }
    }

    void Key(int virtualKey, bool down) {
        if (virtualKey is < 1 or > 255) return;
        if (down) injectedKeys.Add(virtualKey); else injectedKeys.Remove(virtualKey);
        var extended = virtualKey is 33 or 34 or 35 or 36 or 37 or 38 or 39 or 40 or 45 or 46 or 91 or 92 or 111;
        Inject(new INPUT {
            Type = 1,
            Data = new INPUTUNION {
                Keyboard = new KEYBDINPUT {
                    Vk = (ushort)virtualKey,
                    Flags = (down ? 0u : 2u) | (extended ? 1u : 0u),
                    ExtraInfo = (UIntPtr)Marker
                }
            }
        });
    }

    void Button(int button, bool down) {
        if (button is < 0 or > 4) return;
        // Do not persist individual user input events.
        if (down) injectedButtons.Add(button); else injectedButtons.Remove(button);
        var flags = button switch { 0 => down ? 2u : 4u, 1 => down ? 8u : 16u, 2 => down ? 32u : 64u, _ => down ? 128u : 256u };
        Inject(new INPUT {
            Type = 0,
            Data = new INPUTUNION {
                Mouse = new MOUSEINPUT {
                    Flags = flags,
                    MouseData = button == 3 ? 1u : button == 4 ? 2u : 0u,
                    ExtraInfo = (UIntPtr)Marker
                }
            }
        });
    }

    void Wheel(int delta, uint flag) => Inject(new INPUT {
        Type = 0,
        Data = new INPUTUNION {
            Mouse = new MOUSEINPUT { Flags = flag, MouseData = unchecked((uint)delta), ExtraInfo = (UIntPtr)Marker }
        }
    });

    void Inject(INPUT input) {
        if (SendInput(1, [input], Marshal.SizeOf<INPUT>()) == 1) return;
        var error = Marshal.GetLastWin32Error();
        Diagnostics.Write("send-input-failed", $"type={input.Type};error={error}");
        Status?.Invoke("Windows blocked input. Elevated apps and secure screens may need local control.");
    }

    void ReleaseInjected() {
        foreach (var key in injectedKeys.ToArray()) Key(key, false);
        foreach (var button in injectedButtons.ToArray()) Button(button, false);
    }

    public void Dispose() {
        if (Interlocked.Exchange(ref disposeRequested, 1) != 0) return;
        Observe(Post(() => {
            ReturnLocalCore(false);
            connected = false;
            context?.ExitThread();
        }, true), "dispose-input");
    }

    sealed record InputCommand(Action Action, TaskCompletionSource Completion);

    // A process-owned hit target for WM_SETCURSOR, independent of the
    // foreground application's ShowCursor counter and system cursor theme.
    sealed class CursorConcealer : Form {
        const int SetCursorMessage=0x20;
        readonly System.Windows.Forms.Timer reconcileTimer = new() { Interval=40 };
        internal CursorConcealer() {
            FormBorderStyle=FormBorderStyle.None;
            Size=new Size(3,3);
            StartPosition=FormStartPosition.Manual;
            ShowInTaskbar=false;
            TopMost=true;
            BackColor=Color.Black;
            // Keep the tiny topmost hit target for WM_SETCURSOR, but avoid
            // painting a visible black speck over the Windows desktop.
            Opacity=0.01;
            reconcileTimer.Tick += (_,_)=>Reconcile();
        }
        protected override bool ShowWithoutActivation=>true;
        protected override CreateParams CreateParams {
            get { var cp=base.CreateParams; cp.ExStyle|=0x08000000|0x80; return cp; }
        }
        internal void Conceal(Point point) {
            Location=new Point(point.X-1,point.Y-1);
            if(!Visible)Show();
            SetCursor(IntPtr.Zero);
            reconcileTimer.Start();
        }
        internal void Reveal() {
            reconcileTimer.Stop();
            Hide();
        }
        void Reconcile() {
            var cursor=new CURSORINFO { Size=Marshal.SizeOf<CURSORINFO>() };
            if(!GetCursorInfo(ref cursor))return;
            // A queued move or an application cursor update can land after
            // the first park. Keep the hit target under that system cursor.
            var bounds=new Rectangle(cursor.Position.X-1,cursor.Position.Y-1,3,3);
            if(Bounds!=bounds)Bounds=bounds;
            if(cursor.Cursor!=IntPtr.Zero)SetCursor(IntPtr.Zero);
        }
        protected override void Dispose(bool disposing) {
            if(disposing)reconcileTimer.Dispose();
            base.Dispose(disposing);
        }
        protected override void WndProc(ref Message message) {
            if(message.Msg==0x84) {message.Result=(IntPtr)1;return;} // HTCLIENT
            if(message.Msg==SetCursorMessage) {
                SetCursor(IntPtr.Zero);message.Result=(IntPtr)1;return;
            }
            base.WndProc(ref message);
        }
    }

    sealed class InputWindow(InputBridge owner) : NativeWindow {
        internal void Create() => CreateHandle(new CreateParams { Caption = "ScreenBridge Input", Parent = (IntPtr)MessageOnlyWindow });
        internal void Destroy() { if (Handle != IntPtr.Zero) DestroyHandle(); }

        protected override void WndProc(ref Message message) {
            if (message.Msg == CommandMessage) {
                owner.DrainCommands();
                return;
            }
            if (message.Msg == RawInputMessage) owner.RawInputCore(message.LParam);
            base.WndProc(ref message);
        }
    }

    delegate IntPtr HookProc(int code, IntPtr message, IntPtr info);
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct CURSORINFO { public int Size,Flags;public IntPtr Cursor;public POINT Position; }
    [StructLayout(LayoutKind.Sequential)] struct MSLLHOOKSTRUCT { public POINT Point; public uint MouseData, Flags, Time; public UIntPtr ExtraInfo; }
    [StructLayout(LayoutKind.Sequential)] struct KBDLLHOOKSTRUCT { public uint Key, Scan, Flags, Time; public UIntPtr ExtraInfo; }
    [StructLayout(LayoutKind.Sequential)] struct RAWINPUTHEADER { public uint Type, Size; public IntPtr Device, WParam; }
    [StructLayout(LayoutKind.Explicit, Size = 24)] struct RAWMOUSE {
        [FieldOffset(0)] public ushort Flags;
        [FieldOffset(4)] public uint Buttons;
        [FieldOffset(8)] public uint RawButtons;
        [FieldOffset(12)] public int LastX;
        [FieldOffset(16)] public int LastY;
        [FieldOffset(20)] public uint Extra;
    }
    [StructLayout(LayoutKind.Sequential)] struct RAWINPUTDEVICE { public ushort UsagePage, Usage; public uint Flags; public IntPtr Target; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint Type; public INPUTUNION Data; }
    [StructLayout(LayoutKind.Explicit)] struct INPUTUNION {
        [FieldOffset(0)] public MOUSEINPUT Mouse;
        [FieldOffset(0)] public KEYBDINPUT Keyboard;
    }
    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int Dx, Dy; public uint MouseData, Flags, Time; public UIntPtr ExtraInfo; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort Vk, Scan; public uint Flags, Time; public UIntPtr ExtraInfo; }

    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int kind, HookProc proc, IntPtr module, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr message, IntPtr info);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string? name);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT point);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern bool RegisterRawInputDevices(RAWINPUTDEVICE[] devices, uint count, uint size);
    [DllImport("user32.dll")] static extern uint GetRawInputData(IntPtr handle, uint command, IntPtr data, ref uint length, uint header);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern IntPtr SetCursor(IntPtr cursor);
    [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CURSORINFO cursor);
}
