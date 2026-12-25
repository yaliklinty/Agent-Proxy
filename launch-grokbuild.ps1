# Wrapper: start Grok Build (grok) through the per-process proxy launcher.
# No param() block on purpose - see reagy-args.ps1. Launcher switches use the
# -Reagy prefix so they cannot collide with Grok's own flags (--model, -p, ...);
# everything else is forwarded to grok verbatim (positional prompt and a bare
# '--' included).

. (Join-Path $PSScriptRoot 'reagy-args.ps1')

$parsed = Convert-ReagyArgs -Arguments $args -ValueSwitches @{
    '-ReagyWorkingDirectory' = 'WorkingDirectory'
    '-ReagyProxyUrl'        = 'ProxyUrl'
    '-ReagyPort'            = 'Port'
    '-ReagyProxyHost'       = 'ProxyHost'
    '-ReagyConfigFile'      = 'ConfigFile'
    '-ReagyProbeUrl'        = 'ProbeUrl'
    '-ReagyProbeTimeoutSec' = 'ProbeTimeoutSec'
    '-ReagyTargetPath'      = 'TargetPath'
} -FlagSwitches @{
    '-ReagyNoAutoDetect' = 'NoAutoDetect'
    '-ReagyNoProbe'      = 'NoProbe'
    '-ReagyDryRun'       = 'DryRun'
}

$forward = $parsed.Forward
$forward['Target'] = 'GrokBuild'
$forward['TargetArgs'] = $parsed.TargetArgs

& (Join-Path $PSScriptRoot 'launch-proxy.ps1') @forward
exit $LASTEXITCODE
