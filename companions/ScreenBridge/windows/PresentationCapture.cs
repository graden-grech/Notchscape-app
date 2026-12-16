using System.Buffers.Binary;
using System.Drawing.Imaging;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows.Forms;

namespace ScreenBridge;

sealed record ShareWindow(IntPtr Handle,string Title,string AppName,uint ProcessId,int Width,int Height) {
    public override string ToString()=>$"{Title}  ·  {AppName}  ·  {Width} × {Height}";
}
sealed record ShareDisplay(Screen Screen) {
    public override string ToString()=>$"{(Screen.Primary?"Primary":"Display")}  ·  {Screen.Bounds.Width} × {Screen.Bounds.Height}  ·  {Screen.DeviceName}";
}
sealed class WindowPickerDialog : Form {
    readonly ListBox windows=new(){Dock=DockStyle.Fill,IntegralHeight=false};
    public ShareWindow? SelectedWindow=>windows.SelectedItem as ShareWindow;
    WindowPickerDialog(IEnumerable<ShareWindow> choices) {
        Text="Share a window to Mac";ClientSize=new Size(680,460);MinimumSize=new Size(560,360);
        StartPosition=FormStartPosition.CenterParent;FormBorderStyle=FormBorderStyle.Sizable;
        var heading=new Label{Dock=DockStyle.Top,Height=70,Padding=new Padding(18,16,18,8),Text="Choose one app window. Only that window is shared.",Font=new Font("Segoe UI",10,FontStyle.Bold)};
        var footer=new Panel{Dock=DockStyle.Bottom,Height=62,Padding=new Padding(12)};
        var cancel=new Button{Text="Cancel",DialogResult=DialogResult.Cancel,Width=100,Height=32,Anchor=AnchorStyles.Right|AnchorStyles.Top};
        var share=new Button{Text="Continue",DialogResult=DialogResult.OK,Width=112,Height=32,Anchor=AnchorStyles.Right|AnchorStyles.Top};
        cancel.Location=new Point(footer.Width-230,12);share.Location=new Point(footer.Width-118,12);
        footer.Resize+=(_,_)=>{cancel.Location=new Point(footer.ClientSize.Width-230,12);share.Location=new Point(footer.ClientSize.Width-118,12);};
        footer.Controls.Add(cancel);footer.Controls.Add(share);
        foreach(var item in choices)windows.Items.Add(item);
        if(windows.Items.Count>0)windows.SelectedIndex=0;
        Controls.Add(windows);Controls.Add(heading);Controls.Add(footer);
        AcceptButton=share;CancelButton=cancel;
        share.Click+=(_,_)=>{if(SelectedWindow==null)DialogResult=DialogResult.None;};
    }
    public static ShareWindow? Pick(IWin32Window owner) {
        var choices=WindowCatalog.Enumerate();
        if(choices.Count==0){MessageBox.Show(owner,"No shareable app windows were found.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return null;}
        using var dialog=new WindowPickerDialog(choices);
        return dialog.ShowDialog(owner)==DialogResult.OK?dialog.SelectedWindow:null;
    }
}
sealed class DisplayPickerDialog : Form {
    readonly CheckedListBox displays=new(){Dock=DockStyle.Fill,CheckOnClick=true,IntegralHeight=false};
    readonly Button continueButton=new(){Text="Continue",DialogResult=DialogResult.OK,Width=112,Height=32,Enabled=false};
    public IReadOnlyList<ShareDisplay> SelectedDisplays=>displays.CheckedItems.Cast<ShareDisplay>().ToArray();
    DisplayPickerDialog(IEnumerable<ShareDisplay> choices) {
        Text="Share displays to Mac";ClientSize=new Size(680,390);MinimumSize=new Size(560,320);
        StartPosition=FormStartPosition.CenterParent;FormBorderStyle=FormBorderStyle.Sizable;
        var heading=new Label{Dock=DockStyle.Top,Height=72,Padding=new Padding(18,16,18,8),Text="Choose one display, or select both for an extended desktop.",Font=new Font("Segoe UI",10,FontStyle.Bold)};
        var footer=new Panel{Dock=DockStyle.Bottom,Height=62,Padding=new Padding(12)};
        var cancel=new Button{Text="Cancel",DialogResult=DialogResult.Cancel,Width=100,Height=32};
        cancel.Location=new Point(footer.Width-230,12);continueButton.Location=new Point(footer.Width-118,12);
        footer.Resize+=(_,_)=>{cancel.Location=new Point(footer.ClientSize.Width-230,12);continueButton.Location=new Point(footer.ClientSize.Width-118,12);};
        footer.Controls.Add(cancel);footer.Controls.Add(continueButton);
        foreach(var item in choices)displays.Items.Add(item);
        displays.ItemCheck+=(_,e)=>BeginInvoke(new Action(()=>{
            if(displays.CheckedIndices.Count>2){displays.SetItemChecked(e.Index,false);}
            continueButton.Enabled=displays.CheckedIndices.Count is >=1 and <=2;
        }));
        Controls.Add(displays);Controls.Add(heading);Controls.Add(footer);
        AcceptButton=continueButton;CancelButton=cancel;
        continueButton.Click+=(_,_)=>{if(SelectedDisplays.Count is <1 or >2)DialogResult=DialogResult.None;};
    }
    public static IReadOnlyList<ShareDisplay>? Pick(IWin32Window owner) {
        var choices=Screen.AllScreens.OrderByDescending(s=>s.Primary).ThenBy(s=>s.Bounds.Left).ThenBy(s=>s.Bounds.Top).Select(s=>new ShareDisplay(s)).ToArray();
        if(choices.Length==0){MessageBox.Show(owner,"No displays are available to share.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return null;}
        using var dialog=new DisplayPickerDialog(choices);
        return dialog.ShowDialog(owner)==DialogResult.OK?dialog.SelectedDisplays:null;
    }
}
static class WindowCatalog {
    delegate bool EnumProc(IntPtr hwnd,IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback,IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd,StringBuilder text,int max);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowTextLength(IntPtr hwnd);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint processId);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd,out RECT rect);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd,int attribute,out int value,int size);
    [DllImport("user32.dll",EntryPoint="GetWindowLongW")] static extern int GetWindowLong(IntPtr hwnd,int index);
    [StructLayout(LayoutKind.Sequential)] struct RECT {public int Left,Top,Right,Bottom;}
    public static List<ShareWindow> Enumerate() {
        var result=new List<ShareWindow>();uint own=(uint)Environment.ProcessId;
        EnumWindows((hwnd,_)=>{
            if(!IsWindowVisible(hwnd)||IsIconic(hwnd)||hwnd==IntPtr.Zero)return true;
            if(DwmGetWindowAttribute(hwnd,14,out int cloaked,sizeof(int))==0 && cloaked!=0)return true;
            if((GetWindowLong(hwnd,-20)&0x80)!=0)return true;
            int length=Math.Clamp(GetWindowTextLength(hwnd),1,512);var title=new StringBuilder(length+1);
            if(GetWindowText(hwnd,title,title.Capacity)<=0)return true;
            GetWindowThreadProcessId(hwnd,out uint pid);if(pid==0||pid==own)return true;
            if(!GetWindowRect(hwnd,out var rect))return true;
            int width=rect.Right-rect.Left,height=rect.Bottom-rect.Top;
            if(width<220||height<120||width>8192||height>8192||(long)width*height>32_000_000)return true;
            string app;
            try {using var process=System.Diagnostics.Process.GetProcessById((int)pid);app=process.ProcessName;} catch {app="App";}
            if(app is "winlogon" or "LogonUI" or "LockApp" or "ScreenBridge")return true;
            result.Add(new(hwnd,title.ToString(),app,pid,width,height));
            return true;
        },IntPtr.Zero);
        return result.OrderBy(w=>w.AppName,StringComparer.CurrentCultureIgnoreCase).ThenBy(w=>w.Title,StringComparer.CurrentCultureIgnoreCase).Take(128).ToList();
    }
}

sealed class PresentationCaptureSession : IDisposable {
    const int MaxRecord=2*1024*1024;
    const int FpsDelayMs=66;
    const int DesktopFrameRate=30;
    const int PW_RENDERFULLCONTENT=2;
    const uint GA_ROOT=2;
    readonly IPAddress peer;
    readonly ShareWindow? window;
    readonly Screen? display;
    readonly int displayIndex;
    readonly string? displayGroup;
    readonly int displayCount;
    readonly CancellationTokenSource cancel=new();
    readonly byte[] key=RandomNumberGenerator.GetBytes(32);
    Task? sender;
    ulong sequence;
    bool remoteInputAllowed,inputPermitted;
    int disposed;
    readonly HashSet<int> heldButtons=[];
    readonly HashSet<ushort> heldKeys=[];
    static readonly ImageCodecInfo? JpegCodec=ImageCodecInfo.GetImageEncoders().FirstOrDefault(e=>e.MimeType=="image/jpeg");
    static readonly EncoderParameters JpegParameters=CreateJpegParameters();
    static EncoderParameters CreateJpegParameters(){var value=new EncoderParameters(1);value.Param[0]=new EncoderParameter(System.Drawing.Imaging.Encoder.Quality,62L);return value;}
    public event Action<PresentationCaptureSession,string>? Ended;
    public string Id {get;}=Guid.NewGuid().ToString("D");
    public string Name=>window?.Title ?? display?.DeviceName ?? "Shared display";
    public string Mode=>display==null?"window":"desktop";
    public bool IsStreaming=>sender!=null;
    public bool InputPermitted=>inputPermitted;
    public int Width{get;}
    public int Height{get;}
    public PresentationCaptureSession(IPAddress peer,ShareWindow window) {
        this.peer=peer;this.window=window;
        double scale=Math.Min(1,Math.Min(2560.0/window.Width,1600.0/window.Height));
        Width=Math.Max(1,(int)Math.Round(window.Width*scale));Height=Math.Max(1,(int)Math.Round(window.Height*scale));
    }
    public PresentationCaptureSession(IPAddress peer,Screen display,int displayIndex,string? group,int displayCount) {
        this.peer=peer;this.display=display;this.displayIndex=displayIndex;displayGroup=group;this.displayCount=displayCount;
        double scale=Math.Min(1,Math.Min(2560.0/display.Bounds.Width,1600.0/display.Bounds.Height));
        Width=Math.Max(1,(int)Math.Round(display.Bounds.Width*scale));Height=Math.Max(1,(int)Math.Round(display.Bounds.Height*scale));
    }
    public object OfferMessage(bool requestInput) {inputPermitted=requestInput;return new {type="presentation-offer",id=Id,key=Convert.ToBase64String(key),name=Name,width=Width,height=Height,mode="window",input=requestInput};}
    public object DesktopOfferMessage(bool requestInput) {
        inputPermitted=requestInput;
        if(display is null)throw new InvalidOperationException("A desktop stream requires a display.");
        if(displayGroup is not null)return new {type="presentation-offer",id=Id,key=Convert.ToBase64String(key),name=Name,width=Width,height=Height,mode="desktop",monitor=display.DeviceName,displayIndex,group=displayGroup,displayCount,input=requestInput};
        return new {type="presentation-offer",id=Id,key=Convert.ToBase64String(key),name=Name,width=Width,height=Height,mode="desktop",monitor=display.DeviceName,displayIndex=0,input=requestInput};
    }
    public void Start(bool allowRemoteInput) {
        if(sender!=null)return;remoteInputAllowed=inputPermitted && allowRemoteInput;sender=Run(cancel.Token);
    }
    async Task Run(CancellationToken token) {
        string? failure=null;
        try {
            using var client=new TcpClient{NoDelay=true};
            await client.ConnectAsync(peer,24873,token);
            using var stream=client.GetStream();
            await stream.WriteAsync(Encoding.ASCII.GetBytes(Id),token);
            long frameInterval=display is null?0:System.Diagnostics.Stopwatch.Frequency/DesktopFrameRate;
            long nextFrame=System.Diagnostics.Stopwatch.GetTimestamp();
            while(!token.IsCancellationRequested) {
                using var frame=Capture();
                if(frame!=null) {
                    using var encoded=new MemoryStream();
                    if(JpegCodec!=null)frame.Save(encoded,JpegCodec,JpegParameters);else frame.Save(encoded,ImageFormat.Jpeg);
                    if(encoded.Length>0 && encoded.Length<=MaxRecord-24)await WriteFrame(stream,encoded.ToArray(),token);
                }
                if(frameInterval==0)await Task.Delay(FpsDelayMs,token);
                else {
                    nextFrame+=frameInterval;
                    long remaining=nextFrame-System.Diagnostics.Stopwatch.GetTimestamp();
                    if(remaining>0)await Task.Delay(TimeSpan.FromSeconds((double)remaining/System.Diagnostics.Stopwatch.Frequency),token);
                    else if(-remaining>frameInterval)nextFrame=System.Diagnostics.Stopwatch.GetTimestamp();
                }
            }
        } catch(OperationCanceledException) { }
        catch(Exception ex) {failure=ex.Message;Diagnostics.Write("presentation-capture-ended",$"id={Id};error={ex.GetType().Name}");}
        finally {
            CryptographicOperations.ZeroMemory(key);
            if(failure!=null && !token.IsCancellationRequested)Ended?.Invoke(this,failure);
        }
    }
    bool IsOriginalWindow() {
        if(window is null)return display is not null && IsDefaultInputDesktop() && FindDisplay(display.DeviceName)!=null;
        if(!IsWindow(window.Handle))return false;
        GetWindowThreadProcessId(window.Handle,out uint processId);
        return processId!=0 && processId==window.ProcessId;
    }
    Bitmap? Capture() {
        if(display is not null)return CaptureDisplay(display);
        if(window is null || !IsOriginalWindow())throw new IOException("The shared window closed or changed ownership.");
        if(IsIconic(window.Handle)||!GetWindowRect(window.Handle,out var rect))return null;
        int sourceWidth=rect.Right-rect.Left,sourceHeight=rect.Bottom-rect.Top;
        if(sourceWidth<1||sourceHeight<1||sourceWidth>8192||sourceHeight>8192||(long)sourceWidth*sourceHeight>32_000_000)return null;
        using var source=new Bitmap(sourceWidth,sourceHeight,PixelFormat.Format24bppRgb);
        using(var graphics=Graphics.FromImage(source)) {
            var dc=graphics.GetHdc();bool ok;
            try {ok=PrintWindow(window.Handle,dc,PW_RENDERFULLCONTENT);} finally {graphics.ReleaseHdc(dc);}
            if(!ok)return null;
        }
        var bitmap=new Bitmap(Width,Height,PixelFormat.Format24bppRgb);
        using(var scaled=Graphics.FromImage(bitmap)){scaled.InterpolationMode=System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;scaled.DrawImage(source,0,0,Width,Height);}
        return bitmap;
    }
    Bitmap? CaptureDisplay(Screen selected) {
        if(!IsDefaultInputDesktop())throw new IOException("Display sharing stopped because the interactive desktop is locked.");
        var current=FindDisplay(selected.DeviceName) ?? throw new IOException("The shared display was disconnected.");
        var bounds=current.Bounds;
        int sourceWidth=bounds.Width,sourceHeight=bounds.Height;
        if(sourceWidth<1||sourceHeight<1||sourceWidth>8192||sourceHeight>8192||(long)sourceWidth*sourceHeight>32_000_000)return null;
        using var source=new Bitmap(sourceWidth,sourceHeight,PixelFormat.Format24bppRgb);
        using(var graphics=Graphics.FromImage(source))graphics.CopyFromScreen(bounds.Location,Point.Empty,bounds.Size,CopyPixelOperation.SourceCopy|CopyPixelOperation.CaptureBlt);
        var bitmap=new Bitmap(Width,Height,PixelFormat.Format24bppRgb);
        using(var scaled=Graphics.FromImage(bitmap)){scaled.InterpolationMode=System.Drawing.Drawing2D.InterpolationMode.Bilinear;scaled.DrawImage(source,0,0,Width,Height);}
        return bitmap;
    }
    static Screen? FindDisplay(string deviceName)=>Screen.AllScreens.FirstOrDefault(s=>s.DeviceName==deviceName);
    async Task WriteFrame(NetworkStream stream,byte[] plain,CancellationToken token) {
        int recordLength=8+plain.Length+16;
        if(recordLength>MaxRecord)return;
        var record=new byte[recordLength];BinaryPrimitives.WriteUInt64BigEndian(record,++sequence);
        var seq=record.AsSpan(0,8).ToArray();var nonce=new byte[12];seq.CopyTo(nonce,4);
        using(var aes=new AesGcm(key,16))aes.Encrypt(nonce,plain,record.AsSpan(8,plain.Length),record.AsSpan(8+plain.Length,16),seq);
        var prefix=new byte[4];BinaryPrimitives.WriteInt32BigEndian(prefix,recordLength);
        await stream.WriteAsync(prefix,token);await stream.WriteAsync(record,token);
    }
    public void HandleInput(JsonElement message) {
        if(!remoteInputAllowed || !message.TryGetProperty("id",out var id) || id.ValueKind!=JsonValueKind.String || id.GetString()!=Id)return;
        if(!IsOriginalWindow()||(window is not null && IsIconic(window.Handle))){ReleaseHeld();remoteInputAllowed=false;return;}
        var action=message.TryGetProperty("action",out var a) && a.ValueKind==JsonValueKind.String?a.GetString():"";
        if(action is not ("move" or "button" or "scroll" or "key"))return;
        bool hasDown=message.TryGetProperty("down",out var downValue)&&downValue.ValueKind is JsonValueKind.True or JsonValueKind.False;
        if((action=="button"||action=="key") && !hasDown)return;
        bool down=hasDown && downValue.ValueKind==JsonValueKind.True;
        int buttonId=message.TryGetProperty("button",out var buttonValue)&&buttonValue.TryGetInt32(out var parsedButton)?parsedButton:-1;
        int keyCode=message.TryGetProperty("key",out var keyValue)&&keyValue.TryGetInt32(out var parsedKey)?parsedKey:-1;
        if(action=="button" && buttonId is <0 or >2)return;
        if(action=="key" && keyCode is <1 or >255)return;

        // Always release keys/buttons we injected, even if the pointer is now outside the shared window.
        if(action=="button" && !down && heldButtons.Remove(buttonId)){MouseButton(buttonId,false);return;}
        if(action=="key" && !down && heldKeys.Remove((ushort)keyCode)){Keyboard((ushort)keyCode,false);return;}
        if(action=="button" && !down)return;
        if(action=="key" && !down)return;

        POINT point=default;
        if(action is "move" or "button" or "scroll") {
            if(!message.TryGetProperty("x",out var xv) || !xv.TryGetDouble(out var x) || !double.IsFinite(x) || x<0 || x>1 ||
               !message.TryGetProperty("y",out var yv) || !yv.TryGetDouble(out var y) || !double.IsFinite(y) || y<0 || y>1)return;
            Rectangle bounds;
            if(display is not null) {
                var target=FindDisplay(display.DeviceName);if(target is null)return;bounds=target.Bounds;
            } else {
                if(window is null || !GetWindowRect(window.Handle,out var rect))return;
                bounds=Rectangle.FromLTRB(rect.Left,rect.Top,rect.Right,rect.Bottom);
            }
            int width=Math.Max(1,bounds.Width),height=Math.Max(1,bounds.Height);
            point=new POINT{X=bounds.Left+(int)(x*Math.Max(0,width-1)),Y=bounds.Top+(int)(y*Math.Max(0,height-1))};
            if(!SetCursorPos(point.X,point.Y))return;
        }
        if(action is "button" or "scroll" or "key") {
            if(window is not null) {
                SetForegroundWindow(window.Handle);
                if(GetForegroundWindow()!=window.Handle)return;
            } else if(!IsDefaultInputDesktop() || !IsSafeInteractiveTarget(GetForegroundWindow()))return;
        }
        if(action is "button" && down || action=="scroll") {
            var hit=WindowFromPoint(point);
            if(hit==IntPtr.Zero)return;
            if(window is not null) {
                if(GetAncestor(hit,GA_ROOT)!=window.Handle)return;
            } else if(!IsDefaultInputDesktop() || !IsSafeInteractiveTarget(hit))return;
        }
        if(action=="button") {
            MouseButton(buttonId,true);heldButtons.Add(buttonId);
        } else if(action=="scroll") {
            int dx=message.TryGetProperty("dx",out var dxv)&&dxv.TryGetInt32(out var dxi)?Math.Clamp(dxi,-1200,1200):0;
            int dy=message.TryGetProperty("dy",out var dyv)&&dyv.TryGetInt32(out var dyi)?Math.Clamp(dyi,-1200,1200):0;
            if(dy!=0)MouseWheel(dy,false);if(dx!=0)MouseWheel(dx,true);
        } else if(action=="key") {
            Keyboard((ushort)keyCode,true);heldKeys.Add((ushort)keyCode);
        }
    }
    public void Stop() {remoteInputAllowed=false;cancel.Cancel();ReleaseHeld();}
    public void Dispose() {
        if(Interlocked.Exchange(ref disposed,1)!=0)return;
        Stop();
        if(sender==null){CryptographicOperations.ZeroMemory(key);cancel.Dispose();}
    }
    void ReleaseHeld() {
        foreach(var button in heldButtons.ToArray())MouseButton(button,false);
        foreach(var key in heldKeys.ToArray())Keyboard(key,false);
        heldButtons.Clear();heldKeys.Clear();
    }
    static bool IsDefaultInputDesktop() {
        var desktop=OpenInputDesktop(0,false,DESKTOP_READOBJECTS);
        if(desktop==IntPtr.Zero)return false;
        try {
            var name=new StringBuilder(128);
            return GetUserObjectInformation(desktop,UOI_NAME,name,256,out _) &&
                   name.ToString().Equals("Default",StringComparison.OrdinalIgnoreCase);
        } finally {CloseDesktop(desktop);}
    }
    static bool IsSafeInteractiveTarget(IntPtr hwnd) {
        if(hwnd==IntPtr.Zero)return false;
        GetWindowThreadProcessId(hwnd,out uint processId);
        if(processId==0 || processId==(uint)Environment.ProcessId)return false;
        try {
            using var process=System.Diagnostics.Process.GetProcessById((int)processId);
            if(process.ProcessName is "winlogon" or "LogonUI" or "LockApp" or "consent" or "CredentialUIBroker" or "ScreenBridge")return false;
        } catch {return false;}
        int current=CurrentIntegrityRid,target=ReadIntegrityRid(processId);
        return current>=0 && target>=0 && current<=0x2000 && target<=0x2000;
    }
    static readonly int CurrentIntegrityRid=ReadIntegrityRid((uint)Environment.ProcessId);
    static int ReadIntegrityRid(uint processId) {
        var process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,false,processId);
        if(process==IntPtr.Zero)return -1;
        try {
            if(!OpenProcessToken(process,TOKEN_QUERY,out var token))return -1;
            try {
                GetTokenInformation(token,TOKEN_INTEGRITY_LEVEL,IntPtr.Zero,0,out int needed);
                if(needed<=0)return -1;
                var buffer=Marshal.AllocHGlobal(needed);
                try {
                    if(!GetTokenInformation(token,TOKEN_INTEGRITY_LEVEL,buffer,needed,out _))return -1;
                    var sid=Marshal.ReadIntPtr(buffer);
                    var countPointer=GetSidSubAuthorityCount(sid);
                    if(countPointer==IntPtr.Zero)return -1;
                    byte count=Marshal.ReadByte(countPointer);
                    if(count==0)return -1;
                    var last=GetSidSubAuthority(sid,(uint)(count-1));
                    return last==IntPtr.Zero?-1:Marshal.ReadInt32(last);
                } finally {Marshal.FreeHGlobal(buffer);}
            } finally {CloseHandle(token);}
        } finally {CloseHandle(process);}
    }
    static void MouseButton(int button,bool down) {
        uint flag=button switch {0=>down?0x0002u:0x0004u,1=>down?0x0008u:0x0010u,_=>down?0x0020u:0x0040u};
        SendMouse(0,0,flag,0);
    }
    static void MouseWheel(int amount,bool horizontal)=>SendMouse(0,0,horizontal?0x1000u:0x0800u,unchecked((uint)amount));
    static void Keyboard(ushort key,bool down)=>SendKey(key,down?0u:2u);
    static void SendMouse(int x,int y,uint flags,uint data) {var input=new INPUT{Type=0,Mouse=new MOUSEINPUT{Dx=x,Dy=y,MouseData=data,Flags=flags}};SendInput(1,[input],Marshal.SizeOf<INPUT>());}
    static void SendKey(ushort key,uint flags) {var input=new INPUT{Type=1,Keyboard=new KEYBDINPUT{VirtualKey=key,Flags=flags}};SendInput(1,[input],Marshal.SizeOf<INPUT>());}
    [StructLayout(LayoutKind.Sequential)] struct INPUT{public uint Type;public UNION Union;public MOUSEINPUT Mouse{get=>Union.Mouse;set=>Union.Mouse=value;}public KEYBDINPUT Keyboard{get=>Union.Keyboard;set=>Union.Keyboard=value;}}
    [StructLayout(LayoutKind.Explicit)] struct UNION{[FieldOffset(0)]public MOUSEINPUT Mouse;[FieldOffset(0)]public KEYBDINPUT Keyboard;}
    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT{public int Dx,Dy;public uint MouseData,Flags,Time;public UIntPtr ExtraInfo;}
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT{public ushort VirtualKey,Scan;public uint Flags,Time;public UIntPtr ExtraInfo;}
    [StructLayout(LayoutKind.Sequential)] struct RECT{public int Left,Top,Right,Bottom;}
    [StructLayout(LayoutKind.Sequential)] struct POINT{public int X,Y;}
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT point);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr hwnd,uint flags);
    const uint DESKTOP_READOBJECTS=0x0001;
    const int UOI_NAME=2,TOKEN_QUERY=0x0008,TOKEN_INTEGRITY_LEVEL=25,PROCESS_QUERY_LIMITED_INFORMATION=0x1000;
    [DllImport("user32.dll",SetLastError=true)] static extern IntPtr OpenInputDesktop(uint flags,bool inherit,uint desiredAccess);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool GetUserObjectInformation(IntPtr handle,int index,StringBuilder info,uint length,out uint needed);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("kernel32.dll",SetLastError=true)] static extern IntPtr OpenProcess(uint access,bool inherit,uint processId);
    [DllImport("advapi32.dll",SetLastError=true)] static extern bool OpenProcessToken(IntPtr processHandle,uint desiredAccess,out IntPtr tokenHandle);
    [DllImport("advapi32.dll",SetLastError=true)] static extern bool GetTokenInformation(IntPtr tokenHandle,int tokenInformationClass,IntPtr tokenInformation,int tokenInformationLength,out int returnLength);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthority(IntPtr sid,uint index);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd,out RECT rect);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr hwnd,IntPtr hdc,uint flags);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint processId);
    [DllImport("user32.dll",SetLastError=true)] static extern uint SendInput(uint count,INPUT[] inputs,int size);
}
