# Select one active endpoint before inspecting any processes or proxy settings.
function Get-GatewayPorts([string[]]$Lines,[hashtable]$Endpoints = @{},[string]$ActiveProfile,[string]$ActiveProvider) {
    $section = ''
    $values = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($line in $Lines) {
        $s = $line.Trim()
        if ($s.StartsWith('#')) { continue }
        if ($s -match '"""|\x27{3}') { throw 'Multiline TOML needs manual gateway review.' }
        if ($s.StartsWith('[')) {
            $section = 'ignored'
            if ($s -cmatch '^\[(model_providers|profiles)\.["'']?([\w.-]+)["'']?\]\s*(?:#.*)?$') { $section = $Matches[1] + '.' + $Matches[2] }
            continue
        }
        if ($s -cmatch '^(profile|model_provider|openai_base_url|base_url)\s*=\s*(["''])([^"''\s]+)\2\s*(?:#.*)?$') {
            $values[$section + ':' + $Matches[1]] = $Matches[3]
        }
    }
    if (!$ActiveProfile) { $ActiveProfile = $values[':profile'] }
    $prefix = "profiles.$ActiveProfile"
    if (!$ActiveProvider) { $ActiveProvider = $values[$prefix + ':model_provider'] }
    if (!$ActiveProvider) { $ActiveProvider = $values[':model_provider'] }
    if (!$ActiveProvider -or $ActiveProvider -ceq 'openai') {
        $url = $values[$prefix + ':openai_base_url']
        if (!$url) { $url = $values[':openai_base_url'] }
    } else {
        $url = $values["model_providers.$ActiveProvider" + ':base_url']
    }
    Get-LoopbackGatewayPort $url $Endpoints
}

function Get-LoopbackGatewayPort([string]$url,[hashtable]$Endpoints) {
    if (!$url) { return }
    . "$PSScriptRoot\agent-settings.ps1"
    $localSettings = Get-AgentSettings
    $u = $null
    if ([uri]::TryCreate($url,'Absolute',[ref]$u) -and $u.Scheme -in @('http','https') -and !$u.UserInfo -and
        $u.Host -in @('localhost','127.0.0.1','[::1]','[0000:0000:0000:0000:0000:0000:0000:0001]') -and $u.Port -ge 1024 -and
        $u.Port -notin @($localSettings.primary,$localSettings.backup,17897)) {
        $Endpoints[$u.Port] = $u
        $u.Port
    }
}

function Get-HarnessGatewayPorts([string]$Harness,[hashtable]$Endpoints,[string]$ActiveProfile,[string]$ActiveProvider) {
    if ($Harness -in @('ChatGPT','CodexCli')) {
        $dir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
        $toml = Join-Path $dir 'config.toml'
        if (Test-Path -LiteralPath $toml -PathType Leaf) {
            Get-GatewayPorts ([IO.File]::ReadAllLines($toml)) $Endpoints $ActiveProfile $ActiveProvider
        }
        return
    }
    $url = [Environment]::GetEnvironmentVariable('REAGY_' + $Harness.ToUpperInvariant() + '_GATEWAY_URL')
    if (!$url -and $Harness -eq 'ClaudeCode') {
        $dir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
        $settings = Join-Path $dir 'settings.json'
        $url = $env:ANTHROPIC_BASE_URL
        if (Test-Path -LiteralPath $settings -PathType Leaf) {
            $configured = ([IO.File]::ReadAllText($settings) | ConvertFrom-Json).env.ANTHROPIC_BASE_URL
            if ($configured) { $url = $configured }
        }
    }
    Get-LoopbackGatewayPort $url $Endpoints
}

