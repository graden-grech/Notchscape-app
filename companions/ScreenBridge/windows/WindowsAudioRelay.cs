using NAudio.Wave;
using System.Buffers.Binary;
using System.Threading.Channels;

namespace ScreenBridge;

// Bounded, speaker-loopback-only transport. Never captures a microphone.
sealed class WindowsAudioRelay : IDisposable {
    readonly Link session;
    readonly CancellationTokenSource cancel=new();
    readonly Channel<byte[]> frames=Channel.CreateBounded<byte[]>(new BoundedChannelOptions(6){SingleReader=true,SingleWriter=true,FullMode=BoundedChannelFullMode.DropOldest});
    WasapiLoopbackCapture? capture;
    int rate,sourceChannels,channels,bits,blockAlign;
    bool floating;
    volatile bool stopped;
    volatile bool running;
    public bool IsRunning => running && !stopped;
    public WindowsAudioRelay(Link session) {this.session=session;}
    public void Start() {
        capture=new WasapiLoopbackCapture();
        var format=capture.WaveFormat;
        rate=format.SampleRate;sourceChannels=format.Channels;channels=Math.Min(2,sourceChannels);bits=format.BitsPerSample;blockAlign=format.BlockAlign;
        var encoding=format.Encoding;
        var floatGuid=new Guid("00000003-0000-0010-8000-00aa00389b71");
        var pcmGuid=new Guid("00000001-0000-0010-8000-00aa00389b71");
        floating=encoding==WaveFormatEncoding.IeeeFloat || format is WaveFormatExtensible ex && ex.SubFormat==floatGuid;
        bool pcm=encoding==WaveFormatEncoding.Pcm || format is WaveFormatExtensible ext && ext.SubFormat==pcmGuid;
        if(rate<8000 || rate>192000 || sourceChannels<1 || sourceChannels>32 || blockAlign!=sourceChannels*(bits/8) ||
           (!floating && !pcm) || (floating && bits!=32) || (!floating && bits is not (16 or 24 or 32))) throw new NotSupportedException("Unsupported render format");
        capture.DataAvailable+=OnData;
        capture.RecordingStopped+=(_,_)=>{
            frames.Writer.TryComplete();
            if(!stopped) {
                running=false;
                _=session.Send(new {type="audio-state",active=false,message="Capture stopped"});
            }
        };
        running=true;
        capture.StartRecording();
        _=Task.Run(SendLoop);
    }
    internal static short Sample(ReadOnlySpan<byte> bytes,int bits,bool floating) {
        if(floating) {
            var f=BitConverter.Int32BitsToSingle(BinaryPrimitives.ReadInt32LittleEndian(bytes));
            if(!float.IsFinite(f))return 0;
            return (short)Math.Clamp(Math.Round(f*32768.0),-32768,32767);
        }
        if(bits==16)return BinaryPrimitives.ReadInt16LittleEndian(bytes);
        if(bits==24) {
            int n=bytes[0]|bytes[1]<<8|bytes[2]<<16;
            if((n&0x800000)!=0)n|=unchecked((int)0xff000000);
            return (short)(n>>8);
        }
        return (short)(BinaryPrimitives.ReadInt32LittleEndian(bytes)>>16);
    }
    void OnData(object? sender,WaveInEventArgs e) {
        if(stopped)return;
        int frameCount=e.BytesRecorded/blockAlign;
        int perChunk=Math.Max(1,Math.Min(rate/50,4096/channels)); // <=20 ms, <=8 KB PCM.
        for(int offset=0;offset<frameCount;offset+=perChunk) {
            int count=Math.Min(perChunk,frameCount-offset);
            byte[] output=new byte[count*channels*2];
            for(int frame=0;frame<count;frame++)
                for(int ch=0;ch<channels;ch++) {
                    int index=(offset+frame)*blockAlign+ch*(bits/8);
                    var value=Sample(e.Buffer.AsSpan(index,bits/8),bits,floating);
                    BinaryPrimitives.WriteInt16LittleEndian(output.AsSpan((frame*channels+ch)*2,2),value);
                }
            frames.Writer.TryWrite(output);
        }
    }
    async Task SendLoop() {
        try {
            if(stopped)return;
            await session.Send(new {type="audio-state",active=true});
            await foreach(var frame in frames.Reader.ReadAllAsync(cancel.Token)) {
                if(stopped)break;
                await session.Send(new {type="audio-frame",rate,channels,data=Convert.ToBase64String(frame)});
            }
        } catch(OperationCanceledException){} catch {
            if(!stopped) _=session.Send(new {type="audio-state",active=false,message="Audio relay stopped"});
        } finally {
            if(!stopped) running=false;
        }
    }
    public void Dispose() {
        if(stopped)return;
        stopped=true;running=false;cancel.Cancel();frames.Writer.TryComplete();
        var device=capture;capture=null;
        if(device!=null) {
            device.DataAvailable-=OnData;
            try {device.StopRecording();} catch {}
            try {device.Dispose();} catch {}
        }
        _=session.Send(new {type="audio-state",active=false});
    }
}
