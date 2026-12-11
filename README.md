# AGY Proxy

A lightweight, native macOS menu bar launcher and `agy` CLI proxy manager with **custom `NO_PROXY` / Chromium bypass rules**, **fail-closed protection**, and optional **auto-healing SSH tunnel (`LaunchAgent`)**.

Built in pure Swift 6 + AppKit/SwiftUI with **zero background polling** (`0.0%` idle CPU).

---

## Why AGY Proxy?

When routing Antigravity (Desktop, IDE, or CLI) through an HTTP/HTTPS proxy or a remote SSH tunnel without enabling a global system proxy:

1. **Intranet tools time out when `NO_PROXY` is hardcoded** — if `NO_PROXY` only contains `localhost,127.0.0.1,::1`, CLI tools spawned inside Antigravity (like `glab`, `curl`, internal Git/Vault/API calls) get routed to your overseas proxy and time out.
2. **Electron single-instance pitfall** — launching an Electron app directly reuses an existing unproxied instance and silently ignores `--proxy-server`.
3. **SSH tunnels drop after sleep or network changes** — manual `ssh -fNT` tunnels die after laptop sleep and require manual restarts.

**AGY Proxy** solves all three from one tiny menu bar app and a shared configuration directory (`~/.config/agy-proxy/`).

## Features

- **Two Proxy Modes**:
  - **Existing Proxy**: connect to any local or remote HTTP/HTTPS proxy (e.g. Clash/Mihomo/Surge on `127.0.0.1:7890`).
  - **Managed SSH Tunnel**: configure an SSH host alias from `~/.ssh/config` and ports; AGY Proxy manages a macOS `LaunchAgent` (`KeepAlive=true`) and automatically reconnects after sleep/wake.
- **Shared `NO_PROXY` & Chromium `--proxy-bypass-list`**:
  - Edit once in Settings or `~/.config/agy-proxy/no_proxy.list`.
  - Automatically generates both `NO_PROXY`/`no_proxy` (comma-separated) and Chromium `--proxy-bypass-list` (semicolon-separated, bracketed `[::1]`, expanding `.corp.example.com` to `*.corp.example.com;corp.example.com`).
  - Shared by **Antigravity Desktop**, **Antigravity IDE**, **any custom macOS `.app`**, and **`agy` CLI**.
- **Fail-Closed & Single-Instance Guard**:
  - Refuses to launch when the configured proxy or SSH tunnel is unreachable (no accidental direct leak).
  - Detects apps running direct or with an outdated bypass list and offers a clean one-click restart.
- **One-Click `agy` CLI Wrapper**:
  - Installs a self-contained, zero-dependency zsh wrapper at `~/.config/agy-proxy/bin/agy` that reads the exact same `runtime.env` and `no_proxy.list`.
- **Zero Background Polling**:
  - Event-driven via `NSWorkspace` launch/terminate/wake notifications and on-demand refresh when opening the menu bar dropdown (`0.0%` idle CPU, ~23 MB physical footprint).
- **Built-in Connectivity Probe & On-Demand Update Check**:
  - Verify your external proxied URL (e.g. `https://antigravity.google/`) and optional internal direct URL via `NO_PROXY`.
  - Check GitHub Releases for newer stable builds on demand (**Check for Updates…**) without background polling.

---

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 6.2+ / Xcode (only required if building from source)

## Build from Source

```bash
# Run unit tests (Swift Testing)
swift test

# Build release .app and .dmg (Apple Silicon)
./scripts/build-app.sh

# Or build a Universal Binary (Apple Silicon + Intel)
ARCH=universal VERSION=0.1.0 ./scripts/build-app.sh
```

Output artifacts are created in `dist/`:
- `dist/AGY Proxy.app`
- `dist/AGY-Proxy-<version>-<arch>.dmg`

## Install with an AI Agent (For AI)

Copy and paste the prompt below to your coding agent (Antigravity, Claude Code, Codex, Cursor, etc.):