function Get-GatewaySelection([string[]]$Arguments) {
    $selection = @{}
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $token = $Arguments[$i]
        if ($token -eq '--') { break }
        if ($token -in @('-p','--profile','-c','--config')) { $token += '=' + $Arguments[++$i] }
        if ($token -match '^(?:-p|--profile)=([\w.-]+)$') { $selection.ActiveProfile = $Matches[1] }
        if ($token -match '^(?:-c|--config)=model_provider=["'']?([\w.-]+)["'']?$') { $selection.ActiveProvider = $Matches[1] }
        if ($token -match '^(?:-c|--config)=(?:openai_base_url|model_providers\.)') { throw 'Custom endpoint override; skipping gateway discovery.' }
    }
    return $selection
}
function Test-DedicatedGateway([string]$Path) {
    if ($Path -notmatch '^[a-z]:\x5c[^*?\[\]]+\.exe$' -or $Path.StartsWith("$env:SystemRoot\",[StringComparison]::OrdinalIgnoreCase)) { return $false }
    $name = [IO.Path]::GetFileNameWithoutExtension($Path)
    return $name -notmatch '^(node(js)?|bun|deno|pythonw?[\d.]*|py|javaw?|dotnet|php.*|ruby.*|perl|go|electron|cmd|pwsh|powershell.*|svchost|system|services|wsl.*|vmmem.*|.*docker.*|.*mihomo.*|.*clash.*|.*proxifyre.*|reagy-.*|sing-box|xray|v2ray.*|ssh.*|nginx|caddy|httpd|chrome|firefox|msedge.*|brave|opera|code.*|cursor|chatgpt|explorer|ollama|redis.*|postgres.*|mysqld)$'
}

function Test-GatewayApi([uri]$Endpoint) {
    # Never send credentials, follow redirects or use the system proxy.
    $base = $Endpoint.GetLeftPart([UriPartial]::Authority)
    $paths = @('/v1/models', ($Endpoint.AbsolutePath.TrimEnd('/') + '/models')) | Select-Object -Unique
    foreach ($suffix in $paths) {
        $response = $null
        try {
            $req = [Net.HttpWebRequest]::Create($base + $suffix)
            $req.Proxy = $null
            $req.AllowAutoRedirect = $false
            $req.Timeout = 1800
            $req.ReadWriteTimeout = 1800
            try { $response = $req.GetResponse() }
            catch [Net.WebException] { $response = $_.Exception.Response }
            if (!$response -or $response.ContentType -notmatch 'application/json') { continue }
            $reader = [IO.StreamReader]::new($response.GetResponseStream())
            $buffer = New-Object char[] 262145
            $length = $reader.ReadBlock($buffer,0,$buffer.Length)
            if ($length -eq $buffer.Length) { continue }
            $body = [string]::new($buffer,0,$length) | ConvertFrom-Json -ErrorAction Stop
            if ([int]$response.StatusCode -eq 200 -and (($body.data -is [array] -and ($body.object -eq 'list' -or $body.data[0].id)) -or $body.models -is [array])) { return $true }
            if ([int]$response.StatusCode -in @(401,403) -and $body.error.message -match 'api.?key|bearer|auth|token') { return $true }
        } catch { continue }
        finally { if ($response) { $response.Close() } }
    }
    return $false
}

function Find-GatewayPaths($Ports,$Listeners,$Processes,[hashtable]$Endpoints = @{}) {
    foreach ($port in $Ports) {
        $owners = @($Listeners | Where-Object { $_.LocalPort -eq $port -and $_.LocalAddress -in @('127.0.0.1','::1','0.0.0.0','::') } | Select-Object -ExpandProperty OwningProcess -Unique)
        if (!$owners.Count) { Write-Warning "No listener on port $port. Start the gateway before launching the client."; continue }
        if ($owners.Count -ne 1) { throw "Ambiguous local gateway on port $port." }
        $root = @($Processes | Where-Object ProcessId -eq $owners[0])
        if ($root.Count -ne 1 -or !$root[0].ExecutablePath) { throw "Cannot identify listener on port $port." }
        $path = $root[0].ExecutablePath
        if (!(Test-DedicatedGateway $path)) { Write-Warning "Skipping shared or excluded listener on $port"; continue }
        if ($Endpoints.ContainsKey($port)) {
            $endpoint = $Endpoints[$port]
            $ips = @($Listeners | Where-Object { $_.LocalPort -eq $port -and $_.OwningProcess -eq $owners[0] } | ForEach-Object { $_.LocalAddress })
            if (($endpoint.Host -eq '127.0.0.1' -and '127.0.0.1' -notin $ips -and '0.0.0.0' -notin $ips) -or
                ($endpoint.HostNameType -eq 'IPv6' -and '::1' -notin $ips -and '::' -notin $ips)) { continue }
            if (!(Test-GatewayApi $endpoint)) { Write-Warning "No recognizable model API on $port. Skipping."; continue }
        }
        $path
        $stem = [IO.Path]::GetFileNameWithoutExtension($path)
        foreach ($child in $Processes) {
            if ($child.ParentProcessId -ne $owners[0] -or $child.CreationDate -lt $root[0].CreationDate) { continue }
            $exe = $child.ExecutablePath
            if (!(Test-DedicatedGateway $exe)) { continue }
            if ([IO.Path]::GetFileName($exe) -notmatch ('^' + [regex]::Escape($stem) + '[-_.](bun|worker|server|gateway|proxy|core|helper)\.exe$')) { continue }
            if ([IO.Path]::GetDirectoryName($exe) -eq [IO.Path]::GetDirectoryName($path) -or
                ($stem -eq 'magpie' -and $exe -match '\\\.cache\\magpie\\bun\\[\d.]+\\magpie-bun\.exe$')) { $exe }
        }
    }
}

function Update-GatewayRules($Config,[string[]]$Paths,[switch]$MigrateMagpie,[string]$Id = 'agent-proxy-auto-gateways') {
    $other = @($Config.proxies | Where-Object { $_.id -ne $id })
    $old = @($Config.proxies | Where-Object { $_.id -eq $id })
    if ($old.Count -gt 1 -or ($old.Count -and ($old[0].enabled -eq $false -or $old[0].socks5ProxyEndpoint -ne '127.0.0.1:17897'))) { throw 'Managed rule was edited. Preserving it.' }
    if ($MigrateMagpie) {
        foreach ($name in 'magpie.exe','magpie-bun.exe') {
            if ($name -notin @($Paths | ForEach-Object { [IO.Path]::GetFileName($_) })) { throw 'Cannot migrate incomplete Magpie process tree.' }
        }
        foreach ($rule in $other) {
            if ($rule.id -eq 'gemini' -and $rule.socks5ProxyEndpoint -eq '127.0.0.1:17897') {
                $rule.appNames = @($rule.appNames | Where-Object { $_ -notin @('magpie.exe','magpie-bun.exe') })
            }
        }
    }
    $apps = @(foreach ($path in $Paths) {
        $conflict = $false
        foreach ($pattern in (@($Config.excludes) + @($other | ForEach-Object { $_.appNames }))) {
            if (!$pattern) { continue }
            $mask = ([string]$pattern).Replace('/','\')
            if ($path.IndexOf($mask,[StringComparison]::OrdinalIgnoreCase) -ge 0 -or $path -like $mask) { $conflict = $true; break }
        }
        if (!$conflict) { $path }
    })
    if ($old.Count -and $apps.Count -and (($old[0].appNames -join '|') -ieq ($apps -join '|'))) { return }
    if ($apps.Count) {
        $other += [pscustomobject]@{id=$id; appNames=$apps; socks5ProxyEndpoint='127.0.0.1:17897'; supportedProtocols=@('TCP','UDP'); supportedAddressFamilies=@('IPv4','IPv6')}
    }
    $Config.proxies = $other
}
