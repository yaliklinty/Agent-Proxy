# reagy 部署说明（给 agent 读）

> 适用：Windows 10/11 x64、Windows PowerShell 5.1、系统自带 `curl.exe`。

## 1. 部署前检查

```powershell
$PSVersionTable.PSVersion
Get-Command curl.exe
Test-Path "$env:LOCALAPPDATA\Programs\antigravity\Antigravity.exe"
Get-Command codex -ErrorAction SilentlyContinue
Get-Command claude -ErrorAction SilentlyContinue
Get-Command grok -ErrorAction SilentlyContinue
Get-Command agy -ErrorAction SilentlyContinue
Test-Path (Join-Path $env:LOCALAPPDATA 'AnthropicClaude\claude.exe')   # Claude 桌面版（可选）
Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\Grok\Grok.exe')      # Grok 桌面版（可选）
```

要求：

- PowerShell 5.1 或更高版本；
- `curl.exe` 存在；
- 至少一个目标程序已安装，或准备用 `-TargetPath` 指定；
- 代理客户端提供 HTTP/mixed 端口，例如 `7897`、`7890`、`10809`。

## 2. 复制部署目录

优先使用 `build-release.ps1` 生成的 `dist\Agent-Proxy-Windows.zip`。完整解压到可写目录，双击 `Agent-Proxy.exe` 管理应用。启动器与用户配置在根目录，以下源码示例中的脚本位于便携包的 `runtime\`。使用 `diagnostics.ps1 -Offline` 可只读检查本机。普通 CLI 启动日志写到 stderr。

把整个 `reagy` 目录复制到目标机器，例如：

```text
%LOCALAPPDATA%\reagy
```

不要只复制 `launch-proxy.ps1`；包装脚本、`reagy-args.ps1`、`bin\reagy-spawn.exe`、`*-Proxy.exe` 入口和配置文件都依赖同目录结构。入口 exe 只转发 argv 到同目录 `launch-*.ps1`，`bin\reagy-spawn.exe` 负责让 GUI 目标彻底脱离终端窗口。

## 3. 配置代理

推荐复制示例文件：

```powershell
Copy-Item ".\proxy-url.example.txt" ".\proxy-url.txt"
notepad ".\proxy-url.txt"
```

写入完整 URL，例如：

```text
http://127.0.0.1:7897
```

也兼容只写端口：

```text
7897
```

注意：

- 只支持 HTTP/HTTPS，不支持 SOCKS；
- 显式 `proxy-url.txt` 中的代理不可用时会直接失败，不会自动换端口；
- 代理密码不要写进公开仓库；
- 不要在日志或截图中暴露带凭据的 URL。

## 4. 先验证代理本身

把 `<PORT>` 替换为实际 HTTP/mixed 端口：

```powershell
curl.exe -x http://127.0.0.1:<PORT> -I -m 15 https://www.gstatic.com
```

应看到 HTTP 响应头，而不是连接超时或 `407 Proxy Authentication Required`。

## 5. DryRun 自检

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-antigravity.ps1" -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-agy.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-codex.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-claude-code.ps1" -ReagyDryRun
```

再跑两个自测（不启动真实应用，只用本地 mock 代理）：

~~~powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Smoke-Test.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Restart-Tree-Test.ps1"
~~~

检查：

- `proxy` 是预期地址；
- `path` 是预期目标程序；
- `no_proxy` 包含 `localhost,127.0.0.1,::1`；
- CLI 的 `workdir` 是当前项目目录；
- GUI 的 `args` 包含预期 `--proxy-server`。

如果目标未安装但想验证脚本，GUI 包装脚本可传 `-TargetPath`；CLI 包装脚本使用 `-ReagyTargetPath`，也可临时指向 `node.exe` 或测试脚本。

## 6. 启动

```powershell
# Antigravity
.\Antigravity-Proxy.exe

# Antigravity CLI (agy)
.\Agy-Proxy.exe

# Codex CLI
.\Codex-Proxy.exe

# Claude Code CLI
.\ClaudeCode-Proxy.exe

# Grok Build（grok TUI）
.\GrokBuild-Proxy.exe

# 桌面版 GUI 适配器（实验性，装了对应 app 才有用）
.\Claude-App-Proxy.exe
.\Grok-App-Proxy.exe
```

GUI 目标已在运行时：

```powershell
.\launch-antigravity.ps1 -Restart
```

`-Restart` 只关闭目标 exe 对应的进程树（含 `language_server.exe` 这类子进程），先尝试关闭主窗口，超时后才强制结束剩余进程。

