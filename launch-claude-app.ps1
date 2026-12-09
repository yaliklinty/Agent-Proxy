# Wrapper: start the Claude desktop app through the per-process proxy launcher.
# No param() block on purpose - see reagy-args.ps1. Launcher switches keep their
# original names; anything else is passed to the app verbatim.
#
# Experimental GUI adapter: the app is only launched if it is installed
# (or -TargetPath is given), and whether it honours the proxy depends on its
# own network stack.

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
$forward['Target'] = 'ClaudeApp'
if ($parsed.TargetArgs.Count -gt 0) { $forward['TargetArgs'] = $parsed.TargetArgs }

& (Join-Path $PSScriptRoot 'launch-proxy.ps1') @forward
exit $LASTEXITCODE
