// Synthetic fixtures only. Never instantiate the launcher Application or start the game.
using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Markup;
using NotTheLastCaretaker;

static class Diag7CollectorProbe
{
    const string Stamp = "[2040-01-02 09:33:10.1234567] [Lua] ";
    const string Short = "[09:33:10.123] ";
    const int MB = 1024*1024;
    static string root = AppDomain.CurrentDomain.BaseDirectory;
    static string game = Path.Combine(root, "fixture");
    static string src = Path.Combine(game, "ue4ss", "UE4SS.log");
    static string dest = Path.Combine(root, "rotation");
    static MethodInfo method = typeof(Launcher).GetNestedType("Diagnostics", BindingFlags.NonPublic).GetMethod("Capture");

    static void Check(bool ok, string which) { if (!ok) throw new Exception(which); }
    static string Capture() { return (string)method.Invoke(null, new object[]{game, dest}); }
    static string Record(string role, int run, int n, string body)
    {
        return "[Coop] diag7 v=1 role="+role+" run="+run.ToString("x8")+" link=1 n="+n+" t="+(n*50)+" "+body;
    }
    static string One(string role, int run)
    {
        return Stamp+Record(role,run,1,"open start")+"\n"+Stamp+Record(role,run,2,"event session transition 2 3")+"\n";
    }
    static void Put(string text) { File.WriteAllText(src,text,new UTF8Encoding(false)); }
    static void UiCheck()
    {
        var window=(Window)XamlReader.Parse(Ui.Xaml);
        foreach (string n in new[]{"LogsLink","DiagLink","BugLink","SiteLink","FolderLink"})
            Check(window.FindName(n) is Hyperlink, "missing link");
        var footer=(TextBlock)((Hyperlink)window.FindName("DiagLink")).Parent;
        footer.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
        Console.WriteLine("footer desired width {0}, available {1}",footer.DesiredSize.Width,window.MinWidth-56);
        Check(footer.DesiredSize.Width < window.MinWidth-56 && !window.IsVisible,"footer too wide");
        window.Close();
    }
    static void Cases()
    {
        Check(Capture()==null && !Directory.Exists(dest),"missing");
        Directory.CreateDirectory(Path.GetDirectoryName(src));
        Put("");
        Check(Capture()==null,"empty");
        Put(Stamp+Record("H",1,1,"open start"));
        Check(Capture()==null,"incomplete first line");
        Put("private text\n"+One("H",1));
        var cold=Stopwatch.StartNew();
        var first=Capture();
        Console.WriteLine("first extraction {0:F1}ms",cold.Elapsed.TotalMilliseconds);
        Check(File.ReadAllText(first)==One("H",1).Replace(Stamp,Short),"first");
        Check(Capture()==first && Directory.GetFiles(dest).Length==1,"duplicate reuse");
        Put("new log after restart without diagnostics\n");
        Check(Capture()==null && File.ReadAllText(first)==One("H",1).Replace(Stamp,Short),"prior survives");
        var good = new[]{
            "open start","event save x1234567890123456","event boat helm 17 0 1","event cable pair 1 72 1 0 9 20 0 0","event chest reopened",
            "stats boat span=30001 error_mm=3/100/5/55 steer_rest=45 off=2/-6/-4/-2",
            "limit chest skipped=9","limit boat skipped=13 metrics=10","window period span=30001 events=320 skipped=20 invalid=1 failed=0",
            "window link span=170 events=0 skipped=0 invalid=0 failed=0","open resume",
            "window stop span=101 events=2 skipped=0 invalid=0 failed=0"
        };
        var bad = new[]{
            "event save x12345678901234567","event boat op 11 private_name","event unknown note 3","event save id 98765432100123456",
            "event cargo 192.0.2.1","event build path X:\\sensitive","event boat helm 1 2 3 4 5 6 7 8 9",
            "window reason 0","open start trailing","stats boat span=0 a=2/invalid/0/3",
            "stats boat span=10 bad=98765432100123456","limit cargo skipped=0,extra","limit boat skipped=13 metrics=10 private","limit boat skipped=1 metrics=oops","event boat op +3",
            "event boat op 3\tother","event cable op 1\0","event cargo title ♥","event boat name "+new string('9',5000)
        };
        string all = One("H",2)+One("C",5)+"unrelated Player\n";
        string expected="";
        int k=0;
        foreach (string b in good)
        {
            string r=Record("C",7,++k,b);
            all+=Stamp+r+"\r\n";
            expected+=Short+r+"\n";
        }
        foreach (string b in bad) all+=Stamp+Record("C",7,++k,b)+"\n";
        all+="[chat] "+Stamp+Record("C",7,++k,"event boat helm")+"\n";
        all+=Stamp.Replace("09:33:10","88:77:66")+Record("C",7,++k,"event boat helm")+"\n";
        all+=Stamp+Record("C",7,++k,"event boat helm").Replace("v=1","v=2")+"\n";
        all+=Stamp+Record("C",7,++k,"event boat helm 1 2");
        Put(all);
        File.WriteAllText(Path.Combine(game,"coop_launcher.txt"),"private dummy");
        File.WriteAllText(Path.Combine(game,"coop_in_123.log"),"private dummy");
        string c=Capture();
        Check(File.ReadAllText(c)==expected && File.ReadAllText(src)==all && Path.GetFileName(c)=="diag7-C-1.log","allow list and latest run");
        Check(Directory.GetFiles(dest).Length==2,"one snapshot per role");
        using(var hold = File.Open(src,FileMode.Open,FileAccess.ReadWrite,FileShare.ReadWrite|FileShare.Delete))
            Check(Capture()==c,"shared reader");
        using(var hold = File.Open(src,FileMode.Open,FileAccess.Read,FileShare.None))
        {
            bool blocked=false;
            try{ Capture(); }catch(TargetInvocationException ex){blocked=ex.InnerException is IOException;}
            Check(blocked && File.ReadAllText(c)==expected,"source locked");
        }
        File.WriteAllText(src, One("H",3),new UTF8Encoding(true));
        Check(File.ReadAllText(Capture())==One("H",3).Replace(Stamp,Short),"UTF8 BOM");
        Put(One("H",4)+One("H",4));
        Check(File.ReadAllText(Capture())==One("H",4).Replace(Stamp,Short),"reopened run");
        Check(Directory.GetFiles(dest,"diag7-H-*.log").Length==3,"bounded set");
        File.SetLastWriteTimeUtc(first,new DateTime(2010,1,1));
        Put(One("H",5));
        Check(Capture()==first && File.ReadAllText(first)==One("H",5).Replace(Stamp,Short),"rotate oldest");
        File.SetLastWriteTimeUtc(first,new DateTime(2010,1,1));
        File.SetLastWriteTimeUtc(Path.Combine(dest,"diag7-H-2.log"),new DateTime(2011,1,1));
        using(var held=File.Open(first,FileMode.Open,FileAccess.Read,FileShare.Read))
        {
            Put(One("H",9));
            Check(Path.GetFileName(Capture())=="diag7-H-2.log","skip open file");
            Check(File.ReadAllText(first)==One("H",5).Replace(Stamp,Short),"open file unchanged");
        }
        File.WriteAllText(first,"unrelated personal file");
        File.SetLastWriteTimeUtc(first,new DateTime(2010,1,1));
        string partial=Path.Combine(dest,"diag7-H-2.log.pending");
        File.WriteAllText(partial,"do not touch");
        Put(One("H",6));
        Check(Path.GetFileName(Capture())=="diag7-H-3.log","skip damaged or interrupted");
        Check(File.ReadAllText(first)=="unrelated personal file" && File.ReadAllText(partial)=="do not touch","unrelated preserved");
        Check(File.ReadAllText(c)==expected,"other role retained");
        Console.WriteLine("PASS complete lines, identity, privacy, missing data, crash, repeat, rotation and two roles");
    }
    static void LongCases()
    {
        dest=Directory.CreateDirectory(Path.Combine(root,"long")).FullName;
        string old=Path.Combine(dest,"diag7-C-1.log");
        string before=One("C",7).Replace(Stamp,Short);
        File.WriteAllText(old,before);
        Put(One("C",7));
        Check(Capture()==old,"prior format reused");
        string row=Stamp+Record("C",10,2,"stats boat span=1");
        for(int k=0;row.Length<=505;k++) row+=" x"+k.ToString("00")+"=11";
        row=row.PadRight(512,'1');
        string open=Stamp+Record("C",10,1,"open start")+"\n";
        string whole=open+row+"\r\n"+row+"1\n";
        // Split at the BOM, prefix, payload, CR, LF and adjacent 513-byte row.
        foreach(int split in new[]{-2,0,open.Length,open.Length+1,open.Length+512,open.Length+513,whole.Length-1})
        {
            File.WriteAllText(src,whole+new string('x',256*1024+split-whole.Length),new UTF8Encoding(true));
            Check(File.ReadAllText(Capture())==(open+row+"\n").Replace(Stamp,Short),"512 limit and split rows");
        }
        Put(new string('x',300000)+row+"\n"+new string('x',300000));
        Check(Capture()==null,"oversize with valid suffix");
        Put(One("H",9));
        using(var fs=File.OpenWrite(src)) fs.SetLength(32*MB+fs.Length);
        Check(Capture()==null,"bounded reverse scan");
        // About four hours at 1027 records per 12 minutes. The last write is torn.
        var expected=new StringBuilder();
        using(var writer=new StreamWriter(src,false,new UTF8Encoding(false)))
        {
            string noise=new string('x',615);
            int count=0;
            for(int n=1;n<=20540;n++)
            {
                int t=(int)((long)(n-1)*14400000/20539);
                string body="open start";
                if(n==20540 || n%43==0)
                {
                    body="window "+(n==20540?"stop":"period")+" span=30000 events="+count+" skipped=0 invalid=0 failed=0";
                    count=0;
                }
                else if(n>1)
                {
                    body=n==2?"event session version 701":"event boat test 12345678 12345678 12345678 12345678 12345678 12345678";
                    count++;
                }
                string r="[Coop] diag7 v=1 role=C run=00000011 link=1 n="+n+" t="+t+" "+body;
                writer.WriteLine(noise);
                writer.WriteLine(Stamp+r);
                expected.Append(Short).Append(r).Append('\n');
            }
            writer.Write(Stamp+Record("C",17,20541,"event boat test 9"));
        }
        var watch=Stopwatch.StartNew();
        string path=Capture();
        long ms=watch.ElapsedMilliseconds, bytes=new FileInfo(src).Length;
        Check(expected.Length>2*MB && expected.Length<4*MB && File.ReadAllText(path)==expected.ToString(),"4-hour snapshot");
        Check(Capture()==path && File.ReadAllText(old)==before,"reuse large and preserve old");
        File.WriteAllText(old,before.TrimEnd('\n'));
        File.SetLastWriteTimeUtc(old,new DateTime(2010,1,1));
        File.SetLastWriteTimeUtc(path,new DateTime(2011,1,1));
        Put(One("C",18));
        Check(Capture()==path && File.ReadAllText(old)==before.TrimEnd('\n'),"rotate large, leave torn old file");
        Console.WriteLine("PASS old slots, split lines, 4 hours {0}B to {1}B in {2}ms",bytes,expected.Length,ms);
    }
    static void Fill(int mb, int stride, int run)
    {
        using(var fs = File.Open(src,FileMode.Create,FileAccess.Write,FileShare.None))
        {
            // Outside the scan window only the length matters. Generate the entire inspected tail.
            if (mb>32) fs.Position=(long)(mb-32)*MB;
            byte[] row=Encoding.ASCII.GetBytes((Stamp+"ordinary synthetic status").PadRight(159,'x')+"\n");
            int n=0;
            int bytes=Math.Min(32,mb)*MB;
            for (int i=0;i<bytes/160;i++)
            {
                if (stride>0 && i%stride==0)
                {
                    byte[] log=Encoding.ASCII.GetBytes(Stamp+Record("H",run,++n,"event boat helm 712 0 1")+"\n");
                    fs.Write(log,0,log.Length);
                    byte[] rest=Encoding.ASCII.GetBytes("".PadRight(159-log.Length,'x')+"\n");
                    fs.Write(rest,0,rest.Length);
                }
                else fs.Write(row,0,row.Length);
            }
            fs.SetLength((long)mb*MB);
        }
    }
    static void Bench(int mb, int stride,int samples)
    {
        dest=Path.Combine(root,"bench"+mb+"_"+stride);
        var timings=new double[samples];
        long length=0;
        for(int i=0;i<samples;i++)
        {
            Fill(mb,stride,i+1);
            var watch=Stopwatch.StartNew();
            var file=Capture();
            timings[i]=watch.Elapsed.TotalMilliseconds;
            if(stride==0) Check(file==null,"noise leaked");
            else
            {
                length=new FileInfo(file).Length;
                Check(length>0 && length<=4*MB && File.ReadAllText(file).Contains("run="+(i+1).ToString("x8")),"size");
            }
        }
        Array.Sort(timings);
        if(stride>0)
        {
            int held=Directory.GetFiles(dest,"*.pending").Length;
            Check(Directory.GetFiles(dest,"*.log").Length<=3 && held<=3,"too many snapshots");
            Console.WriteLine("pending files after rotation {0}",held);
        }
        Console.WriteLine("BENCH input {0}MiB, every {1} rows, snapshot {2}B, n {3}, ms median {4:F1} max {5:F1}",
            mb,stride,length,samples,timings[samples/2],timings.Last());
    }
    [STAThread]
    static int Main()
    {
        if(!File.Exists(Path.Combine(root,"only.synthetic")) || Directory.Exists(game)) return 2;
        try
        {
            Cases();
            UiCheck();
            LongCases();
            Bench(1,100,7);
            Bench(8,100,7);
            Bench(256,100,7);
            Bench(256,0,5);
            Bench(256,1,5);
            Console.WriteLine("PASS bounded log tail, previous slot retained and hidden XAML");
            return 0;
        }
        catch(Exception ex){Console.WriteLine(ex); return 1;}
    }
}
