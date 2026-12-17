@echo off
set "SELF=%~f0"
start "" powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "iex ([IO.File]::ReadAllText($env:SELF).Split([string[]]('::PSBEG'+'IN'),2,[StringSplitOptions]::None)[1])"
exit /b
::PSBEGIN
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @"
using System; using System.IO; using System.Windows.Forms;
public class OverlayForm : Form {
  public OverlayForm(){ SetStyle(ControlStyles.OptimizedDoubleBuffer|ControlStyles.AllPaintingInWmPaint|ControlStyles.UserPaint,true); }
  protected override CreateParams CreateParams { get { CreateParams p = base.CreateParams; p.ExStyle |= 0x80000|0x08000000|0x80; return p; } }
  protected override bool ShowWithoutActivation { get { return true; } }
}
public static class WaterSound {
  static void Bell(float[] b,int sr,double t0,double f,double amp){
    int s=(int)(t0*sr), len=(int)(1.8*sr);
    for(int i=0;i<len && s+i<b.Length;i++){
      double t=(double)i/sr;
      double env=Math.Exp(-t*2.8)*(1-Math.Exp(-t*300));
      double v=Math.Sin(2*Math.PI*f*t)+0.30*Math.Sin(2*Math.PI*f*2*t)*Math.Exp(-t*4)+0.10*Math.Sin(2*Math.PI*f*3.0*t)*Math.Exp(-t*7);
      b[s+i]+=(float)(v*env*amp);
    }
  }
  static void Drop(float[] b,int sr,double t0,double f0,double amp){
    int s=(int)(t0*sr), len=(int)(0.25*sr); double ph=0;
    for(int i=0;i<len && s+i<b.Length;i++){
      double t=(double)i/sr; double f=f0*(1+5*t);
      ph+=2*Math.PI*f/sr;
      b[s+i]+=(float)(Math.Sin(ph)*Math.Exp(-t*20)*(1-Math.Exp(-t*800))*amp);
    }
  }
  public static byte[] Make(double secs){
    int sr=44100, n=(int)(secs*sr); float[] b=new float[n]; Random r=new Random();
    double[] sc={523.25,587.33,659.25,783.99,880.00,1046.50,1174.66,1318.51};
    int idx=2;
    for(double t=0.2;t<secs-1.2;t+=0.45){
      idx+=r.Next(-2,3); if(idx<0) idx=1; if(idx>=sc.Length) idx=sc.Length-2;
      Bell(b,sr,t,sc[idx],0.22);
      if(r.NextDouble()<0.55) Drop(b,sr,t+0.22,700+r.NextDouble()*800,0.10);
    }
    double[] pad={130.81,196.00,261.63,329.63};
    for(int i=0;i<n;i++){
      double t=(double)i/sr; double e=Math.Sin(Math.PI*i/n); e*=e; double v=0;
      foreach(double f in pad) v+=Math.Sin(2*Math.PI*f*t+0.3*Math.Sin(2*Math.PI*0.2*t));
      b[i]+=(float)(v*e*0.035);
    }
    int d1=(int)(0.31*sr), d2=(int)(0.53*sr);
    for(int i=d1;i<n;i++) b[i]+=b[i-d1]*0.30f;
    for(int i=d2;i<n;i++) b[i]+=b[i-d2]*0.22f;
    float peak=0.001f; for(int i=0;i<n;i++) peak=Math.Max(peak,Math.Abs(b[i]));
    float scale=0.75f/peak; int fi=(int)(0.4*sr), fo=(int)(1.5*sr);
    MemoryStream ms=new MemoryStream(); BinaryWriter w=new BinaryWriter(ms); int dl=n*2;
    w.Write(new char[]{'R','I','F','F'}); w.Write(36+dl); w.Write(new char[]{'W','A','V','E'});
    w.Write(new char[]{'f','m','t',' '}); w.Write(16); w.Write((short)1); w.Write((short)1);
    w.Write(sr); w.Write(sr*2); w.Write((short)2); w.Write((short)16);
    w.Write(new char[]{'d','a','t','a'}); w.Write(dl);
    for(int i=0;i<n;i++){
      float f=1f; if(i<fi) f=(float)i/fi; if(i>n-fo) f=(float)(n-i)/fo;
      w.Write((short)(b[i]*scale*f*32000f));
    }
    w.Flush(); return ms.ToArray();
  }
}
public static class Native { [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern short GetAsyncKeyState(int k); }
"@
[Windows.Forms.Application]::EnableVisualStyles()
$script:mutex = New-Object Threading.Mutex($false,'WaterReminderBat')
if(-not $script:mutex.WaitOne(0)){ [void][Windows.Forms.MessageBox]::Show("Water Reminder is already running.`nLook for the blue drop icon in the system tray (click the ^ arrow near the clock).`nTo restart with a newer version: right-click it, choose Exit, then open this file again.",'Water Reminder'); exit }

$dir="$env:APPDATA\WaterReminder"; $cfgFile="$dir\settings.json"
New-Item -ItemType Directory -Force $dir | Out-Null
$script:cfg=[pscustomobject]@{Enabled=$true;Mode='interval';IntervalMin=45;Times='09:00, 11:00, 13:00, 15:00, 17:00';From='08:00';To='22:00';Duration=8;Sound=$true}
if(Test-Path $cfgFile){ try{ $j=Get-Content $cfgFile -Raw | ConvertFrom-Json; foreach($p in $j.PSObject.Properties){ $script:cfg.($p.Name)=$p.Value } }catch{} }
function Save-Cfg { $script:cfg | ConvertTo-Json | Set-Content $cfgFile }
function Log($m){ try{ Add-Content "$dir\log.txt" ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$m) }catch{} }
$script:rnd = New-Object Random
$script:nextDue=$null; $script:lastFired=''; $script:ov=$null

