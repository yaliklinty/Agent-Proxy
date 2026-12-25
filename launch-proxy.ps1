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
    Write-Host $Message
    if ($script:LogFile) {
        try {
            $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Target, $Message
            Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8
        } catch { }
    }
}

function Get-OpenTcpPorts {
    param(
        [string]$HostName,
        [int[]]$Ports,
        [int]$TimeoutMs = 300
    )
    if (-not $Ports -or $Ports.Count -eq 0) { return @() }

    $pending = New-Object System.Collections.Generic.List[hashtable]
    foreach ($portNumber in $Ports) {
        $client = $null
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $iar = $client.BeginConnect($HostName, $portNumber, $null, $null)
            $pending.Add(@{ Port = $portNumber; Client = $client; AsyncResult = $iar })
        } catch {
            if ($client) { try { $client.Close() } catch { } }
        }
    }

    $openPorts = New-Object System.Collections.Generic.List[int]
    try {
        if ($pending.Count -eq 1) {
            [void]$pending[0].AsyncResult.AsyncWaitHandle.WaitOne($TimeoutMs)
        } else {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
                $allDone = $true
                foreach ($item in $pending) {
                    if (-not $item.AsyncResult.IsCompleted) {
                        $allDone = $false
                        break
                    }
                }
                if ($allDone) { break }
                Start-Sleep -Milliseconds 15
            }
        }

        foreach ($item in $pending) {
            try {
                if ($item.AsyncResult.IsCompleted) {
                    $item.Client.EndConnect($item.AsyncResult)
                    $openPorts.Add([int]$item.Port)
                }
            } catch { }
        }
    } finally {
        foreach ($item in $pending) {
            try { $item.Client.Close() } catch { }
        }
    }
    return ,$openPorts.ToArray()
}

function Test-TcpPort {
    param(
        [string]$HostName,
        [int]$PortNumber,
        [int]$TimeoutMs = 500
    )
    return ((Get-OpenTcpPorts -HostName $HostName -Ports @($PortNumber) -TimeoutMs $TimeoutMs).Count -gt 0)
}

function ConvertTo-ProxyUri {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $v = $Value.Trim()
    if ($v -match '^\d+$') {
        $v = 'http://{0}:{1}' -f $ProxyHost, $v
    } elseif ($v -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        $v = 'http://' + $v
    }

    $uri = New-Object System.Uri($v, [System.UriKind]::Absolute)
    if ($uri.Scheme -notin @('http', 'https')) {
        throw "Only HTTP/HTTPS proxy URLs are supported. Use the proxy client's HTTP or mixed port. Got: $($uri.Scheme)"
    }
    if ($uri.Port -lt 1 -or $uri.Port -gt 65535) { throw "Invalid proxy port: $($uri.Port)" }
    if (($uri.AbsolutePath -and $uri.AbsolutePath -ne '/') -or $uri.Query -or $uri.Fragment) {
        throw 'Proxy URL must not contain a path, query, or fragment.'
    }
    return $uri
}

function Get-SafeProxyUrl {
    param([uri]$Uri)
    $builder = New-Object System.UriBuilder($Uri)
    $builder.UserName = ''
    $builder.Password = ''
    return $builder.Uri.AbsoluteUri.TrimEnd('/')
}

function Test-HttpProxy {
    param(
        [uri]$Uri,
        [string]$ProbeUrl,
        [int]$TimeoutSec = 8
    )
    if (-not (Test-TcpPort $Uri.Host $Uri.Port 700)) { return $false }
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $curl) { throw 'curl.exe was not found. Windows 10/11 normally includes it.' }

    $config = 'proxy = "{0}"' -f $Uri.AbsoluteUri.Replace('\', '\\').Replace('"', '\"')
    $oldOutputEncoding = $OutputEncoding
    $oldErrorAction = $ErrorActionPreference
    try {
        $OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $ErrorActionPreference = 'Continue'
        $timeout = [Math]::Max(2, [Math]::Min($TimeoutSec, 30))
        $output = $config | & $curl.Source `
            --config - `
            --noproxy "__reagy_no_bypass__" `
            --connect-timeout $timeout `
            --max-time $timeout `
            --silent --show-error `
            --output NUL `
            --write-out '%{http_code}' `
            $ProbeUrl 2>&1
        $exitCode = $LASTEXITCODE
        $text = ($output | Out-String).Trim()
        if ($exitCode -ne 0) { return $false }
        return ($text -match '^(2\d\d|3\d\d)$')
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $oldErrorAction
        $OutputEncoding = $oldOutputEncoding
    }
}

