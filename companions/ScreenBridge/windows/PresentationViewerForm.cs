using System.Diagnostics;
using System.Windows.Forms;

namespace ScreenBridge;

sealed class PresentationViewerForm : Form {
    readonly PictureBox canvas=new(){Dock=DockStyle.Fill,BackColor=Color.FromArgb(12,15,20),SizeMode=PictureBoxSizeMode.Zoom,TabStop=true};
    readonly Label caption=new(){Dock=DockStyle.Top,Height=32,Padding=new Padding(12,7,8,0),BackColor=Color.FromArgb(28,32,39),ForeColor=Color.White};
    readonly PresentationOffer offer;
    readonly bool allowInput;
    readonly Action<object> sendInput;
    Bitmap? currentFrame,pendingFrame;
    bool remoteClosing;
    int framePosted;
    long lastMoveAt;
    readonly HashSet<int> downButtons=[];
    readonly HashSet<int> downKeys=[];

    public event Action? UserClosed;
    public PresentationViewerForm(PresentationOffer offer,bool allowInput,Action<object> sendInput) {
        this.offer=offer;this.allowInput=allowInput;this.sendInput=sendInput;
        Text=offer.Name;MinimumSize=new Size(480,300);ClientSize=new Size(1100,720);
        BackColor=Color.FromArgb(12,15,20);KeyPreview=true;
        caption.Text=allowInput?$"{offer.Name}  ·  Interactive  ·  Esc to close":$"{offer.Name}  ·  View only  ·  Esc to close";
        Controls.Add(canvas);Controls.Add(caption);
        canvas.MouseMove+=OnMouseMove;canvas.MouseDown+=OnMouseDown;canvas.MouseUp+=OnMouseUp;canvas.MouseWheel+=OnMouseWheel;
        canvas.MouseEnter+=(_,_)=>canvas.Focus();
        KeyDown+=OnKeyDown;KeyUp+=OnKeyUp;Deactivate+=(_,_)=>ReleaseHeld();
        FormClosing+=(_,e)=>{ReleaseHeld();if(!remoteClosing)UserClosed?.Invoke();};
        if(offer.Mode=="display") {
            FormBorderStyle=FormBorderStyle.None;WindowState=FormWindowState.Normal;
            var target=Screen.AllScreens.FirstOrDefault(s=>s.DeviceName==offer.Monitor) ?? Screen.PrimaryScreen;
            if(target!=null){Bounds=target.Bounds;StartPosition=FormStartPosition.Manual;}
        } else {FormBorderStyle=FormBorderStyle.Sizable;StartPosition=FormStartPosition.CenterScreen;}
    }
    public void CloseFromPeer() {remoteClosing=true;if(!IsDisposed && IsHandleCreated)BeginInvoke(new Action(Close));}
    public void ShowFrame(byte[] jpeg) {
        if(IsDisposed)return;
        try {
            using var data=new MemoryStream(jpeg,writable:false);
            using var decoded=Image.FromStream(data,false,true);
            if(decoded.Width<1 || decoded.Height<1 || (long)decoded.Width*decoded.Height>32_000_000)return;
            var next=new Bitmap(decoded);
            var old=Interlocked.Exchange(ref pendingFrame,next);old?.Dispose();
            if(Interlocked.Exchange(ref framePosted,1)==0 && IsHandleCreated)BeginInvoke(new Action(DrainFrame));
        } catch {}
    }
    void DrainFrame() {
        var next=Interlocked.Exchange(ref pendingFrame,null);
        if(!IsDisposed && next!=null) {
            var previous=currentFrame;currentFrame=next;canvas.Image=next;previous?.Dispose();canvas.Invalidate();
        } else next?.Dispose();
        Interlocked.Exchange(ref framePosted,0);
        if(Volatile.Read(ref pendingFrame)!=null && Interlocked.Exchange(ref framePosted,1)==0 && IsHandleCreated)BeginInvoke(new Action(DrainFrame));
    }
    PointF Normalize(Point point) {
        if(currentFrame==null || canvas.ClientSize.Width<=0 || canvas.ClientSize.Height<=0)return new(.5f,.5f);
        float scale=Math.Min((float)canvas.ClientSize.Width/currentFrame.Width,(float)canvas.ClientSize.Height/currentFrame.Height);
        float width=currentFrame.Width*scale,height=currentFrame.Height*scale;
        float left=(canvas.ClientSize.Width-width)/2f,top=(canvas.ClientSize.Height-height)/2f;
        return new(Math.Clamp((point.X-left)/width,0,1),Math.Clamp((point.Y-top)/height,0,1));
    }
    void Send(string action,Point p,int button=0,int dx=0,int dy=0,int key=0,bool down=false) {
        if(!allowInput)return;var n=Normalize(p);
        sendInput(new{type="presentation-input",id=offer.Id,action,x=(double)n.X,y=(double)n.Y,button,dx,dy,key,down});
    }
    void OnMouseMove(object? sender,MouseEventArgs e) {
        if(!allowInput)return;long now=Stopwatch.GetTimestamp();
        if(now-lastMoveAt<Stopwatch.Frequency/90)return;lastMoveAt=now;Send("move",e.Location);
    }
    static int Button(MouseButtons b)=>b switch {MouseButtons.Left=>0,MouseButtons.Right=>1,MouseButtons.Middle=>2,_=>2};
    void OnMouseDown(object? sender,MouseEventArgs e){if(!allowInput)return;int b=Button(e.Button);downButtons.Add(b);Send("button",e.Location,b,down:true);}
    void OnMouseUp(object? sender,MouseEventArgs e){if(!allowInput)return;int b=Button(e.Button);downButtons.Remove(b);Send("button",e.Location,b,down:false);}
    void OnMouseWheel(object? sender,MouseEventArgs e){if(!allowInput)return;Send("scroll",e.Location,dy:e.Delta);}
    void OnKeyDown(object? sender,KeyEventArgs e) {
        if(e.KeyCode==Keys.Escape && e.Control && e.Alt){Close();e.Handled=true;e.SuppressKeyPress=true;return;}
        if(e.KeyCode==Keys.Escape){Close();e.Handled=true;return;}
        if(!allowInput)return;
        int key=(int)e.KeyCode;if(downKeys.Add(key))Send("key",Point.Empty,key:key,down:true);
    }
    void OnKeyUp(object? sender,KeyEventArgs e) {
        if(!allowInput)return;int key=(int)e.KeyCode;if(downKeys.Remove(key))Send("key",Point.Empty,key:key,down:false);
    }
    void ReleaseHeld() {
        foreach(var b in downButtons.ToArray())Send("button",Point.Empty,b,down:false);
        foreach(var k in downKeys.ToArray())Send("key",Point.Empty,key:k,down:false);
        downButtons.Clear();downKeys.Clear();
    }
    protected override void Dispose(bool disposing) {
        if(disposing){currentFrame?.Dispose();pendingFrame?.Dispose();currentFrame=null;pendingFrame=null;}
        base.Dispose(disposing);
    }
}