function HsvColor($h){
  $h=(($h % 360)+360)%360/60; $i=[int][math]::Floor($h); $f=$h-$i
  $q=[int](255*(1-$f)); $t=[int](255*$f)
  switch($i){ 0{[Drawing.Color]::FromArgb(255,$t,0)} 1{[Drawing.Color]::FromArgb($q,255,0)} 2{[Drawing.Color]::FromArgb(0,255,$t)}
              3{[Drawing.Color]::FromArgb(0,$q,255)} 4{[Drawing.Color]::FromArgb($t,0,255)} default{[Drawing.Color]::FromArgb(255,0,$q)} }
}

function Stop-WaterSound { try{ if($script:player){ $script:player.Stop(); $script:player.Dispose(); $script:player=$null } }catch{} }
function Play-WaterSound {
  try{
    Stop-WaterSound
    $bytes=[WaterSound]::Make([double]$script:cfg.Duration)
    $script:snd=New-Object IO.MemoryStream (,$bytes)
    $script:player=New-Object Media.SoundPlayer $script:snd
    $script:player.Play()
  }catch{}
}
function Close-Overlay {
  Stop-WaterSound
  try{
    if($script:animTimer){ $script:animTimer.Stop(); $script:animTimer.Dispose() }
    if($script:ov){ $script:ov.Close(); $script:ov.Dispose() }
  }catch{ Log ('Close error: '+$_.Exception.Message) }
  finally{ $script:animTimer=$null; $script:ov=$null }
}

function Lerp($a,$b,$k){ $k=[math]::Max(0.0,[math]::Min(1.0,$k)); [Drawing.Color]::FromArgb([int]($a.R+($b.R-$a.R)*$k),[int]($a.G+($b.G-$a.G)*$k),[int]($a.B+($b.B-$a.B)*$k)) }
function PF($x,$y){ [Drawing.PointF]::new([single]$x,[single]$y) }
function RoundPath($x,$y,$w,$h,$r){
  $p=New-Object Drawing.Drawing2D.GraphicsPath; $d=$r*2
  $p.AddArc($x,$y,$d,$d,180,90); $p.AddArc($x+$w-$d,$y,$d,$d,270,90)
  $p.AddArc($x+$w-$d,$y+$h-$d,$d,$d,0,90); $p.AddArc($x,$y+$h-$d,$d,$d,90,90); $p.CloseFigure()
  return $p
}

