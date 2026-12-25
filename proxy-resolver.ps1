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
            -q --config - `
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

function Get-ConfiguredProxy {
    $candidates = @()
    if ($ConfigFile) {
        if (-not [IO.Path]::IsPathRooted($ConfigFile)) {
            $ConfigFile = Join-Path $AgentRoot $ConfigFile
        }
        if (-not (Test-Path -LiteralPath $ConfigFile -PathType Leaf)) {
            throw "Config file not found: $ConfigFile"
        }
        $candidates += $ConfigFile
    } else {
        $candidates += (Join-Path $AgentRoot 'proxy-url.txt')
        $candidates += (Join-Path $AgentRoot 'proxy-port.txt')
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

    if ($settings.usePair -and !$NoAutoDetect) {
        foreach ($localPort in $settings.primary,$settings.backup) {
            $uri = ConvertTo-ProxyUri "127.0.0.1:$localPort"
            if (Test-ProxyCandidate $uri) {
                return @{ Uri=$uri; Source='settings-pair'; NoProxy=(Merge-NoProxy) }
            }
        }
        throw "Neither configured local HTTP proxy works ($($settings.primary), $($settings.backup)). Check Agent-Proxy settings."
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