```text
Install and configure AGY Proxy (https://github.com/nocmk2/agy-proxy) on my Mac:
1. Query https://api.github.com/repos/nocmk2/agy-proxy/releases/latest to get the latest stable release tag, Universal DMG URL (`AGY-Proxy-<version>-universal.dmg`), and the SHA-256 checksum from the release notes.
2. Download the DMG to a temporary directory and verify its SHA-256 checksum before proceeding.
3. Mount the DMG (`hdiutil attach`), copy `AGY Proxy.app` into `/Applications/`, unmount the DMG, and clear the quarantine attribute with `xattr -dr com.apple.quarantine "/Applications/AGY Proxy.app"`.
4. Ask me whether I want to use:
   - Mode A: Existing Proxy (e.g., local Clash/Mihomo/Surge port such as `127.0.0.1:7890`), OR
   - Mode B: Managed SSH Tunnel (an SSH host alias from `~/.ssh/config`, local port, and remote host:port — default `127.0.0.1:17890`). If I choose Mode B and the remote server does not yet run an HTTP proxy on that port, help me install a loopback-only `gost` systemd service on the remote host (see "Remote Host Setup" in README) and verify `ssh -o BatchMode=yes <alias> true`.
   Also ask which internal/corporate domain suffixes should bypass the proxy (to add to `~/.config/agy-proxy/no_proxy.list`).
5. Launch `/Applications/AGY Proxy.app`, configure `~/.config/agy-proxy/config.json` + `no_proxy.list` (and `runtime.env`) according to my answers, and if I use `agy` CLI, install the wrapper from Settings -> `agy CLI` and place `export PATH="$HOME/.config/agy-proxy/bin:$PATH"` ahead of `~/.local/bin` in `~/.zshenv` and `~/.zshrc`.
6. Verify connectivity (external URL through proxy + internal domain direct via `NO_PROXY`) and report the results.
```

## Manual Installation & Gatekeeper Note

1. Open the `.dmg` and drag **AGY Proxy.app** to `/Applications`.
2. If you downloaded an ad-hoc signed build (not notarized with an Apple Developer ID), clear the quarantine attribute before opening:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/AGY Proxy.app"
   ```
3. Open **AGY Proxy**, click the honeycomb icon in the menu bar, and open **Settings…** (`⌘,`) to configure:
   - Your proxy endpoint or SSH tunnel host alias (from `~/.ssh/config`)
   - Your internal domains in **NO_PROXY**
   - Any additional custom macOS apps under **Apps**
   - Optional `agy` CLI wrapper under **agy CLI** (add `export PATH="$HOME/.config/agy-proxy/bin:$PATH"` ahead of `~/.local/bin` in `~/.zshenv` or `~/.zshrc`)

## Remote Host Setup (for Managed SSH Tunnel)

Skip this section if you use **Existing Proxy** mode (e.g., local Clash/Mihomo/Surge).

**Managed SSH Tunnel** runs `ssh -L 127.0.0.1:<localPort>:<remoteHost>:<remotePort> <sshHost>`, which forwards TCP traffic to an HTTP proxy listening on your remote Linux server (default `127.0.0.1:17890`). Because SSH already handles encryption and authentication, the remote proxy only needs to bind to **`127.0.0.1`** — no public proxy port, no TLS certificates, no port 80 requirement, and no IP allowlist maintenance.

Any standard HTTP proxy (`gost`, `tinyproxy`, `squid`, etc.) works. Below is a minimal loopback-only setup with [`gost`](https://github.com/go-gost/gost) (v3):

1. **Install `gost` on the remote Linux server** (the official install script automatically verifies SHA-256 checksums; alternatively download a `.deb`/`.rpm`/`.tar.gz` from [go-gost/gost Releases](https://github.com/go-gost/gost/releases)):
   ```bash
   curl -fsSL https://github.com/go-gost/gost/raw/master/install.sh | sudo bash -s -- --install --prefix /usr/local
   gost -V
   ```

2. **Create and enable a loopback-only `systemd` service** (bound strictly to `127.0.0.1:17890`, never exposed publicly):
   ```bash
   sudo tee /etc/systemd/system/gost-proxy.service >/dev/null <<'EOF'
   [Unit]
   Description=GOST Local HTTP Proxy (for AGY Proxy SSH Tunnel)
   After=network-online.target
   Wants=network-online.target

   [Service]
   Type=simple
   DynamicUser=yes
   NoNewPrivileges=yes
   ExecStart=/usr/local/bin/gost -L http://127.0.0.1:17890
   Restart=on-failure
   RestartSec=3

   [Install]
   WantedBy=multi-user.target
   EOF

   sudo systemctl daemon-reload
   sudo systemctl enable --now gost-proxy.service
   ```
   > **Security note**: Always keep `127.0.0.1:` in `-L http://127.0.0.1:17890`. Omitting `127.0.0.1` binds `0.0.0.0` and exposes an unauthenticated open proxy to the internet.