function Show-Overlay {
  if($script:ov -and -not $script:ov.IsDisposed){ return }
  $wa=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $W=350; $H=132; $r=$script:rnd
  $f=New-Object OverlayForm
  $f.FormBorderStyle='None'; $f.StartPosition='Manual'; $f.ClientSize="$W,$H"; $f.TopMost=$true; $f.ShowInTaskbar=$false
  $key=[Drawing.Color]::FromArgb(1,2,3); $f.BackColor=$key; $f.TransparencyKey=$key; $f.Opacity=0; $f.Cursor='Hand'
  $tx=$wa.Right-$W-18; $ty=$wa.Bottom-$H-18; $f.Location=[Drawing.Point]::new($tx+60,$ty)
  $titles=@(@('Time to hydrate!','Take a few slow sips'),@('Water break!','Your body says thanks'),@('Sip sip hooray!','Stay fresh, stay hydrated'),@('Drink some water!','A small sip goes a long way'))
  $pick=$titles[$r.Next($titles.Count)]
  $gp=New-Object Drawing.Drawing2D.GraphicsPath
  $gp.AddPolygon([Drawing.PointF[]]@((PF 22 24),(PF 102 24),(PF 92 110),(PF 32 110)))
  $pen=New-Object Drawing.Pen ([Drawing.Color]::White); $pen.StartCap='Round'; $pen.EndCap='Round'; $pen.LineJoin='Round'
  $script:S=@{ t=0; t0=Get-Date; W=$W; H=$H; tx=$tx; ty=$ty; dur=[double]$script:cfg.Duration; dismiss=$false
    title=$pick[0]; sub=$pick[1]; glass=$gp; pen=$pen
    c1=[Drawing.Color]::FromArgb(40,120,200); c2=[Drawing.Color]::FromArgb(90,210,255)
    outline=[Drawing.PointF[]]@((PF 22 24),(PF 32 110),(PF 92 110),(PF 102 24))
    card=(RoundPath 1 1 ($W-2) ($H-2) 18)
    gb=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.Rectangle]::new(0,0,$W,$H),[Drawing.Color]::FromArgb(16,44,76),[Drawing.Color]::FromArgb(8,24,44),[single]60)
    wb=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.Rectangle]::new(22,24,80,86),[Drawing.Color]::FromArgb(110,225,255),[Drawing.Color]::FromArgb(0,110,215),[single]90)
    f1=[Drawing.Font]::new('Segoe UI',[single]22,[Drawing.FontStyle]::Bold,[Drawing.GraphicsUnit]::Pixel)
    f2=[Drawing.Font]::new('Segoe UI',[single]15,[Drawing.FontStyle]::Regular,[Drawing.GraphicsUnit]::Pixel)
    f3=[Drawing.Font]::new('Segoe UI',[single]12,[Drawing.FontStyle]::Regular,[Drawing.GraphicsUnit]::Pixel)
    br=New-Object Drawing.SolidBrush ([Drawing.Color]::White) }

  $f.Add_MouseClick({ $script:S.dismiss=$true })
  $f.Add_Paint({ param($sender,$e)
    $S=$script:S; $g=$e.Graphics; $W=$S.W; $H=$S.H; $t=$S.t; $br=$S.br; $pen=$S.pen
    $g.SmoothingMode='AntiAlias'; $g.TextRenderingHint='AntiAliasGridFit'
    $g.FillPath($S.gb,$S.card)
    $pen.Color=(Lerp $S.c1 $S.c2 (0.5+0.5*[math]::Sin($t*3))); $pen.Width=2; $g.DrawPath($pen,$S.card)
    $fill=[math]::Min(1.0,$t/2.8); $fill=1-[math]::Pow(1-$fill,3)
    $lvl=110-(110-34)*$fill
    $g.SetClip($S.glass)
    foreach($layer in 0,1){
      $pts=New-Object 'System.Collections.Generic.List[Drawing.PointF]'
      for($x=18;$x -le 108;$x+=3){ $pts.Add((PF $x ($lvl+$layer*2.5+[math]::Sin($x/9+$t*5+$layer*2)*2.6+[math]::Sin($x/5-$t*3)*1.2))) }
      $pts.Add((PF 108 120)); $pts.Add((PF 18 120))
      if($layer -eq 0){ $br.Color=[Drawing.Color]::FromArgb(120,150,225,255); $g.FillPolygon($br,$pts.ToArray()) } else { $g.FillPolygon($S.wb,$pts.ToArray()) }
    }
    $pen.Color=[Drawing.Color]::FromArgb(150,255,255,255); $pen.Width=1.5
    for($i=0;$i -lt 6;$i++){
      $by=110-(($t*20+$i*17)%90)
      if($by -gt $lvl+6){ $bx=40+$i*10+[math]::Sin($t*2+$i)*3; $rad=2+($i%3); $g.DrawEllipse($pen,[single]($bx-$rad),[single]$by,[single]($rad*2),[single]($rad*2)) }
    }
    $g.ResetClip()
    $pen.Color=[Drawing.Color]::FromArgb(230,215,240,255); $pen.Width=2.5; $g.DrawLines($pen,$S.outline)
    $pen.Color=[Drawing.Color]::FromArgb(110,255,255,255); $pen.Width=2; $g.DrawLine($pen,[single]29,[single]32,[single]35,[single]98)
    if($t -gt 0.8){
      $cy=($t-0.8)%1.5; $dx=62
      if($cy -lt 0.4){
        $k=$cy/0.4; $dy=6+($lvl-16)*$k*$k; $br.Color=[Drawing.Color]::FromArgb(160,230,255)
        $g.FillEllipse($br,[single]($dx-3.5),[single]$dy,[single]7,[single]9)
        $g.FillPolygon($br,[Drawing.PointF[]]@((PF ($dx-3.2) ($dy+2)),(PF $dx ($dy-6)),(PF ($dx+3.2) ($dy+2))))
      } else {
        $a=$cy-0.4
        if($a -lt 1.0){ $rw=6+44*$a; $pen.Color=[Drawing.Color]::FromArgb([int](200*(1-$a)),200,240,255); $pen.Width=1.8
          $g.DrawEllipse($pen,[single]($dx-$rw/2),[single]($lvl-$rw*0.12),[single]$rw,[single]($rw*0.24)) }
        if($a -lt 0.35){ $br.Color=[Drawing.Color]::FromArgb(190,230,250,255)
          foreach($j in -2,-1,1,2){ $px=$dx+$j*16*$a*2; $py=$lvl-(60*$a-170*$a*$a)*(1.2-[math]::Abs($j)*0.25); $g.FillEllipse($br,[single]($px-1.8),[single]($py-1.8),[single]3.6,[single]3.6) } }
      }
    }
    $tx=122
    $br.Color=(Lerp ([Drawing.Color]::White) ([Drawing.Color]::FromArgb(120,220,255)) (0.5+0.5*[math]::Sin($t*4)))
    $g.DrawString($S.title,$S.f1,$br,[single]$tx,[single]24)
    $br.Color=[Drawing.Color]::FromArgb(190,215,235); $g.DrawString($S.sub,$S.f2,$br,[single]$tx,[single]58)
    $br.Color=[Drawing.Color]::FromArgb(120,150,185); $g.DrawString('click to dismiss',$S.f3,$br,[single]$tx,[single]84)
    $prog=1-[math]::Min(1.0,$t/$S.dur); $pen.Width=4
    $pen.Color=[Drawing.Color]::FromArgb(30,60,95); $g.DrawLine($pen,[single]$tx,[single]($H-14),[single]($W-22),[single]($H-14))
    if($prog -gt 0.01){ $pen.Color=[Drawing.Color]::FromArgb(60,190,255); $g.DrawLine($pen,[single]$tx,[single]($H-14),[single]($tx+($W-22-$tx)*$prog),[single]($H-14)) }
  })

  $script:ov=$f
  $script:animTimer=New-Object Windows.Forms.Timer; $script:animTimer.Interval=20
  $script:animTimer.Add_Tick({
    $S=$script:S; $t=((Get-Date)-$S.t0).TotalSeconds; $S.t=$t; $dur=$S.dur
    if($t -gt $dur -or $S.dismiss -or [Native]::GetAsyncKeyState(27) -lt 0){ Close-Overlay; return }
    $in=[math]::Min(1.0,$t/0.7); $k=$in-1; $e=1+2.70158*$k*$k*$k+1.70158*$k*$k
    $out=[math]::Min(1.0,[math]::Max(0.0,($dur-$t)/0.5)); $p=$e*(1-[math]::Pow(1-$out,2))
    $script:ov.Opacity=0.97*[math]::Max(0.0,[math]::Min(1.0,$p))
    $script:ov.Left=[int]($S.tx+60*(1-$p))
    $script:ov.Invalidate()
  })
  $f.Show(); $script:animTimer.Start()
  if($script:cfg.Sound){ Play-WaterSound }
}

