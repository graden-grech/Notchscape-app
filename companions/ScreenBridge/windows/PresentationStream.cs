using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace ScreenBridge;

sealed record PresentationOffer(string Id, byte[] Key, string Name, int Width, int Height, string Mode, string? Monitor, bool Input) {
    public static PresentationOffer? Parse(JsonElement message) {
        try {
            var id=message.GetProperty("id").GetString() ?? "";
            if(!Guid.TryParseExact(id,"D",out var guid) || id!=guid.ToString("D")) return null;
            var key=Convert.FromBase64String(message.GetProperty("key").GetString() ?? "");
            if(key.Length!=32)return null;
            var name=message.GetProperty("name").GetString() ?? "Shared screen";
            if(name.Length>160)name=name[..160];
            int width=message.GetProperty("width").GetInt32(),height=message.GetProperty("height").GetInt32();
            if(width is <1 or >16384 || height is <1 or >16384)return null;
            var mode=message.GetProperty("mode").GetString() ?? "";
            if(mode is not ("window" or "display"))return null;
            var monitor=message.TryGetProperty("monitor",out var m) && m.ValueKind==JsonValueKind.String ? m.GetString() : null;
            if(monitor?.Length>128)return null;
            var input=message.TryGetProperty("input",out var i) && i.ValueKind==JsonValueKind.True;
            return new(id,key,name,width,height,mode,monitor,input);
        } catch { return null; }
    }
}

