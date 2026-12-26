[简体中文](README.md) | [English](README.en.md)

# Agent-Proxy (reagy) — Windows Per-Process Proxy Launcher

## 1. Quick Start

Open **`Agent-Proxy.exe`** for a Chinese-language desktop manager with app discovery, a CLI working directory picker, diagnostics and shortcut management. Closing it leaves launched apps and any on-demand relay running. Independent launchers still work on their own.

Extract the portable ZIP to a writable folder. Keep `runtime` intact. Script paths in this guide assume the source tree. In the ZIP, scripts live under `runtime\` and EXEs, `settings.json` and proxy override files live at the top level. The manager syncs icons automatically. Full builds and tests require the source tree.

The manager runs local checks on opening. Use **联网检测** or `环境检测.cmd` for Google and ChatGPT probes via the proxy and checks of configured local model APIs. The shareable report includes app names, status and ports. It omits paths, credentials and command lines. A probe does not verify account access.

Use **代理设置** for local primary and backup SOCKS5 ports (defaults 7897 and 12450). Enabling `usePair` also limits ordinary auto-discovery to these two ports in order, which must support HTTP or mixed traffic. Explicit proxies retain priority. If an active relay reports changed settings, save your work and sign out of Windows and back in. Choose automatic restart, ask first or preserve the running instance. Explicit `-Restart` takes precedence. Gemini uses the Windows proxy only with `-SystemProxy`.

CLI launch logs go to stderr. Set a folder with `-ReagyWorkingDirectory "D:\Projects"`. Optional Explorer background menus use the current user's registry and may appear under “Show more options”. Remove menus and shortcuts from the tools page before moving the folder. Import your exported port and restart settings and save them in the new folder. Migrate fixed proxy files separately. The update button checks GitHub release tags on demand without installing anything.

Extract the entire project, keep your local proxy client running, and **double-click the matching `*-Proxy.exe`** to launch an installed app. For example, double-click `ChatGPT-Proxy.exe` for ChatGPT.

**If you use neither Gemini desktop nor a local model gateway such as Magpie, skip `环境配置.cmd` and launch your app directly.** Remote API endpoints alone do not require ProxiFyre.

| Target | Entry | Mode |
|---|---|---|
| Google Antigravity Desktop | `Antigravity-Proxy.exe` | GUI |
| Google Antigravity CLI (`agy`) | `Agy-Proxy.exe` | CLI (same terminal) |
| OpenAI Codex CLI | `Codex-Proxy.exe` | CLI (same terminal) |
| Claude Code CLI | `ClaudeCode-Proxy.exe` | CLI (same terminal) |
| ChatGPT Desktop App (OpenAI.Codex) | `ChatGPT-Proxy.exe` | GUI |
| Google Gemini Desktop | `Gemini-Proxy.exe` | GUI |
| xAI Grok Build (TUI/CLI) | `GrokBuild-Proxy.exe` | CLI (same terminal) |
| Claude Desktop App (Claude Code GUI) | `Claude-App-Proxy.exe` | GUI (**experimental**) |
| xAI Grok Desktop App (Grok Build GUI) | `Grok-App-Proxy.exe` | GUI (**experimental**) |

### Optional environment setup for Gemini desktop and local model gateways

1. Start a local SOCKS5 proxy on `7897` or `12450`. Double-click **`环境配置.cmd`** in the project folder and approve elevation when prompted.
2. Wait for `Ready`. Setup reuses existing components, installs [ProxiFyre 2.11.0](https://github.com/wiresock/proxifyre/releases/tag/v2.11.0) and Windows Packet Filter when needed, prepares Mihomo and checks connectivity. It stops on incompatible configuration without overwriting it. If prompted to reboot, run setup again afterwards. Once the service is running, setup sets `ProxiFyreService` to Automatic. If disabled, enable it manually in `services.msc` first. Only the background service starts at boot. The launcher starts the Mihomo relay on demand.
3. Open `Gemini-Proxy.exe` for [Gemini](#proxying-gemini). [Local gateways](#local-gateway) do not require Gemini. Eligible standalone gateways need a manual start only for registration.

Downloads try the third-party accelerator `gh-proxy.com` first, then GitHub via local proxies and directly on failure or SHA-256 mismatch. Only files matching pinned hashes are used. The official installer may need internet access for dependencies. Setup does not install your upstream proxy client, change Windows proxy settings or enable TUN.


<details>
<summary>Optional: Set a proxy manually</summary>

Using the **HTTP or mixed port** of your proxy client is recommended. Copy `proxy-url.example.txt` to `proxy-url.txt`, for example:

```text
http://127.0.0.1:7897
```

Authenticated URLs are also supported:

```text
http://username:password@127.0.0.1:7897
```

Special characters in passwords such as `@`, `:`, `#`, `%` must be percent-encoded according to URL rules. Logs and DryRun output automatically redact credentials.