function Show-Settings {
  $f=New-Object Windows.Forms.Form; $f.Text='Water Reminder - Settings'; $f.ClientSize='370,390'; $f.StartPosition='CenterScreen'
  $f.FormBorderStyle='FixedDialog'; $f.MaximizeBox=$false; $f.TopMost=$true
  $u=@{}; $c=$script:cfg
  $u.en=New-Object Windows.Forms.CheckBox; $u.en.Checked=[bool]$c.Enabled
  $u.mode=New-Object Windows.Forms.ComboBox; $u.mode.DropDownStyle='DropDownList'; [void]$u.mode.Items.AddRange(@('Every N minutes','At specific times')); $u.mode.SelectedIndex=$(if($c.Mode -eq 'times'){1}else{0})
  $u.int=New-Object Windows.Forms.NumericUpDown; $u.int.Minimum=1; $u.int.Maximum=600; $u.int.Value=[decimal]$c.IntervalMin
  $u.times=New-Object Windows.Forms.TextBox; $u.times.Text=$c.Times
  $u.from=New-Object Windows.Forms.TextBox; $u.from.Text=$c.From
  $u.to=New-Object Windows.Forms.TextBox; $u.to.Text=$c.To
  $u.dur=New-Object Windows.Forms.NumericUpDown; $u.dur.Minimum=4; $u.dur.Maximum=60; $u.dur.Value=[decimal]$c.Duration
  $rows=@(('Reminders enabled',$u.en),('Mode',$u.mode),('Every (minutes)',$u.int),('Times (24h, comma sep.)',$u.times),('Active from (HH:mm)',$u.from),('Active until (HH:mm)',$u.to),('Animation seconds',$u.dur))
  $y=20; foreach($r in $rows){ $l=New-Object Windows.Forms.Label; $l.Text=$r[0]; $l.Location="15,$($y+4)"; $l.Size='150,20'; $r[1].Location="175,$y"; $r[1].Width=170; $f.Controls.AddRange(@($l,$r[1])); $y+=38 }
  $sv=New-Object Windows.Forms.Button; $sv.Text='Save'; $sv.Location='15,335'; $sv.Size='160,34'
  $ts=New-Object Windows.Forms.Button; $ts.Text='Test animation'; $ts.Location='190,335'; $ts.Size='160,34'
  $hint=New-Object Windows.Forms.Label; $hint.Text='Times can be 12-hour or 24-hour:  9:00 AM, 2:30 PM, 17:45'; $hint.Location='15,294'; $hint.Size='340,34'; $hint.ForeColor='Gray'
  $f.Controls.AddRange(@($sv,$ts,$hint)); $script:UI=$u; $script:SF=$f
  $sv.Add_Click({ $u=$script:UI; $c=$script:cfg
    $mode=$(if($u.mode.SelectedIndex -eq 1){'times'}else{'interval'})
    if($mode -eq 'times' -and @(Parse-Times ($u.times.Text)).Count -eq 0){ [void][Windows.Forms.MessageBox]::Show("No valid times found.`nExample: 9:00 AM, 2:30 PM, 17:45",'Water Reminder'); return }
    if(@(Parse-Times ($u.from.Text)).Count -eq 0 -or @(Parse-Times ($u.to.Text)).Count -eq 0){ [void][Windows.Forms.MessageBox]::Show("Active hours need a time like 8:00 AM or 22:00.",'Water Reminder'); return }
    $c.Enabled=$u.en.Checked; $c.Mode=$mode; $c.IntervalMin=[int]$u.int.Value
    $c.Times=$u.times.Text; $c.From=$u.from.Text; $c.To=$u.to.Text; $c.Duration=[int]$u.dur.Value
    Save-Cfg; $script:nextDue=$null; $script:fired=@{}; Update-Tip; Log ('Saved: '+(Next-Text))
    $script:ni.ShowBalloonTip(4000,'Water Reminder saved',(Next-Text),'Info'); $script:SF.Close() })
  $ts.Add_Click({ $script:cfg.Duration=[int]$script:UI.dur.Value; Show-Overlay })
  [void]$f.ShowDialog()
}

