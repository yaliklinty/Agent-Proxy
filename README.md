[简体中文](README.md) | [English](README.en.md)

# Agent-Proxy (reagy) — Windows 单进程代理启动器

## 1. 快速开始

**双击 `Agent-Proxy.exe` 打开管理工具。** 工具自动查找应用，可以选择 CLI 工作目录、查看运行状态和创建快捷方式。关闭窗口后管理工具退出，已启动的应用与按需运行的中转继续工作。

便携包请完整解压到可写目录，保留 `runtime`。以下命令按源码目录编写。使用便携包时，脚本在 `runtime\` 内，启动器、`settings.json` 和固定代理文件在包根目录。编译、同步图标和测试需要源码。

完整解压项目，保持本地代理客户端运行，**双击对应的 `*-Proxy.exe` 即可启动已安装的应用**。例如，打开 ChatGPT 就双击 `ChatGPT-Proxy.exe`。

**不用 Gemini 桌面端，也不接入本地模型中枢网关（如 Magpie）？直接双击对应启动器即可开箱即用，无需打开「环境配置」，也无需安装 ProxiFyre。** 直接连接远程 API 不算本地网关。

| 目标 | 启动入口 | 模式 |
|---|---|---|
| Google Antigravity 桌面版 | `Antigravity-Proxy.exe` | GUI |
| Google Antigravity CLI (`agy`) | `Agy-Proxy.exe` | CLI，同终端 |
| OpenAI Codex CLI | `Codex-Proxy.exe` | CLI，同终端 |
| Claude Code CLI | `ClaudeCode-Proxy.exe` | CLI，同终端 |
| ChatGPT 桌面端（OpenAI.Codex） | `ChatGPT-Proxy.exe` | GUI |
| Google Gemini 桌面版 | `Gemini-Proxy.exe` | GUI |
| xAI Grok Build（TUI/CLI） | `GrokBuild-Proxy.exe` | CLI，同终端 |
| Claude 桌面版（Claude Code GUI） | `Claude-App-Proxy.exe` | GUI，**实验性** |
| xAI Grok 桌面版（Grok Build GUI） | `Grok-App-Proxy.exe` | GUI，**实验性** |

### 检测、设置与迁移

- 管理工具启动时仅检查本机。点击「联网检测」或双击 `环境检测.cmd` 才会通过代理测试 Google 和 ChatGPT，并检查识别到的本地模型接口。连接测试不能证明登录成功或所有流量都经过代理。分享问题时优先使用「复制脱敏报告」，报告含应用名称、状态和端口，不含路径、命令行或凭据。
- 在「代理设置」调整本机主备端口，默认 7897、12450。Gemini 与网关中转使用 SOCKS5。勾选普通应用使用主备端口后，其他入口按顺序检查这两个 HTTP 或 mixed 端口，均不可用时停止。未勾选时保持原自动探测逻辑。已运行的中转如提示配置变化，请保存工作后注销并重新登录 Windows。
- 重启策略默认为自动，可改为询问或保留旧实例。网关预检失败时保留旧窗口。显式 `-Restart` 仍会请求重启整个目标进程树。Gemini 默认复用运行中的实例，`-Restart`、`-NoRestart` 和 `-DryRun` 均不会切换到系统代理，系统代理参数须配合 `-SystemProxy`。
- CLI 启动日志写入标准错误，标准输出留给目标程序。可以用 `-ReagyWorkingDirectory "D:\Projects"` 指定工作目录。右键菜单仅在用户主动添加时写入当前用户的 `Software\Classes\Directory\Background\shell`。在文件夹空白处右键，Windows 11 可能需要选择「显示更多选项」。
- 升级前通过工具页移除本目录的菜单和快捷方式，导出主备端口和重启策略。在新目录导入后点击保存。保存时会保留上一份 `settings.json.bak`。固定代理文件可能含凭据，需单独迁移。检查更新仅按需查询 GitHub 正式发布标签，不自动安装。清理快捷方式和菜单不会卸载共享服务或驱动。

### 环境配置（仅 Gemini 桌面端默认模式或本地模型中枢网关需要）

1. 启动本地 SOCKS5 代理，监听 `7897` 或 `12450`。首次使用双击项目根目录的 **`环境配置.cmd`**，按提示确认管理员权限。
2. 等待窗口显示 `Ready`。脚本复用已有组件，按需安装 [ProxiFyre 2.11.0](https://github.com/wiresock/proxifyre/releases/tag/v2.11.0) 和 Windows Packet Filter，准备 Mihomo 中转并测试连通性。已有配置不兼容时会停止并保留原文件。若安装器提示重启，重启后再运行一次。 服务正常运行后，脚本会将 `ProxiFyreService` 的启动类型设为「自动」。已禁用的服务需先在 `services.msc` 中手动启用。开机时仅启动后台服务，Mihomo 中转仍由启动器按需启动。
3. 使用 [Gemini](#gemini-代理) 时打开 `Gemini-Proxy.exe`。使用[本地网关](#local-gateway)时无需安装 Gemini。符合条件的独立网关只需首次手动启动。

下载优先使用第三方 GitHub 加速站 `gh-proxy.com`，失败或 SHA-256 不匹配时改用 GitHub 官方地址，依次尝试本地代理和直连。仅使用与脚本内固定哈希一致的文件。官方安装器仍需联网获取缺少的依赖。环境配置不会安装上游代理客户端、修改系统代理或开启 TUN。


<details>
<summary>可选：手动指定代理</summary>

推荐使用代理客户端的 **HTTP 或 mixed 端口**。把 `proxy-url.example.txt` 复制为 `proxy-url.txt`，例如：

```text
http://127.0.0.1:7897
```

也支持带认证的 URL：

```text
http://username:password@127.0.0.1:7897
```

密码中的 `@`、`:`、`#`、`%` 等字符必须按 URL 规则编码。日志和 DryRun 输出会对凭据脱敏。

