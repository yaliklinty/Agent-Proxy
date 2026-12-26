[CmdletBinding()]
param([switch]$Offline,[switch]$AsObject,[switch]$SyncIcons)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\agent-settings.ps1"
. "$PSScriptRoot\app-catalog.ps1"
. "$PSScriptRoot\reagy-targets.ps1"
. "$PSScriptRoot\proxy-resolver.ps1"
. "$PSScriptRoot\gateway-discovery.ps1"
. "$PSScriptRoot\relay-process.ps1"
. "$PSScriptRoot\gemini-relay-core.ps1"

# Only fixed labels, flags and ports are allowed into the shareable report.
function Write-Log { }
$report = New-Object Collections.Generic.List[string]
function Add-Check([string]$Level,[string]$Detail) { $report.Add("[$Level]  $Detail") }
$apps = @()
$targetPaths = @{}
$gateway = $false
$gemini = $false
$ruleFile = Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json'
$settings = $null
try { $settings = Get-AgentSettings } catch { Add-Check '异常' 'settings.json 无效，请在代理设置中恢复默认值并保存。' }
$curl = Get-Command curl.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
Add-Check '本机' "PowerShell $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor)"
if (!$curl) { Add-Check '异常' '缺少 curl.exe，无法验证 HTTP 代理。' }

foreach ($key in $AgentApps.Keys) {
    $app = $AgentApps[$key]
    $installed = $false
    $state = '未检测到'
    try {
        $path = Find-TargetExecutable $key
        if ($path) {
            $targetPaths[$key] = $path
            $installed = $true
            $state = '已安装'
            if (!$app.Cli) {
                $name = [IO.Path]::GetFileNameWithoutExtension($path)
                $active = @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object Path -eq $path)
                if ($active.Count) {
                    $state = '运行中'
                    if ($key -ne 'Gemini') {
                        $roots = @(Get-CimInstance Win32_Process -Filter "Name='$name.exe'" -Property ExecutablePath,CommandLine -ErrorAction SilentlyContinue |
                            Where-Object { $_.ExecutablePath -eq $path -and $_.CommandLine -and $_.CommandLine -notmatch '--type=|--open-skydive' })
                        if ($roots.Count -and !@($roots | Where-Object { $_.CommandLine -notmatch '--proxy-server=' }).Count) {
                            $state = '已带代理参数'
                        } elseif ($roots.Count) {
                            Add-Check '提醒' "$($app.Label) 有实例未带代理参数，切换前请先保存工作。"
                        }
                    }
                }
            }
            if ($key -eq 'Gemini') { $gemini = $true }
        }
    } catch { $state = '检测受限' }
    if (!(Test-Path -LiteralPath (Join-Path $AgentRoot $app.Entry) -PathType Leaf)) {
        $state = '缺少启动器'
        $installed = $false
        Add-Check '异常' "$($app.Label) 启动器缺失，请完整解压。"
    }
    $apps += [pscustomobject]@{Key=$key; Installed=$installed; State=$state}
    if (!$installed -or $key -eq 'Gemini') { continue }
    try {
        $endpoints = @{}
        $ports = @(Get-HarnessGatewayPorts $key $endpoints)
        foreach ($number in $ports) {
            $gateway = $true
            $endpoint = $endpoints[$number]
            $registered = Get-RegisteredGateway $endpoint $key $ruleFile
            $status = if ($registered) { '已登记，可自动启动' } else { '未登记或程序已变化，请手动启动一次' }
            if (!(Test-TcpPort $endpoint.DnsSafeHost $number)) { $status = '端口未监听，' + $status }
            elseif (!$Offline -and !(Test-GatewayApi $endpoint)) { $status = '模型接口未通过检查，请核对地址和监听程序' }
            Add-Check '网关' "$($app.Label) 端口 $number · $status"
        }
    } catch { Add-Check '提醒' "$($app.Label) 网关配置无法核对，请检查客户端配置。" }
}