# ---SCHED-BEGIN
function Parse-Times($text){
  $out=New-Object 'System.Collections.Generic.List[int]'
  foreach($m in [regex]::Matches([string]$text,'(\d{1,2})(?:[:.](\d{2}))?\s*([AaPp][Mm])?')){
    if(-not ($m.Groups[2].Success -or $m.Groups[3].Success)){ continue }
    $h=[int]$m.Groups[1].Value; $mi=0
    if($m.Groups[2].Success){ $mi=[int]$m.Groups[2].Value }
    if($m.Groups[3].Success){ $pm=($m.Groups[3].Value.ToLower() -eq 'pm'); if($pm -and $h -lt 12){ $h+=12 }; if((-not $pm) -and $h -eq 12){ $h=0 } }
    if($h -lt 24 -and $mi -lt 60){ $out.Add($h*60+$mi) }
  }
  return $out.ToArray()
}
function Fmt($m){ [datetime]::Today.AddMinutes($m).ToString('hh:mm tt',[Globalization.CultureInfo]::InvariantCulture) }
function Next-Text {
  $c=$script:cfg; if(-not $c.Enabled){ return 'Paused' }
  $n=Get-Date
  if($c.Mode -eq 'interval'){
    $d=$script:nextDue; if(-not $d){ $d=$n.AddMinutes([double]$c.IntervalMin) }
    return ('Next reminder: '+(Fmt ($d.Hour*60+$d.Minute)))
  }
  $cur=$n.Hour*60+$n.Minute; $l=@(Parse-Times $c.Times | Sort-Object)
  if($l.Count -eq 0){ return 'No valid times set' }
  $nx=$l | Where-Object { $_ -gt $cur } | Select-Object -First 1
  if($null -eq $nx){ return ('Next reminder: tomorrow '+(Fmt $l[0])) }
  return ('Next reminder: '+(Fmt $nx))
}
function Update-Tip { try{ if($script:ni){ $t='Water Reminder - '+(Next-Text); $script:ni.Text=$t.Substring(0,[math]::Min(63,$t.Length)) } }catch{} }
$script:fired=@{}
function Tick-Sched {
  try{
    $c=$script:cfg; if(-not $c.Enabled){ return }
    $n=Get-Date; $cur=$n.Hour*60+$n.Minute
    if($c.Mode -eq 'interval'){
      $from=0; $to=1439; $a=@(Parse-Times $c.From); $b=@(Parse-Times $c.To)
      if($a.Count){ $from=$a[0] }; if($b.Count){ $to=$b[0] }
      if($from -le $to){ $ok=($cur -ge $from -and $cur -le $to) } else { $ok=($cur -ge $from -or $cur -le $to) }
      if(-not $ok){ return }
      if(-not $script:nextDue){ $script:nextDue=$n.AddMinutes([double]$c.IntervalMin); Update-Tip }
      if($n -ge $script:nextDue){ $script:nextDue=$n.AddMinutes([double]$c.IntervalMin); Log 'Interval reminder'; Show-Overlay; Update-Tip }
    } else {
      foreach($t in @(Parse-Times $c.Times)){
        $key='{0}-{1}' -f $n.ToString('yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture),$t
        if($cur -ge $t -and ($cur-$t) -le 2 -and -not $script:fired[$key]){ $script:fired[$key]=$true; Log ('Timed reminder '+(Fmt $t)); Show-Overlay; Update-Tip; break }
      }
    }
  }catch{ Log ('Scheduler error: '+$_.Exception.Message) }
}
# ---SCHED-END
$script:sched=New-Object Windows.Forms.Timer; $script:sched.Interval=5000
$script:sched.Add_Tick({ Tick-Sched })
$script:sched.Start()

$bmp=New-Object Drawing.Bitmap 32,32; $g=[Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode='AntiAlias'
$g.FillEllipse([Drawing.Brushes]::DeepSkyBlue,2,2,28,28); $g.Dispose()
$script:ni=New-Object Windows.Forms.NotifyIcon; $script:ni.Icon=[Drawing.Icon]::FromHandle($bmp.GetHicon()); $script:ni.Text='Water Reminder'; $script:ni.Visible=$true
$menu=New-Object Windows.Forms.ContextMenuStrip
$lnk="$([Environment]::GetFolderPath('Startup'))\WaterReminder.lnk"
$mSet=$menu.Items.Add('Settings (set reminder time)'); $mSet.Add_Click({ Show-Settings })
$mTest=$menu.Items.Add('Test reminder now'); $mTest.Add_Click({ Show-Overlay })
$mPause=$menu.Items.Add('Pause / Resume'); $mPause.Add_Click({ $script:cfg.Enabled=-not $script:cfg.Enabled; Save-Cfg
  $script:ni.ShowBalloonTip(2000,'Water Reminder',$(if($script:cfg.Enabled){'Resumed'}else{'Paused'}),'Info') })
$mHide=$menu.Items.Add('Dismiss animation'); $mHide.Add_Click({ Close-Overlay })
$script:mSnd=$menu.Items.Add('Sound on / off'); $script:mSnd.CheckOnClick=$true; $script:mSnd.Checked=[bool]$script:cfg.Sound
$script:mSnd.Add_Click({ $script:cfg.Sound=$script:mSnd.Checked; Save-Cfg })
$mLog=$menu.Items.Add('Open log'); $mLog.Add_Click({ if(Test-Path "$dir\log.txt"){ Start-Process notepad "$dir\log.txt" } })
$mAuto=$menu.Items.Add('Start with Windows'); $mAuto.CheckOnClick=$true; $mAuto.Checked=(Test-Path $lnk)
$mAuto.Add_Click({ if($mAuto.Checked){ $s=(New-Object -ComObject WScript.Shell).CreateShortcut($lnk); $s.TargetPath=$env:SELF; $s.WindowStyle=7; $s.Save() } else { Remove-Item $lnk -ErrorAction SilentlyContinue } })
[void]$menu.Items.Add('-')
$mExit=$menu.Items.Add('Exit'); $mExit.Add_Click({ Close-Overlay; $script:ni.Visible=$false; $script:ni.Dispose(); [Windows.Forms.Application]::Exit() })
$script:ni.ContextMenuStrip=$menu
$script:ni.Add_DoubleClick({ Show-Settings })
$script:ni.ShowBalloonTip(3000,'Water Reminder','Running in the tray. Right-click the blue drop to set reminder time.','Info')
Update-Tip; Log 'Started'
Show-Settings
[Windows.Forms.Application]::Run()