> 当前版本只支持 HTTP/HTTPS 代理，不支持 SOCKS。Claude Code 官方也不支持 SOCKS。

</details>

<details>
<summary>可选：检查代理连接（不会启动应用）</summary>

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-antigravity.ps1" -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-agy.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-chatgpt.ps1" -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-codex.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-claude-code.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-grokbuild.ps1" -ReagyDryRun
```

DryRun 会验证代理是否真的能完成 HTTP 请求，并显示目标路径、代理来源、环境变量键、启动参数、工作目录和（GUI）目标进程树大小。

</details>

<details>
<summary>可选：从终端启动或传入代理参数</summary>

```powershell
# Antigravity
.\Antigravity-Proxy.exe

# Antigravity CLI (agy)
.\Agy-Proxy.exe

# ChatGPT 桌面版（MSIX OpenAI.Codex / ChatGPT.exe）
.\ChatGPT-Proxy.exe

# Gemini
.\Gemini-Proxy.exe

# Codex CLI
.\Codex-Proxy.exe

# Claude Code CLI
.\ClaudeCode-Proxy.exe

# Grok Build（grok TUI）
.\GrokBuild-Proxy.exe

# Claude / Grok 桌面版（实验性：装了 app 才有用）
.\Claude-App-Proxy.exe
.\Grok-App-Proxy.exe
```

也可以直接指定代理，优先于配置文件：

```powershell
.\launch-antigravity.ps1 -ProxyUrl http://127.0.0.1:7897
.\launch-agy.ps1 -ReagyProxyUrl http://127.0.0.1:7897
.\launch-codex.ps1 -ReagyProxyUrl http://127.0.0.1:7897
.\launch-claude-code.ps1 -ReagyProxyUrl http://127.0.0.1:7897
.\launch-grokbuild.ps1 -ReagyProxyUrl http://127.0.0.1:7897
```

</details>

<a id="local-gateway"></a>
### 本地模型网关按需代理

**自动启动本地模型网关**

1. **首次登记**。完成环境配置，按下表指定当前客户端的本地模型地址，例如 `http://127.0.0.1:9137/custom/v1`。先启动网关，再打开客户端对应的 `*-Proxy.exe`。启动器验证监听进程和模型接口，应用代理规则后登记实际监听的程序。
2. **日常使用**。直接打开原来的启动器。已运行的网关会被复用。端口空闲时，启动器核对客户端规则、接口地址、程序路径和 SHA-256，再用进程级代理启动网关并复查接口。更换地址、移动或更新程序后，手动启动一次以重新登记。
3. **适用范围**。支持当前 Windows 会话中可无参数启动的独立程序。Magpie 兼容 `gui` 和 `tray`，自动启动时使用托盘模式。依赖自定义参数、服务、容器或通用解释器的网关请自行启动。已运行的进程不会获得新的环境变量，首次切换前请结束请求并退出旧实例。

登记文件保存在 `%LOCALAPPDATA%\reagy\gateways`，只记录程序路径、文件哈希和是否可自动启动。文件名按规则和接口地址计算，不保存启动命令或密钥。ChatGPT 和 Codex CLI 共用登记规则。

Gemini 默认入口和自动启动的网关会收到 HTTP 代理变量。支持这些变量的组件可以交给中转解析域名；其他组件仍可能依赖本机 DNS。启动器不会启用全局 DNS 转发。

普通模式下，启动器只给目标进程设置代理。接入 Magpie 等独立网关后，真正连接上游的是网关进程。启动器会在启动时检查当前配置、监听进程和模型接口，确认后才通过 ProxiFyre 转发网关流量。

| 启动入口 | 如何判断本地网关 |
|---|---|
| ChatGPT、Codex CLI | 读取 `CODEX_HOME` 下的 `config.toml`（默认 `~/.codex/config.toml`）。OpenAI 使用 `openai_base_url`，自定义提供商使用选中 `model_provider` 的 `base_url`。只保存了未选中的本地提供商不会触发代理。 |
| Claude Code | 读取 `CLAUDE_CONFIG_DIR` 下的 `settings.json`（默认 `~/.claude/settings.json`）中的 `env.ANTHROPIC_BASE_URL`，其次读取进程环境变量 `ANTHROPIC_BASE_URL`。可用 `REAGY_CLAUDECODE_GATEWAY_URL` 优先指定。 |
| Claude 桌面版 | 手动指定 `REAGY_CLAUDEAPP_GATEWAY_URL` |
| Grok Build、Grok 桌面版 | 分别指定 `REAGY_GROKBUILD_GATEWAY_URL`、`REAGY_GROKAPP_GATEWAY_URL` |
| Antigravity、Agy CLI | 分别指定 `REAGY_ANTIGRAVITY_GATEWAY_URL`、`REAGY_AGYCLI_GATEWAY_URL` |
| Gemini 桌面版 | 使用下方单独的 Gemini 方案。默认依赖 ProxiFyre，也可显式选择 `-SystemProxy`。 |

