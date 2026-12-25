[CmdletBinding()]
param([switch]$DryRun, [string]$TargetPath)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\reagy-targets.ps1"
if (!$TargetPath) {
    $app = Get-Command magpie.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($app) { $TargetPath = $app.Source }
    else { $TargetPath = Find-ExecutableByName -ExeNames @('magpie.exe') }
}
if (!$TargetPath -or !(Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
    throw 'Magpie not found. Run launch-magpie.ps1 -TargetPath <path to magpie.exe>.'
}
$exe = (Get-Item -LiteralPath $TargetPath).FullName
if ([IO.Path]::GetFileName($exe) -ine 'magpie.exe') { throw 'Expected magpie.exe.' }
if (!$DryRun -and (Get-Process magpie -ErrorAction SilentlyContinue)) {
    throw 'Magpie is already running. Wait for active requests to finish, quit it from the tray, then retry.'
}
& "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\launch-gemini-relay.ps1" -RelayOnly
if ($LASTEXITCODE) { throw 'Gateway relay check failed.' }

. "$PSScriptRoot\relay-process.ps1"
if ($DryRun) {
    $probe = New-RelayProcess "$env:SystemRoot\System32\curl.exe"
    $probe.Arguments = '-q -sS --max-time 8 -o NUL -w "%{remote_ip} %{remote_port} %{http_code}" https://chatgpt.com/backend-api/codex/models'
    $probe.RedirectStandardOutput = $true
    $p = [Diagnostics.Process]::Start($probe)
    $result = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    if ($p.ExitCode -or $result -notmatch '^127\.0\.0\.1 17897 (200|401)$') { throw "Unexpected proxy probe: $result" }
    Write-Host "Child proxy probe: $result. Magpie was not started."
    return
}
$null = [Diagnostics.Process]::Start((New-RelayProcess $exe))
