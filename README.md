# Gemini Bridge（零门槛一键上手 & 固定域名多端部署版）

本仓库基于开源项目 [Sword-New-New/Gemini-Bridge](https://github.com/Sword-New-New/Gemini-Bridge) **`v0.2.5`**（MIT License，原版中文说明见 [README.zh-CN.md](README.zh-CN.md)，原版英文说明见 [README.upstream.md](README.upstream.md)），保留完整源码，同时支持**零配置免费隧道一键体验**与**自有 VPS / Cloudflare 固定域名跨平台断线重连常驻部署**。

> 仓库内**仅包含源码、部署模板与脚本**；Python 虚拟环境、第三方依赖包及 `uv` / `cloudflared` 等会在目标机器安装时自动从网络下载，未打包进仓库。

## 三种接入方案一表选型

| 方案 | 所需前置条件 | 重启后地址是否固定 | 推荐人群 |
| :--- | :--- | :--- | :--- |
| [**方案 A：零配置一键体验（推荐新手 · 3 分钟）**](#二方案-a零配置-3-分钟一键上手免-vps--免域名) | **无**（免 VPS、免域名、免预装 Python/Git） | 否（免费临时隧道，旧对话可一键重绑） | 首次体验、快速验证 MCP 能力 |
| [**方案 B：Cloudflare 免费固定域名**](#四方案-bcloudflare-免费固定域名无-vps) | 免费 Cloudflare 账号 + 已托管域名 | **是**（永久固定，无 429 限流） | 希望固定 `/mcp` 地址但不想维护 VPS |
| [**方案 C：自有 VPS 固定域名 + 三端常驻**](#五方案-c自有-vps-固定域名--三端断线自动重连常驻) | 自有海外可访问 VPS（标准 HTTPS `443`）+ 域名 | **是**（开机自启、断线自愈监督） | 多台电脑主力长期开发 |

---

## 一、开始前 10 秒账号自检（避免配对最后一步卡住）

- **Gemini 免费版与付费版（Google AI Pro / Ultra）均支持**，无需开通付费订阅，也无需申请或付费调用 Gemini API。
- 请先用浏览器打开 **`https://gemini.google.com/apps`**，确认页面中能看到 **「已关联的应用（Connected Apps）→ 自定义（Custom）」** 添加入口。
- 如果看不到「自定义」入口，通常与是否付费无关，请按以下 3 点排查：
  1. **开启活动记录**：必须在 Gemini 设置中开启 **Gemini 应用活动记录（Keep Activity）**，关闭状态下关联应用入口会被隐藏。
  2. **使用个人账号**：请使用**年满 18 岁的个人 Google 账号**（企业/学校 Google Workspace 账号通常会受管理员策略限制）。
  3. **网络地区与界面语言**：需位于 Google 支持的地区（若界面仍未显示，可尝试将 Google 账号或 Gemini 界面语言临时切为 English 后刷新）。

---

## 二、方案 A：零配置 3 分钟一键上手（免 VPS / 免域名）

内置免费临时 HTTPS 隧道：默认优先使用 **Cloudflare Quick Tunnel**，若未安装 `cloudflared` 或遇 **HTTP 429 限流**，会自动降级到 **`localhost.run` SSH 临时隧道**（也可显式传 `--tunnel-provider localhost.run`）。

### 方式 1：复制给本机 AI Agent 全自动代装

如果你正在使用 Cursor、Claude Code、Antigravity 或 Codex 等本机 Agent，直接复制下面这段话发给它：

> 请帮我安装 https://github.com/kkgace/gemini-bridge-all 的最新代码：Windows 使用 PowerShell 设置 `$env:GEMINI_BRIDGE_REPO = 'kkgace/gemini-bridge-all'` 后运行 `scripts/bootstrap.ps1`，macOS/Linux 使用 `GEMINI_BRIDGE_REPO=kkgace/gemini-bridge-all` 运行 `scripts/bootstrap.sh`。不要让我手动复制扩展 ID（固定 ID `emacdnjklablpggjeffmmnmjpfdjieal` 已自动预注册）。安装完成后让我选择一个测试项目目录，帮我启动隧道（若 Cloudflare 临时隧道遇 429，直接用内置自动降级或 `--tunnel-provider localhost.run`），并带我完成 `https://gemini.google.com/apps` 配对。将测试项目权限设为读取允许、写入每次询问。最后用一个新文件验收：批准前文件不存在，我点击「允许一次」后才能读回预期内容。登录和授权确认由我自己完成。

### 方式 2：Windows 一行命令安装（普通用户 PowerShell 直接运行）

打开系统自带的 **PowerShell**（无需管理员权限），粘贴并回车：

```powershell
$env:GEMINI_BRIDGE_REPO = 'kkgace/gemini-bridge-all'; $env:GEMINI_BRIDGE_LAUNCH = '1'; irm https://raw.githubusercontent.com/kkgace/gemini-bridge-all/main/scripts/bootstrap.ps1 | iex
```

脚本会自动托管独立 `uv` / Python 环境、下载 `cloudflared`、预注册 Chromium 扩展到 `%LOCALAPPDATA%\GeminiBridge\extension\chromium`、创建桌面快捷方式并自动打开 **Gemini Bridge** 桌面伴侣。

在弹出的 **Gemini Bridge** 桌面伴侣中完成 3 步：
1. **添加项目目录**（选择你想让 Gemini 操作的本机文件夹）；
2. **点击启动隧道**；
3. **复制 `/mcp` 地址**，前往[第三节](#三在浏览器与-gemini-网页版完成配对与验证所有方案通用--4-步必成)完成配对。

- 若使用**官方 Windows Gemini 桌面客户端**：在伴侣中勾选「兼容客户端授权（私密网址，免浏览器跳转）」，无需安装浏览器扩展。
- 若使用 **Chrome / Edge / Brave 网页版**：按[第三节](#三在浏览器与-gemini-网页版完成配对与验证所有方案通用--4-步必成)加载 `%LOCALAPPDATA%\GeminiBridge\extension\chromium` 扩展目录。
- **可选安装网页截图诊断插件**：在运行上方安装命令前先执行 `$env:GEMINI_BRIDGE_WEB = '1'`。
- **纯命令行备选**（新开一个终端执行）：
  ```powershell
  gemini-bridge add "D:\your-project" --default
  gemini-bridge tunnel
  # 若 Cloudflare 临时隧道遇到 429，也可直接指定：
  gemini-bridge tunnel --tunnel-provider localhost.run
  ```

### 方式 3：macOS / Linux 一行命令安装

打开终端，粘贴并回车：

```bash
GEMINI_BRIDGE_REPO=kkgace/gemini-bridge-all curl -fsSL https://raw.githubusercontent.com/kkgace/gemini-bridge-all/main/scripts/bootstrap.sh | bash
```

安装完成后，执行以下 2 行启动本机服务与免费临时 HTTPS 隧道（如需安装可选本地网页截图诊断插件，在上方安装命令前加 `GEMINI_BRIDGE_WEB=1`）：

```bash
~/.local/bin/gemini-bridge add /path/to/your-project --default
~/.local/bin/gemini-bridge tunnel
# 若遇 Cloudflare 429，可直接切换：
# ~/.local/bin/gemini-bridge tunnel --tunnel-provider localhost.run
```

解压版 Chromium 扩展已自动准备好并完成 Native Messaging 预注册：
- **macOS**：`~/Library/Application Support/Gemini Bridge/install/extension/chromium`
- **Linux**：`~/.local/share/gemini-bridge/extension/chromium`

---

## 三、在浏览器与 Gemini 网页版完成配对与验证（所有方案通用 · 4 步必成）

1. **加载浏览器扩展**（Windows 官方桌面客户端私密网址直连模式可跳过）：
   - 打开 `chrome://extensions`（或 `edge://extensions`），开启右上角 **开发者模式**。
   - 点击 **加载已解压的扩展程序**，选中安装脚本输出的扩展目录：
     - 方案 A（Windows）：`%LOCALAPPDATA%\GeminiBridge\extension\chromium`
     - 方案 A（macOS）：`~/Library/Application Support/Gemini Bridge/install/extension/chromium`
     - 方案 A（Linux）：`~/.local/share/gemini-bridge/extension/chromium`
     - 方案 C（固定域名部署脚本已自动同步）：`文稿（Documents）/gemini-bridge-extension`
   - 扩展 ID 已固定为 `emacdnjklablpggjeffmmnmjpfdjieal` 并自动预注册，**无需手动复制扩展 ID**。Firefox 用户可从上游 [Releases](https://github.com/Sword-New-New/Gemini-Bridge/releases) 下载 Mozilla 签名版 `.xpi` 拖入安装。
2. **添加自定义 MCP 连接**：
   - 打开 `https://gemini.google.com/apps` → **已关联的应用 → 自定义（Custom）**。
   - 粘贴你的 `https://.../mcp` 地址（例如 `https://xxxx.trycloudflare.com/mcp` 或 `https://br-mac.example.com/mcp`）。
   - **客户 ID / 客户密钥（Client ID / Client Secret）保持留空**（服务端已启用 OAuth 2.1 动态客户端注册）。
3. **本机批准配对码**：
   - 浏览器跳转到授权页并显示配对码后，在本机终端执行：
     ```bash
     gemini-bridge approve <PAIRING_CODE>
     # macOS / Linux 若 ~/.local/bin 不在 PATH 中，请用：
     # ~/.local/bin/gemini-bridge approve <PAIRING_CODE>
     ```
   - 回到浏览器点击 **Continue**，刷新 `https://gemini.google.com` 页面，看到控制岛亮**绿灯**即连接成功。
4. **新对话一键激活与验证（关键）**：
   - Gemini 新开对话默认不会自动挂载第三方自定义 MCP。
   - 点击灵动岛的 **「激活工具 / Activate」** 按钮（或在输入框敲 `@` 选中你配对的连接器）。
   - 发送一句验证指令：「查看当前默认本机项目目录的状态」，确认能正常读取文件；再尝试新建或修改一个测试文件，确认弹出红绿 Diff 审批卡片且点击「允许一次」后才落盘。

> **实用提示**：
> - 临时隧道重启后 `/mcp` 地址会变化，到 `https://gemini.google.com/apps` 更新一次 URL 即可；**已有旧对话无需重开**，在原对话点击灵动岛的「填入凭证 / 激活工具」即可将原凭证、会话收紧模式和已绑定工作区平滑重绑到新连接。
> - 如希望进一步约束模型的代码协作顺序，可参考可选规范模板 [skills/gemini-bridge-local-code/SKILL.md](skills/gemini-bridge-local-code/SKILL.md)。

---

## 四、方案 B：Cloudflare 免费固定域名（无 VPS）

如果你不想每次重启更新 `/mcp` 地址，也不想维护自己的 VPS，只要有**免费 Cloudflare 账号 + 一个已托管在 Cloudflare DNS 下的域名**，即可使用 Cloudflare Named Tunnel 获得永久固定域名且无匿名 429 限流：

1. **创建隧道并复制 Token**：登录 Cloudflare Dashboard → **Zero Trust / Networking → Tunnels → Create a tunnel → Cloudflared**，创建后**仅复制 `eyJ...` Token 字符串**（**切勿运行页面给出的 `cloudflared service install` 命令**，否则会安装系统常驻服务与 `gemini-bridge` 冲突）。
2. **添加公网路由（Published application）**：Subdomain 填子域（如 `bridge`），Domain 选你的域名，**Path 留空**，Service URL 填 **`http://127.0.0.1:47645`**（建议用 `127.0.0.1` 而非 `localhost`）。
3. **启动固定隧道**：
   - **Windows PowerShell**：
     ```powershell
     $env:GEMINI_BRIDGE_TUNNEL_TOKEN = "eyJ..."
     $env:GEMINI_BRIDGE_ORIGIN = "https://bridge.example.com"
     gemini-bridge tunnel
     ```
   - **macOS / Linux**：
     ```bash
     export GEMINI_BRIDGE_TUNNEL_TOKEN="eyJ..."
     export GEMINI_BRIDGE_ORIGIN="https://bridge.example.com"
     gemini-bridge tunnel
     ```
   - 也可直接在 Windows 桌面伴侣（`gemini-bridge app`）中填入 Tunnel Token 与 Origin 一键启停。

> 向导页 `Next` 按钮灰掉、`502 Bad Gateway` 等完整图文步骤与避坑指南见 [docs/CLOUDFLARE_NAMED_TUNNEL.md](docs/CLOUDFLARE_NAMED_TUNNEL.md)。

---

## 五、方案 C：自有 VPS 固定域名 + 三端断线自动重连常驻

### 1. 架构说明

固定域名 + VPS 反向代理模式下的完整链路如下：

```text
[ Gemini 网页版 (gemini.google.com) ]
          │  HTTPS (443, StreamableHTTP + OAuth 2.1)
          ▼
[ 公网 VPS Nginx 反向代理 ]  ──▶  http://127.0.0.1:47645
                                         │  SSH RemoteForward (断线自动重连)
                                         ▼
[ 目标电脑本机 gemini-bridge serve (127.0.0.1:47645) ]
          ▲  Native Messaging (本地安全边界，不暴露管理端口)
          │
[ Chrome / Edge / Brave 扩展 (固定 ID: emacdnjklablpggjeffmmnmjpfdjieal) ]
```

### 2. 仓库目录结构

```text
.
├── backend/                  # 本地 MCP 服务端、权限审批引擎、命令执行器、CLI 与 Native Host
├── extension/                # 跨浏览器 MV3 扩展源码（Chrome/Edge/Brave 与 Firefox）
├── plugins/
│   ├── web/                  # 可选插件：本地回环无头浏览器预览与截图诊断
│   └── godot/                # 可选插件：Godot 运行测试与状态检查
├── scripts/                  # 跨平台一键安装脚本（bootstrap.sh / bootstrap.ps1 / install.*）
├── skills/                   # 可选 Gemini 本地代码工作流 Skill 模板
├── docs/                     # 协议文档与 Cloudflare Named Tunnel 指南
├── deploy/                   # 自有 VPS 固定域名与多机常驻部署套件（均为脱敏模板）
│   ├── nginx/
│   │   ├── direct-443.conf.example      # 常规公网 443 Nginx 配置模板
│   │   └── sni-split-8443.conf.example  # 443 stream SNI 分流 Nginx 配置模板
│   ├── ssh/
│   │   └── ssh-config.example           # ~/.ssh/config 反向隧道配置模板
│   ├── macos/
│   │   ├── setup-macos-fixed-domain.sh  # macOS 一键安装 + 扩展复制到文稿 + launchd 常驻
│   │   ├── manage.sh                    # macOS 日常启停 / 日志 / 公网连通性检查脚本
│   │   ├── com.local.gemini-bridge.serve.plist.template
│   │   ├── com.local.gemini-bridge.tunnel.plist.template
│   │   └── com.local.gemini-bridge.health.plist.template
│   ├── linux/
│   │   ├── setup-linux-fixed-domain.sh  # Linux 一键安装 + systemd --user 常驻
│   │   ├── manage.sh                    # Linux 日常启停 / journalctl 日志 / 校验脚本
│   │   ├── gemini-bridge-serve.service.template
│   │   ├── gemini-bridge-tunnel.service.template
│   │   └── gemini-bridge-health.service.template
│   └── windows/
│       ├── setup-windows-fixed-domain.ps1  # Windows 一键安装 + 任务计划程序断线重连常驻
│       ├── manage.ps1                   # Windows 日常启停 / 日志 / 校验 / 卸载脚本
│       ├── loop-common.ps1
│       ├── run-serve-loop.ps1
│       ├── run-tunnel-loop.ps1
│       └── run-health-loop.ps1
├── README.md                 # 本指南
├── README.upstream.md        # 上游 v0.2.5 英文文档
├── README.zh-CN.md           # 上游 v0.2.5 中文文档
└── LICENSE                   # MIT License
```

### 3. 准备 VPS 与域名（一次性）

1. **域名要求**：
   - 必须使用 **标准 HTTPS `443` 端口**（Google Custom Connected Apps 不支持 `:8443` 等非标准端口）。
   - 建议分配**独立子域名**（例如 `br-mac.example.com`），不要挂载在子路径下（OAuth 元数据 `/.well-known/*` 和 `/mcp` 均挂载在根路径）。
   - 为该子域名配置有效公网 SSL 证书（推荐 Let's Encrypt 或泛域名证书 `*.example.com`）。
   - **链路稳定性提示**：Google 后端会从海外连续请求该域名，请确保 **本机 ↔ VPS 的 SSH 延迟/丢包低** 且 **VPS `443` 端口允许海外 IP 访问**。
2. **在 VPS 配置 Nginx**：
   - 若 VPS 的 Nginx 直接监听公网 `443`，参考 [deploy/nginx/direct-443.conf.example](deploy/nginx/direct-443.conf.example)。
   - 若 VPS 的 `443` 已有 `stream` SNI 分流，参考 [deploy/nginx/sni-split-8443.conf.example](deploy/nginx/sni-split-8443.conf.example)。
   - 配置好后执行 `sudo nginx -t && sudo systemctl reload nginx`。

### 4. 配置 SSH 私钥与反向隧道

- **macOS / Linux**：将私钥放入 `~/.ssh/` 并收紧权限（**切勿放在 `~/Downloads/` 或 `~/Documents/` 下**，避免 macOS 后台 `launchd` 因 TCC 权限报错 `Operation not permitted`）：
  ```bash
  mkdir -p ~/.ssh
  cp /path/to/your-vps-key.pem ~/.ssh/your-vps-key.pem
  chmod 600 ~/.ssh/your-vps-key.pem
  ```
- **Windows**：确保已启用 OpenSSH 客户端，将私钥放在 `%USERPROFILE%\.ssh\`（若权限过宽报 `UNPROTECTED PRIVATE KEY FILE`，可在下一步脚本加 `-FixKeyAcl` 自动收紧 ACL）。
- 在 `~/.ssh/config`（Windows 为 `%USERPROFILE%\.ssh\config`）中添加节点配置（模板见 [deploy/ssh/ssh-config.example](deploy/ssh/ssh-config.example)）：
  ```sshconfig
  Host gemini-vps
      HostName <YOUR_VPS_IP_OR_DOMAIN>
      User ubuntu
      Port 22
      IdentityFile ~/.ssh/your-vps-key.pem
      IdentitiesOnly yes
      ServerAliveInterval 15
      ServerAliveCountMax 3
      TCPKeepAlive yes
      StrictHostKeyChecking accept-new
      ExitOnForwardFailure yes
      Compression yes
      RemoteForward 127.0.0.1:47645 127.0.0.1:47645
  ```
- 先手工测试一次免密登录（确认能连上并将首次指纹写入 `known_hosts`，随后 `exit` 退出）：
  ```bash
  ssh gemini-vps
  ```

### 5. 一键部署三端常驻服务（HTTPS 克隆，免配 GitHub SSH Key）

#### macOS（`launchd` 常驻 + 联合健康监督）

```bash
git clone https://github.com/kkgace/gemini-bridge-all.git
cd gemini-bridge-all

bash deploy/macos/setup-macos-fixed-domain.sh \
  --origin https://br-mac.example.com \
  --ssh-host gemini-vps \
  --project /path/to/your/workspace
```

**常用可选参数**：`--port 47646`（多机共用同一 VPS 时指定）、`--web`（安装无头浏览器预览/截图插件）、`--with-cloudflared`（同时下载 `cloudflared`）。

> 脚本会自动调用 `scripts/bootstrap.sh --source-dir` 安装环境、注册 Chrome Native Host（无权写入 Edge 目录时安全跳过）、将解压版扩展同步到 `~/Documents/gemini-bridge-extension`，并启动 `serve`、`tunnel`（远端转发失败时按 5s/10s/20s… 指数退避，最长 300s）与联合健康监督三个 `launchd` 服务。

#### Linux（`systemd --user` 常驻 + 断线重连）

```bash
git clone https://github.com/kkgace/gemini-bridge-all.git
cd gemini-bridge-all

bash deploy/linux/setup-linux-fixed-domain.sh \
  --origin https://br-linux.example.com \
  --ssh-host gemini-vps \
  --port 47646 \
  --project /path/to/your/project \
  --linger
```

- `--linger` 会执行 `loginctl enable-linger "$USER"`，保证退出桌面会话后服务仍持续运行。
- 扩展加载目录：`~/Documents/gemini-bridge-extension`（若无 `~/Documents` 则为 `~/.local/share/gemini-bridge/extension/chromium`）。

#### Windows（PowerShell + 任务计划程序常驻）

在普通用户 PowerShell 中执行：

```powershell
git clone https://github.com/kkgace/gemini-bridge-all.git
cd gemini-bridge-all

powershell -ExecutionPolicy Bypass -File .\deploy\windows\setup-windows-fixed-domain.ps1 `
  -Origin https://br-win.example.com `
  -SshHost gemini-vps `
  -Port 47647 `
  -Project D:\workspace\your-project `
  -FixKeyAcl "$env:USERPROFILE\.ssh\your-vps-key.pem"
```

- 脚本会核对 `-Port` 与 `ssh -G` 的 `RemoteForward` 是否一致，安装服务与桌面伴侣、复制扩展到 `文档\gemini-bridge-extension`，并创建当前用户级计划任务 **`GeminiBridge-Serve`**、**`GeminiBridge-Tunnel`** 和 **`GeminiBridge-Health`**（无弹窗后台运行，远端转发失败时指数退避重连）。

部署完成后，按[第三节](#三在浏览器与-gemini-网页版完成配对与验证所有方案通用--4-步必成)完成扩展加载与 Gemini 配对。

### 6. 多台电脑同时部署指南

不要让两台电脑共用同一个子域名和端口（否则会互相顶替连接，本地 OAuth 凭证库独立也会导致反复重新配对）。推荐**主域名共用同一张泛域名证书 `*.example.com`，每台电脑独占一个子域名和端口**：

| 电脑 | 子域名 | VPS 转发端口 (`RemoteForward` & Nginx) | 本地 `setup` 参数 |
| :--- | :--- | :--- | :--- |
| Mac 1 | `mac1.example.com` | `127.0.0.1:47645` | `--origin https://mac1.example.com --port 47645` |
| Linux 1 | `linux1.example.com` | `127.0.0.1:47646` | `--origin https://linux1.example.com --port 47646` |
| Windows 1 | `win1.example.com` | `127.0.0.1:47647` | `-Origin https://win1.example.com -Port 47647` |

两台或多台电脑可以**同时在线**，在 Gemini 网页版中分别 `@` 对应连接器即可操作各自电脑上的项目。

---

## 六、日常运维、工作区管理与安全基线

### 1. 常驻服务管理命令（方案 C）

| 平台 | 命令 |
| :--- | :--- |
| **macOS** | `bash deploy/macos/manage.sh status \| logs \| start \| stop \| restart \| verify https://br-mac.example.com` |
| **Linux** | `bash deploy/linux/manage.sh status \| logs \| start \| stop \| restart \| verify https://br-linux.example.com` |
| **Windows** | `powershell -ExecutionPolicy Bypass -File .\deploy\windows\manage.ps1 status \| logs \| start \| stop \| restart \| verify https://br-win.example.com \| uninstall` |

执行 `verify` 时，看到 `/mcp` 返回 `HTTP/2 401`（带 `WWW-Authenticate` 头）且 `/.well-known/oauth-protected-resource/mcp` 返回 `HTTP/2 200` 即表示公网链路打通。

### 2. 工作区管理命令

```bash
# 注册新项目并设为默认
gemini-bridge add /path/to/another-project --default

# 查看已注册项目
gemini-bridge projects

# 移除项目（不会删除磁盘文件）
gemini-bridge remove <project-name>
```

### 3. 权限与安全基线

- **推荐权限基线**：在 Gemini 页面控制岛设置中保持 **读取 = 允许（Allow）**、**写入 / 命令 = 每次询问（Ask）**，避免未审阅的写操作或危险命令直接落地。谨慎开启「自动跳过网页权限确认」。
- **流量与上下文建议**：每次工具调用本质是几 KB～几十 KB 的 JSON 文本；VPS 侧同时计入入站与出站。让 Gemini 查日志或跑测试时尽量限制输出行数，可同时节省流量与免费版/付费版上下文额度。
- **隐私安全**：切勿将 `~/.ssh/*.pem`、本地状态目录（如 `owner.sqlite3`）、私密直连网址或 Named Tunnel Token 同步至网盘或提交到 Git 仓库。

---

## 七、常见问题排查

| 现象 | 原因 | 解决方法 |
| :--- | :--- | :--- |
| `gemini.google.com/apps` 找不到「自定义（Custom）」入口 | 活动记录未开启、使用工作/学校账号或地区/语言灰度 | 开启 **Gemini 应用活动记录（Keep Activity）**，改用年满 18 岁的个人 Google 账号，必要时将语言切为 English 后刷新 |
| Cloudflare 临时隧道报 `HTTP 429` 限流 | 共享代理/出口 IP 触发 `trycloudflare.com` 匿名限流 | 使用 `gemini-bridge tunnel --tunnel-provider localhost.run` 快速切换，或改用[方案 B](#四方案-bcloudflare-免费固定域名无-vps) / [方案 C](#五方案-c自有-vps-固定域名--三端断线自动重连常驻) 固定域名 |
| `gemini-bridge serve` 报错 `[Errno 48] Address already in use` | `~/.ssh/config` 误写成了 `LocalForward` 占用本机端口 | 改为 `RemoteForward 127.0.0.1:47645 127.0.0.1:47645`，清理旧 `ssh` 进程（若曾 `Ctrl+Z` 挂起需 `kill -9`） |
| 隧道日志反复出现 `remote port forwarding failed` | VPS 上旧 SSH 会话仍占用 `127.0.0.1:<port>` | 客户端会指数退避重连；需人工回收时，在 VPS 上确认监听进程属于该转发后再结束对应会话 |
| `launchd` 日志报 `Load key ... Operation not permitted` | macOS TCC 限制后台进程读取 `~/Downloads/` 或 `~/Documents/` | 将私钥移入 `~/.ssh/` 并执行 `chmod 600` |
| 添加 MCP 提示「此网址似乎不是有效的 MCP 服务器」或弹出要求填客户 ID/密钥 | 多为链路丢包超时导致 4 步 OAuth 握手失败，或 Nginx 未关闭缓冲 | 不需要手填 Client ID/Secret；检查本机 ↔ VPS 链路稳定性、确认 Nginx 已设 `proxy_buffering off;` 并使用标准 `443` 端口 |
| 非 `443` 端口（如 `:8443`）无法接入 | Google Custom Connected Apps 仅允许标准 `443` 端口 | 使用 Nginx 在 `443` 上按 `server_name`（或 `stream` SNI）多域名共存 |
| 点击控制岛 `Activate` 提示 `"Gemini Bridge" not found in @ menu` | 自定义连接器实际名称与默认搜索词不一致或页面未刷新 | 在输入框敲 `@` 查看实际连接器名称，填回弹窗点击 **Save & activate**（或先刷新网页） |
| Chrome 打开 `gemini.google.com` 报连接不安全 | 浏览器旧连接池缓存或启用了安全 DNS（DoH）绕过本机代理 | 访问 `chrome://net-internals/#sockets` 点击 Flush，或在 `chrome://settings/security` 关闭「使用安全 DNS」 |