> Only HTTP/HTTPS proxies are supported; SOCKS is not supported (Claude Code officially does not support SOCKS either).

</details>

<details>
<summary>Optional: Check connectivity without launching an app</summary>

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-antigravity.ps1" -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-agy.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-chatgpt.ps1" -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-codex.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-claude-code.ps1" -ReagyDryRun
powershell -NoProfile -ExecutionPolicy Bypass -File ".\launch-grokbuild.ps1" -ReagyDryRun
```

DryRun verifies whether the proxy can actually complete an HTTP request, and prints the target path, proxy source, injected environment keys, launch arguments, working directory, and (for GUI targets) the existing process tree size.

</details>

<details>
<summary>Optional: Launch from a terminal or pass proxy options</summary>

```powershell
# Antigravity
.\Antigravity-Proxy.exe

# Antigravity CLI (agy)
.\Agy-Proxy.exe

# ChatGPT Desktop (MSIX OpenAI.Codex / ChatGPT.exe)
.\ChatGPT-Proxy.exe

# Gemini
.\Gemini-Proxy.exe

# Codex CLI
.\Codex-Proxy.exe

# Claude Code CLI
.\ClaudeCode-Proxy.exe

# Grok Build (grok TUI)
.\GrokBuild-Proxy.exe

# Claude / Grok Desktop (experimental: requires the desktop app to be installed)
.\Claude-App-Proxy.exe
.\Grok-App-Proxy.exe
```

You can also specify a proxy explicitly, overriding the config file:

```powershell
.\launch-antigravity.ps1 -ProxyUrl http://127.0.0.1:7897
.\launch-agy.ps1 -ReagyProxyUrl http://127.0.0.1:7897
.\launch-codex.ps1 -ReagyProxyUrl http://127.0.0.1:7897
.\launch-claude-code.ps1 -ReagyProxyUrl http://127.0.0.1:7897
.\launch-grokbuild.ps1 -ReagyProxyUrl http://127.0.0.1:7897
```

</details>

<a id="local-gateway"></a>
### On-demand proxying for local model gateways

**Local model gateway auto-start**

1. **Register once.** Complete environment setup and select a local model endpoint such as `http://127.0.0.1:9137/custom/v1` using the table below. Start the gateway, then open the matching `*-Proxy.exe`. The launcher checks the listener and model API, applies the proxy rule and registers the listening executable.
2. **Daily use.** Open the usual launcher. It reuses running gateways. When the port is free, it checks the client rule, endpoint, path and SHA-256 before starting the gateway with process-specific proxy settings and checking the API again. Register again after changing endpoints, moving or updating the executable.
3. **Scope.** Standalone programs in the current Windows session must start without arguments. Magpie also supports registration from `gui` or `tray` and starts in tray mode. Start services, containers, shared runtimes and programs requiring custom arguments yourself. Existing processes retain their environment. Finish active requests and quit old instances once when switching.

Records under `%LOCALAPPDATA%\reagy\gateways` contain only the executable path, file hash and auto-start eligibility. Filenames are derived from the rule and endpoint. Command lines and credentials are not saved. ChatGPT and Codex CLI share a registration rule.

New Gemini and auto-started gateway processes receive HTTP proxy variables. Components that honor them can delegate resolution to the relay. Other components may still depend on local DNS. The launcher does not enable global DNS forwarding.

Normally the launcher sets a proxy for the target process. With a separate gateway such as Magpie, the gateway opens the upstream connection. At launch, Agent-Proxy checks the selected endpoint, its local listener and the model API before routing the gateway through ProxiFyre.