function ConvertTo-NormalizedNoProxyItem {
    param([string]$Item)
    if (-not $Item) { return $null }
    $v = $Item.Trim()
    if (-not $v -or $v -ieq '<local>') { return $null }
    if ($v -eq '127.*') { return '127.0.0.0/8' }
    if ($v -eq '10.*') { return '10.0.0.0/8' }
    if ($v -eq '192.168.*') { return '192.168.0.0/16' }
    if ($v -eq '169.254.*') { return '169.254.0.0/16' }
    if ($v -match '^172\.(1[6-9]|2\d|3[01])\.\*$') { return ('172.{0}.0.0/16' -f $Matches[1]) }
    if ($v -match '^\*\.(.+)$') { return ('.' + $Matches[1]) }
    return $v
}

function Merge-NoProxy {
    param([string]$SystemOverride = '')
    $items = New-Object System.Collections.Generic.List[string]
    foreach ($key in @('NO_PROXY', 'no_proxy')) {
        $value = [Environment]::GetEnvironmentVariable($key, 'Process')
        if ($value) {
            foreach ($item in ($value -split '[,;\s]+')) {
                $norm = ConvertTo-NormalizedNoProxyItem $item
                if ($norm -and -not $items.Contains($norm)) { $items.Add($norm) }
            }
        }
    }
    if ($SystemOverride) {
        foreach ($item in ($SystemOverride -split '[,;\s]+')) {
            $norm = ConvertTo-NormalizedNoProxyItem $item
            if ($norm -and -not $items.Contains($norm)) { $items.Add($norm) }
        }
    }
    foreach ($item in @('localhost', '127.0.0.1', '::1', '127.0.0.0/8', '.local')) {
        if (-not $items.Contains($item)) { $items.Add($item) }
    }
    if ($items.Contains('*')) { return '*' }
    return ($items -join ',')
}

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

function Get-ConfiguredProxy {
    $candidates = @()
    if ($ConfigFile) {
        if (-not [IO.Path]::IsPathRooted($ConfigFile)) {
            $ConfigFile = Join-Path $PSScriptRoot $ConfigFile
        }
        if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
            throw "Config file not found: $ConfigFile"
        }
        $candidates += $ConfigFile
    } else {
        $candidates += (Join-Path $PSScriptRoot 'proxy-url.txt')
        $candidates += (Join-Path $PSScriptRoot 'proxy-port.txt')
    }

    foreach ($file in $candidates) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
        $line = Get-Content -LiteralPath $file -ErrorAction Stop |
            Where-Object { $_.Trim() -and $_.Trim() -notmatch '^#' } |
            Select-Object -First 1
        if ($line) { return ConvertTo-ProxyUri $line }
        if ($ConfigFile) { throw "Config file has no proxy URL: $file" }
    }
    return $null
}

function Get-SystemProxy {
    param([switch]$IncludeDisabled, [switch]$ForHttps)
    $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $reg = Get-ItemProperty -LiteralPath $regPath -ErrorAction SilentlyContinue
    if (-not $reg -or -not $reg.ProxyServer) { return $null }
    if (-not $IncludeDisabled -and $reg.ProxyEnable -ne 1) { return $null }
    if ($ForHttps -and $reg.AutoConfigURL) { return $null }
    $server = [string]$reg.ProxyServer
    if ($server -match '=') {
        $schemePattern = if ($ForHttps) { '^https=' } else { '^https?=' }
        $server = ($server -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match $schemePattern } | Select-Object -First 1) -replace '^https?=', ''
    }
    try {
        $uri = ConvertTo-ProxyUri $server
        if (-not $uri) { return $null }
        return @{ Uri = $uri; NoProxy = [string]$reg.ProxyOverride; Enabled = ($reg.ProxyEnable -eq 1) }
    } catch {
        return $null
    }
}

function Test-ProxyCandidate {
    param([uri]$Uri)
    if ($NoProbe) { return (Test-TcpPort $Uri.Host $Uri.Port 700) }
    foreach ($url in $probeTargets) {
        if (Test-HttpProxy -Uri $Uri -ProbeUrl $url -TimeoutSec $ProbeTimeoutSec) { return $true }
    }
    return $false
}

function Get-ProxyFailureHint {
    param([uri]$Uri)
    if (Test-TcpPort $Uri.Host $Uri.Port 700) {
        return ' - the TCP port is listening but the HTTP probe failed; check the proxy node/rules, or pass -NoProbe to skip verification.'
    }
    return ' - the TCP port is not reachable; is the proxy client running?'
}