sealed class PresentationStreamListener : IDisposable {
    const int MaxRecord=2*1024*1024;
    sealed class Ticket(PresentationOffer offer, Action<byte[]> frame, Action<string> ended) {
        public PresentationOffer Offer=offer;
        public Action<byte[]> Frame=frame;
        public Action<string> Ended=ended;
        public int Connected;
        public CancellationTokenSource Cancel=new();
    }
    readonly ConcurrentDictionary<string,Ticket> tickets=new(StringComparer.Ordinal);
    readonly int requestedPort;
    TcpListener? listener;
    CancellationTokenSource cancel=new();
    public int BoundPort => listener?.LocalEndpoint is IPEndPoint endpoint ? endpoint.Port : requestedPort;
    public Func<IPAddress?>? ExpectedPeerAddress { get; set; }
    public PresentationStreamListener(int port=24873) { if(port is <0 or >65535)throw new ArgumentOutOfRangeException(nameof(port));requestedPort=port; }
    public void Start() {
        if(listener!=null)return;
        var server=new TcpListener(IPAddress.Any,requestedPort);
        server.Start(4);listener=server;
        _=AcceptLoop(server,cancel.Token);
    }
    public bool Register(PresentationOffer offer, Action<byte[]> frame, Action<string> ended) {
        Start();
        return tickets.TryAdd(offer.Id,new Ticket(offer,frame,ended));
    }
    public void Close(string id,string reason="Presentation ended") {
        if(tickets.TryRemove(id,out var ticket)) {
            ticket.Cancel.Cancel();ticket.Cancel.Dispose();ticket.Ended(reason);
            CryptographicOperations.ZeroMemory(ticket.Offer.Key);
        }
    }
    public void CloseAll(string reason) {
        foreach(var id in tickets.Keys)Close(id,reason);
    }
    async Task AcceptLoop(TcpListener server,CancellationToken token) {
        while(!token.IsCancellationRequested) {
            TcpClient client;
            try {client=await server.AcceptTcpClientAsync(token);client.NoDelay=true;} catch {return;}
            _=Handle(client,token);
        }
    }
    async Task Handle(TcpClient client,CancellationToken outer) {
        string? acceptedId=null, reason="Presentation stream ended";
        using(client) {
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(outer);
            timeout.CancelAfter(TimeSpan.FromSeconds(4));
            try {
                var expectedPeer=ExpectedPeerAddress?.Invoke();
                if(expectedPeer!=null && client.Client.RemoteEndPoint is IPEndPoint endpoint &&
                   !Canonical(expectedPeer).Equals(Canonical(endpoint.Address)))return;
                var stream=client.GetStream();
                var preface=new byte[36];await stream.ReadExactlyAsync(preface,timeout.Token);
                var id=Encoding.ASCII.GetString(preface);
                if(!tickets.TryGetValue(id,out var ticket) || Interlocked.CompareExchange(ref ticket.Connected,1,0)!=0)return;
                acceptedId=id;
                timeout.CancelAfter(Timeout.InfiniteTimeSpan);
                using var linked=CancellationTokenSource.CreateLinkedTokenSource(outer,ticket.Cancel.Token);
                ulong expected=0;
                while(!linked.IsCancellationRequested) {
                    var lengthBytes=new byte[4];await stream.ReadExactlyAsync(lengthBytes,linked.Token);
                    int recordLength=BinaryPrimitives.ReadInt32BigEndian(lengthBytes);
                    if(recordLength<=24 || recordLength>MaxRecord)throw new IOException("Invalid frame length");
                    var record=new byte[recordLength];await stream.ReadExactlyAsync(record,linked.Token);
                    var seqBytes=record.AsSpan(0,8).ToArray();
                    var seq=BinaryPrimitives.ReadUInt64BigEndian(seqBytes);
                    if(seq!=expected+1)throw new IOException("Frame sequence rejected");
                    var nonce=new byte[12];seqBytes.CopyTo(nonce,4);
                    int cipherLength=recordLength-24;
                    var plain=new byte[cipherLength];
                    using(var aes=new AesGcm(ticket.Offer.Key,16))
                        aes.Decrypt(nonce,record.AsSpan(8,cipherLength),record.AsSpan(8+cipherLength,16),plain,seqBytes);
                    expected=seq;
                    if(plain.Length<4 || plain[0]!=0xFF || plain[1]!=0xD8 || plain[^2]!=0xFF || plain[^1]!=0xD9 ||
                       !TryJpegSize(plain,out var frameWidth,out var frameHeight) || frameWidth>ticket.Offer.Width || frameHeight>ticket.Offer.Height ||
                       (long)frameWidth*frameHeight>32_000_000)
                        throw new IOException("Frame is not a supported bounded JPEG");
                    ticket.Frame(plain);
                }
            } catch(OperationCanceledException) {reason="Presentation stream closed";}
            catch(Exception e) {reason="Presentation stream failed: "+e.Message;}
            finally {if(acceptedId!=null)Close(acceptedId,reason);}
        }
    }
    static IPAddress Canonical(IPAddress address)=>address.IsIPv4MappedToIPv6?address.MapToIPv4():address;
    static bool TryJpegSize(ReadOnlySpan<byte> data,out int width,out int height) {
        width=height=0;
        if(data.Length<4 || data[0]!=0xFF || data[1]!=0xD8)return false;
        int offset=2;
        while(offset+4<data.Length) {
            if(data[offset++]!=0xFF)continue;
            while(offset<data.Length && data[offset]==0xFF)offset++;
            if(offset>=data.Length)return false;
            byte marker=data[offset++];
            if(marker==0xDA || marker==0xD9)return false;
            if(marker==0x01 || marker is >=0xD0 and <=0xD7)continue;
            if(offset+2>data.Length)return false;
            int segmentLength=BinaryPrimitives.ReadUInt16BigEndian(data.Slice(offset,2));
            if(segmentLength<2 || offset+segmentLength>data.Length)return false;
            if(marker==0xC0) {
                if(segmentLength<8)return false;
                height=BinaryPrimitives.ReadUInt16BigEndian(data.Slice(offset+3,2));
                width=BinaryPrimitives.ReadUInt16BigEndian(data.Slice(offset+5,2));
                return width>0 && height>0;
            }
            offset+=segmentLength;
        }
        return false;
    }

    public void Dispose() {
        cancel.Cancel();listener?.Stop();listener=null;
        CloseAll("Disconnected");
        cancel.Dispose();
    }
}
