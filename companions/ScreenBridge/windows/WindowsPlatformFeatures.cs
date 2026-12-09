using Windows.UI.Notifications;
using Windows.UI.Notifications.Management;
using System.Management;
using System.Runtime.InteropServices;

namespace ScreenBridge;

static class WindowsPackageIdentity {
    const int AppModelErrorNoPackage=15700;
    const int ErrorInsufficientBuffer=122;
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
    static extern int GetCurrentPackageFullName(ref uint packageFullNameLength, IntPtr packageFullName);

    public static bool HasIdentity() {
        uint length=0;
        var result=GetCurrentPackageFullName(ref length,IntPtr.Zero);
        return result==ErrorInsufficientBuffer || result==0;
    }
}

sealed record NotificationNotice(string Id,string App,string Title,string Body);
sealed class WindowsNotificationRelay {
    HashSet<uint>? seen;
    public void Reset()=>seen=null;
    public static bool HasAccess() {
        try {return UserNotificationListener.Current.GetAccessStatus()==UserNotificationListenerAccessStatus.Allowed;}
        catch {return false;}
    }
    public static async Task<bool> RequestAccessAsync() {
        try {
            var listener=UserNotificationListener.Current;
            var status=listener.GetAccessStatus();
            return status==UserNotificationListenerAccessStatus.Allowed ||
                   status==UserNotificationListenerAccessStatus.Unspecified && await listener.RequestAccessAsync()==UserNotificationListenerAccessStatus.Allowed;
        } catch {return false;}
    }
    static string Trim(string? value,int limit) {
        var s=value??"";
        return s.Length>limit?s[..limit]:s;
    }
    public async Task<(string Status,NotificationNotice[] Items)> PollAsync(Func<bool> current) {
        try {
            var listener=UserNotificationListener.Current;
            if(listener.GetAccessStatus()!=UserNotificationListenerAccessStatus.Allowed) {
                Reset();return ("Windows notification permission not granted.",[]);
            }
            var all=await listener.GetNotificationsAsync(NotificationKinds.Toast);
            if(!current())return ("Not sharing.",[]);
            var ids=all.Select(n=>n.Id).ToHashSet();
            if(seen==null){seen=ids;return ("Ready; old notifications excluded.",[]);}
            var previous=seen;seen=ids;
            var list=new List<NotificationNotice>();
            foreach(var n in all.Where(n=>!previous.Contains(n.Id)).OrderBy(n=>n.CreationTime).TakeLast(10)) {
                try {
                    var texts=n.Notification.Visual.GetBinding(KnownNotificationBindings.ToastGeneric)?.GetTextElements().Select(t=>t.Text).ToArray();
                    if(texts==null || texts.Length==0)continue;
                    var title=Trim(texts[0],250);var body=Trim(string.Join("\n",texts.Skip(1)),500);
                    var app=Trim(n.AppInfo.DisplayInfo.DisplayName,100);
                    list.Add(new(n.Id.ToString()+"-"+n.CreationTime.ToUnixTimeMilliseconds(),app,title,body));
                } catch {}
            }
            return ("Mirroring new notifications.",list.ToArray());
        } catch {Reset();return ("Windows notification API unavailable.",[]);}
    }
}
sealed record TemperatureReading(string Label,double Celsius);
static class WindowsTemperatures {
    public static TemperatureReading[] Read() {
        var readings=new List<TemperatureReading>();
        // Read-only access to existing sensor providers. Never install a kernel driver.
        foreach(var provider in new[]{@"root\LibreHardwareMonitor",@"root\OpenHardwareMonitor"}) {
            try {
                using var search=new ManagementObjectSearcher(provider,"SELECT Name,Value FROM Sensor WHERE SensorType='Temperature'");
                using var rows=search.Get();
                foreach(ManagementObject row in rows) {
                    using(row) {
                        if(row["Value"] is not object value)continue;
                        var c=Convert.ToDouble(value,System.Globalization.CultureInfo.InvariantCulture);
                        if(double.IsFinite(c)&&c is >=-20 and <=150) {
                            var label=Convert.ToString(row["Name"])??"Sensor";
                            readings.Add(new(label.Length>24?label[..24]:label,c));
                        }
                        if(readings.Count>=6)break;
                    }
                }
                if(readings.Count>0)break;
            } catch {}
        }
        if(readings.Count==0) {
            try {
                using var search=new ManagementObjectSearcher(@"root\wmi","SELECT CurrentTemperature FROM MSAcpi_ThermalZoneTemperature");
                using var rows=search.Get();
                foreach(ManagementObject row in rows) {
                    using(row) {
                        if(row["CurrentTemperature"] is not object value)continue;
                        var c=Convert.ToDouble(value)/10-273.15;
                        if(double.IsFinite(c)&&c is >=-20 and <=150)readings.Add(new("ACPI thermal zone "+(readings.Count+1),c));
                        if(readings.Count>=4)break;
                    }
                }
            }catch {}
        }
        try {
            using var search=new ManagementObjectSearcher(@"root\Microsoft\Windows\Storage","SELECT Temperature FROM MSFT_StorageReliabilityCounter");
            using var rows=search.Get();
            int disk=0;
            foreach(ManagementObject row in rows) {
                using(row) {
                    if(row["Temperature"] is not object value)continue;
                    var c=Convert.ToDouble(value);
                    if(double.IsFinite(c)&&c is >0 and <=120)readings.Add(new("Storage "+(++disk),c));
                    if(readings.Count>=8)break;
                }
            }
        }catch {}
        return readings.Take(8).ToArray();
    }
}
