[CmdletBinding()]
param([switch]$SelfTest)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Drawing,System.Windows.Forms
. "$PSScriptRoot\agent-settings.ps1"
. "$PSScriptRoot\app-catalog.ps1"
$view = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText("$PSScriptRoot\manager.xaml"))
$ui = @{}
foreach ($m in [regex]::Matches([IO.File]::ReadAllText("$PSScriptRoot\manager.xaml"),' Name="(\w+)"')) {
    $name = $m.Groups[1].Value
    $ui[$name] = $view.FindName($name)
}
$policies = @('auto','ask','never')
$ui.WorkDir.Text = [Environment]::GetFolderPath('UserProfile')
$ui.CopyReport.IsEnabled = $false
$pages = @('Apps','Health','Config','Tools')
foreach ($page in $pages) {
    $ui[$page+'Tab'].Add_Checked({
        $selected = $this.Name -replace 'Tab$',''
        foreach ($item in $pages) { $ui[$item].Visibility = if ($item -eq $selected) { 'Visible' } else { 'Collapsed' } }
        $ui.TitleText.Text = $this.Content
    })
}
function Show-ManagerError($Problem) {
    $ui.Status.Text = "操作未完成 · $Problem"
    $ui.Status.ToolTip = [string]$Problem
}
function Set-FormSettings($Value) {
    $ui.MainPort.Text = [string]$Value.primary
    $ui.BackupPort.Text = [string]$Value.backup
    $ui.UsePair.IsChecked = $Value.usePair
    $ui.Policy.SelectedIndex = [array]::IndexOf($policies,$Value.restartPolicy.ToLowerInvariant())
}
function Read-FormSettings {
    if ($ui.MainPort.Text -notmatch '^[0-9]+$' -or $ui.BackupPort.Text -notmatch '^[0-9]+$') { throw '请填写两个数字端口。' }
    $s = [pscustomobject]@{primary=[int]$ui.MainPort.Text;backup=[int]$ui.BackupPort.Text;usePair=[bool]$ui.UsePair.IsChecked;restartPolicy=$policies[$ui.Policy.SelectedIndex]}
    try { Assert-AgentSettings $s } catch { throw '端口范围为 1–65535，不能重复，也不能使用中转端口 17897。' }
    $s
}
try { Set-FormSettings (Get-AgentSettings) }
catch {
    Set-FormSettings (Get-AgentSettings "$PSScriptRoot\settings.example.json")
    $ui.ConfigTab.IsChecked = $true
    Show-ManagerError 'settings.json 无效，请核对并保存。'
}
$ui.Defaults.Add_Click({
    Set-FormSettings (Get-AgentSettings "$PSScriptRoot\settings.example.json")
    $ui.Status.Text = '已填入默认值，保存后生效。'
})
$ui.Save.Add_Click({
    try {
        Save-AgentSettings (Read-FormSettings)
        $ui.Status.Text = '设置已保存。若已运行的中转使用其他端口，请保存工作后注销并重新登录 Windows。'
    } catch { Show-ManagerError $_.Exception.Message }
})
$ui.Import.Add_Click({
    try {
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Filter = 'Agent-Proxy 设置|*.json'
        if ($dialog.ShowDialog($view)) {
            Set-FormSettings (Get-AgentSettings $dialog.FileName)
            $ui.Status.Text = '设置已载入，请核对端口并保存。'
        }
    } catch { Show-ManagerError '无法导入，请选择有效的 Agent-Proxy 设置文件。' }
})
$ui.Export.Add_Click({
    try {
        $s = Read-FormSettings
        $dialog = New-Object Microsoft.Win32.SaveFileDialog
        $dialog.Filter = 'Agent-Proxy 设置|*.json'
        $dialog.FileName = 'agent-proxy-settings.json'
        if ($dialog.ShowDialog($view)) {
            Save-AgentSettings $s $dialog.FileName
            $ui.Status.Text = '已导出代理端口和重启偏好，不包含凭据。'
        }
    } catch { Show-ManagerError $_.Exception.Message }
})
$ui.Folder.Add_Click({
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    try {
        $dialog.SelectedPath = $ui.WorkDir.Text
        if ($dialog.ShowDialog() -eq 'OK') { $ui.WorkDir.Text = $dialog.SelectedPath }
    } finally { $dialog.Dispose() }
})
function Get-LauncherImage($Path) {
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $icon = [Drawing.Icon]::ExtractAssociatedIcon($Path)
    if ($icon) {
        try {
            $image = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($icon.Handle,[Windows.Int32Rect]::Empty,[Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            $image.Freeze()
            $image
        } finally { $icon.Dispose() }
    }
}
$view.Icon = Get-LauncherImage "$AgentRoot\Agent-Proxy.exe"
$rows = @{}
foreach ($key in $AgentApps.Keys) {
    $app = $AgentApps[$key]
    $row = [Windows.Markup.XamlReader]::Parse('<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" BorderBrush="#EDF1F5" BorderThickness="0,0,0,1" Padding="0,6"><DockPanel Height="36"><Image Width="29" Height="29" Margin="0,0,12,0"/><Button DockPanel.Dock="Right" Width="76" Margin="0" Padding="6,3" Content="启动" IsEnabled="False"/><TextBlock DockPanel.Dock="Right" Width="118" Foreground="#758497" FontSize="13" VerticalAlignment="Center" Text="检测中"/><TextBlock DockPanel.Dock="Right" Width="86" Foreground="#60758B" FontSize="13" VerticalAlignment="Center"/><TextBlock VerticalAlignment="Center" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/></DockPanel></Border>')
    $cells = $row.Child.Children
    $cells[0].Source = Get-LauncherImage (Join-Path $AgentRoot $app.Entry)
    $cells[1].Tag = $key
    $cells[3].Text = if ($app.Cli) { '命令行' } elseif ($key -in @('ClaudeApp','GrokApp')) { '实验版' } else { '桌面端' }
    $cells[4].Text = $app.Label
    $cells[1].Add_Click({
        try {
            $entry = $AgentApps[$this.Tag]
            $dir = if ($entry.Cli) { $ui.WorkDir.Text } else { $AgentRoot }
            Start-Process -FilePath (Join-Path $AgentRoot $entry.Entry) -WorkingDirectory $dir
            $ui.Status.Text = "已请求启动 $($entry.Label)，可刷新查看状态。"
        } catch { Show-ManagerError $_.Exception.Message }
    })
    $null = $ui.AppList.Children.Add($row)
    $rows[$key] = $cells
}
function Set-DiagnosticResult($Data) {
    if (!$Data.Report -or $Data.Apps.Count -ne $rows.Count) { throw '环境检查未返回完整结果。' }
    foreach ($item in $Data.Apps) {
        $cells = $rows[$item.Key]
        $cells[0].Source = Get-LauncherImage (Join-Path $AgentRoot $AgentApps[$item.Key].Entry)
        $cells[1].IsEnabled = $item.Installed
        $cells[2].Text = $item.State
        $cells[2].Foreground = if ($item.Installed) { '#08786E' } else { '#758497' }
        $cells[1].Content = if ($item.State -in @('运行中','已带代理参数')) { '打开' } else { '启动' }
    }
    $ui.Report.Text = $Data.Report
    $ui.CopyReport.IsEnabled = $true
    $ui.Status.Text = "已检测到 $(@($Data.Apps | Where-Object Installed).Count) 个应用  ·  $((Get-Date).ToString('HH:mm:ss')) 更新  ·  连接详情见环境检测"
}
# A separate runspace keeps the window responsive during app and network checks.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(160)
$actions = @('Refresh','Online','Offline','Links','Unlink','MenuOn','MenuOff','Update')
function Start-Worker([string]$Mode) {
    if ($script:worker) { return }
    if ($Mode -eq 'Unlink' -and [Windows.MessageBox]::Show($view,'仅移除指向此目录、名称和参数仍匹配的项目桌面快捷方式。继续吗？','移除快捷方式','YesNo','Question','No') -ne 'Yes') { return }
    $script:modeName = $Mode
    $script:worker = [PowerShell]::Create()
    try {
        switch ($Mode) {
            'Unlink' { $null = $worker.AddCommand("$PSScriptRoot\install-shortcut.ps1").AddParameter('All').AddParameter('Remove') }
            'Links' { $null = $worker.AddCommand("$PSScriptRoot\install-shortcut.ps1").AddParameter('All').AddParameter('InstalledOnly') }
            'MenuOn' { $null = $worker.AddCommand("$PSScriptRoot\explorer-menu.ps1") }
            'MenuOff' { $null = $worker.AddCommand("$PSScriptRoot\explorer-menu.ps1").AddParameter('Remove') }
            'Update' {
                $null = $worker.AddScript({
                    $ErrorActionPreference = 'Stop'
                    $r = Invoke-RestMethod -Uri 'https://api.github.com/repos/yaliklinty/Agent-Proxy/releases/latest' -TimeoutSec 10 -Headers @{'User-Agent'='Agent-Proxy'}
                    if ($r.tag_name -notmatch '^[a-zA-Z0-9._-]{1,64}$') { throw 'Invalid release' }
                    $r.tag_name
                })
            }
            default {
                $null = $worker.AddCommand("$PSScriptRoot\diagnostics.ps1").AddParameter('AsObject').AddParameter('Offline',($Mode -ne 'Online')).AddParameter('SyncIcons')
                $ui.CopyReport.IsEnabled = $false
            }
        }
        foreach ($action in $actions) { $ui[$action].IsEnabled = $false }
        $ui.Status.Text = switch ($Mode) {
            'Online' { '正在检查本机环境、代理和站点连通性…' }
            'Update' { '正在查询 GitHub 最新发布版本…' }
            'Links' { '正在创建快捷方式…' }
            default { '正在处理本机配置…' }
        }
        $script:pending = $worker.BeginInvoke()
        $timer.Start()
    } catch { Complete-Worker; Show-ManagerError $_.Exception.Message }
}
function Complete-Worker {
    $timer.Stop()
    if ($script:worker) { $script:worker.Dispose(); $script:worker = $null }
    foreach ($action in $actions) { $ui[$action].IsEnabled = $true }
}
function Receive-Worker {
    if (!$script:pending.IsCompleted) { return }
    try {
        $result = $worker.EndInvoke($pending)
        switch ($modeName) {
            'Unlink' { $ui.Status.Text = '已清理匹配的快捷方式，保留其他项目。' }
            'Links' { $ui.Status.Text = "已处理桌面快捷方式，保留了 $($worker.Streams.Warning.Count) 个同名冲突项。" }
            'MenuOn' { $ui.Status.Text = "已添加或更新 $($result[0]) 个 CLI 菜单项。" }
            'MenuOff' { $ui.Status.Text = "已移除 $($result[0]) 个菜单项。" }
            'Update' {
                $version = [Diagnostics.FileVersionInfo]::GetVersionInfo("$AgentRoot\Agent-Proxy.exe").FileVersion
                $ui.Status.Text = "本机管理工具 $version  ·  GitHub 最新发布 $($result[0])  ·  可在发布页面查看详情。"
            }
            default { Set-DiagnosticResult $result[0] }
        }
    } catch {
        if ($modeName -eq 'Update') { Show-ManagerError '未找到正式发布或无法连接 GitHub，请查看发布页面。' }
        else { Show-ManagerError $_.Exception.Message }
    } finally { Complete-Worker }
}
$timer.Add_Tick({ Receive-Worker })
foreach ($action in $actions) { $ui[$action].Add_Click({ Start-Worker $this.Name }) }
$ui.CopyReport.Add_Click({
    try { [Windows.Clipboard]::SetText($ui.Report.Text); $ui.Status.Text = '已复制报告，不含路径、代理凭据或启动参数。' }
    catch { Show-ManagerError '剪贴板被占用，请重试。' }
})
$ui.Setup.Add_Click({
    try {
        if ([Windows.MessageBox]::Show($view,'将按需安装中转组件、配置 ProxiFyre 服务并设为自动启动。继续吗？','环境配置','YesNo','Question','No') -eq 'Yes') {
            Start-Process -FilePath "$AgentRoot\环境配置.cmd" -WorkingDirectory $AgentRoot
        }
    } catch { Show-ManagerError $_.Exception.Message }
})
$ui.Login.Add_Click({ try { Start-Process -FilePath "$AgentRoot\Gemini-Proxy.exe" -ArgumentList '-LoginBrowser' } catch { Show-ManagerError $_.Exception.Message } })
$ui.Logs.Add_Click({
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'reagy'
        if (!(Test-Path -LiteralPath $dir)) { throw '暂无日志。' }
        Start-Process -FilePath "$env:SystemRoot\explorer.exe" -ArgumentList ('"' + $dir + '"')
    } catch { Show-ManagerError $_.Exception.Message }
})
$ui.Releases.Add_Click({ try { Start-Process 'https://github.com/yaliklinty/Agent-Proxy/releases' } catch { Show-ManagerError $_.Exception.Message } })
$view.Add_Closed({ Complete-Worker })
if ($SelfTest) {
    foreach ($page in $pages) {
        $ui[$page+'Tab'].IsChecked = $true
        if ($ui[$page].Visibility -ne 'Visible') { throw $page }
    }
    $null = Read-FormSettings
    Start-Worker Offline
    if (!$pending.AsyncWaitHandle.WaitOne(60000)) { throw 'Manager timed out' }
    Receive-Worker
    if (!$ui.CopyReport.IsEnabled) { throw $ui.Status.Text }
    $view.Close()
    'Manager layout, navigation, settings and background check passed'
    return
}
$view.Add_ContentRendered({ Start-Worker Offline })
$null = $view.ShowDialog()
