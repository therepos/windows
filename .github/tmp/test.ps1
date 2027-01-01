$ErrorActionPreference = 'Continue'
$src = (Resolve-Path apps\awake.ps1).Path
New-Item -ItemType Directory shots -Force | Out-Null
"PS $($PSVersionTable.PSVersion)  session $((Get-Process -Id $PID).SessionId)  interactive $([Environment]::UserInteractive)"
$e = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$e)
"parse errors in 5.1: $($e.Count)"; $e | ForEach-Object { $_.Message }
# The script without its menu loop: everything up to MAIN, then the layout block is skipped
$text = (Get-Content $src -Raw) -split '# =+\r?\n#  MAIN' | Select-Object -First 1
. ([scriptblock]::Create($text))
$Settings = Import-Settings
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace T -Name I -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct L { public uint S; public uint T; }
[DllImport("user32.dll")] static extern bool GetLastInputInfo(ref L l);
public static uint Idle() { var l = new L(); l.S = 8; GetLastInputInfo(ref l); return unchecked((uint)Environment.TickCount - l.T) / 1000; }
'@
function Shot($n) {
    try {
        $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
        $m = New-Object Drawing.Bitmap $b.Width, $b.Height
        $g = [Drawing.Graphics]::FromImage($m); $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
        $m.Save((Join-Path (Resolve-Path shots) "$n.png"))
    } catch { "shot ${n}: $($_.Exception.Message)" }
}
function Check($n, $ok) { "$(if ($ok) { 'PASS' } else { 'FAIL' })  $n" }
Check 'off at first' (-not (Test-Awake))
Start-Awake
Check 'on after start' (Test-Awake)
if (Test-Path $TrayError) { Get-Content $TrayError }
Start-Sleep 3
"--- powercfg /requests"; powercfg /requests | Select-Object -First 14
Shot 'on'
$max = 0; $end = (Get-Date).AddSeconds(100)
while ((Get-Date) -lt $end) { $i = [T.I]::Idle(); if ($i -gt $max) { $max = $i }; Start-Sleep -Milliseconds 500 }
"longest idle in 100 s: $max s, now $([T.I]::Idle()) s"
Check 'idle time is reset about once a minute' ($max -ge 55 -and $max -le 63)
$n = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'tray\.ps1' }).Count
Check 'one hidden process' ($n -eq 1)
Start-Awake
Start-Sleep 5
$n = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'tray\.ps1' }).Count
Check 'a second start adds none' ($n -eq 1)
Stop-Awake
Check 'off after stop' (-not (Test-Awake))
Start-Sleep 2
"--- powercfg /requests"; powercfg /requests | Select-Object -First 8
# Timer end: hours shortened to seconds; the menu opened as a left click does
$TrayCode = $TrayCode.Replace('AddHours($Hours)', 'AddSeconds($Hours * 4)').Replace('    [Windows.Forms.Application]::Run()',
    '    $t2 = New-Object Windows.Forms.Timer; $t2.Interval = 2000; $t2.add_Tick({ $t2.Stop(); $bmp.Save("' + (Resolve-Path shots) + '\icon.png"); [void]$show.Invoke($icon, $null); Set-Content "' + (Resolve-Path shots) + '\menu.txt" "$($menu.Visible) $($menu.Bounds) | $($icon.Text)" }); $t2.Start()' + "`n    [Windows.Forms.Application]::Run()")
$Settings.Hours = 2
Start-Awake
Start-Sleep 4
Check 'on with a time' (Test-Awake)
Shot 'menu'
Get-Content shots\menu.txt
Start-Sleep 7
Check 'turns off by itself' (-not (Test-Awake))
if (Test-Path $TrayError) { Get-Content $TrayError }
$Settings.Hours = 4; Save-Settings; Check 'setting kept' ((Import-Settings).Hours -eq 4)
# A start that fails says why
$TrayCode = 'param($Hours,$StopName,$ErrorFile) Set-Content $ErrorFile "test reason"'
Start-Awake