3. **Verify on the remote server**:
   ```bash
   # Should listen ONLY on 127.0.0.1:17890
   ss -tlnp | grep 17890

   # Quick proxy smoke test
   curl -fsS -I -x http://127.0.0.1:17890 https://antigravity.google/ | head -n 1
   ```

4. **Configure non-interactive SSH on your Mac (`~/.ssh/config`)**:
   ```sshconfig
   Host my-proxy-vps
     HostName <your-vps-ip-or-domain>
     User <your-ssh-user>
     IdentityFile ~/.ssh/id_ed25519
   ```
   Verify passwordless login (required because the LaunchAgent runs `ssh` with `BatchMode=yes`):
   ```bash
   ssh -o BatchMode=yes my-proxy-vps true && echo "SSH ready"
   ```
   Then in **AGY Proxy → Settings… → Proxy**, pick **Managed SSH Tunnel**, enter `my-proxy-vps` as **SSH Host Alias**, keep `17890` / `127.0.0.1:17890`, and click **Save & Apply**.

## Configuration Files

All state lives in `~/.config/agy-proxy/`:

| File | Purpose |
|---|---|
| `config.json` | Proxy mode, SSH tunnel settings, managed apps, probe URLs |
| `no_proxy.list` | Line-delimited `NO_PROXY` / Chromium bypass entries (editable directly) |
| `runtime.env` | Auto-generated shell env sourced by the `agy` CLI wrapper |
| `bin/agy` | Optional fail-closed CLI wrapper |
| `logs/tunnel.log` | Timestamped activity, probe, app launch, and SSH tunnel log (auto-rotated) |

## License

[MIT](LICENSE)

---

## 中文简介

**AGY Proxy** 是一个纯 Swift 6 原生 macOS 菜单栏工具，用来统一管理 **Antigravity 桌面端 / Antigravity IDE / 自定义 `.app` / `agy` CLI** 的定向代理：

- **两种代理源**：支持对接已有本地/远端代理（如 `127.0.0.1:7890`），或托管基于 macOS `LaunchAgent` 的 SSH 端口转发隧道（`KeepAlive=true`，休眠唤醒自动重连）。
- **统一可编辑的 `NO_PROXY` 内网白名单**：同时注入环境变量 `NO_PROXY`/`no_proxy` 和 Chromium `--proxy-bypass-list`，解决工具终端访问公司内网（如 `glab`、内网 Git/Vault）超时的问题。
- **防直连与单实例检测**：代理/隧道不通时拒绝直连；自动识别已在直连或使用旧白名单运行的 Electron 实例并提示一键重启。
- **零后台轮询**：基于 `NSWorkspace` 事件和菜单点击按需刷新，待机 **0.0% CPU**。
- **单应用管理多目标**：内置 Antigravity / Antigravity IDE，并支持在设置中添加任意自定义 `.app`，同时一键安装同步 `agy` CLI 包装层。
- **按需检查更新**：点击菜单栏 **`Check for Updates…`** 校验 GitHub 最新稳定版并直链下载新版 Universal DMG（不做后台轮询）。

### 让 AI 帮你安装配置（For AI 提示词）

直接把下面这段话发给你的 AI 助手（Antigravity / Claude Code / Codex / Cursor 等）：