function Resolve-GeminiProxy {
    $system = Get-SystemProxy -ForHttps
    if (-not $system) {
        throw 'Gemini desktop rejects per-process Chromium proxy switches. This launcher requires an existing Windows system proxy for HTTPS.'
    }
    $requested = if ($ProxyUrl) { ConvertTo-ProxyUri $ProxyUrl }
        elseif ($Port -gt 0) { ConvertTo-ProxyUri ('{0}:{1}' -f $ProxyHost, $Port) }
        elseif ($ConfigFile) { Get-ConfiguredProxy }
    if ($NoAutoDetect -and -not $requested) {
        throw 'No proxy was specified and auto-detection is disabled. For Gemini, specify an endpoint matching the Windows system proxy.'
    }
    if ($requested -and $requested -ne $system.Uri) {
        throw "Gemini uses the Windows system proxy ($(Get-SafeProxyUrl $system.Uri)). Set the requested endpoint in your system proxy settings."
    }
    if (-not (Test-ProxyCandidate $system.Uri)) {
        throw "Windows system proxy is not usable: $(Get-SafeProxyUrl $system.Uri)$(Get-ProxyFailureHint $system.Uri)"
    }
    return @{ Uri = $system.Uri; Source = 'system-proxy'; NoProxy = $system.NoProxy }
}