if ($SyncIcons) {
    try {
        & "$PSScriptRoot\sync-icons.ps1" -TargetPaths $targetPaths -WarningVariable iconWarnings -WarningAction SilentlyContinue
        if ($iconWarnings) { Add-Check '提醒' '部分启动器或桌面图标未更新。请关闭对应启动器并检查目录写入权限后刷新。' }
    } catch { Add-Check '提醒' '图标同步失败，请检查目录是否可写。' }
}
if ($settings) {
    # Match the launcher defaults explicitly, even when called in an existing runspace.
    $Port = 0
    $ProxyUrl = $ConfigFile = ''
    $NoProbe = $NoAutoDetect = $false
    $proxyHost = '127.0.0.1'
    $probeTimeoutSec = 3
    $probeTargets = @('https://www.gstatic.com/generate_204')
    $target = 'Diagnostic'
    foreach ($number in $settings.primary,$settings.backup) {
        $name = if ($number -eq $settings.primary) { '主端口' } else { '备用端口' }
        if (!(Test-TcpPort '127.0.0.1' $number)) { Add-Check '端口' "$name $number 未监听"; continue }
        $status = 'TCP 已监听'
        if (!$Offline -and $curl -and ($gemini -or $gateway)) {
            $code = & $curl.Source -q --proxy "socks5h://127.0.0.1:$number" --noproxy '__force__' --max-time 4 -s -o NUL -w '%{http_code}' $probeTargets[0]
            $status += if ($LASTEXITCODE -eq 0 -and $code -eq '204') { '，SOCKS5 正常' } else { '，SOCKS5 探测失败' }
        }
        Add-Check '端口' "$name $number · $status"
    }
    if (!$Offline -and $curl) {
        try {
            $proxy = Resolve-Proxy
            Add-Check '正常' "HTTP 代理 · 来源 $($proxy.Source) · 端口 $($proxy.Uri.Port) · Google 连通"
            if (Test-HttpProxy $proxy.Uri 'https://chatgpt.com/robots.txt' 4) { Add-Check '正常' 'ChatGPT 站点连通，未验证账号。' }
            else { Add-Check '提醒' 'ChatGPT 站点探测失败，请检查节点和分流规则。' }
        } catch {
            Add-Check '异常' 'HTTP 代理未通过 Google 探测，请检查 HTTP / mixed 端口和固定配置。'
            $probeTargets = @('https://chatgpt.com/robots.txt')
            try {
                $proxy = Resolve-Proxy
                Add-Check '正常' "ChatGPT 站点连通 · 来源 $($proxy.Source) · 端口 $($proxy.Uri.Port)"
            } catch { Add-Check '提醒' 'ChatGPT 站点探测也未通过。' }
        }
    }
}
if ($gemini -or $gateway) {
    foreach ($name in 'ProxiFyreService','ndisrd') {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (!$service) { Add-Check '提醒' "$name 未检测到，默认中转模式请先运行环境配置。" }
        elseif ($service.Status -eq 'Running') { Add-Check '正常' "$name 运行中" }
        else { Add-Check '提醒' "$name 未运行，请检查服务或运行环境配置。" }
    }
    if ($gemini) {
        try {
            $config = [IO.File]::ReadAllText($ruleFile) | ConvertFrom-Json
            if (!(Test-GeminiRules $config)) { throw 'rules' }
            Add-Check '正常' 'Gemini TCP / UDP 规则完整'
        } catch { Add-Check '提醒' '未找到完整的 Gemini 规则，请检查 ProxiFyre 配置。' }
    }
    $relayDir = Join-Path $env:LOCALAPPDATA 'reagy\gemini-relay'
    $core = Join-Path $relayDir 'reagy-gemini-relay.exe'
    if (!(Test-Path -LiteralPath $core) -and !(Find-Mihomo)) { Add-Check '提醒' '中转核心未找到，请运行环境配置。' }
    if (Test-TcpPort '127.0.0.1' 17897) {
        try {
            $listener = Get-NetTCPConnection -LocalPort 17897 -State Listen -ErrorAction Stop | Select-Object -First 1
            $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)" -ErrorAction Stop
            if ($owner.ExecutablePath -ne $core -or $listener.LocalAddress -ne '127.0.0.1') {
                Add-Check '提醒' '17897 被其他程序或旧版中转占用。'
            } elseif (!$settings -or $owner.CommandLine -notmatch '\s-f\s+"([^"]+)"' -or [IO.File]::ReadAllText($Matches[1]) -cne (Get-RelayConfigText $settings)) {
                Add-Check '提醒' '中转配置已变化，请保存工作后注销并重新登录 Windows。'
            } else { Add-Check '正常' '本机中转正在监听 17897' }
        } catch { Add-Check '提醒' '17897 已监听，无法核实进程和配置。' }
    } else { Add-Check '按需' '中转 17897 当前未运行，启动 Gemini 或网关时会尝试启动。' }
} else { Add-Check '按需' '未发现 Gemini 或本地网关需求，已跳过中转环境检查。' }
if ($Offline) { Add-Check '本机' '仅检查本机状态，未测试外网。' }
$report.Add('')
foreach ($row in $apps) { $report.Add("$($AgentApps[$row.Key].Label)    $($row.State)") }
if ($AsObject) { [pscustomobject]@{Apps=$apps; Report=($report -join [Environment]::NewLine)} }
else { $report }
