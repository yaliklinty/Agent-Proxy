# Start Gemini for Windows through the per-process proxy launcher.
# Keep target arguments verbatim; see reagy-args.ps1 for the wrapper convention.

. (Join-Path $PSScriptRoot 'reagy-args.ps1')

$parsed = Convert-ReagyArgs -Arguments $args -ValueSwitches @{
    '-ProxyUrl'          = 'ProxyUrl'
    '-Port'              = 'Port'
    '-ProxyHost'         = 'ProxyHost'
    '-ConfigFile'        = 'ConfigFile'
    '-ProbeUrl'          = 'ProbeUrl'
    '-ProbeTimeoutSec'   = 'ProbeTimeoutSec'
    '-TargetPath'        = 'TargetPath'
    '-RestartTimeoutSec' = 'RestartTimeoutSec'
    '-MihomoPath'        = 'MihomoPath'
    '-NetDetourProfile'  = 'NetDetourProfile'
} -FlagSwitches @{
    '-NoAutoDetect'    = 'NoAutoDetect'
    '-NoProbe'         = 'NoProbe'
    '-Restart'         = 'Restart'
    '-NoRestart'       = 'NoRestart'
    '-NoChromiumProxy' = 'NoChromiumProxy'
    '-DryRun'          = 'DryRun'
    '-NetDetour'       = 'NetDetour'
    '-LoginBrowser'   = 'LoginBrowser'
    '-SystemProxy'    = 'SystemProxy'
}

$forward = $parsed.Forward
if ($parsed.TargetArgs.Count -gt 0) { $forward['TargetArgs'] = $parsed.TargetArgs }
$localEntry = $forward.ContainsKey('NetDetour') -or $forward.ContainsKey('LoginBrowser') -or
    ($forward.Count -eq 0) -or ($forward.Count -eq 1 -and $forward.ContainsKey('DryRun'))
if ($localEntry -and -not $forward.ContainsKey('SystemProxy')) {
    if (-not $forward.ContainsKey('NetDetour') -and -not $forward.ContainsKey('NetDetourProfile')) {
        & (Join-Path $PSScriptRoot 'launch-gemini-relay.ps1') @forward
        exit $LASTEXITCODE
    }
    $forward.Remove('NetDetour')
    $scriptName = if ($forward.ContainsKey('NetDetourProfile')) { 'launch-gemini-netdetour.ps1' } else { 'setup-gemini-netdetour.ps1' }
    & (Join-Path $PSScriptRoot $scriptName) @forward
    exit $LASTEXITCODE
}
$forward.Remove('SystemProxy')
$forward['Target'] = 'Gemini'

& (Join-Path $PSScriptRoot 'launch-proxy.ps1') @forward
exit $LASTEXITCODE