function Resolve-Proxy {
    if ($ProxyUrl -and $Port -gt 0) { throw 'Use either -ProxyUrl or -Port, not both.' }
    if ($Port -lt 0 -or $Port -gt 65535) { throw "Invalid port: $Port" }
    if ($Target -eq 'Gemini') { return (Resolve-GeminiProxy) }

    if ($ProxyUrl) {
        $uri = ConvertTo-ProxyUri $ProxyUrl
        if (-not (Test-ProxyCandidate $uri)) { throw "Proxy is not usable: $(Get-SafeProxyUrl $uri)$(Get-ProxyFailureHint $uri)" }
        return @{ Uri = $uri; Source = 'argument'; NoProxy = (Merge-NoProxy) }
    }

    if ($Port -gt 0) {
        $uri = ConvertTo-ProxyUri ('{0}:{1}' -f $ProxyHost, $Port)
        if (-not (Test-ProxyCandidate $uri)) { throw "Proxy is not usable: $(Get-SafeProxyUrl $uri)$(Get-ProxyFailureHint $uri)" }
        return @{ Uri = $uri; Source = 'argument'; NoProxy = (Merge-NoProxy) }
    }

    $configured = Get-ConfiguredProxy
    if ($configured) {
        if (-not (Test-ProxyCandidate $configured)) {
            throw "Configured proxy is not usable: $(Get-SafeProxyUrl $configured)$(Get-ProxyFailureHint $configured)"
        }
        return @{ Uri = $configured; Source = 'config-file'; NoProxy = (Merge-NoProxy) }
    }

    if ($NoAutoDetect) { throw 'No proxy was specified and auto-detection is disabled.' }

    $probedEndpoints = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $openButFailed = New-Object System.Collections.Generic.List[string]

    foreach ($name in @('HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy')) {
        $value = [Environment]::GetEnvironmentVariable($name, 'Process')
        if (-not $value) { continue }
        try {
            $uri = ConvertTo-ProxyUri $value
            $epKey = '{0}:{1}' -f $uri.Host, $uri.Port
            if (-not $probedEndpoints.Add($epKey)) { continue }
            if (Test-ProxyCandidate $uri) {
                return @{ Uri = $uri; Source = "environment:$name"; NoProxy = (Merge-NoProxy) }
            }
            if (Test-TcpPort $uri.Host $uri.Port 300) {
                if (-not $openButFailed.Contains($epKey)) { $openButFailed.Add($epKey) }
            }
        } catch { }
    }

    $system = Get-SystemProxy
    if ($system) {
        $epKey = '{0}:{1}' -f $system.Uri.Host, $system.Uri.Port
        if ($probedEndpoints.Add($epKey)) {
            if (Test-ProxyCandidate $system.Uri) {
                return @{ Uri = $system.Uri; Source = 'system-proxy'; NoProxy = (Merge-NoProxy $system.NoProxy) }
            }
            if (Test-TcpPort $system.Uri.Host $system.Uri.Port 300) {
                if (-not $openButFailed.Contains($epKey)) { $openButFailed.Add($epKey) }
            }
        }
    }

    Write-Log 'Auto-detecting a local HTTP proxy (probing common ports)...'
    $candidatePorts = New-Object System.Collections.Generic.List[int]
    foreach ($p in @(7897, 7890, 7891, 2080, 8889, 8118, 20171, 7892, 12450, 8080, 3128, 8888)) {
        [void]$candidatePorts.Add($p)
    }
    # If Windows system proxy is turned off, still remember its last ProxyServer port as a fallback candidate.
    $disabledSystem = Get-SystemProxy -IncludeDisabled
    if ($disabledSystem -and ($disabledSystem.Uri.Host -ieq $ProxyHost) -and -not $candidatePorts.Contains($disabledSystem.Uri.Port)) {
        [void]$candidatePorts.Add($disabledSystem.Uri.Port)
    }
    $remainingPorts = @($candidatePorts | Where-Object { -not $probedEndpoints.Contains(('{0}:{1}' -f $ProxyHost, $_)) })
    $openPorts = Get-OpenTcpPorts -HostName $ProxyHost -Ports $remainingPorts -TimeoutMs 300
    foreach ($candidatePort in $openPorts) {
        $uri = ConvertTo-ProxyUri ('{0}:{1}' -f $ProxyHost, $candidatePort)
        $epKey = '{0}:{1}' -f $uri.Host, $uri.Port
        [void]$probedEndpoints.Add($epKey)
        if (Test-ProxyCandidate $uri) {
            return @{ Uri = $uri; Source = 'auto-port'; NoProxy = (Merge-NoProxy) }
        }
        if (-not $openButFailed.Contains([string]$candidatePort)) { $openButFailed.Add([string]$candidatePort) }
    }
    if ($openButFailed.Count -gt 0) {
        throw ("No usable HTTP proxy found. Port(s) {0} are listening but failed the HTTP probe ({1}). Check proxy routing, DNS and timeouts." -f ($openButFailed -join ', '), ($probeTargets -join ', '))
    }
    throw 'No usable HTTP proxy found. Start the proxy client or pass -ProxyUrl http://127.0.0.1:7897.'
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

function Get-ProcessParentMap {
    # System.Diagnostics.Process has no ParentProcessId (not on Windows PowerShell
    # 5.1, not on .NET 10), so a Process-based tree walk silently sees zero children
    # and -Restart leaves child processes such as language_server.exe running.
    # Win32_Process is the only reliable parent source on both runtimes.
    $map = @{}
    try {
        foreach ($cim in Get-CimInstance -ClassName Win32_Process -Property ProcessId, ParentProcessId, CommandLine -ErrorAction Stop) {
            $map[[int]$cim.ProcessId] = @{
                ParentProcessId = [int]$cim.ParentProcessId
                CommandLine     = [string]$cim.CommandLine
            }
        }
    } catch { }
    return $map
}

function Get-TargetProcessTree {
    param([string]$ExecutablePath)
    $targetPath = [IO.Path]::GetFullPath($ExecutablePath)
    $geminiBuildPattern = if ($Target -eq 'Gemini') { Get-GeminiBuildPathPattern $targetPath }
    $procInfoMap = Get-ProcessParentMap
    $all = @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $path = $null
        try { $path = $_.Path } catch { }
        $id = [int]$_.Id
        $info = if ($procInfoMap.ContainsKey($id)) { $procInfoMap[$id] } else { $null }
        [pscustomobject]@{
            Id = $id
            ParentProcessId = $(if ($info) { $info.ParentProcessId } else { 0 })
            CommandLine = $(if ($info) { $info.CommandLine } else { '' })
            Path = $path
            ProcessName = $_.ProcessName
            Ref = $_
        }
    })

    $main = @($all | Where-Object {
        $_.Path -and ([IO.Path]::GetFullPath($_.Path) -ieq $targetPath -or
            ($geminiBuildPattern -and $_.Path -match $geminiBuildPattern))
    })
    if ($main.Count -eq 0) { return @{ Main = @(); Processes = @(); Ids = @() } }

    $ids = New-Object 'System.Collections.Generic.HashSet[int]'
    $queue = New-Object 'System.Collections.Generic.Queue[int]'
    foreach ($process in $main) { [void]$ids.Add($process.Id); $queue.Enqueue($process.Id) }
    while ($queue.Count -gt 0) {
        $parentId = $queue.Dequeue()
        foreach ($child in ($all | Where-Object { $_.ParentProcessId -eq $parentId })) {
            if ($ids.Add($child.Id)) { $queue.Enqueue($child.Id) }
        }
    }
    $processes = @($all | Where-Object { $ids.Contains($_.Id) })
    return @{ Main = $main; Processes = $processes; Ids = @($ids) }
}