| Launcher | Gateway selection |
|---|---|
| ChatGPT and Codex CLI | Read `config.toml` in `CODEX_HOME` (default `~/.codex`). OpenAI uses `openai_base_url`. Custom providers use the selected `model_provider` entry's `base_url`. Inactive entries are ignored. |
| Claude Code | Check `REAGY_CLAUDECODE_GATEWAY_URL`, then `env.ANTHROPIC_BASE_URL` in `settings.json` under `CLAUDE_CONFIG_DIR` (default `~/.claude`), then the process variable `ANTHROPIC_BASE_URL`. |
| Claude desktop | Set `REAGY_CLAUDEAPP_GATEWAY_URL` explicitly. |
| Grok Build and Grok desktop | Set `REAGY_GROKBUILD_GATEWAY_URL` or `REAGY_GROKAPP_GATEWAY_URL`, respectively. |
| Antigravity and Agy CLI | Set `REAGY_ANTIGRAVITY_GATEWAY_URL` or `REAGY_AGYCLI_GATEWAY_URL`, respectively. |
| Gemini desktop | Uses the separate setup below. ProxiFyre is required by default. Use `-SystemProxy` to select the Windows proxy. |

**First-time setup for a local gateway**

1. Run the optional environment setup above. Gateway mode does not require Gemini.
2. For initial discovery, configure the client, start the gateway, then run the corresponding `*-Proxy.exe`. Rule changes may trigger a Windows elevation prompt. The launcher backs up `app-config.json` and restarts the service only for changes. A restart may briefly interrupt other proxied connections.
3. Run the launcher again after switching or updating gateways. The relay listens on `127.0.0.1:17897`, preferring Clash Verge on `7897` with `12450` as backup. Full-path rules cover all network traffic from matching instances, including non-model requests.

For Grok Build already configured to use a local gateway, replace the example URL and run both commands in the same PowerShell window. The variable only tells the launcher where to check. It does not change the client's model settings.

```powershell
$env:REAGY_GROKBUILD_GATEWAY_URL = 'http://127.0.0.1:3425/v1'
.\GrokBuild-Proxy.exe
```

**Without a local gateway configured**, standard launchers skip gateway rules and relay startup. Existing rules and shared services remain untouched. If an offline gateway is ineligible for auto-start, start it manually or switch to the official service.

<details>
<summary>Detection limits and troubleshooting</summary>

- Preview without writing configuration using `.\sync-gateway-proxifyre.ps1 -Harness CodexCli`. Other examples include `ChatGPT` and `ClaudeCode`. No output usually means no matching gateway.
- Detection accepts HTTP(S) on `localhost`, `127.0.0.1` or `[::1]` at ports 1024 and above except 7897, 12450 and 17897. Probes use `/v1/models` or the configured path plus `/models`, without credentials or redirects. Unrecognized APIs, common shared runtimes and system processes are skipped.
- Codex supports single-line strings, `profile`, common `-p` and `-c model_provider=...` overrides. Multiline TOML strings and direct URL overrides via `-c` skip synchronization. Claude Code project settings and organization policies are not parsed. In-app model changes are not monitored after launch.

</details>


### Proxying Gemini

ProxiFyre routes Gemini TCP and UDP by executable name. TUN and the Windows system proxy can stay off.

1. Install Gemini and complete the environment setup above.
2. Start the local Clash Verge SOCKS5 listener on `7897`. An optional backup can listen on `12450`.
3. Open `Gemini-Proxy.exe`. Approve elevation to create the initial configuration or start the service.

The SOCKS5 relay listens on `127.0.0.1:17897`, preferring Clash Verge with port 12450 as backup. Existing configurations are preserved. If needed, manually route TCP/UDP for Gemini.exe, GeminiConnector.exe, GeminiAppLauncher.exe and GeminiCrashpadHandler.exe to the relay and restart ProxiFyre.

When migrating, disable the old Gemini rules in NetDetour and open the same `Gemini-Proxy.exe`. The default launcher no longer requires NetDetour. Use `-NetDetour` to select the legacy route.

If Gemini appears offline, run `.\Gemini-Proxy.exe -DryRun` to check paths and dependencies. This does not start services or test connectivity. After a normal launch, check `ProxiFyreService` and inspect `%LOCALAPPDATA%\reagy\gemini-relay\relay.log` locally. Avoid sharing raw logs because they can reveal browsing activity.

Open **Gemini Login (Proxy)** on the desktop or run `.\Gemini-Proxy.exe -LoginBrowser` to open an isolated Chrome or Edge profile for Gemini's authorization link. The local callback stays direct.

#### Using an existing Windows system proxy

Run `.\Gemini-Proxy.exe -SystemProxy` to check the current user's fixed Windows proxy for HTTPS and launch Gemini. The proxy resolution order below applies to the other targets.