**首次使用本地网关**

1. 按上方「环境配置」准备共享服务和中转。只使用网关时无需安装 Gemini。
2. 首次识别网关时，先在应用中配置地址并启动网关，再运行对应的 `*-Proxy.exe`。路径规则变化时，Windows 可能要求管理员确认。启动器备份 `app-config.json` 后重启服务，其他代理连接可能短暂中断。规则不变时无需重启。
3. 切换网关或更新程序后重新运行启动器。中继监听 `127.0.0.1:17897`，优先使用 Clash Verge 的 `7897`，备用端口为 `12450`。规则覆盖匹配完整路径的程序实例及其全部网络流量，无法只代理单次模型请求。

例如，Grok Build 已配置使用本地网关时，在同一个 PowerShell 窗口中运行以下命令。将示例地址替换为实际地址。`REAGY_*` 变量只告诉启动器检查哪个地址，不会修改应用自身的模型配置。

```powershell
$env:REAGY_GROKBUILD_GATEWAY_URL = 'http://127.0.0.1:3425/v1'
.\GrokBuild-Proxy.exe
```

**未配置本地网关时**，普通入口跳过网关规则和中转，不删除已有规则或停止共享服务。若已配置的网关离线且不满足自动启动条件，请手动启动它或切回官方服务。

<details>
<summary>检测范围与排查</summary>

- 运行 `.\sync-gateway-proxifyre.ps1 -Harness CodexCli` 可预览识别结果，不写配置。可将 `CodexCli` 换成 `ChatGPT`、`ClaudeCode` 等。无输出通常表示没有匹配的网关。
- 仅检查 `localhost`、`127.0.0.1`、`[::1]` 上端口不低于 1024 的 HTTP(S) 地址，排除已配置的主备端口和 17897。探测 `/v1/models` 或配置路径下的 `/models` 时不发送密钥、不跟随重定向。无法确认的接口、常见共享运行时和系统进程会跳过。
- Codex 支持单行字符串、`profile`、常见的 `-p` 和 `-c model_provider=...`。含多行字符串的 TOML 和直接通过 `-c` 覆盖地址的情况会跳过同步。Claude Code 的项目配置和组织策略未解析。启动器不会持续监控应用内的模型切换。

</details>


### Gemini 代理

Gemini 1.29.2 遇到 Chromium 的 `--proxy-server` 参数会退出。ProxiFyre 按进程名转发 TCP 和 UDP，Windows 系统代理和 TUN 可保持关闭。

1. 安装 Gemini，首次使用按上方「环境配置」操作。
2. 启动 Clash Verge 的本地 SOCKS5 监听（默认端口 `7897`）。如有备用代理，可让它监听 `12450`。
3. 双击 `Gemini-Proxy.exe`。首次创建配置或启动服务时，请确认 Windows 管理员提示。

中转只监听 `127.0.0.1:17897`，优先使用 Clash Verge，备用端口为 12450。启动器保留已有配置。如需手动添加规则，请将 Gemini.exe、GeminiConnector.exe、GeminiAppLauncher.exe 和 GeminiCrashpadHandler.exe 的 TCP/UDP 转发到上述 SOCKS5 端口，重启 ProxiFyre 服务。只要进程名不变，更新 Gemini 后无需修改路径。

从 NetDetour 迁移时，先停用旧的 Gemini 规则，再用原来的 `Gemini-Proxy.exe` 启动。默认入口不再需要 NetDetour。仍需使用旧方案时可显式传入 `-NetDetour`。

如果 Gemini 显示离线，先运行 `.\Gemini-Proxy.exe -DryRun` 检查程序路径和依赖。该命令不会启动服务或测试网络。正常启动后，检查 `ProxiFyreService` 是否运行，再查看本机 `%LOCALAPPDATA%\reagy\gemini-relay\relay.log`。日志可能包含访问记录，请勿直接上传。

需要独立浏览器完成首次授权时，打开桌面的 **Gemini Login (Proxy)**，或运行 `.\Gemini-Proxy.exe -LoginBrowser`。在该 Chrome 或 Edge 窗口打开 Gemini 发起的 Google 授权链接。`localhost` 回调走本机。

#### 已有 Windows 系统代理

运行 `.\Gemini-Proxy.exe -SystemProxy` 时，启动器检查当前 Windows 用户已启用的固定 HTTPS 代理，检查通过后启动 Gemini。代理解析顺序仅适用于其他目标。

已经使用 Windows 系统代理的用户可以在当前 Windows 用户下执行一次以下脚本，使 Gemini 的原生登录模块也读取系统代理：

```powershell
.\enable-gemini-login-proxy.ps1
```

