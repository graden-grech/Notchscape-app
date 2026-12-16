using System.Text.Json;
using ScreenBridge;

static JsonElement Message(object value) => JsonSerializer.SerializeToElement(value);
static void Require(bool condition, string message) {
    if (!condition) throw new InvalidOperationException(message);
}

Require(PointerReclaimPolicy.IsPhysicalMotion((IntPtr)1, 0, 1, 0), "Physical relative motion must reclaim the pointer");
Require(!PointerReclaimPolicy.IsPhysicalMotion(IntPtr.Zero, 0, 1, 0), "Synthetic cursor movement must not reclaim keyboard focus");
Require(!PointerReclaimPolicy.IsPhysicalMotion((IntPtr)1, 1, 20, 20), "Absolute cursor warps must not reclaim keyboard focus");
Require(!PointerReclaimPolicy.IsPhysicalMotion((IntPtr)1, 0, 0, 0), "A stationary report must not reclaim keyboard focus");
Require(!PointerReclaimPolicy.IsPhysicalMotion((IntPtr)1, 0, 7, 3, PointerReclaimPolicy.InjectedMarker),
    "Bridge-generated relative input must not reclaim the Windows pointer after a return");
Require(PointerReclaimPolicy.RouteLocalMove(true, false, false, false) == LocalMouseMove.Suppress,
    "Outbound handoff must suppress Windows mouse movement even while its cursor is hidden");
Require(PointerReclaimPolicy.RouteLocalMove(false, false, true, false) == LocalMouseMove.PassThrough,
    "A keyboard-only handoff must leave the mouse routing to Raw Input");
Require(PointerReclaimPolicy.RouteLocalMove(false, false, false, true) == LocalMouseMove.TrackCrossing,
    "A local Windows pointer can still cross to the Mac");

var ownerEpochs=new PointerOwnershipEpochs();
var firstEnter=Message(new {type="enter",ownerEpoch=1,sessionEpoch=11});
Require(ownerEpochs.Accept(firstEnter),"First peer ownership epoch was rejected");
Require(ownerEpochs.MatchesSession(firstEnter,11),"Current pointer session did not match");
var staleRelease=Message(new {type="release",ownerEpoch=2,sessionEpoch=10});
Require(!ownerEpochs.MatchesSession(staleRelease,11),"A prior-session release matched the current crossing");
Require(ownerEpochs.Accept(Message(new {type="return",ownerEpoch=2,sessionEpoch=11})),"Valid return epoch was rejected after stale-session filtering");
Require(!ownerEpochs.Accept(Message(new {type="release",ownerEpoch=1,sessionEpoch=11})),"Duplicate owner epoch was accepted");
var legacyEpochs=new PointerOwnershipEpochs();
Require(legacyEpochs.Accept(Message(new {type="enter",position=.5})),"Legacy untagged peer was rejected");
legacyEpochs.ResetPeer();
Require(legacyEpochs.Accept(Message(new {type="enter",ownerEpoch=1,sessionEpoch=2})),"Reconnect did not reset the peer epoch capability");

var session = new object();
var buffer = new RemoteInputBuffer<object>();
for (var index = 0; index < 1000; index++) {
    var result = buffer.Enqueue(session, Message(new { type = "move", dx = 1, dy = 0 }), out var schedule);
    Require(result == RemoteEnqueueResult.Queued, "Move burst overflowed unexpectedly");
    Require(schedule == (index == 0), "Drain scheduling was duplicated during a move burst");
}
Require(buffer.Count == 1, "Consecutive move burst was not coalesced");

buffer.Enqueue(session, Message(new { type = "button", button = 0, down = true }), out _);
buffer.Enqueue(session, Message(new { type = "button", button = 0, down = false }), out _);
for (var index = 0; index < 500; index++)
    buffer.Enqueue(session, Message(new { type = "move", dx = .5, dy = -.25 }), out _);
