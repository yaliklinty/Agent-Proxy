# The portable package keeps scripts in runtime and user settings beside the EXEs.
$AgentRoot = if ((Split-Path $PSScriptRoot -Leaf) -eq 'runtime' -and
    (Test-Path -LiteralPath "$PSScriptRoot\..\Agent-Proxy.exe" -PathType Leaf)) {
    Split-Path $PSScriptRoot -Parent
} else { $PSScriptRoot }

function Get-AgentSettings([string]$Path = "$AgentRoot\settings.json") {
    if (!(Test-Path -LiteralPath $Path)) {
        return [pscustomobject]@{primary=7897; backup=12450; usePair=$false; restartPolicy='auto'}
    }
    try { $value = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop }
    catch { throw 'Invalid settings.json. Check the file or restore defaults in Agent-Proxy.' }
    Assert-AgentSettings $value
    return $value
}

function Assert-AgentSettings($Value) {
    if ($Value -isnot [pscustomobject] -or $Value -is [array] -or
        $Value.usePair -isnot [bool] -or $Value.restartPolicy -isnot [string] -or
        $Value.restartPolicy -notin @('auto','ask','never')) { throw 'Invalid proxy or restart policy.' }
    foreach ($port in $Value.primary,$Value.backup) {
        if (($port -isnot [int] -and $port -isnot [long]) -or $port -lt 1 -or $port -gt 65535 -or $port -eq 17897) {
            throw 'Use local ports 1-65535, excluding relay port 17897.'
        }
    }
    if ($Value.primary -eq $Value.backup) { throw 'Primary and backup ports must differ.' }
}

function Save-AgentSettings($Value,[string]$Path = "$AgentRoot\settings.json") {
    Assert-AgentSettings $Value
    $tmp = $Path + '.' + [guid]::NewGuid() + '.tmp'
    try {
        $json = $Value | Select-Object primary,backup,usePair,restartPolicy | ConvertTo-Json
        [IO.File]::WriteAllText($tmp,$json,[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp,$Path,($Path + '.bak')) }
        else { [IO.File]::Move($tmp,$Path) }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}

function Get-RelayConfigText($Settings) {
    Assert-AgentSettings $Settings
    # Substitute both ports in one pass so swapped values also work.
    $template = [IO.File]::ReadAllText("$PSScriptRoot\gemini-relay.yaml")
    [regex]::Replace($template,'(?m)^    port: (7897|12450)(?=\r?$)',{
        param($match)
        if ($match.Groups[1].Value -eq '7897') { return "    port: $($Settings.primary)" }
        return "    port: $($Settings.backup)"
    })
}

function Test-GeminiRules($Config) {
    $rules = @($Config.proxies | Where-Object {
        $_.socks5ProxyEndpoint -eq '127.0.0.1:17897' -and $_.enabled -ne $false
    })
    foreach ($app in 'Gemini.exe','GeminiConnector.exe','GeminiAppLauncher.exe','GeminiCrashpadHandler.exe') {
        $protocols = @($rules | Where-Object { $app -in $_.appNames } | ForEach-Object { $_.supportedProtocols })
        if ('TCP' -notin $protocols -or 'UDP' -notin $protocols) { return $false }
    }
    return $true
}
