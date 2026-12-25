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
$system = $forward.ContainsKey('SystemProxy')
$legacy = $forward.ContainsKey('NetDetour') -or $forward.ContainsKey('NetDetourProfile')
$scriptName = 'launch-gemini-relay.ps1'
$allowed = @('DryRun','LoginBrowser','MihomoPath')
if ($system) {
    if ($legacy -or $forward.ContainsKey('LoginBrowser') -or $forward.ContainsKey('MihomoPath')) {
        Write-Host 'ERROR: -SystemProxy cannot be combined with a relay or login browser option.'
        exit 2
    }
    $forward.Remove('SystemProxy')
    $forward.Target = 'Gemini'
    $scriptName = 'launch-proxy.ps1'
} else {
    if ($legacy) {
        $forward.Remove('NetDetour')
        $scriptName = 'setup-gemini-netdetour.ps1'
        if ($forward.ContainsKey('NetDetourProfile')) {
            if (!$forward.MihomoPath) { Write-Host 'ERROR: -NetDetourProfile requires -MihomoPath.'; exit 2 }
            $allowed += 'NetDetourProfile'
            $scriptName = 'launch-gemini-netdetour.ps1'
        }
    } elseif (!$forward.LoginBrowser) {
        $allowed += @('Restart','NoRestart','RestartTimeoutSec')
    }
    foreach ($key in $forward.Keys) {
        if ($key -notin $allowed) {
            Write-Host "ERROR: -$key is unsupported in this Gemini mode. Use -SystemProxy explicitly for Windows proxy options."
            exit 2
        }
    }
    if ($forward.Restart -and $forward.NoRestart) { Write-Host 'ERROR: Choose -Restart or -NoRestart.'; exit 2 }
}
& (Join-Path $PSScriptRoot $scriptName) @forward
exit $LASTEXITCODE