buffer.Enqueue(session, Message(new { type = "button", button = 1, down = true }), out _);
buffer.Enqueue(session, Message(new { type = "button", button = 1, down = false }), out _);
buffer.Enqueue(session, Message(new { type = "scroll", dx = 0, dy = 120 }), out _);
buffer.Enqueue(session, Message(new { type = "release" }), out _);
buffer.Enqueue(session, Message(new { type = "layout", side = "right" }), out _);

var order = new List<string>();
var moves = new List<(double X, double Y)>();
while (buffer.TryDequeue(out var item, out var scheduleNext)) {
    Require(item != null, "Dequeued item was null");
    var current = item!;
    if (current.IsMove) {
        order.Add("move");
        moves.Add((current.Dx, current.Dy));
    } else order.Add(current.Message.GetProperty("type").GetString() ?? "missing");
    Require(scheduleNext == (buffer.Count > 0), "Next-drain scheduling did not match queue state");
}
var expected = new[] { "move", "button", "button", "move", "button", "button", "scroll", "release", "layout" };
Require(order.SequenceEqual(expected), "Move/button/scroll/release/layout ordering changed");
Require(moves.Count == 2 && moves[0] == (1000, 0) && moves[1] == (250, -125), "Coalesced move totals changed");

var barrier = new RemoteInputBuffer<object>();
barrier.Enqueue(session, Message(new { type = "move", dx = 1, dy = 1 }), out _);
barrier.Enqueue(session, Message(new { type = "button", button = 0, down = true }), out _);
barrier.Enqueue(session, Message(new { type = "move", dx = 2, dy = 2 }), out _);
Require(barrier.Count == 3, "Non-move event did not split move segments");

var bounded = new RemoteInputBuffer<object>(256);
RemoteEnqueueResult overflowResult = RemoteEnqueueResult.Queued;
for (var index = 0; index < 257; index++)
    overflowResult = bounded.Enqueue(session, Message(new { type = "key", key = 65, down = index % 2 == 0 }), out _);
Require(overflowResult == RemoteEnqueueResult.Overflow, "Queue did not fail closed at 257 pending items");
Require(bounded.Count == 0, "Overflow did not clear pending input");

var leftDisplay = new Rectangle(-1920, 0, 1920, 1080);
var rightDisplay = new Rectangle(0, 0, 1920, 1080);
var localDisplays = new[] { leftDisplay, rightDisplay };
Require(DisplayPortal.SelectExtremeIndex(localDisplays, Side.left) == 0,
    "Windows-right layout did not default to the leftmost exposed Windows display");
Require(DisplayPortal.SelectExtremeIndex(localDisplays, Side.right) == 1,
    "Windows-left layout did not default to the rightmost exposed Windows display");
var verticalDisplays = new[] { new Rectangle(0, -1080, 1920, 1080), new Rectangle(0, 0, 1920, 1080) };
Require(DisplayPortal.SelectExtremeIndex(verticalDisplays, Side.above) == 0,
    "Below layout did not default to the topmost exposed display");
Require(DisplayPortal.SelectExtremeIndex(verticalDisplays, Side.below) == 1,
    "Above layout did not default to the bottommost exposed display");
Require(!DisplayPortal.CanCross(new Point(-1, 500), leftDisplay, localDisplays, Side.right, 4, 0),
    "Portal crossed an edge occupied by another local Windows display");
Require(DisplayPortal.CanCross(new Point(-1920, 500), leftDisplay, localDisplays, Side.left, -4, 0),
    "Portal rejected the selected display's exposed outer edge");
Require(!DisplayPortal.CanCross(new Point(0, 500), rightDisplay, localDisplays, Side.left, -4, 0),
    "Portal crossed from the primary display into the adjacent local display");
Require(DisplayPortal.CanCross(new Point(1919, 500), rightDisplay, localDisplays, Side.right, 4, 0),
    "Portal rejected the primary display's exposed outer edge");