## 7. 验证目标确实走代理

### 7.1 代理软件日志

在代理软件中确认目标进程或目标域名出现连接记录，这是最直接的证据。

### 7.2 网络连接

PowerShell：

```powershell
$pids = @(Get-Process Antigravity, language_server -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
    Where-Object { $pids -contains $_.OwningProcess } |
    Select-Object OwningProcess, RemoteAddress, RemotePort
```

注意：该检查只覆盖列出的进程名和已建立 TCP，不能证明所有子进程、UDP/QUIC 或短连接都走了代理。

### 7.3 应用内验证

- Antigravity：模型能加载，能对话，日志无新增 `dial tcp` 直连超时；
- Codex CLI：能登录、能创建会话、能完成一次最小任务；
- Claude Code CLI：能登录、能完成一次最小任务。

## 8. 快捷方式

```powershell
.\install-shortcut.ps1 -All -InstalledOnly -SyncIcons -Force
```

说明：`-InstalledOnly` 只为当前系统实际检测到的 harness 生成快捷方式；`-SyncIcons` 会先调用 `build-launchers.ps1` 自动提取已安装官方应用的内嵌多尺寸图标并重编 `*-Proxy.exe`（未安装或无图标的 CLI 自动回退 `icons\` 兜底）。所有快捷方式 `IconLocation` 统一指向 `*-Proxy.exe,0`，与手动右键创建的快捷方式来源完全一致。8 个目标的 `.cmd` 入口均保留在 `_cmd-legacy\` 里（已支持从 `_cmd-legacy\` 或根目录直接运行）；改了 `src\launchers\*.cs` 或想单独同步官方图标时直接运行 `build-launchers.ps1`。

## 9. 故障排查

| 症状 | 处理 |
|---|---|
| `No usable HTTP proxy found` | 确认代理客户端已启动，端口是 HTTP/mixed，用 `curl.exe -x` 单独验证 |
| `Configured proxy is not usable` | 检查 `proxy-url.txt`，显式配置不会自动回退 |
| `Target executable was not found` | 安装目标程序，或传 `-TargetPath` |
| `Port(s) ... are listening but failed the HTTP probe` | 代理客户端在跑，但节点/规则不通：换节点，或加 `-NoProbe` 跳过验证 |
| `Config file not found` / `Config file has no proxy URL` | 检查 `-ConfigFile` 路径或 `proxy-url.txt` 内容 |
| `-ReagyProxyUrl needs a value` | 启动器开关后面漏了值，退出码 2 |
| `Grok Build (grok.exe) was not found on PATH` | 装 Grok Build，或用 `-ReagyTargetPath` 指定 `grok.exe` |
| `Claude desktop app was not found` / `Grok desktop app was not found` | 这两个 GUI 适配器是实验性的：装了对应桌面版才会自动找到，或用 `-TargetPath` 指定 exe |
| GUI 版装了但流量没走代理 | 桌面端是否认代理取决于它自己的网络栈；用 `-DryRun` 看注入项，再到代理软件日志确认；不生效就继续用对应的 CLI 入口 |
| Grok 换了代理但请求还走旧出口 | 开了 leader 模式（`[cli] use_leader = true`）时，长驻 leader 只在启动时读环境变量；先 `grok leader kill` 再从启动器拉起 |
| 目标的位置参数/裸 `--` 被吞或报 `AmbiguousParameter` | 旧版才有；本目录包装脚本已改为无 `param()` 解析（见 README §10），确认你用的是本目录脚本 |
| GUI 提示 already running (exit 4) | 仅在显式传了 `-NoRestart` 时发生；默认再次运行会自动关闭无/异代理的旧进程树并带代理重拉 |
| CLI 无法交互 | 不要用 `Start-Process`；本版本 CLI 默认同终端运行 |
| ChatGPT 桌面端无法启动或未发现 | 通过 `OpenAI.Codex` / `OpenAI.ChatGPT-Desktop` MSIX 包自动定位 `app\ChatGPT.exe`；若安装在非标准位置可传 `-TargetPath` |
| Claude 后台 agents 不走代理 | 使用 `~/.claude/settings.json` 的 `env` 或官方企业启动器 |

## 10. 回滚

先用管理工具移除本项目的快捷方式和可选的当前用户右键菜单，再备份用户设置并移除部署目录。普通启动不更改系统代理和 TUN。环境配置可能安装共享服务和驱动，并设置 ProxiFyre 自动启动。删除目录不会卸载这些组件，使用前请核实其他应用是否依赖它们。