脚本在 `%LOCALAPPDATA%\Google\Gemini\Config\sys_preferences.json` 中启用 `EnableProxyResolver`。完全退出 Gemini（包括托盘）后再启动，以应用该设置。登录和令牌刷新共用系统代理。参考 [Gemini 社区的登录问题说明](https://support.google.com/gemini/thread/481986845/windows-app-v1-27-4-v1-29-2-oauth-login-loop-behind-windows-system-proxy-6s-timeout?hl=en-AU)。

## 2. 代理解析顺序

优先级从高到低：

1. `-ProxyUrl`（CLI 包装脚本里是 `-ReagyProxyUrl`）
2. `-Port`（兼容原脚本；CLI 里是 `-ReagyPort`）
3. `proxy-url.txt`，其次兼容 `proxy-port.txt`
4. 可选的 `settings.json` 主备端口（仅在 `usePair` 为 `true` 且允许自动探测时生效，失败即停止）
5. 当前进程环境变量 `HTTPS_PROXY` / `HTTP_PROXY` / `ALL_PROXY`
6. Windows 当前用户系统代理
7. 经过真实 HTTP 验证的常见本地端口

与旧版不同：

- Grok Build（Rust/reqwest）同样读 `HTTPS_PROXY`/`HTTP_PROXY`/`ALL_PROXY`/`NO_PROXY`：实测经启动器拉起后，隧道 `CONNECT api.x.ai:443` 确实打到注入的代理上（`tests\Grok-Proxy-Test.ps1`）。
- **显式配置文件中的代理不可用时会直接报错**，不会悄悄切换到另一个代理，避免流量走到非预期出口。
- 端口“开着”不等于“能用”：如果 TCP 通但 HTTP 探测失败，错误信息会点名是哪个端口在监听但验证失败（通常是代理客户端节点挂/规则拦截），并提示可以 `-NoProbe` 跳过验证。

## 3. 常用参数

| 参数 | 说明 |
|---|---|
| `-ProxyUrl <url>` | 完整 HTTP/HTTPS 代理 URL |
| `-Port <port>` | 使用 `-ProxyHost` 和端口构造 HTTP 代理 |
| `-ProxyHost <host>` | 默认 `127.0.0.1` |
| `-ConfigFile <path>` | 自定义代理配置文件（文件不存在或没有 URL 会直接报错） |
| `-NoAutoDetect` | 禁止环境变量、系统代理和常见端口回退 |
| `-NoProbe` | 跳过 curl HTTP 验证，仅检查 TCP 端口 |
| `-ProbeUrl <url>` | 指定唯一探测地址。ChatGPT 默认先测 `chatgpt.com/robots.txt`，失败再测 Google。探测通过只表示代理可达，不能验证登录或模型对话。 |
| `-TargetPath <path>` | 手动指定目标 exe/命令路径 |
| `-DryRun` | 只显示解析和启动计划 |
| `-Restart` | 仅 GUI：强制关闭目标**整个进程树**后重启 |
| `-NoRestart` | 仅 GUI：遇到无代理/异代理实例时不自动重启，直接以退出码 `4` 退出 |
| `-NoChromiumProxy` | 仅 GUI：不传 `--proxy-server` |
| `-TargetArgs <array>` | 透传给目标程序的参数（通用核心 `launch-proxy.ps1`） |

### 目标参数怎么传

包装脚本**故意没有 `param()` 块**（原因见 `reagy-args.ps1` 顶部注释：声明参数会把 `exec`、`/c` 此类位置参数绑到 `-Port` 上并报类型转换错误，还会在脚本执行前拒绝裸 `--`）。包装脚本自己解析 `$args`：启动器开关归启动器，其余原样交给目标程序。所以位置参数、带空格的参数、裸 `--` 都能透传：

```powershell
.\launch-codex.ps1 exec "hello world"
.\launch-codex.ps1 -- model
.\launch-claude-code.ps1 -p "你好"
.\launch-antigravity.ps1 --user-data-dir=C:\tmp\ag
.\launch-grokbuild.ps1 -p "你好"
.\launch-grokbuild.ps1 --model grok-4.6
```

需要显式数组时，`-ReagyTargetArgs` 之后的所有参数都会原样给目标（等价于“把剩下的都当目标参数”）：

```powershell
.\launch-codex.ps1 -ReagyTargetArgs -- model o3
```

也可以直接调用通用核心：

```powershell
.\launch-proxy.ps1 -Target CodexCli -TargetArgs @('--', 'model', 'o3')
```

> 旧写法 `-ExtraArgs "..."` 已移除：目标参数直接写在命令行末尾即可。

## 4. 安全与正确性改进

- 代理探测使用 `curl.exe` 发起真实 HTTP 请求，不再把“TCP 端口开放”误判为“HTTP 代理可用”。
- 自动端口列表移除了常见的 SOCKS/API 端口，降低误选概率；探测前先做 300ms TCP 预检，没开代理时不再静默等 9 秒。
- GUI 启动通过无控制台跳板（`bin\reagy-spawn.exe`）+ `DETACHED_PROCESS` / `CREATE_NEW_PROCESS_GROUP` 创建完全脱离终端的子进程树，不修改当前 PowerShell 的 `$env:`，关闭 `cmd`/终端窗口不会连带关掉 Antigravity 或其他桌面端。
- CLI 启动临时修改环境并在 `finally` 中恢复，退出码原样返回；`*-Proxy.exe` 保留调用者当前工作目录。
- **清除 `ELECTRON_RUN_AS_NODE`**：从 Electron 程序（或其内嵌终端）启动时该变量会让 `Antigravity.exe` 当 Node 跑、瞬间退出，表现为“双击没反应”。旧版处理过，改进版一度丢失，2026-12-02 已恢复。
- **`-Restart` 使用真实进程树**：父 PID 取自 `Win32_Process`（`System.Diagnostics.Process` 根本没有 `ParentProcessId`，`$_.ParentProcessId` 恒为空，树永远只有主进程）。修复前强杀只会杀主进程，`language_server.exe` 会残留。
- **参数透传修复**：包装脚本不再有 `param()` 块，位置参数不再误绑到 `-Port`，裸 `--` 也不再在绑定阶段报 `AmbiguousParameter`。
- 用法错误（`-ProxyUrl` 与 `-Port` 同时给、`-Restart` 用在 CLI 上）按退出码 2 处理，不再混进代理错误。
- GUI 参数和日志不写入代理密码。
- DryRun 不写日志、不修改环境、不启动目标。

## 5. 边界

- 只覆盖从本启动器启动的进程树。
- 应用内更新后如果由 updater 重新拉起并丢失了 `--proxy-server` / 环境变量，再点一次对应的 `*-Proxy.exe`（或 `_cmd-legacy\*.cmd`）即可自动清理无代理进程树并用代理重启，无需先手动关闭窗口。
- ChatGPT 桌面端（Microsoft Store / MSIX 包 `OpenAI.Codex`，主程序 `app\ChatGPT.exe`）通过注册表 `AppModel\Repository\Packages` 与 `Get-AppxPackage` 自动定位，并使用应用执行别名 `%LOCALAPPDATA%\Microsoft\WindowsApps\chatgpt-desktop.exe` 拉起（避免直接启动 `WindowsApps` 目录触发“拒绝访问”），重拉时会一并重启并注入其子进程树（含 `codex.exe app-server` / `exec-server`）；独立的 `codex-windows-sandbox-service.exe` 系统服务不受影响。
- Claude Desktop 托管会话、IDE 扩展和后台 agents 不一定继承终端环境；这些场景应使用应用自己的用户级配置或企业启动器。
- 代理软件必须提供 HTTP/mixed 端口；仅提供 SOCKS 时请先在代理软件中开启 HTTP/mixed 监听。
- **Claude App / Grok App 是实验性 GUI 适配器**：尚未在真实桌面端上做端到端实测；适配器只在检测到对应 app（或给了 `-TargetPath`）时启动，并给子进程注入 `HTTP(S)_PROXY`/`NO_PROXY` + Chromium `--proxy-server` + `ELECTRON_GET_USE_PROXY=1`。**app 自身是否真的走代理取决于它的网络栈**，请用 DryRun 看计划、再用代理软件日志确认。
- Grok Build 默认不走 leader 模式（`[cli] use_leader = true` 才走）。一旦开 leader，长驻 leader 进程只在它自己启动时读环境变量，后续 `grok` 复用 leader 的代理设置 —— 要换代理请先 `grok leader kill` 再用本启动器拉起。

## 6. 日志与退出码

日志：`%LOCALAPPDATA%\reagy\launcher.log`（超过 1MB 自动轮转为 `.old`）

| 退出码 | 含义 |
|---|---|
| `0` | 成功 |
| `2` | 目标未找到、目标参数无效、用法错误（如 `-Restart` 用于 CLI、`-ProxyUrl` 与 `-Port` 冲突） |
| `3` | 代理无效或不可用（含“端口监听但探测失败”） |
| `4` | 保留旧实例、取消重启或检测到冲突 |
| `5` | 网关预检、中转或应用启动失败 |
| 其他 | CLI 目标自身的退出码 |

## 7. 快捷方式

推荐直接在管理工具中创建。批量操作默认跳过同名项，`-Force` 会覆盖。使用 `-Target GeminiLogin` 单独创建登录浏览器快捷方式，使用 `-All -Remove` 清理指向本目录且名称、参数和描述仍匹配的默认快捷方式。

```powershell
.\install-shortcut.ps1 -All -InstalledOnly -SyncIcons -Force   # 仅对当前系统已检测到的目标创建快捷方式，并先同步官方图标
.\install-shortcut.ps1 -All -Force                             # 为所有入口创建快捷方式
.\install-shortcut.ps1 -Target GrokBuild                       # 单个
```

> 图标说明：所有快捷方式的图标统一指向同目录下的 `*-Proxy.exe`（与直接看文件夹、手动右键建快捷方式完全一致）。运行 `.\build-launchers.ps1`（或带 `-SyncIcons`）时会自动从当前系统已安装的目标 `.exe` 提取完整多尺寸官方图标编入 `*-Proxy.exe`；未安装或无内嵌图标的 CLI 目标（如 `grok.exe`、`agy.exe`）会自动复用同品牌应用图标或回退 `icons\` 下的兜底 `.ico`。若要强制只用仓库自带兜底图标，可传 `.\build-launchers.ps1 -UseBundledIcons`。

生成的桌面快捷方式：

| 快捷方式 | 指向 | 图标 |
|---|---|---|
| Antigravity (Proxy) | `Antigravity-Proxy.exe` | 入口 exe 内嵌 `icons\antigravity.ico` |
| Antigravity CLI (Proxy) | `Agy-Proxy.exe` | 入口 exe 内嵌 `icons\antigravity.ico` |
| Codex (Proxy) | `Codex-Proxy.exe` | 入口 exe 内嵌 `icons\codex.ico`（官方 Codex logo） |
| Claude Code (Proxy) | `ClaudeCode-Proxy.exe` | 入口 exe 内嵌 `icons\claude.ico`（官方 Claude logo） |
| Grok Build (Proxy) | `GrokBuild-Proxy.exe` | 入口 exe 内嵌 `icons\grok.ico`（官方 Grok logo；`grok.exe` 本身没图标） |
| ChatGPT (Proxy) | `ChatGPT-Proxy.exe` | 入口 exe 自动同步 `ChatGPT.exe` 官方图标（兜底 `icons\codex.ico`） |
| Gemini (Proxy) | `Gemini-Proxy.exe` | 入口 exe 自动同步 Gemini 图标（兜底 `icons\gemini.ico`） |
| Claude Code GUI (Proxy) | `Claude-App-Proxy.exe` | 入口 exe 内嵌 `icons\claude-gui.ico`（角标小显示器） |
| Grok Build GUI (Proxy) | `Grok-App-Proxy.exe` | 入口 exe 内嵌 `icons\grok-gui.ico`（角标小显示器） |

**为什么入口是 .exe 而不是 .cmd**：Windows 只按扩展名给 `.cmd` 配一个全局图标，没法给单个 `.cmd` 指定图标。所以每个入口编译成一个很小的 `*-Proxy.exe`（约 32–47 KB），把品牌 ico 用 `/win32icon` 嵌进去，运行时只做两件事：把 argv 原样转给同目录的 `launch-*.ps1`，转发退出码，非 0 时 pause。原 `.cmd` 入口（含 `Grok-App-Proxy.cmd` 与 `Claude-App-Proxy.cmd`）全部保留在 `_cmd-legacy\` 里，已修复父目录路径定位，无论留在 `_cmd-legacy\` 还是复制到根目录均可双击或在终端运行。

**注意**：所有 `.exe` 用 .NET Framework 的 `csc.exe` 编译，运行需要目标机器有 .NET Framework 4.x（Windows 10/11 自带）。改了 `launch-*.ps1` 不需要重新编译；改了图标或 C# 源码，跑一遍 `build-launchers.ps1`。

## 8. 自测

源码目录下运行 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build-release.ps1` 生成 `dist\Agent-Proxy-Windows.zip`。用 `-Rebuild` 可先用内置图标重新编译启动器。再运行 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Portable-Test.ps1 -Manager` 检查解压布局、管理工具、主备切换、JSON 输出和网关失败保护。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Smoke-Test.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Restart-Tree-Test.ps1"
```

- `Smoke-Test.ps1`：启动临时 mock HTTP 代理，验证代理探测、GUI DryRun（含目标进程树/尾部参数）、CLI 环境注入与退出码、参数透传（`--model`、裸 `--`、位置参数、`-p`、`-ReagyTargetArgs`）、`ELECTRON_RUN_AS_NODE` 不泄漏、无效代理拒绝。
- `Restart-Tree-Test.ps1`：起一个带子进程的假 GUI 目标，验证 `-Restart` 关掉的是“主进程 + 子进程”，不是只关主进程。
- `Grok-Proxy-Test.ps1`：起一个只记录 CONNECT 的本地监听，用假 `XAI_API_KEY` 通过启动器拉起真实 `grok`，断言它确实把 `api.x.ai:443` 的隧道打到了注入的代理上（不需要真外网）。grok 不在 PATH 时自动 SKIP。

## 9. 目录文件

| 文件 | 作用 |
|---|---|
| `launch-proxy.ps1` | 通用核心：代理解析/验证、环境注入、启动、退出码 |
| `reagy-args.ps1` | 包装脚本共用的 `$args` 解析器 |
| `reagy-targets.ps1` | 各平台/注册表/快捷方式自动路径发现与 Win32 PE 官方图标提取 |
| `launch-antigravity.ps1` / `launch-chatgpt.ps1` / `launch-gemini.ps1` | GUI 包装脚本 |
| `enable-gemini-login-proxy.ps1` | 为 Gemini 的原生登录和令牌刷新启用系统代理解析 |
| `launch-agy.ps1` / `launch-codex.ps1` / `launch-claude-code.ps1` / `launch-grokbuild.ps1` | CLI 包装脚本 |
| `launch-claude-app.ps1` / `launch-grok-app.ps1` | 实验性 GUI 包装脚本（Claude / Grok 桌面版） |
| `*-Proxy.exe` | 双击入口：内嵌品牌图标的小启动器，转发 argv 到 `launch-*.ps1`，非 0 退出时 pause |
| `bin\reagy-spawn.exe` | 无控制台 GUI 跳板：使桌面目标彻底脱离调用终端的控制台与进程组 |
| `src\launchers\*.cs` | 入口 exe、共享 `ProxyEntry.cs` 与 `reagy-spawn.exe` 的 C# 源码 |
| `build-launchers.ps1` | 用 csc 重新编译 `bin\reagy-spawn.exe` 与入口 exe |
| `_cmd-legacy\` | 8 个目标的 `.cmd` 入口（保留兼容，可直接双击或在终端运行） |
| `install-shortcut.ps1` | 建桌面快捷方式 |
| `proxy-url.example.txt` | 代理配置示例 |
| `tests\*.ps1` | 自测脚本（Smoke / Restart-Tree / Grok-Proxy / Detached-Gui） |
| `icons\` | 品牌图标：官方 logo 的 SVG 源、256px PNG 预览、多尺寸 `.ico`（`exe-icons-sheet.png` 是入口 exe 的图标对照图） |

> 维护注意：所有 `.ps1` 与 `.cmd` 是 **纯 ASCII + LF、无 BOM**；`.exe` 由 `build-launchers.ps1` 编译。Windows PowerShell 5.1 对无 BOM 文件按 ANSI 读取，往这些脚本里加中文注释时必须另存为 UTF-8 with BOM，否则会读成乱码。

## 10. 变更记录（2026-12-02）

1. **进程树是假的**：`Get-TargetProcessTree` 依赖 `$_.ParentProcessId`，而 `System.Diagnostics.Process` 在 PS 5.1 与 .NET 10 上都没有这个属性 → 子进程集合恒为空，`-Restart` 只杀主进程，`language_server.exe` 残留。改为用 `Get-CimInstance Win32_Process` 建父 PID 映射；`PID`、`ParentProcessId` 都走 CIM。
2. **`ELECTRON_RUN_AS_NODE` 泄漏**：父进程带该变量时，GUI 子进程原样继承 → `Antigravity.exe` 当 Node 跑、立刻退出。启动器启动时先清掉该变量。
3. **裸 `--` 与位置参数**：包装脚本的 `param()` 块让 `model-o3`、`exec`、`/c` 这类参数绑到 `-Port` 上并报类型转换错误，`--` 则在绑定阶段直接报 `can't process parameter ''`。包装脚本改为无 `param()` + 共用 `reagy-args.ps1` 手工解析；GUI 包装脚本同样处理，`--user-data-dir` 这类尾部参数不再被吞。
4. **没开代理时空等 9 秒且无输出**：自动探测从“12 个端口 × 700ms 超时”改为“300ms TCP 预检 + 命中才做 HTTP 探测”，并在开始探测前打印一行提示，大幅缩短未开代理时的等待耗时。
5. **提示不准确**：端口开着但探测失败时，原先只说 “No usable HTTP proxy found / Start the proxy client”。现在点名端口并解释可能是节点/规则问题，提示 `-NoProbe`。
6. **配置与用法错误**：`-ConfigFile` 指向不存在的文件、或文件里没有代理 URL，现在直接报错（原先静默回退 auto-detect）；`-ProxyUrl` 与 `-Port` 冲突、`-Restart` 用于 CLI 现在按用法错误返回 2。
7. `install-shortcut.ps1`：同名快捷方式存在时，错误信息会显示它当前指向的目标（避免误以为要覆盖别的入口）。

8. **新增 Grok Build 目标**（2026-12-02 晚）：`grok`（xAI Grok Build TUI，Rust/reqwest）实测认 `HTTPS_PROXY`/`HTTP_PROXY`/`ALL_PROXY`/`NO_PROXY`：用只记录 CONNECT 的本地监听 + 假 `XAI_API_KEY`，经启动器拉起后抓到 `CONNECT api.x.ai:443`，因此按 CLI 目标接入（`GrokBuild` + `launch-grokbuild.ps1` + `GrokBuild-Proxy.exe`）。Grok Build 文档中的 `proxy_endpoint` 只是 `web_fetch` 工具的 egress 配置，不是全局代理。

9. **桌面快捷方式 + 品牌图标**（2026-12-02 深夜）：`install-shortcut.ps1` 扩展到多个目标并支持 `-All`，图标优先用应用 exe、缺失时用 `icons\` 下生成的 ico。针对无内嵌图标的 CLI 目标及兜底图标，取 Iconify 的官方 logo（`logos:codex` / `logos:claude-icon` / `logos:grok-icon`），用 svglib 渲染成白底圆角瓦片 + 品牌色 logo，再用 Pillow 生成 16–256 多尺寸 ico。

10. **把入口从 .cmd 换成带图标的 .exe**（2026-12-02 晚补）：`.cmd` 在资源管理器里只能用扩展名的全局图标，不能单文件设图标。于是用 `build-launchers.ps1` 把 5 个入口编译成 `*-Proxy.exe`，内嵌品牌 ico，转发 argv 和退出码；原 `.cmd` 移入 `_cmd-legacy\`。桌面快捷方式改为直接指向 .exe，图标随之继承。

11. **Claude / Grok 的 GUI 适配器（实验性）**：新增目标 `ClaudeApp`、`GrokApp` 与入口 `Claude-App-Proxy.exe`、`Grok-App-Proxy.exe`。查找路径是尽力而为（`%LOCALAPPDATA%`、`Programs` 递归、`WindowsApps`），装不到就报错并提示 `-TargetPath`；因为它们和 Codex App 一样属于“桌面端 + Electron”，文档统一标注**实验性**。图标在品牌 logo 右下角加小显示器角标，和 CLI 入口区分。

12. **GUI 彻底脱离终端 + `.cmd` 修复（2026-12-03）**：
    - **关掉 cmd 窗口不再杀掉 Antigravity**：原 `Start-GuiTarget` 用 `ProcessStartInfo(UseShellExecute=$false, CreateNoWindow=$true)` 并睡眠 1 秒，导致 GUI 进程继承控制台句柄且 `AttachConsole(-1)` 挂载到父进程终端，关闭 cmd 时整棵树被杀。现改由无控制台跳板 `bin\reagy-spawn.exe`（`DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP` + `bInheritHandles=false` + `CREATE_BREAKAWAY_FROM_JOB` 回退）拉起桌面目标，`AttachConsole(-1)` 失败且不继承句柄；新增 `tests\Detached-Gui-Test.ps1` 验证。
    - **修复 `_cmd-legacy\*.cmd`**：原文件全部写死 `"%~dp0launch-*.ps1"` 且尾部用 `exit 0`，在 `_cmd-legacy\` 目录中找不到脚本且会关闭交互式 cmd；现改为自动查找同目录或上级目录并 `exit /b 0`，同时补齐 `Grok-App-Proxy.cmd` 与 `Claude-App-Proxy.cmd`。
    - **细节修复**：`ConvertTo-ProxyUri` 的 `$uri.Path`（恒为空）改为 `$uri.AbsolutePath`；`ProxyEntry.cs` 不再覆盖 `WorkingDirectory` 以便 CLI 入口保留调用目录；`Test-HttpProxy` 与 CLI 调用期间临时设 `Continue` 避免 stderr `2>&1` 误触发终止错误；`Merge-NoProxy` 过滤 Windows `<local>`；`Stop-TargetTree` 捕获初始树 PID+StartTime 防止主进程先退出时子进程遗漏。

> 测试基线：Windows 10/11 + Windows PowerShell 5.1，全部自测脚本在本地 mock 代理下通过。

13. **不开系统代理时的探测提速、同代理复用与 `agy` CLI 接入（2026-12-09）**：
    - **并发 TCP 预检 + 端口去重**：`$commonPorts` 改用并发 `Get-OpenTcpPorts`（300ms 一轮覆盖全部候选端口，不再逐个串行等 300ms），默认 `ProbeTimeoutSec` 从 8s 降到 4s；环境变量/`system-proxy` 探测失败过的 `Host:Port` 不再被 `$commonPorts` 重复探测；系统代理关闭时仍会把注册表里残留的 `ProxyServer` 端口作为兜底候选加入末尾。
    - **GUI 同代理不打断 + 无/异代理自动重启**：当 `Antigravity` 等 GUI 目标已经在运行且命令行里已带相同的 `--proxy-server=<SafeUrl>` 时，再次运行直接交由已有实例处理、不杀当前会话（如需强制重开可传 `-Restart`）；若发现已在运行但没有 `--proxy-server`（例如应用内更新重启后）或代理地址不同，**所有 `*-Proxy.exe`、`_cmd-legacy\*.cmd` 与包装脚本默认自动关闭旧进程树并用新代理重拉**（不再卡退出码 `4`，需要严格阻止重启时可显式传 `-NoRestart`）。
    - **开箱即用路径发现 + 官方图标自动同步 + `-InstalledOnly`**：新增 [reagy-targets.ps1](reagy-targets.ps1)，GUI/CLI 发现新增 Windows 卸载注册表、`App Paths`、桌面/开始菜单 `.lnk` 以及常见包管理路径（`npm`/`pnpm`/`.local/bin`/`.cargo/bin`）；`build-launchers.ps1` 默认从当前系统已安装目标自动提取完整多尺寸 PE 官方图标编入 `*-Proxy.exe`（保持 `.exe` 与所有快捷方式来源 100% 一致，无内嵌图标的 CLI 自动回退同品牌或 `icons\` 兜底）；`install-shortcut.ps1` 新增 `-InstalledOnly` 与 `-SyncIcons`。
    - **`NO_PROXY` CIDR 规范化**：将 Windows `ProxyOverride` 里的 `127.*`、`192.168.*`、`10.*`、`169.254.*`、`172.16-31.*`、`*.domain` 规范化为标准 `NO_PROXY` 格式（`127.0.0.0/8`、`192.168.0.0/16`、`.domain` 等），并默认包含 `127.0.0.0/8`；`Antigravity` 同样注入 `ELECTRON_GET_USE_PROXY=true`。
    - **新增 `AgyCli` 目标**：接入 `agy.exe`（`launch-agy.ps1`、`Agy-Proxy.exe`、`_cmd-legacy\Agy-Proxy.cmd`、`install-shortcut.ps1 -Target AgyCli`），实测经代理环境变量可把 `CONNECT` 打到注入代理；全部 4 套测试（`Smoke-Test` / `Restart-Tree-Test` / `Detached-Gui-Test` / `Grok-Proxy-Test`）全 PASS。

## 许可证

[MIT](LICENSE)