Require(DisplayPortal.CanCross(new Point(1925, 500), rightDisplay, localDisplays, Side.right, 10, 0),
    "Portal rejected a next remote delta that crossed the selected display edge");
Require(!DisplayPortal.CanCross(new Point(1919, 1200), rightDisplay, localDisplays, Side.right, 4, 0),
    "Portal accepted a point outside the selected display's edge span");
Require(!DisplayPortal.CanStartCross(new Point(1925, 500), rightDisplay, localDisplays, Side.right, 10, 0),
    "Source capture started when the physical pointer was outside the selected monitor");

var inputService = new InputBridge();
var disconnectedStatusEvents = 0;
inputService.Status = _ => Interlocked.Increment(ref disconnectedStatusEvents);
await inputService.ReceiveAsync(Message(new { type = "enter", position = .5 }));
Require(disconnectedStatusEvents == 0, "Disconnected input service processed a late remote command");
await inputService.ConfigureAsync(Side.left, leftDisplay, localDisplays);
await inputService.ConfigureAsync(Side.right, rightDisplay, localDisplays);
inputService.Dispose();


var keyboard = new KeyboardFocusRouter();
var forwardedKeys = new List<(int Key,bool Down)>();
void SendKeyboard(int key,bool down)=>forwardedKeys.Add((key,down));
Require(keyboard.Route(65,true)==KeyboardRoute.Local && keyboard.Route(65,false)==KeyboardRoute.Local,"Keyboard starts on Windows");
keyboard.SetTarget(true,SendKeyboard);
Require(keyboard.Route(66,true)==KeyboardRoute.Mac && keyboard.Route(66,false)==KeyboardRoute.Mac,"Keyboard follows Mac pointer");
Require(keyboard.Route(67,true)==KeyboardRoute.Mac,"Held remote key");
keyboard.SetTarget(false,SendKeyboard);
Require(forwardedKeys.SequenceEqual(new[]{(67,false)}),"Leaving Mac releases held remote keys");
Require(keyboard.Route(67,true)==KeyboardRoute.Suppress && keyboard.Route(67,false)==KeyboardRoute.Suppress,"Held remote key cannot leak onto Windows");
Require(keyboard.Route(68,true)==KeyboardRoute.Local && keyboard.Route(68,false)==KeyboardRoute.Local,"Windows keyboard restored");
Require(keyboard.Route(17,true)==KeyboardRoute.Local,"Physical modifier held locally");
keyboard.SetTarget(true,SendKeyboard);
keyboard.AdoptModifier(17,SendKeyboard);
Require(forwardedKeys.Last()==(17,true),"Existing modifier follows to Mac");
Require(keyboard.Route(17,false)==KeyboardRoute.MacAndLocal,"Modifier released on both destinations");
Require(keyboard.Route(69,true)==KeyboardRoute.Mac,"New remote key");
keyboard.SetTarget(false,SendKeyboard);
Require(keyboard.Route(69,false)==KeyboardRoute.Suppress,"Key-up after returning cannot leak");
Console.WriteLine("PASS: keyboard follows pointer, held-key isolation, modifier handoff and Windows restoration");

Require(DisplayPortal.CrossingCooldownMs==25,"Handoff cooldown regression");
Require(DisplayPortal.Carry(new Point(-1920,1093),leftDisplay,Side.below)==14,"Bottom edge carries remaining motion");
Require(DisplayPortal.Carry(new Point(-1934,500),leftDisplay,Side.left)==14,"Left edge carries remaining motion");
Require(DisplayPortal.Carry(new Point(-99999,500),leftDisplay,Side.left)==64,"Overshoot bounded");
Require(DisplayPortal.Carry(new Point(-1919,500),leftDisplay,Side.left)==0,"Inward movement not overshoot");
Console.WriteLine("REMOTE_INPUT_BUFFER_TESTS_OK");