If you already use the Windows system proxy, run this once as the Windows user who runs Gemini to enable proxy resolution for native sign-in:

```powershell
.\enable-gemini-login-proxy.ps1
```

This sets `EnableProxyResolver` in `%LOCALAPPDATA%\Google\Gemini\Config\sys_preferences.json`. Fully quit Gemini, including its tray process, and reopen it to apply the setting. Sign-in and token refreshes both use the Windows system proxy. See the [Gemini community report](https://support.google.com/gemini/thread/481986845/windows-app-v1-27-4-v1-29-2-oauth-login-loop-behind-windows-system-proxy-6s-timeout?hl=en-AU).

## 2. Proxy Resolution Order

From highest to lowest priority:

1. `-ProxyUrl` (`-ReagyProxyUrl` in CLI wrapper scripts)
2. `-Port` (legacy compatible; `-ReagyPort` in CLI wrappers)
3. `proxy-url.txt`, falling back to `proxy-port.txt`
4. Optional primary and backup ports if auto-detection is enabled and `usePair` is true. Failure stops the launch.
5. Current process environment variables `HTTPS_PROXY` / `HTTP_PROXY` / `ALL_PROXY`
6. Windows current-user system proxy
7. Common local ports verified via a real HTTP probe

Key behaviors:

- Grok Build (Rust/reqwest) also respects `HTTPS_PROXY`/`HTTP_PROXY`/`ALL_PROXY`/`NO_PROXY`, verified by capturing `CONNECT api.x.ai:443` through the launcher (`tests\Grok-Proxy-Test.ps1`).
- **Explicit proxy failures fail fast**: if a proxy configured in `proxy-url.txt` / `-ConfigFile` / `-ProxyUrl` is unusable, the launcher throws an error instead of silently falling back to another proxy.
- **Open TCP port != working proxy**: if TCP connects but the HTTP probe fails, the error message identifies which listening port failed verification (usually a dead proxy node or blocking rule) and suggests `-NoProbe` to bypass verification.

## 3. Common Options

| Option | Description |
|---|---|
| `-ProxyUrl <url>` | Full HTTP/HTTPS proxy URL |
| `-Port <port>` | Build an HTTP proxy URL from `-ProxyHost` and `<port>` |
| `-ProxyHost <host>` | Defaults to `127.0.0.1` |
| `-ConfigFile <path>` | Custom proxy config file (fails if missing or empty) |
| `-NoAutoDetect` | Disable fallback to env vars, system proxy, and common ports |
| `-NoProbe` | Skip `curl.exe` HTTP probe; only check TCP reachability |
| `-ProbeUrl <url>` | Override the probe with a single URL. ChatGPT tries `chatgpt.com/robots.txt` then Google by default. Success checks proxy connectivity only, not sign-in or model requests. |
| `-TargetPath <path>` | Manually specify target `.exe` or command path |
| `-DryRun` | Print resolved plan without launching |
| `-Restart` | GUI only: close the target's **entire process tree** and relaunch |
| `-NoRestart` | GUI only: exit with code `4` if an unproxied or differently proxied instance is running |
| `-NoChromiumProxy` | GUI only: omit `--proxy-server` |
| `-TargetArgs <array>` | Arguments forwarded to the target (core `launch-proxy.ps1`) |

### Passing Target Arguments

The wrapper scripts **intentionally have no `param()` block** (see `reagy-args.ps1` header comments: declaring `param()` causes positional arguments like `exec` or `/c` to bind to `-Port` and fail type conversion, and causes PowerShell to reject a bare `--` before the script runs). Instead, wrappers parse `$args` directly: launcher switches go to the launcher, and everything else is forwarded verbatim:

```powershell
.\launch-codex.ps1 exec "hello world"
.\launch-codex.ps1 -- model
.\launch-claude-code.ps1 -p "hello"
.\launch-antigravity.ps1 --user-data-dir=C:\tmp\ag
.\launch-grokbuild.ps1 -p "hello"
.\launch-grokbuild.ps1 --model grok-4.6
```

To explicitly pass everything remaining to the target, use `-ReagyTargetArgs`:

```powershell
.\launch-codex.ps1 -ReagyTargetArgs -- model o3
```

Or invoke the core script directly:

```powershell
.\launch-proxy.ps1 -Target CodexCli -TargetArgs @('--', 'model', 'o3')
```

> Legacy `-ExtraArgs "..."` is removed; simply append target arguments at the end of the command line.

## 4. Safety & Reliability Design

- HTTP probing uses `curl.exe` to perform a real HTTP request instead of mistaking an open TCP port for a working HTTP proxy.
- Common auto-detect ports exclude typical SOCKS/API ports; concurrent 300ms TCP pre-checks (`Get-OpenTcpPorts`) avoid waiting ~9 seconds when no proxy is running.
- GUI targets launch via the console-less trampoline `bin\reagy-spawn.exe` (`CREATE_NO_WINDOW` / `CREATE_NEW_PROCESS_GROUP` + `bInheritHandles=false` + `CREATE_BREAKAWAY_FROM_JOB` fallback), completely detaching from the caller's terminal so closing `cmd` or PowerShell will not kill the desktop app.
- CLI targets temporarily inject environment variables and restore them in a `finally` block, forwarding the exact exit code while preserving the caller's working directory.
- **Clears `ELECTRON_RUN_AS_NODE`**: when launched from an Electron app or its integrated terminal, this variable causes `Antigravity.exe` to run as plain Node and exit immediately. The launcher removes it before building child environments.
- **`-Restart` uses the real process tree**: parent PIDs are queried via `Win32_Process` (since `System.Diagnostics.Process` lacks `ParentProcessId`), ensuring child processes such as `language_server.exe` are cleanly terminated alongside the main window.
- Usage errors (e.g., passing both `-ProxyUrl` and `-Port`, or `-Restart` on a CLI target) return exit code `2`.
- GUI arguments and logs never store proxy passwords.
- DryRun never writes logs, mutates environment variables, or starts targets.

## 5. Limitations & Scope

- Only covers processes launched through this launcher.
- After an in-app self-update (where the updater relaunches the app without `--proxy-server` or proxy env vars), simply run the corresponding `*-Proxy.exe` (or `_cmd-legacy\*.cmd`) again—it will automatically restart the unproxied process tree with the proxy applied.
- ChatGPT Desktop App (Microsoft Store / MSIX package `OpenAI.Codex`, executable `app\ChatGPT.exe`) is auto-discovered via `Get-AppxPackage` and the `AppModel\Repository\Packages` registry key, and launched via its App Execution Alias (`%LOCALAPPDATA%\Microsoft\WindowsApps\chatgpt-desktop.exe`) to avoid Windows `Access is denied` errors on direct `WindowsApps` execution. Relaunching restarts and injects its entire child process tree (including `codex.exe app-server` / `exec-server`) without touching the separate `codex-windows-sandbox-service.exe` system service.
- Claude Desktop managed sessions, IDE extensions, and background agents may not inherit terminal environment variables; configure those via the app's own user settings or enterprise launcher.
- Your proxy client must provide an HTTP/mixed port; if it only exposes SOCKS, enable an HTTP/mixed listener first.
- **Claude App / Grok App are experimental GUI adapters**: not yet end-to-end verified against live desktop installations; the adapter only launches if the app is detected (or `-TargetPath` is given) and injects `HTTP(S)_PROXY`/`NO_PROXY` + Chromium `--proxy-server` + `ELECTRON_GET_USE_PROXY=1`. Whether the app honors them depends on its internal network stack—verify via `-DryRun` and your proxy client's connection logs.
- Grok Build does not use leader mode by default (`[cli] use_leader = true` enables it). If leader mode is enabled, the persistent leader process reads env vars only when first started; run `grok leader kill` before relaunching via this launcher to switch proxies.

## 6. Logs & Exit Codes

Log file: `%LOCALAPPDATA%\reagy\launcher.log` (automatically rotated to `.old` above 1 MB).

| Exit Code | Meaning |
|---|---|
| `0` | Success |
| `2` | Target not found, invalid target arguments, or usage error |
| `3` | Invalid or unreachable proxy (including listening port that fails HTTP probe) |
| `4` | Existing session preserved, restart declined or instance conflict |
| `5` | Gateway, relay or launch failure |
| Other | Native exit code returned by the CLI target |

## 7. Desktop Shortcuts & Icons

Use `-All -InstalledOnly` to keep existing shortcuts and include Gemini Login when installed. Use `-Target GeminiLogin` for the login shortcut alone. Use `-All -Remove` to remove matching default shortcuts for the current folder.

```powershell
.\install-shortcut.ps1 -All -InstalledOnly -SyncIcons -Force   # Create shortcuts only for detected targets and sync official icons
.\install-shortcut.ps1 -All -Force                             # Create all shortcuts
.\install-shortcut.ps1 -Target GrokBuild                       # Create a single shortcut
```

Opening or refreshing the manager syncs installed app icons to the launchers and the current user's desktop shortcuts. It matches the full launcher path, including manually created or renamed links and Gemini Login. Arguments, working directories and custom icon choices are preserved. Running a standalone launcher skips this scan.

Desktop icons are extracted from the launchers into `%LOCALAPPDATA%\Agent-Proxy\icons`. When an icon changes, the shortcut uses a new filename and Windows receives a refresh notification. Sync leaves unchanged links alone and never creates new shortcuts. If an update fails, close the affected launcher, check folder permissions and refresh.

To sync manually, run `.\runtime\sync-icons.ps1` in the extracted ZIP or `.\sync-icons.ps1` in a checkout. The target EXE takes priority. A CLI without its own icon uses the desktop source below. If no icon is available, the launcher keeps its current one. To force bundled icons in a checkout, run `.\build-launchers.ps1 -UseBundledIcons`.

| Shortcut | Launcher | Desktop icon source |
|---|---|---|
| Antigravity (Proxy) | `Antigravity-Proxy.exe` | Antigravity |
| Antigravity CLI (Proxy) | `Agy-Proxy.exe` | Antigravity |
| Codex (Proxy) | `Codex-Proxy.exe` | ChatGPT |
| Claude Code (Proxy) | `ClaudeCode-Proxy.exe` | Claude Desktop |
| Grok Build (Proxy) | `GrokBuild-Proxy.exe` | Grok Desktop |
| ChatGPT (Proxy) | `ChatGPT-Proxy.exe` | ChatGPT |
| Gemini (Proxy) | `Gemini-Proxy.exe` | Gemini |
| Claude Code GUI (Proxy) | `Claude-App-Proxy.exe` | Claude Desktop |
| Grok Build GUI (Proxy) | `Grok-App-Proxy.exe` | Grok Desktop |

Bundled icons for Claude and Grok come from the [Claude Windows installer](https://claude.com/download) and [Grok documentation](https://docs.grok.com/). Sync uses local files only.

**Why `.exe` entries instead of `.cmd`?** Windows assigns a single global icon per `.cmd` extension rather than per-file icons. Each entry is therefore compiled into a tiny `*-Proxy.exe` with its brand `.ico` embedded via `/win32icon`. At runtime it simply forwards `argv` to the matching `launch-*.ps1`, returns its exit code, and pauses on non-zero exits. Legacy `.cmd` wrappers are preserved in `_cmd-legacy\` and work both from `_cmd-legacy\` and the root directory.

**Build note:** All `.exe` binaries are compiled with .NET Framework `csc.exe` and run on Windows 10/11 out of the box (.NET Framework 4.x). Editing `launch-*.ps1` does not require rebuilding; rebuild with `.\build-launchers.ps1` only when changing icons or `src\launchers\*.cs`.

## 8. Self-Tests

Run `build-release.ps1` to package the current launchers and scripts into `dist\Agent-Proxy-Windows.zip`. Use `-Rebuild` to recompile with bundled icons first. Run `tests\Portable-Test.ps1 -Manager` for isolated ZIP and manager checks.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Smoke-Test.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Restart-Tree-Test.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Detached-Gui-Test.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Grok-Proxy-Test.ps1"
```

- `Smoke-Test.ps1`: Spins up a temporary mock HTTP proxy to verify proxy probing, GUI DryRun, CLI env injection & exit codes, argument forwarding (`--model`, bare `--`, positionals, `-p`, `-ReagyTargetArgs`), `ELECTRON_RUN_AS_NODE` isolation, and invalid proxy rejection.
- `Restart-Tree-Test.ps1`: Launches a fake GUI process with child processes and verifies `-Restart` terminates the entire tree (main + children).
- `Detached-Gui-Test.ps1`: Verifies GUI targets launched from interactive `cmd.exe` via `.exe` or `.cmd` detach from the console (`AttachConsole(-1)` fails) and survive closing the terminal window.
- `Grok-Proxy-Test.ps1`: Starts a local `CONNECT`-recording listener with a dummy `XAI_API_KEY` to verify real `grok` opens tunnels to `api.x.ai:443` through the injected proxy (automatically skipped if `grok` is not on `PATH`).

## 9. Repository Layout

| Path | Purpose |
|---|---|
| `launch-proxy.ps1` | Core launcher: proxy resolution/probing, env injection, process launch, exit codes |
| `reagy-args.ps1` | Shared `$args` splitter for wrapper scripts |
| [reagy-targets.ps1](reagy-targets.ps1) | Target discovery (PATH, registry, shortcuts, package managers) & Win32 PE icon extractor |
| `launch-antigravity.ps1` / `launch-chatgpt.ps1` / `launch-gemini.ps1` | GUI wrapper scripts |
| `enable-gemini-login-proxy.ps1` | Enables Windows system proxy resolution for native Gemini sign-in and token refresh |
| `launch-agy.ps1` / `launch-codex.ps1` / `launch-claude-code.ps1` / `launch-grokbuild.ps1` | CLI wrapper scripts |
| `launch-claude-app.ps1` / `launch-grok-app.ps1` | Experimental GUI wrapper scripts (Claude / Grok desktop) |
| `*-Proxy.exe` | Double-click entry launchers with embedded brand icons |
| `bin\reagy-spawn.exe` | Console-less GUI trampoline to detach desktop apps from caller terminals |
| `src\launchers\*.cs` | C# source for the entry `.exe` launchers, shared `ProxyEntry.cs`, and `reagy-spawn.exe` |
| `build-launchers.ps1` | Rebuilds `bin\reagy-spawn.exe` and all entry `.exe` files via `csc.exe` |
| `_cmd-legacy\` | Legacy `.cmd` wrappers for the original 8 targets |
| `install-shortcut.ps1` | Desktop shortcut generator |
| `proxy-url.example.txt` | Example proxy configuration file |
| `tests\*.ps1` | Automated test scripts (`Smoke`, `Restart-Tree`, `Detached-Gui`, `Grok-Proxy`) |
| `icons\` | Brand icons: SVG sources, 256px PNG previews, and multi-size `.ico` files |

> Maintainer note: All `.ps1` and `.cmd` files are **pure ASCII + LF without BOM** so Windows PowerShell 5.1 reads them consistently regardless of system locale. If adding non-ASCII comments, save with UTF-8 BOM.

## 10. Changelog

- **2026-12-09**:
  - Concurrent TCP pre-check (`Get-OpenTcpPorts`) and endpoint deduplication for faster auto-detection; reduced default `ProbeTimeoutSec` from 8s to 4s.
  - Same-proxy GUI handoff (no interruption when already running with the same `--proxy-server`) and automatic restart when running unproxied or with a different proxy (use `-NoRestart` to enforce exit code `4`).
  - Added [reagy-targets.ps1](reagy-targets.ps1) for Uninstall/App Paths/shortcut/package-manager discovery and PE icon extraction; added `-InstalledOnly` and `-SyncIcons` to `install-shortcut.ps1`.
  - Normalized Windows `ProxyOverride` wildcards (`127.*`, `192.168.*`, `10.*`, `*.domain`, `<local>`) into standard `NO_PROXY` CIDR/suffix entries.
  - Added `AgyCli` target (`Agy-Proxy.exe` / `launch-agy.ps1`).
- **2026-12-03**:
  - Detached GUI launching via `bin\reagy-spawn.exe` so closing `cmd`/terminal windows no longer terminates Antigravity or other GUI apps (`Detached-Gui-Test.ps1`).
  - Fixed `_cmd-legacy\*.cmd` relative path lookup and `exit /b`.
  - Fixed `ConvertTo-ProxyUri` `$uri.AbsolutePath` check, `ProxyEntry.cs` working directory preservation for CLI targets, and `Stop-TargetTree` PID+StartTime tracking.
- **2026-12-02**:
  - Replaced broken `Process.ParentProcessId` lookup with `Win32_Process` CIM queries so `-Restart` terminates the full process tree.
  - Cleared inherited `ELECTRON_RUN_AS_NODE` before launching GUI targets.
  - Removed `param()` from wrapper scripts and introduced `reagy-args.ps1` for lossless argument forwarding (including bare `--` and positional arguments).
  - Switched proxy probing to real `curl.exe` HTTP checks with fast TCP pre-checks and clearer error messages.
  - Added `GrokBuild`, `ClaudeApp`, `GrokApp` targets, desktop shortcut generation, and compiled `.exe` launchers with embedded icons.

## License

[MIT](LICENSE)
