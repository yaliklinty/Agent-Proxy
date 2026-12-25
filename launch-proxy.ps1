<#
  Generic per-process proxy launcher for Windows PowerShell 5.1.

  Targets:
    Antigravity  - Google Antigravity desktop app (GUI)
    AgyCli       - Google Antigravity CLI (attached to the current console)
    CodexCli     - OpenAI Codex CLI (attached to the current console)
    ClaudeCode   - Claude Code CLI (attached to the current console)
    ChatGPT      - OpenAI ChatGPT desktop app (GUI)
    Gemini       - Google Gemini desktop app (GUI)
    GrokBuild    - xAI Grok Build CLI/TUI (attached to the current console)
    ClaudeApp    - Claude desktop app (experimental GUI adapter)
    GrokApp      - Grok desktop app (experimental GUI adapter)

  The launcher never changes machine/user proxy settings. Gemini uses the Windows
  system proxy. Other GUI targets receive a child-only proxy environment; CLI
  targets temporarily set and then restore the current process environment.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Antigravity', 'AgyCli', 'CodexCli', 'ClaudeCode', 'ChatGPT', 'Gemini', 'GrokBuild', 'ClaudeApp', 'GrokApp')]
    [string]$Target,

    [string]$ProxyUrl = '',
    [int]$Port = 0,
    [string]$ProxyHost = '127.0.0.1',
    [string]$ConfigFile = '',
    [switch]$NoAutoDetect,
    [switch]$NoProbe,
    [string]$ProbeUrl = 'https://www.gstatic.com/generate_204',
    [int]$ProbeTimeoutSec = 4,

    [string]$TargetPath = '',
    [string]$WorkingDirectory = '',
    [switch]$Restart,
    [switch]$NoRestart,
    [int]$RestartTimeoutSec = 10,
    [switch]$NoChromiumProxy,
    [switch]$DryRun,

    [Parameter(ValueFromRemainingArguments = $true)]
    [Alias('ExtraArgs')]
    [string[]]$TargetArgs = @()
)

$ErrorActionPreference = 'Stop'
$probeTargets = @($ProbeUrl)
if ($Target -eq 'ChatGPT' -and !$PSBoundParameters.ContainsKey('ProbeUrl')) {
    $probeTargets = @('https://chatgpt.com/robots.txt', $ProbeUrl)
}
$script:LogFile = $null

. (Join-Path $PSScriptRoot 'reagy-targets.ps1')

# Electron apps (and terminals spawned from them) export ELECTRON_RUN_AS_NODE=1.
# Antigravity.exe sees it, runs as plain Node and exits at once - the classic
# "double-click does nothing" symptom. Clear it before any child environment is built.
if (Test-Path Env:ELECTRON_RUN_AS_NODE) { Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue }

function Initialize-Log {
    if ($DryRun) { return }
    $logDir = Join-Path $env:LOCALAPPDATA 'reagy'
    try {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        $script:LogFile = Join-Path $logDir 'launcher.log'
        if (Test-Path -LiteralPath $script:LogFile -PathType Leaf) {
            $logItem = Get-Item -LiteralPath $script:LogFile -ErrorAction SilentlyContinue
            if ($logItem -and $logItem.Length -gt 1MB) {
                Move-Item -LiteralPath $script:LogFile -Destination ($script:LogFile + '.old') -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
        $script:LogFile = $null
    }
}

function Write-Log {
    param([string]$Message)
    if (!(Test-IsGuiTarget)) {
        $Message = $Message -replace '(?<![\w-])-(ProxyUrl|TargetPath|NoProbe|Port)\b','-Reagy$1'
    }
    if ($DryRun -or (Test-IsGuiTarget)) { Write-Host $Message }
    else { [Console]::Error.WriteLine($Message) }
    if ($script:LogFile) {
        try {
            $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Target, $Message
            Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8
        } catch { }
    }
}

. "$PSScriptRoot\agent-settings.ps1"
. "$PSScriptRoot\proxy-resolver.ps1"
. "$PSScriptRoot\process-manager.ps1"
. "$PSScriptRoot\gui-launcher.ps1"

function Quote-WindowsArgument {
    param([string]$Argument)
    if ($null -eq $Argument) { return '""' }
    if ($Argument.Length -eq 0) { return '""' }
    if ($Argument -notmatch '[\s"]') { return $Argument }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $slashes = 0
    foreach ($ch in $Argument.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') {
            [void]$sb.Append(('\' * ($slashes * 2 + 1)))
            [void]$sb.Append('"')
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) {
            [void]$sb.Append(('\' * $slashes))
            $slashes = 0
        }
        [void]$sb.Append($ch)
    }
    if ($slashes -gt 0) { [void]$sb.Append(('\' * ($slashes * 2))) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Resolve-Target {
    if ($TargetPath) {
        $path = $TargetPath
        if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path (Get-Location) $path }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "TargetPath not found: $path" }
        return @{ Path = (Resolve-Path -LiteralPath $path).Path; Kind = $(if (Test-IsGuiTarget) { 'Gui' } else { 'Cli' }) }
    }

    $path = if (Test-IsGuiTarget) { Find-GuiExecutable -TargetName $Target } else { Find-CliExecutable -TargetName $Target }
    if (-not $path) {
        if ($Target -eq 'Antigravity') { throw 'Antigravity.exe not found. Install the desktop app or pass -TargetPath.' }
        if ($Target -eq 'AgyCli') { throw 'Antigravity CLI (agy.exe) was not found on PATH. Install it or pass -TargetPath.' }
        if ($Target -eq 'ChatGPT') { throw 'ChatGPT desktop app was not found. Install ChatGPT (Microsoft Store / OpenAI.Codex) or pass -TargetPath.' }
        if ($Target -eq 'Gemini') { throw 'Gemini for Windows was not found. Install the desktop app or pass -TargetPath.' }
        if ($Target -eq 'ClaudeApp') { throw 'Claude desktop app was not found. This adapter is experimental; install Claude or pass -TargetPath.' }
        if ($Target -eq 'GrokApp') { throw 'Grok desktop app was not found. This adapter is experimental; install Grok or pass -TargetPath.' }
        if ($Target -eq 'GrokBuild') { throw 'Grok Build (grok.exe) was not found on PATH. Install Grok Build or pass -TargetPath.' }
        throw "$Target executable was not found on PATH. Install it first or pass -TargetPath."
    }
    $isGui = Test-IsGuiTarget
    $launchPath = if ($isGui) { Get-GuiLaunchExecutable -TargetName $Target -ExecutablePath $path } else { $path }
    return @{ Path = $path; LaunchPath = $launchPath; Kind = $(if ($isGui) { 'Gui' } else { 'Cli' }) }
}

function Test-IsGuiTarget {
    return (Test-ReagyGuiTarget $Target)
}

function Test-UsesChromiumProxySwitch {
    return ((Test-IsGuiTarget) -and $Target -ne 'Gemini' -and -not $NoChromiumProxy)
}

function Test-GuiProxyMatches {
    param([hashtable]$Tree, [hashtable]$Proxy)
    if ($Target -eq 'Gemini') { return $true }
    if (-not (Test-UsesChromiumProxySwitch)) { return $false }
    $expectedPattern = '(?:^|\s)"?' + [regex]::Escape('--proxy-server=' + $Proxy.SafeUrl) + '(?:"|\s|$)'
    return (@($Tree.Main | Where-Object { $_.CommandLine -match $expectedPattern }).Count -gt 0)
}

function Get-ChatGPTLaunchConflict {
    param([hashtable]$Tree, [hashtable]$Proxy, [hashtable]$TargetInfo)
    if ($Target -ne 'ChatGPT') { return }
    $roots = @($Tree.Main | Where-Object {
        $_.CommandLine -and $_.CommandLine -notmatch '(?:^|\s)"?--(?:type=|open-skydive\b)'
    })
    $matching = @($roots | Where-Object {
        Test-GuiProxyMatches -Tree @{ Main = @($_) } -Proxy $Proxy
    })
    if ($matching.Count -gt 0 -and $matching.Count -lt $roots.Count) {
        return 'Mixed ChatGPT instances detected.'
    }
    if ((Test-ChatGPTPackageAlias $targetInfo) -and
        @($matching | Where-Object { $_.CommandLine -match '^\s*"?[^"]*\\chatgpt-desktop\.exe"?(?:\s|$)' }).Count) {
        return 'Legacy ChatGPT proxy session detected. Fully quit ChatGPT once to switch launch modes.'
    }
}

function New-ChildEnvironment {
    param([hashtable]$Proxy)
    if ($Target -eq 'Gemini') { return @{} }
    $proxyValue = $Proxy.Uri.AbsoluteUri.TrimEnd('/')
    $envMap = @{}
    $envMap['HTTP_PROXY'] = $proxyValue
    $envMap['HTTPS_PROXY'] = $proxyValue
    $envMap['ALL_PROXY'] = $proxyValue
    $envMap['http_proxy'] = $proxyValue
    $envMap['https_proxy'] = $proxyValue
    $envMap['all_proxy'] = $proxyValue
    $envMap['NO_PROXY'] = $Proxy.NoProxy
    $envMap['no_proxy'] = $Proxy.NoProxy
    $envMap['NODE_USE_ENV_PROXY'] = '1'
    $envMap['WS_PROXY'] = $proxyValue
    $envMap['WSS_PROXY'] = $proxyValue
    $envMap['ws_proxy'] = $proxyValue
    $envMap['wss_proxy'] = $proxyValue
    if (Test-IsGuiTarget) { $envMap['ELECTRON_GET_USE_PROXY'] = 'true' }
    return $envMap
}

function Show-DryRun {
    param(
        [hashtable]$TargetInfo,
        [hashtable]$Proxy,
        [hashtable]$EnvironmentMap
    )
    $argList = @()
    if (Test-UsesChromiumProxySwitch) { $argList += ("--proxy-server={0}" -f $Proxy.SafeUrl) }
    foreach ($arg in $TargetArgs) { $argList += [string]$arg }
    $displayArgs = ($argList | ForEach-Object {
        Quote-WindowsArgument ($_ -replace [regex]::Escape($Proxy.Uri.AbsoluteUri), $Proxy.SafeUrl)
    }) -join ' '

    Write-Host "[dry-run] target   = $Target ($($TargetInfo.Kind))"
    Write-Host "[dry-run] path     = $($TargetInfo.Path)"
    if ($TargetInfo.LaunchPath -and ($TargetInfo.LaunchPath -ine $TargetInfo.Path)) {
        Write-Host "[dry-run] launch   = $($TargetInfo.LaunchPath)"
        if (Test-ChatGPTPackageAlias $TargetInfo) {
            Write-Host "[dry-run] argv0    = $($TargetInfo.Path)"
        }
    }
    Write-Host "[dry-run] proxy    = $($Proxy.SafeUrl) [$($Proxy.Source)]"
    Write-Host "[dry-run] no_proxy = $($Proxy.NoProxy)"
    Write-Host "[dry-run] workdir  = $(if ($TargetInfo.Kind -eq 'Gui') { Split-Path -Parent $TargetInfo.Path } else { (Get-Location).Path })"
    Write-Host "[dry-run] args     = $displayArgs"
    Write-Host "[dry-run] env keys = $(($EnvironmentMap.Keys | Sort-Object) -join ', ')"

    if ($TargetInfo.Kind -eq 'Gui') {
        $tree = Get-TargetProcessTree $TargetInfo.Path
        Write-Host "[dry-run] running  = $($tree.Main.Count) matching process(es)"
        Write-Host "[dry-run] tree     = $($tree.Processes.Count) process(es) including children"
        if ($tree.Main.Count -gt 0) {
            $sameProxyRunning = Test-GuiProxyMatches -Tree $tree -Proxy $Proxy
            if ($Restart) {
                Write-Host '[dry-run] restart  = would close only this target process tree'
            } elseif (($conflict = Get-ChatGPTLaunchConflict $tree $Proxy $TargetInfo)) {
                Write-Host "[dry-run] blocked  = $conflict"
            } elseif ($sameProxyRunning) {
                Write-Host '[dry-run] handoff  = would hand off to existing matching-proxy instance'
            } elseif (-not $NoRestart) {
                if ($settings.restartPolicy -eq 'ask') { Write-Host '[dry-run] restart  = would ask before restarting' }
                else { Write-Host '[dry-run] restart  = would close existing non-matching instance tree and relaunch with proxy' }
            } else {
                Write-Host '[dry-run] blocked  = would exit 4 because -NoRestart was specified'
            }
        }
    }
}

Initialize-Log
$stage = 'proxy'
try {
    if ($ProxyUrl -and $Port -gt 0) {
        $stage = 'usage'
        throw 'Use either -ProxyUrl or -Port, not both.'
    }
    if ($Port -lt 0 -or $Port -gt 65535) {
        $stage = 'usage'
        throw "Invalid port: $Port"
    }
    if ($WorkingDirectory) {
        $stage = 'usage'
        if ((Test-IsGuiTarget) -or !(Test-Path -LiteralPath $WorkingDirectory -PathType Container)) { throw 'Invalid CLI working directory.' }
        Set-Location -LiteralPath $WorkingDirectory
        $stage = 'proxy'
    }
    $settings = Get-AgentSettings
    if ($settings.restartPolicy -eq 'never' -and (Test-IsGuiTarget) -and !$Restart) { $NoRestart = $true }
    $proxy = Resolve-Proxy
    $proxy['SafeUrl'] = Get-SafeProxyUrl $proxy.Uri
    Write-Log "Using proxy $($proxy.SafeUrl) [$($proxy.Source)]"

    $stage = 'target'
    if ($Restart -and $NoRestart) { $stage = 'usage'; throw 'Use either -Restart or -NoRestart, not both.' }
    if ($Restart -and -not (Test-IsGuiTarget)) { $stage = 'usage'; throw '-Restart is only valid for GUI targets.' }
    if ($NoRestart -and -not (Test-IsGuiTarget)) { $stage = 'usage'; throw '-NoRestart is only valid for GUI targets.' }
    $targetInfo = Resolve-Target
    $pendingRestart = $false
    if ((Test-IsGuiTarget) -and [IO.Path]::GetExtension($targetInfo.Path) -ine '.exe') { throw 'GUI targets must be an .exe.' }

    if (Test-IsGuiTarget) {
        $tree = Get-TargetProcessTree $targetInfo.Path
        if ($tree.Main.Count -gt 0) {
            $sameProxyRunning = Test-GuiProxyMatches -Tree $tree -Proxy $proxy

            if (-not $DryRun) {
                if ($Restart) {
                    Write-Log "$Target is already running; -Restart requested, restarting its process tree with $($proxy.SafeUrl)."
                    $pendingRestart = $true
                } elseif ($Target -eq 'Gemini') {
                    Write-Log 'Gemini is already running; handing off to its existing instance.'
                } elseif (($conflict = Get-ChatGPTLaunchConflict $tree $proxy $targetInfo)) {
                    Write-Log "$conflict Quit ChatGPT or use -Restart after saving work."
                    exit 4
                } elseif ($sameProxyRunning) {
                    Write-Log "$Target is already running with proxy $($proxy.SafeUrl); handing off to existing instance."
                } else {
                    $existingProxy = ''
                    foreach ($m in $tree.Main) {
                        if ($m.CommandLine -match '(?:^|\s)"?--proxy-server=([^\s"]+)"?') {
                            try { $existingProxy = Get-SafeProxyUrl (ConvertTo-ProxyUri $Matches[1]) } catch { $existingProxy = '[redacted]' }
                            break
                        }
                    }
                    if ($NoRestart) {
                        if ($existingProxy) {
                            Write-Log "$Target is already running with a different proxy ($existingProxy). Quit it fully or re-run without -NoRestart."
                        } else {
                            Write-Log "$Target is already running without --proxy-server. Quit it fully or re-run without -NoRestart."
                        }
                        exit 4
                    }
                    if ($existingProxy) {
                        Write-Log "$Target is already running with a different proxy ($existingProxy); restarting its process tree with $($proxy.SafeUrl)."
                    } else {
                        Write-Log "$Target is already running without --proxy-server; restarting its process tree with $($proxy.SafeUrl)."
                    }
                    $pendingRestart = $true
                }
            }
        }
    }

    if ($pendingRestart -and !$Restart -and $settings.restartPolicy -eq 'ask') {
        Add-Type -AssemblyName System.Windows.Forms
        $answer = [Windows.Forms.MessageBox]::Show("Restart $Target and its child processes with the selected proxy? Save your work before continuing.",'Agent-Proxy','YesNo','Warning','Button2')
        if ($answer -ne 'Yes') { exit 4 }
    }
    $environmentMap = New-ChildEnvironment $proxy
    if ($Target -ne 'Gemini' -and !$DryRun) {
        $stage = 'gateway'
        . "$PSScriptRoot\gateway-manager.ps1"
        Initialize-ModelGateway 3>&1 6>&1 | ForEach-Object { Write-Log "$_" }
    }
    if ($DryRun) {
        Show-DryRun -TargetInfo $targetInfo -Proxy $proxy -EnvironmentMap $environmentMap
        exit 0
    }

    $stage = 'launch'
    if ($TargetInfo.Kind -eq 'Gui') {
        if ($pendingRestart) {
            Initialize-DetachedLauncher
            $current = Get-TargetProcessTree $targetInfo.Path
            if (@($current.Main | Where-Object { $_.Id -notin $tree.Ids }).Count) {
                Write-Log 'The running instance changed during preflight. Retry after saving work.'
                exit 4
            }
            Stop-TargetTree -ExecutablePath $targetInfo.Path -TimeoutSec $RestartTimeoutSec
        }
        Start-GuiTarget -TargetInfo $targetInfo -Proxy $proxy -EnvironmentMap $environmentMap
        exit 0
    }

    . "$PSScriptRoot\cli-launcher.ps1"
    Start-CliTarget
} catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    switch ($stage) {
        'usage' { exit 2 }
        'target' { exit 2 }
        'gateway' { exit 5 }
        'launch' { exit 5 }
        default { exit 3 }
    }
}
