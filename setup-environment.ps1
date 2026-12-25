[CmdletBinding()]
param([switch]$DryRun,[switch]$VerifyDownload)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\reagy-targets.ps1"
. "$PSScriptRoot\gemini-relay-core.ps1"
. "$PSScriptRoot\agent-settings.ps1"
$settings = Get-AgentSettings
$arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$asset = switch ($arch) {
    'AMD64' { @('x64','4ffa415134d8ff3983b2cfa594bf7c2460751a97f19cdf7b7d4b7d7f401e5d7e','amd64-compatible','EF7DD4DFD66A3C0F89325B6A69A946CA0962F5419C2E35DF70D64647CDE5DC6A') }
    'ARM64' { @('arm64','0f64386edfaa29a9f96e1015b6709b05b5006968b6f62a21c9b69111456735ac','arm64','1C97CA17A867BAD9A5052CB3A3E2773C7AE6DA814ACB662C6047549ED7C243D2') }
    'x86' { @('x86','25abdc9783bef7e52e662e830d8537f189c93a009d48c9d2229a5462b029b362','386','0B1C077A61C8580AE5D679F48FF8366B8BFDDD8862DFBDC9319B86CCCE816527') }
    default { throw "Unsupported Windows architecture: $arch" }
}
function Save-VerifiedRelease($url,$dest,$hash) {
    $routes = @(@("https://gh-proxy.com/$url",'','45'),@($url,"http://127.0.0.1:$($settings.primary)",'120'),@($url,"http://127.0.0.1:$($settings.backup)",'120'),@($url,'','120'))
    foreach ($route in $routes) {
        $via = if ($route[1]) { @('--proxy',$route[1],'--noproxy','__force_proxy__') } else { @('--noproxy','*') }
        Write-Host "Downloading $($route[0]) $($route[1])"
        & curl.exe -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 8 --max-time $route[2] @via -o $dest $route[0]
        if ($LASTEXITCODE -eq 0 -and (Get-FileHash -LiteralPath $dest).Hash -eq $hash) {
            Write-Host 'SHA256 OK'
            return
        }
        Write-Warning 'Download failed or SHA256 mismatch. Trying next source.'
    }
    throw 'No verified download available. Check your proxy and retry.'
}
$service = Get-Service ProxiFyreService -ErrorAction SilentlyContinue
$driver = Get-Service ndisrd -ErrorAction SilentlyContinue
$setup = 'https://github.com/wiresock/proxifyre/releases/download/v2.11.0/ProxiFyre-2.11.0-win-' + $asset[0] + '-setup.exe'
Write-Host "Windows $arch | ProxiFyre $($service.Status) | NDISRD $($driver.Status)"
if ($DryRun) { return }
$temp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = New-Item -ItemType Directory -Path $temp
$exe = Join-Path $temp 'ProxiFyre-setup.exe'
$zip = Join-Path $temp 'core.zip'
try {
    if (!$service -or !$driver -or $VerifyDownload) {
        Save-VerifiedRelease $setup $exe $asset[1]
        if ($VerifyDownload) { return }
        $lock = [IO.File]::Open($exe,'Open','Read','Read')
        try {
            if ((Get-FileHash $exe).Hash -ne $asset[1]) { throw 'Installer changed.' }
            $p = Start-Process -FilePath $exe -ArgumentList '/passive /norestart' -Verb RunAs -Wait -PassThru
            if ($p.ExitCode -eq 3010) { throw 'Restart Windows and run setup again.' }
            if ($p.ExitCode) { throw "Setup exit code $($p.ExitCode). Check .NET Framework and installer connectivity." }
        } finally { $lock.Dispose() }
    }
    $null = Get-Service ProxiFyreService,ndisrd
    $dir = Join-Path $env:LOCALAPPDATA 'reagy\gemini-relay'
    $core = Join-Path $dir 'reagy-gemini-relay.exe'
    if (!(Test-Path $core) -and !(Find-Mihomo)) {
        $url = 'https://github.com/MetaCubeX/mihomo/releases/download/v1.19.35/mihomo-windows-' + $asset[2] + '-v1.19.35.zip'
        Save-VerifiedRelease $url $zip $asset[3]
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $entry = @($archive.Entries | Where-Object Name -Match '^mihomo[-a-zA-Z0-9.]*\.exe$')
            if ($entry.Count -ne 1) { throw 'Unexpected Mihomo archive.' }
            $null = New-Item -ItemType Directory -Force -Path $dir
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry[0],$core)
        } finally { $archive.Dispose() }
    }
    & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\launch-gemini-relay.ps1" -RelayOnly -GenericProbe
    if ($LASTEXITCODE) { throw "Relay unavailable. Start a local SOCKS5 proxy on $($settings.primary) or $($settings.backup) and retry." }
    & "$PSScriptRoot\setup-gemini-proxifyre.ps1" -AutoStart
    Write-Host 'ProxiFyreService: Running / Automatic (Windows startup)'
    Write-Host 'Ready: ProxiFyre + 127.0.0.1:17897. Start your app with its proxy launcher.' -ForegroundColor Green
} finally {
    foreach ($path in @($exe,$zip,$temp)) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
}
