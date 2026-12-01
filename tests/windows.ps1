# Windows checks of the NSIS installer. Usage: tests/windows.ps1 <install|imports|launch|driver> <version> <assets dir> <out dir>
# install: silent per-user install (/S) to %LOCALAPPDATA%\easyPrax; writes the exe path to <out>\app-path
# imports: every DLL the installed exe imports is a Windows system DLL (System32, api-ms-*/ext-ms-*) or the shipped
#          WebView2Loader.dll; anything else (libstdc++-6.dll, libgcc_s_seh-1.dll, libwinpthread-1.dll, ...) fails
# launch:  starts the app, checks after 20 s: still running, main window "easyPrax", WebView2 process up, no
#          error dialog / WerFault; screenshot <out>\launch-windows.png
# driver:  downloads the msedgedriver matching the installed WebView2 runtime; writes its path to <out>\driver-path
param([string]$Cmd, [string]$Version, [string]$Dir, [string]$Out)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$fail = $false
function Bad($m) { Write-Host "FAIL: $m"; $script:fail = $true }
function Ok($m) { Write-Host "ok:   $m" }

switch ($Cmd) {
  "install" {
    $setup = Join-Path $Dir "easyPrax_${Version}_x64-setup.exe"
    if (-not (Test-Path $setup)) { Bad "installer $setup missing"; break }
    $p = Start-Process -FilePath $setup -ArgumentList "/S" -Wait -PassThru
    if ($p.ExitCode -ne 0) { Bad "installer exit code $($p.ExitCode)" }
    $dirApp = Join-Path $env:LOCALAPPDATA "easyPrax"
    $exe = Get-ChildItem -Path $dirApp -Filter *.exe -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch "^uninstall" } | Select-Object -First 1
    if (-not $exe) { Bad "no app exe in $dirApp"; Get-ChildItem -Recurse $env:LOCALAPPDATA -Filter *.exe -ErrorAction SilentlyContinue | Where-Object FullName -match "easy" | ForEach-Object { Write-Host "  found $($_.FullName)" }; break }
    Ok "installed $($exe.FullName)"
    Get-ChildItem $dirApp | ForEach-Object { Write-Host "  $($_.Name)" }
    Set-Content -Path (Join-Path $Out "app-path") -Value $exe.FullName
    $lnk = Get-ChildItem -Recurse "$env:APPDATA\Microsoft\Windows\Start Menu" -Filter "*easyPrax*.lnk" -ErrorAction SilentlyContinue
    if ($lnk) { Ok "start menu entry $($lnk[0].Name)" } else { Write-Host "note: no start menu entry found" }
  }
  "imports" {
    $exe = Get-Content (Join-Path $Out "app-path")
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $dumpbin = & $vswhere -latest -products * -find "VC\Tools\MSVC\**\bin\Hostx64\x64\dumpbin.exe" | Select-Object -First 1
    if (-not $dumpbin) { Bad "dumpbin not found"; break }
    $deps = & $dumpbin /nologo /dependents $exe | ForEach-Object { $_.Trim() } | Where-Object { $_ -match "\.dll$" } | Sort-Object -Unique
    Write-Host "imports of $(Split-Path -Leaf $exe): $($deps -join ', ')"
    foreach ($d in $deps) {
      if ($d -match "^(api|ext)-ms-") { continue }
      if ($d -ieq "WebView2Loader.dll") {
        if (Test-Path (Join-Path (Split-Path $exe) $d)) { Ok "$d shipped next to the exe" } else { Bad "$d imported but not installed" }
        continue
      }
      if (Test-Path (Join-Path "$env:SystemRoot\System32" $d)) { continue }
      Bad "non-system DLL imported: $d"
    }
    if (-not $fail) { Ok "only system DLLs (plus WebView2Loader.dll)" }
  }
  "launch" {
    $exe = Get-Content (Join-Path $Out "app-path")
    $env:EASYPRAX_DATA_DIR = Join-Path $env:RUNNER_TEMP "launch-data"
    New-Item -ItemType Directory -Force -Path $env:EASYPRAX_DATA_DIR | Out-Null
    $p = Start-Process -FilePath $exe -PassThru -RedirectStandardOutput (Join-Path $Out "launch-windows.out.log") -RedirectStandardError (Join-Path $Out "launch-windows.err.log")
    Start-Sleep -Seconds 20
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    try {
      $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
      $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
      [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
      $bmp.Save((Join-Path $Out "launch-windows.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    } catch { Write-Host "note: screenshot failed: $_" }
    $p.Refresh()
    if ($p.HasExited) { Bad ("exited within 20 s, code 0x{0:X8}" -f $p.ExitCode) } else { Ok "running after 20 s" }
    if (-not $p.HasExited) {
      if ($p.MainWindowHandle -ne 0 -and $p.MainWindowTitle -eq "easyPrax") { Ok "main window '$($p.MainWindowTitle)'" } else { Bad "no main window easyPrax (handle $($p.MainWindowHandle), title '$($p.MainWindowTitle)')" }
    }
    if (Get-Process msedgewebview2 -ErrorAction SilentlyContinue) { Ok "WebView2 process running" } else { Bad "no msedgewebview2 process" }
    $dialogs = Get-Process | Where-Object { $_.MainWindowTitle -match "System Error|Systemfehler|Application Error|Anwendungsfehler|easyprax\.exe" -or $_.ProcessName -eq "WerFault" }
    foreach ($d in $dialogs) { Bad "error dialog / crash reporter: $($d.ProcessName) '$($d.MainWindowTitle)'" }
    $ev = Get-WinEvent -FilterHashtable @{ LogName = "Application"; Level = 2; StartTime = (Get-Date).AddMinutes(-2) } -ErrorAction SilentlyContinue | Where-Object Message -match "easyprax"
    foreach ($e in $ev) { Bad "event log: $($e.Message.Split("`n")[0])" }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    Get-Process msedgewebview2 -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  }
  "driver" {
    $key = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
    $wv = (Get-ItemProperty $key -ErrorAction SilentlyContinue).pv
    Write-Host "WebView2 runtime $wv"
    $zip = Join-Path $env:RUNNER_TEMP "edgedriver.zip"; $dst = Join-Path $env:RUNNER_TEMP "edgedriver"
    $got = $false
    foreach ($h in @("https://msedgedriver.microsoft.com", "https://msedgedriver.azureedge.net")) {
      try { Invoke-WebRequest -Uri "$h/$wv/edgedriver_win64.zip" -OutFile $zip -UseBasicParsing; $got = $true; break } catch { Write-Host "note: $h/$wv failed: $_" }
    }
    if ($got) { Expand-Archive -Force $zip $dst; $drv = Join-Path $dst "msedgedriver.exe" }
    elseif ($env:EDGEWEBDRIVER) { $drv = Join-Path $env:EDGEWEBDRIVER "msedgedriver.exe"; Write-Host "note: using the runner's msedgedriver (may not match WebView2)" }
    else { Bad "no msedgedriver"; break }
    & $drv --version
    Set-Content -Path (Join-Path $Out "driver-path") -Value $drv
  }
  default { Bad "unknown command $Cmd" }
}
if ($fail) { exit 1 } else { exit 0 }
