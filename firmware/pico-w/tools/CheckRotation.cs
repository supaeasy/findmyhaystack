using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Storage.Streams;

class CheckRotation {
    static ulong Addr(byte[] data, int start) {
        ulong mac = 0;
        for (int i=0;i<6;i++) mac=(mac<<8)|data[start+i];
        return mac|0xc00000000000UL;
    }
    static readonly Dictionary<ulong,Tuple<int,int,byte[]>> targets = new Dictionary<ulong,Tuple<int,int,byte[]>>();
    static int[] last = {-1,-1};
    static int[] transitions = new int[2];
    static int previousNetwork = -1, switches = 0;
    static DateTime firstChange, lastChange;
    static int[] packets = new int[2];
    static int[] shortest = {int.MaxValue,int.MaxValue};
    static DateTime[] seen = new DateTime[2];
    static void Receive(BluetoothLEAdvertisementWatcher sender,BluetoothLEAdvertisementReceivedEventArgs e) {
        Tuple<int,int,byte[]> target;
        if(!targets.TryGetValue(e.BluetoothAddress,out target)) return;
        int net=target.Item1;
        foreach(var section in e.Advertisement.DataSections) {
            if(section.DataType != (net==0 ? 255:22)) continue;
            var buf=new byte[section.Data.Length];
            using(var reader=DataReader.FromBuffer(section.Data)){reader.ReadBytes(buf);}
            if(!buf.SequenceEqual(target.Item3)) continue;
            lock(last){
                var time=e.Timestamp.LocalDateTime;
                if(time<seen[net] || time<seen[1-net]) return;
                if (previousNetwork>=0 && net!=previousNetwork) {
                    if(switches++==0) firstChange=time;
                    lastChange=time;
                }
                previousNetwork=net;
                if(last[net]!=target.Item2){
                    if(last[net]>=0) transitions[net]++;
                    Console.WriteLine("{0:HH:mm:ss.fff} {1} slot {2} address and payload match. Previous slot last seen: {3}",time,net==0?"Apple":"Google",target.Item2+1,last[net]<0?"-":seen[net].ToString("HH:mm:ss.fff"));
                    last[net]=target.Item2;
                }
                if (seen[net]!=default(DateTime)) {
                    int gap=(int)Math.Round((time-seen[net]).TotalMilliseconds);
                    if(gap>0) shortest[net]=Math.Min(shortest[net],gap);
                }
                packets[net]++;
                seen[net]=time;
            }
        }
    }
    public static int Main(string[] args){
        var raw=File.ReadAllBytes(args[1]);
        int count=raw[8], offset=10+count*28;
        Console.WriteLine("Apple period {0}s, Google first boundary {1}s",BitConverter.ToUInt32(raw,4),1024-BitConverter.ToUInt32(raw,0));
        for(int i=0;i<count;i++){
            int p=10+i*28;
            targets.Add(Addr(raw,p),Tuple.Create(0,i,new byte[]{76,0,18,25,0}.Concat(new ArraySegment<byte>(raw,p+6,22)).Concat(new byte[]{(byte)(raw[p]>>6),0}).ToArray()));
        }
        for(int i=0;i<(raw.Length-offset)/20;i++){
            int p=offset+20*i;
            targets.Add(Addr(raw,p+14),Tuple.Create(1,i,new byte[]{170,254,65}.Concat(new ArraySegment<byte>(raw,p,20)).Concat(new byte[]{0}).ToArray()));
        }
        var w=new BluetoothLEAdvertisementWatcher();
        w.Received+=Receive;
        w.Start();
        var stop=DateTime.UtcNow.AddSeconds(int.Parse(args[0]));
        while(DateTime.UtcNow<stop){
            System.Threading.Thread.Sleep(500);
            lock(last) if(transitions.All(x=>x>0)) break;
        }
        w.Stop();
        if(switches>1) Console.WriteLine("Network changes observed {0}, mean spacing {1:F0} ms", switches, (lastChange-firstChange).TotalMilliseconds/(switches-1));
        Console.WriteLine("Last observations Apple {0:HH:mm:ss}, Google {1:HH:mm:ss}",seen[0],seen[1]);
        for(int net=0;net<2;net++) Console.WriteLine("{0}: {1} packets, shortest observed gap {2} ms",net==0?"Apple":"Google",packets[net],shortest[net]==int.MaxValue?"n/a":shortest[net].ToString());
        return packets.All(n=>n>0)?0:1;
    }
}