```text
帮我在本机安装并配置 AGY Proxy（https://github.com/nocmk2/agy-proxy）：
1. 查询 https://api.github.com/repos/nocmk2/agy-proxy/releases/latest 获取最新稳定版本号、Universal DMG 下载链接（`AGY-Proxy-<version>-universal.dmg`）以及 Release 说明里的 SHA-256 校验值。
2. 将 DMG 下载到临时目录并先校验 SHA-256，校验通过后再继续。
3. 挂载 DMG（`hdiutil attach`），把 `AGY Proxy.app` 拷进 `/Applications/`，卸载 DMG，并执行 `xattr -dr com.apple.quarantine "/Applications/AGY Proxy.app"` 清除隔离属性。
4. 询问我并确认两件事：
   - 代理模式选「已有代理（如本机 127.0.0.1:7890）」还是「托管 SSH 隧道（提供 `~/.ssh/config` 里的 Host 别名与端口，默认 `127.0.0.1:17890`）」；如果我选托管 SSH 隧道且远端服务器尚未在目标端口运行 HTTP 代理，帮我按 README 的「远程主机安装」章节在远端部署仅监听 `127.0.0.1:17890` 的 `gost` systemd 服务，并验证 `ssh -o BatchMode=yes <别名> true`；
   - 有哪些公司/内网域名后缀需要加入 `~/.config/agy-proxy/no_proxy.list` 直连。
5. 按我的回答写好 `~/.config/agy-proxy/config.json`、`no_proxy.list` 与 `runtime.env`，启动 `/Applications/AGY Proxy.app`；如果我使用 `agy` CLI，顺便在设置里安装 CLI 包装脚本并把 `export PATH="$HOME/.config/agy-proxy/bin:$PATH"` 配到 `~/.zshenv` 和 `~/.zshrc` 中 `~/.local/bin` 之前。
6. 最后验证外网走代理和内网走 `NO_PROXY` 直连都正常，并汇报结果。
```

### 远程主机安装（托管 SSH 隧道模式）

如果使用「已有代理」模式（例如本机 Clash / Mihomo / Surge），可跳过本节。

**托管 SSH 隧道**底层执行的是 `ssh -L 127.0.0.1:<本地端口>:<远端地址>:<远端端口> <SSH别名>`，需要远端 Linux 主机在 `127.0.0.1:17890` 上提供一个 HTTP 代理进程。加密与鉴权全部由 SSH 完成，因此远端代理**只需监听回环地址 `127.0.0.1`**——无需开放公网代理端口、无需申请 TLS 证书或占用 80 端口，也无需维护 IP 白名单。

任何标准 HTTP 代理（`gost`、`tinyproxy`、`squid` 等）都适用，下面以最轻量的 [`gost`](https://github.com/go-gost/gost) v3 为例：

1. **在远端 Linux 主机安装 `gost`**（官方脚本会自动校验 SHA-256；也可直接从 [go-gost/gost Releases](https://github.com/go-gost/gost/releases) 下载 `.deb`/`.rpm`/`.tar.gz`）：
   ```bash
   curl -fsSL https://github.com/go-gost/gost/raw/master/install.sh | sudo bash -s -- --install --prefix /usr/local
   gost -V
   ```

2. **创建仅监听 `127.0.0.1:17890` 的 `systemd` 服务并设开机自启**：
   ```bash
   sudo tee /etc/systemd/system/gost-proxy.service >/dev/null <<'EOF'
   [Unit]
   Description=GOST Local HTTP Proxy (for AGY Proxy SSH Tunnel)
   After=network-online.target
   Wants=network-online.target

   [Service]
   Type=simple
   DynamicUser=yes
   NoNewPrivileges=yes
   ExecStart=/usr/local/bin/gost -L http://127.0.0.1:17890
   Restart=on-failure
   RestartSec=3

   [Install]
   WantedBy=multi-user.target
   EOF

   sudo systemctl daemon-reload
   sudo systemctl enable --now gost-proxy.service
   ```
   > **安全提示**：务必保留 `127.0.0.1:`，不要写成 `-L http://:17890`，否则会监听在 `0.0.0.0` 成为无认证的公网开放代理。

3. **在远端主机验证监听与代理连通性**：
   ```bash
   # 确认只监听在 127.0.0.1:17890
   ss -tlnp | grep 17890

   # 测试远端代理本身可正常访问目标站点
   curl -fsS -I -x http://127.0.0.1:17890 https://antigravity.google/ | head -n 1
   ```

4. **在 Mac 上配置免密 SSH 别名（`~/.ssh/config`）**：
   ```sshconfig
   Host my-proxy-vps
     HostName <你的服务器IP或域名>
     User <SSH用户名>
     IdentityFile ~/.ssh/id_ed25519
   ```
   验证非交互免密登录（AGY Proxy 的 `LaunchAgent` 使用 `BatchMode=yes`，不能有密码交互提示）：
   ```bash
   ssh -o BatchMode=yes my-proxy-vps true && echo "SSH ready"
   ```
   随后在 **AGY Proxy → Settings… → Proxy** 中选择 **Managed SSH Tunnel**，**SSH Host Alias** 填入 `my-proxy-vps`，端口保持默认 `17890` → `127.0.0.1:17890`，点击 **Save & Apply** 即可。
