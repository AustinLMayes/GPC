$ProgressPreference='SilentlyContinue'
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Core
$R=[System.IO.MemoryMappedFiles.MemoryMappedFileRights]::Read
$A=[System.IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read
function Block($n,$s){$m=[System.IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($n,$R);$v=$m.CreateViewAccessor(0,$s,$A);$b=New-Object byte[] $s;[void]$v.ReadArray(0,$b,0,$s);$v.Dispose();$m.Dispose();,$b}
function Str($b,$o){$n=[Math]::Min($b[$o],40);[Text.Encoding]::GetEncoding(28591).GetString($b,$o+1,$n)}
function Say($s){[Console]::Out.WriteLine($s)}
function Parent($id){(Get-CimInstance Win32_Process -Filter "ProcessId=$id").ParentProcessId}
$sshd=Parent (Parent $PID)
$last=@{}
while(Get-Process -Id $sshd -ErrorAction SilentlyContinue){
  $now=@{}
  $idx=Block 'Global\Onyx.QLSharedIndexes.sharemem' 4004
  Say ''
  $c=[BitConverter]::ToInt32($idx,0)
  for($i=0;$i -lt [Math]::Min($c,1000);$i++){
    $id=[Math]::Abs([BitConverter]::ToInt32($idx,4+4*$i))-1
    try{$b=Block "Global\Onyx.QL$id" 200}catch{continue}
    if($b[0] -eq 0){continue}
    $now["$([BitConverter]::ToInt32($b,48)) $(Str $b 1)"]="cue '$(Str $b 109)' lvl $($b[197])"
  }
  $t=(Get-Date).ToString('HH:mm:ss.f')
  foreach($k in $now.Keys){ if(!$last.ContainsKey($k)){Say "$t ON   $k | $($now[$k])"} elseif($last[$k] -ne $now[$k]){Say "$t CHG  $k | $($now[$k])"} }
  foreach($k in $last.Keys){ if(!$now.ContainsKey($k)){Say "$t OFF  $k"} }
  $last=$now
  [Console]::Out.Flush()
  Start-Sleep -Milliseconds 250
}
