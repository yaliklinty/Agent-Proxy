# Wrapper: start Antigravity through the per-process proxy launcher.
# No param() block on purpose - see reagy-args.ps1. Launcher switches keep their
# original names; anything else is passed to Antigravity verbatim (positional args
# and a bare '--' included).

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
} -FlagSwitches @{
    '-NoAutoDetect'    = 'NoAutoDetect'
    '-NoProbe'         = 'NoProbe'
    '-Restart'         = 'Restart'
    '-NoRestart'       = 'NoRestart'
    '-NoChromiumProxy' = 'NoChromiumProxy'
    '-DryRun'          = 'DryRun'
}

$forward = $parsed.Forward
$forward['Target'] = 'Antigravity'
if ($parsed.TargetArgs.Count -gt 0) { $forward['TargetArgs'] = $parsed.TargetArgs }

& (Join-Path $PSScriptRoot 'launch-proxy.ps1') @forward
exit $LASTEXITCODE