function Stop-TargetTree {
    param(
        [string]$ExecutablePath,
        [int]$TimeoutSec = 10
    )
    $tree = Get-TargetProcessTree $ExecutablePath
    if ($tree.Main.Count -eq 0) { return }

    $initial = @()
    foreach ($process in $tree.Processes) {
        $startTime = $null
        try { $startTime = $process.Ref.StartTime } catch { }
        $initial += @{ Id = $process.Id; StartTime = $startTime }
    }

    Write-Log "Restart requested: closing $($tree.Main.Count) $Target process(es) and $($tree.Processes.Count) process(es) in their tree."
    foreach ($process in $tree.Main) {
        try {
            if ($process.Ref.MainWindowHandle -ne 0) { [void]$process.Ref.CloseMainWindow() }
        } catch { }
    }

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        Start-Sleep -Milliseconds 250
        $tree = Get-TargetProcessTree $ExecutablePath
    } while ($tree.Main.Count -gt 0 -and (Get-Date) -lt $deadline)

    $remaining = New-Object System.Collections.Generic.List[int]
    foreach ($id in $tree.Ids) {
        if (-not $remaining.Contains($id)) { $remaining.Add($id) }
    }
    if ($remaining.Count -eq 0) {
        Start-Sleep -Milliseconds 400
    }
    foreach ($entry in $initial) {
        if ($remaining.Contains($entry.Id)) { continue }
        $proc = Get-Process -Id $entry.Id -ErrorAction SilentlyContinue
        if (-not $proc) { continue }
        $sameStart = $true
        if ($null -ne $entry.StartTime) {
            try { $sameStart = ($proc.StartTime -eq $entry.StartTime) } catch { $sameStart = $false }
        }
        if ($sameStart) { $remaining.Add($entry.Id) }
    }

    if ($remaining.Count -gt 0) {
        Write-Log 'Graceful close timed out; forcing only the remaining target process tree to stop.'
        foreach ($pidToStop in $remaining) {
            try { Stop-Process -Id $pidToStop -Force -ErrorAction Stop } catch { }
        }
        Start-Sleep -Seconds 2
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

function Initialize-DetachedLauncher {
    if ('ReagyNativeLauncher' -as [type]) { return }
    $code = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class ReagyNativeLauncher
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct STARTUPINFO
    {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX;
        public int dwY;
        public int dwXSize;
        public int dwYSize;
        public int dwXCountChars;
        public int dwYCountChars;
        public int dwFillAttribute;
        public int dwFlags;
        public short wShowWindow;
        public short cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_INFORMATION
    {
        public IntPtr hProcess;
        public IntPtr hThread;
        public int dwProcessId;
        public int dwThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessW(
        string lpApplicationName,
        StringBuilder lpCommandLine,
        IntPtr lpProcessAttributes,
        IntPtr lpThreadAttributes,
        bool bInheritHandles,
        uint dwCreationFlags,
        IntPtr lpEnvironment,
        string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetExitCodeProcess(IntPtr process, out uint code);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    private const uint DETACHED_PROCESS = 0x00000008;
    private const uint CREATE_NEW_PROCESS_GROUP = 0x00000200;
    private const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;
    private const uint CREATE_BREAKAWAY_FROM_JOB = 0x01000000;

    public static int StartDetached(string exe, string args, string workDir, string[] envEntries, int waitMs)
    {
        return StartDetached(exe, args, workDir, envEntries, waitMs, exe);
    }

    public static int StartDetached(string exe, string args, string workDir, string[] envEntries, int waitMs, string argv0)
    {
        STARTUPINFO si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
        PROCESS_INFORMATION pi;

        string cmdLine = "\"" + argv0 + "\"";
        if (!string.IsNullOrEmpty(args)) { cmdLine += " " + args; }

        IntPtr envPtr = IntPtr.Zero;
        if (envEntries != null && envEntries.Length > 0)
        {
            StringBuilder envSb = new StringBuilder();
            foreach (string entry in envEntries)
            {
                envSb.Append(entry).Append('\0');
            }
            envSb.Append('\0');
            byte[] bytes = Encoding.Unicode.GetBytes(envSb.ToString());
            envPtr = Marshal.AllocHGlobal(bytes.Length);
            Marshal.Copy(bytes, 0, envPtr, bytes.Length);
        }

        try
        {
            uint baseFlags = DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT;
            StringBuilder cmd = new StringBuilder(cmdLine);
            bool ok = CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, baseFlags | CREATE_BREAKAWAY_FROM_JOB, envPtr, workDir, ref si, out pi);
            if (!ok && Marshal.GetLastWin32Error() == 5)
            {
                cmd = new StringBuilder(cmdLine);
                ok = CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, baseFlags, envPtr, workDir, ref si, out pi);
            }
            if (!ok) { throw new Win32Exception(Marshal.GetLastWin32Error()); }

            try
            {
                if (waitMs > 0 && WaitForSingleObject(pi.hProcess, (uint)waitMs) == 0 && argv0 != exe)
                {
                    uint code;
                    if (!GetExitCodeProcess(pi.hProcess, out code)) { throw new Win32Exception(Marshal.GetLastWin32Error()); }
                    if (code != 0) { throw new InvalidOperationException("Target exited during startup with code " + code); }
                }
                return pi.dwProcessId;
            }
            finally
            {
                if (pi.hThread != IntPtr.Zero) { CloseHandle(pi.hThread); }
                if (pi.hProcess != IntPtr.Zero) { CloseHandle(pi.hProcess); }
            }
        }
        finally
        {
            if (envPtr != IntPtr.Zero) { Marshal.FreeHGlobal(envPtr); }
        }
    }
}
'@
    Add-Type -TypeDefinition $code
}

function Build-EnvironmentBlockEntries {
    param([hashtable]$EnvironmentMap)
    $merged = New-Object 'System.Collections.Generic.SortedDictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $procEnv = [Environment]::GetEnvironmentVariables('Process')
    foreach ($key in $procEnv.Keys) {
        $k = [string]$key
        if ($k -ieq 'ELECTRON_RUN_AS_NODE') { continue }
        $merged[$k] = [string]$procEnv[$key]
    }
    foreach ($key in ($EnvironmentMap.Keys | Sort-Object -CaseSensitive)) {
        $merged[[string]$key] = [string]$EnvironmentMap[$key]
    }
    $entries = New-Object System.Collections.Generic.List[string]
    foreach ($kvp in $merged.GetEnumerator()) {
        $entries.Add(('{0}={1}' -f $kvp.Key, $kvp.Value))
    }
    return $entries.ToArray()
}

function Test-ChatGPTPackageAlias {
    param([hashtable]$TargetInfo)
    return ($Target -eq 'ChatGPT' -and
        $TargetInfo.Path -match '\\WindowsApps\\OpenAI\.[^\\]+\\app\\ChatGPT\.exe$' -and
        $TargetInfo.LaunchPath -match '\\WindowsApps\\(?:[^\\]+\\)?chatgpt-desktop\.exe$')
}

function Start-GuiTarget {
    param(
        [hashtable]$TargetInfo,
        [hashtable]$Proxy,
        [hashtable]$EnvironmentMap
    )
    $launchPath = if ($TargetInfo.LaunchPath) { $TargetInfo.LaunchPath } else { $TargetInfo.Path }
    if ([IO.Path]::GetExtension($launchPath) -ine '.exe') {
        throw 'GUI targets must be an .exe. Use a CLI target for scripts and command shims.'
    }
    $useChromiumSwitch = Test-UsesChromiumProxySwitch
    if ($Proxy.Uri.UserInfo -and $useChromiumSwitch) {
        Write-Log 'WARNING: Chromium proxy arguments omit credentials; use an unauthenticated local proxy for GUI targets.'
    }

    $argList = @()
    if ($useChromiumSwitch) { $argList += ("--proxy-server={0}" -f $Proxy.SafeUrl) }
    foreach ($arg in $TargetArgs) { $argList += [string]$arg }
    $argumentString = ($argList | ForEach-Object { Quote-WindowsArgument $_ }) -join ' '
    $workDir = Split-Path -Parent $launchPath

    Initialize-DetachedLauncher
    $envEntries = Build-EnvironmentBlockEntries $EnvironmentMap

    # Resolve via the execution alias, but match the package activation command line.
    if (Test-ChatGPTPackageAlias $TargetInfo) {
        $packageDir = Split-Path -Parent $TargetInfo.Path
        $childId = [ReagyNativeLauncher]::StartDetached($launchPath, $argumentString, $packageDir, $envEntries, 1000, $TargetInfo.Path)
        Write-Log "Requested ChatGPT package launch pid=$childId"
        return
    }

    $tag = [guid]::NewGuid().ToString('N')
    $reqFile = Join-Path $env:TEMP ("reagy-spawn-$tag.req")
    $statusFile = Join-Path $env:TEMP ("reagy-spawn-$tag.res")
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    try {
        $lines = @(
            [Convert]::ToBase64String($utf8NoBom.GetBytes($statusFile)),
            [Convert]::ToBase64String($utf8NoBom.GetBytes($launchPath)),
            [Convert]::ToBase64String($utf8NoBom.GetBytes($workDir)),
            [Convert]::ToBase64String($utf8NoBom.GetBytes($argumentString))
        )
        [IO.File]::WriteAllLines($reqFile, $lines, $utf8NoBom)

        $spawner = Join-Path $PSScriptRoot 'bin\reagy-spawn.exe'
        if (Test-Path -LiteralPath $spawner -PathType Leaf) {
            $null = [ReagyNativeLauncher]::StartDetached($spawner, (Quote-WindowsArgument $reqFile), $PSScriptRoot, $envEntries, 15000)
        } else {
            # Fallback if bin\reagy-spawn.exe is absent: spawn a detached PowerShell
            # trampoline (no console window) so the GUI child cannot AttachConsole(-1)
            # to the caller's terminal.
            $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $helperScript = @'
$ErrorActionPreference = 'Stop'
$lines = [IO.File]::ReadAllLines('__REQ__', [Text.Encoding]::UTF8)
$dec = { param($b) if ($b) { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b)) } else { '' } }
$res = & $dec $lines[0]; $exe = & $dec $lines[1]; $wd = & $dec $lines[2]; $argStr = & $dec $lines[3]
$sp = @{ FilePath = $exe; WorkingDirectory = $wd; PassThru = $true }
if ($argStr) { $sp['ArgumentList'] = $argStr }
try {
    $p = Start-Process @sp
    if (-not $p) { [IO.File]::WriteAllText($res, '0|1|1|No process returned'); exit 0 }
    Start-Sleep -Milliseconds 1000
    if ($p.HasExited) { [IO.File]::WriteAllText($res, "$($p.Id)|1|$($p.ExitCode)|") }
    else { [IO.File]::WriteAllText($res, "$($p.Id)|0|0|") }
} catch {
    [IO.File]::WriteAllText($res, "0|1|1|$($_.Exception.Message)")
}
'@
            $helperScript = $helperScript.Replace('__REQ__', $reqFile.Replace("'", "''"))
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($helperScript))
            $null = [ReagyNativeLauncher]::StartDetached($psExe, "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encoded", $PSScriptRoot, $envEntries, 15000)
        }

        if (-not (Test-Path -LiteralPath $statusFile -PathType Leaf)) {
            throw 'Detached launcher did not report startup status.'
        }
        $parts = ([IO.File]::ReadAllText($statusFile, $utf8NoBom)).Split('|', 4)
        $childPid = [int]$parts[0]
        $exited = ($parts[1] -eq '1')
        $code = [int]$parts[2]
        $errMsg = if ($parts.Length -ge 4) { $parts[3] } else { '' }

        if ($childPid -le 0) {
            if ($errMsg) { throw $errMsg }
            throw 'The operating system did not return a process object.'
        }
        if ($exited) {
            if ($code -ne 0) { throw "Target exited during startup with code $code." }
            Write-Log 'Target exited immediately with code 0; it may have handed off to an existing instance.'
        } else {
            Write-Log "Started $Target pid=$childPid"
        }
    } finally {
        Remove-Item -LiteralPath $reqFile, $statusFile -Force -ErrorAction SilentlyContinue
    }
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
                Write-Host '[dry-run] restart  = would close existing non-matching instance tree and relaunch with proxy'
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
    $proxy = Resolve-Proxy
    $proxy['SafeUrl'] = Get-SafeProxyUrl $proxy.Uri
    Write-Log "Using proxy $($proxy.SafeUrl) [$($proxy.Source)]"

    $stage = 'target'
    if ($Restart -and $NoRestart) { $stage = 'usage'; throw 'Use either -Restart or -NoRestart, not both.' }
    if ($Restart -and -not (Test-IsGuiTarget)) { $stage = 'usage'; throw '-Restart is only valid for GUI targets.' }
    if ($NoRestart -and -not (Test-IsGuiTarget)) { $stage = 'usage'; throw '-NoRestart is only valid for GUI targets.' }
    $targetInfo = Resolve-Target

    if (Test-IsGuiTarget) {
        $tree = Get-TargetProcessTree $targetInfo.Path
        if ($tree.Main.Count -gt 0) {
            $sameProxyRunning = Test-GuiProxyMatches -Tree $tree -Proxy $proxy

            if (-not $DryRun) {
                if ($Restart) {
                    Write-Log "$Target is already running; -Restart requested, restarting its process tree with $($proxy.SafeUrl)."
                    Stop-TargetTree -ExecutablePath $targetInfo.Path -TimeoutSec $RestartTimeoutSec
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
                            $existingProxy = $Matches[1]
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
                    Stop-TargetTree -ExecutablePath $targetInfo.Path -TimeoutSec $RestartTimeoutSec
                }
            }
        }
    }

    $environmentMap = New-ChildEnvironment $proxy
    if ($Target -ne 'Gemini' -and !$DryRun) {
        $syncFile = Join-Path $PSScriptRoot 'sync-gateway-proxifyre.ps1'
        $plan = $null
        $gatewayExe = $null
        try {
            . (Join-Path $PSScriptRoot 'gateway-discovery.ps1')
            . (Join-Path $PSScriptRoot 'relay-process.ps1')
            $selection = @{}
            if ($Target -eq 'CodexCli') { $selection = Get-GatewaySelection $TargetArgs }
            $selection.Harness = $Target
            $plan = & $syncFile @selection
            if (!$plan) {
                $endpoints = @{}
                $ports = @(Get-HarnessGatewayPorts @selection -Endpoints $endpoints)
                if ($ports.Count -eq 1) {
                    $endpoint = $endpoints[$ports[0]]
                    $gatewayExe = Get-RegisteredGateway $endpoint $Target (Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json')
                }
            }
        } catch { Write-Log "Gateway discovery skipped: $($_.Exception.Message)" }
        if ($gatewayExe) {
            if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'Start ProxiFyreService for the model gateway.' }
            Start-RegisteredGateway $gatewayExe $endpoint $Target
            $plan = & $syncFile @selection
            if (!$plan -or $gatewayExe -ne $plan.Listener -or $gatewayExe -notin $plan.Paths) { throw 'Could not verify the configured gateway.' }
        }
        if ($plan) {
            if ((Get-Service ProxiFyreService).Status -ne 'Running') { throw 'Start ProxiFyreService for the model gateway.' }
            & (Join-Path $PSScriptRoot 'launch-gemini-relay.ps1') -RelayOnly -GenericProbe:($Target -notin @('ChatGPT','CodexCli'))
            if ($LASTEXITCODE -ne 0) { throw 'Model gateway relay failed.' }
            if ($plan.Changed) {
                Write-Log "Updating ProxiFyre gateway paths: $($plan.Paths -join ', ')"
                $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
                $syncArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $syncFile + '" -Apply'
                foreach ($key in $selection.Keys) { $syncArgs += " -$key " + $selection[$key] }
                $sync = Start-Process $ps -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList $syncArgs
                if ($sync.ExitCode -ne 0 -or (& $syncFile @selection).Changed) { throw 'ProxiFyre gateway update failed. Check the service and Codex configuration.' }
            }
            try { Save-GatewayRegistration $plan }
            catch { Write-Log "Gateway auto-start registration skipped: $($_.Exception.Message)" }
        }
    }
    if ($DryRun) {
        Show-DryRun -TargetInfo $targetInfo -Proxy $proxy -EnvironmentMap $environmentMap
        exit 0
    }

    $stage = 'launch'
    if ($TargetInfo.Kind -eq 'Gui') {
        Start-GuiTarget -TargetInfo $targetInfo -Proxy $proxy -EnvironmentMap $environmentMap
        exit 0
    }

    $backup = @{}
    foreach ($key in $environmentMap.Keys) {
        $backup[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
    }
    $oldErrorAction = $ErrorActionPreference
    try {
        foreach ($key in $environmentMap.Keys) {
            [Environment]::SetEnvironmentVariable($key, [string]$environmentMap[$key], 'Process')
        }
        $ErrorActionPreference = 'Continue'
        & $targetInfo.Path @TargetArgs
        $exitCode = if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $oldErrorAction
        foreach ($key in $backup.Keys) {
            [Environment]::SetEnvironmentVariable($key, $backup[$key], 'Process')
        }
    }
    Write-Log "$Target exited with code $exitCode"
    exit $exitCode
} catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    switch ($stage) {
        'usage' { exit 2 }
        'target' { exit 2 }
        'launch' { exit 5 }
        default { exit 3 }
    }
}

