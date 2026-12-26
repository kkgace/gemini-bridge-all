# Gemini Bridge（自托管固定域名 & 多端部署版）

本仓库基于开源项目 [Sword-New-New/Gemini-Bridge](https://github.com/Sword-New-New/Gemini-Bridge) **`v0.2.5`**（MIT License，原版英文说明见 [README.upstream.md](README.upstream.md)，原版中文说明见 [README.zh-CN.md](README.zh-CN.md)），保留完整源码，并补充了**自有 VPS 固定 HTTPS 域名 + SSH 反向隧道 + macOS `launchd` 断线自动重连常驻脚本**，便于在其他电脑上一键部署和复用。

> 仓库内**仅包含源码、部署模板与脚本**；Python 虚拟环境、第三方依赖包及 `uv`/`cloudflared` 等会在目标机器安装时自动从网络下载，未打包进仓库。

---

## 一、架构说明

固定域名模式下的完整链路如下：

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

**核心特性：**
- **网页端驱动本地代码库**：在 Gemini 网页版里读取项目文件、查看 Git 状态、修改代码、执行本地命令。
- **本地审批安全门禁**：读写权限分离；写入文件弹出红绿 Diff 审批卡片，高危操作与命令支持人工确认与一键终止进程树。
- **固定域名免反复重绑**：重启本机服务或切换网络后域名不变，无需重新去 Gemini 网页版更换 `/mcp` 地址。

---

## 二、仓库目录结构

```text
.
├── backend/                  # 本地 MCP 服务端、权限审批引擎、命令执行器、CLI 与 Native Host
├── extension/                # 跨浏览器 MV3 扩展源码（Chrome/Edge/Brave 与 Firefox）
├── plugins/
│   ├── web/                  # 可选插件：本地回环无头浏览器预览与截图诊断
│   └── godot/                # 可选插件：Godot 运行测试与状态检查
├── scripts/                  # 官方跨平台安装脚本（bootstrap.sh / bootstrap.ps1 / install.*）
├── skills/                   # 可选 Gemini 本地代码工作流 Skill 模板
├── docs/                     # 协议文档与 Cloudflare Named Tunnel 指南
├── deploy/                   # 本仓库新增：固定域名与多机部署套件（均为脱敏模板）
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

---

## 三、在新 Mac 上部署（固定域名 + 断线自动重连）

### 第 1 步：准备 VPS 与域名（一次性）

1. **域名要求**：
   - 必须使用 **标准 HTTPS `443` 端口**（Google Custom Connected Apps 不支持 `:8443` 等非标准端口）。
   - 建议分配**独立子域名**（例如 `br-mac.example.com`），不要挂载在子路径下（OAuth 元数据 `/.well-known/*` 和 `/mcp` 均挂载在根路径）。
   - 为该子域名配置有效公网 SSL 证书（推荐 Let's Encrypt 或泛域名证书 `*.example.com`）。
   - **链路稳定性提示**：Google 后端会从海外连续请求该域名，请确保 **Mac ↔ VPS 的 SSH 延迟/丢包低** 且 **VPS `443` 端口允许海外 IP 访问**。
2. **在 VPS 配置 Nginx**：
   - 若 VPS 的 Nginx 直接监听公网 `443`，参考 [deploy/nginx/direct-443.conf.example](deploy/nginx/direct-443.conf.example)。
   - 若 VPS 的 `443` 已有 `stream` SNI 分流，参考 [deploy/nginx/sni-split-8443.conf.example](deploy/nginx/sni-split-8443.conf.example)。
   - 配置好后执行 `sudo nginx -t && sudo systemctl reload nginx`。

---

### 第 2 步：配置新 Mac 的 SSH 私钥与反向隧道

1. **将登录 VPS 的私钥放入 `~/.ssh/` 并收紧权限**（重要：不要放在 `~/Downloads/` 或 `~/Documents/` 下，否则 macOS 后台 `launchd` 进程会因 TCC 权限拦截报错 `Operation not permitted`）：
   ```bash
   mkdir -p ~/.ssh
   cp /path/to/your-vps-key.pem ~/.ssh/your-vps-key.pem
   chmod 600 ~/.ssh/your-vps-key.pem
   ```
2. **在 `~/.ssh/config` 中添加节点配置**（模板见 [deploy/ssh/ssh-config.example](deploy/ssh/ssh-config.example)）：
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
3. 先手工测试一次免密登录（确认能连上且首次指纹写入 `known_hosts`，随后 `exit` 退出）：
   ```bash
   ssh gemini-vps
   ```

---

### 第 3 步：拉取仓库并一键安装常驻服务

在新 Mac 终端执行：

```bash
git clone git@github.com:kkgace/gemini-bridge-all.git
cd gemini-bridge-all

# 一键安装本地服务 + 复制浏览器扩展到 ~/Documents/gemini-bridge-extension + 注册 launchd 自动重连常驻
bash deploy/macos/setup-macos-fixed-domain.sh \
  --origin https://br-mac.example.com \
  --ssh-host gemini-vps \
  --project /path/to/your/workspace
```

**常用可选参数：**
- `--port 47646`：修改本地监听端口（多台 Mac 共用同一台 VPS 时使用，需与 `RemoteForward` 和 Nginx 保持一致）。
- `--web`：额外安装可选无头浏览器预览/截图插件（用于本地网页 UI 验收）。
- `--with-cloudflared`：同时下载 `cloudflared`（固定域名模式默认跳过）。

> 脚本会自动处理以下事项：
> 1. 调用 `scripts/bootstrap.sh --source-dir` 从网络在线拉取 `uv` / Python 3.12 依赖并安装 `gemini-bridge`（不入库任何第三方包）。
> 2. 注册 Chrome Native Messaging Host（若本机无权限写入 Microsoft Edge 目录会安全跳过并保留 Chrome 配置）。
> 3. 把解压版 Chrome 扩展同步一份到 `~/Documents/gemini-bridge-extension`，方便选择加载。
> 4. 生成并启动三个 macOS `launchd` 服务（serve、SSH 反向隧道、联合健康监督）。隧道在 `remote port forwarding failed` 时按 5s、10s、20s… 指数退避，最长 300 秒；健康监督同时检查本地 `/healthz`（带 nonce）、进程存活和公网 `/mcp` 的 401/`WWW-Authenticate`，失败时重启对应一侧并写下原因。

安装完成后可立即验证公网端点：
```bash
bash deploy/macos/manage.sh verify https://br-mac.example.com
```
看到 `/mcp` 返回 `HTTP/2 401`（带 `WWW-Authenticate` 头）且 `/.well-known/oauth-protected-resource/mcp` 返回 `HTTP/2 200` 即表示公网链路打通。

---

### 第 4 步：在 Chrome 与 Gemini 网页版完成配对

1. **加载 Chrome 扩展**：
   - 打开 `chrome://extensions` → 开启右上角 **开发者模式**。
   - 点击 **加载已解压的扩展程序** → 在左侧边栏选择 **文稿（Documents）→ `gemini-bridge-extension`**。
   - 扩展 ID 已固定为 `emacdnjklablpggjeffmmnmjpfdjieal` 并自动预注册，**无需手动复制 ID**。
2. **添加自定义 MCP 连接器**：
   - 打开 `https://gemini.google.com/apps` → **已关联的应用 → 自定义（Custom）**。
   - 填入你的固定地址：
     ```text
     https://br-mac.example.com/mcp
     ```
   - **客户 ID / 客户密钥（Client ID / Client Secret）留空**即可（服务端已启用 OAuth 2.1 动态客户端注册）。
3. **批准本地配对**：
   - 浏览器跳转到授权页并显示配对码后，在 Mac 终端执行：
     ```bash
     ~/.local/bin/gemini-bridge approve <PAIRING_CODE>
     ```
   - 回到浏览器点击 **Continue**，刷新 `https://gemini.google.com` 页面，看到页面上的控制岛变成**绿色**即连接成功。
4. **开始使用**：
   - 新建对话，点击控制岛的 **Activate**（或在输入框键入 `@` 选择你的自定义连接器）。

---

## 四、多台电脑同时部署指南

不要让两台电脑共用同一个子域名和端口（否则会互相顶替连接，且本地 OAuth 凭证库独立会导致反复重新配对）。推荐做法是**主域名共用同一张泛域名证书 `*.example.com`，每台电脑独占一个子域名和端口**：

| 电脑 | 子域名 | VPS 转发端口 (`RemoteForward` & Nginx) | 本地 `setup` 参数 |
| :--- | :--- | :--- | :--- |
| Mac 1 | `mac1.example.com` | `127.0.0.1:47645` | `--origin https://mac1.example.com --port 47645` |
| Mac 2 | `mac2.example.com` | `127.0.0.1:47646` | `--origin https://mac2.example.com --port 47646` |

这样两台电脑可以**同时在线**，在 Gemini 网页版中分别 `@` 对应连接器即可操作各自电脑上的项目。

---

## 五、Linux 与 Windows 部署（固定域名 + 断线自动重连）

VPS Nginx 配置、标准 `443` 端口要求及 Gemini 网页端配对流程与第三节完全一致；**多台电脑共用同一台 VPS 时，请使用不同子域名与端口**（如 Linux 用 `47646`、Windows 用 `47647`）。

### 1. Linux（`systemd --user` 常驻 + 5 秒自动重连）

1. 将私钥放入 `~/.ssh/` 并执行 `chmod 600 ~/.ssh/your-vps-key.pem`，参照 [deploy/ssh/ssh-config.example](deploy/ssh/ssh-config.example) 在 `~/.ssh/config` 配好 `RemoteForward` 并先 `ssh gemini-vps` 测试免密登录。
2. 一键安装并启动 `systemd --user` 常驻服务：
   ```bash
   git clone git@github.com:kkgace/gemini-bridge-all.git
   cd gemini-bridge-all
   bash deploy/linux/setup-linux-fixed-domain.sh \
     --origin https://br-linux.example.com \
     --ssh-host gemini-vps \
     --port 47646 \
     --project /path/to/your/project \
     --linger
   ```
   - `--linger` 会执行 `loginctl enable-linger "$USER"`，保证退出桌面会话后服务仍持续运行。
   - Chrome 扩展加载目录：`~/Documents/gemini-bridge-extension`（若无 `~/Documents` 则为 `~/.local/share/gemini-bridge/extension/chromium`）。
3. 日常管理与公网校验：
   ```bash
   bash deploy/linux/manage.sh status
   bash deploy/linux/manage.sh logs
   bash deploy/linux/manage.sh verify https://br-linux.example.com
   ```

### 2. Windows（PowerShell + 任务计划程序断线重连）

1. 确保系统已启用 Windows OpenSSH 客户端，在 `%USERPROFILE%\.ssh\config` 配置好 `RemoteForward` 并先手工执行一次 `ssh gemini-vps` 写入 `known_hosts`。
2. 在普通 PowerShell 中拉取仓库并运行一键部署脚本（如私钥权限过宽导致 `ssh` 报 `UNPROTECTED PRIVATE KEY FILE`，可加 `-FixKeyAcl` 参数自动收紧 ACL）：
   ```powershell
   git clone git@github.com:kkgace/gemini-bridge-all.git
   cd gemini-bridge-all
   powershell -ExecutionPolicy Bypass -File .\deploy\windows\setup-windows-fixed-domain.ps1 `
     -Origin https://br-win.example.com `
     -SshHost gemini-vps `
     -Port 47647 `
     -Project D:\workspace\your-project `
     -FixKeyAcl "$env:USERPROFILE\.ssh\your-vps-key.pem"
   ```
   - 脚本会核对 `-Port` 与 `ssh -G` 的 `RemoteForward` 是否一致，安装服务与桌面伴侣、把 Chrome/Edge 扩展复制到 `文档\gemini-bridge-extension`，并创建当前用户级计划任务 **`GeminiBridge-Serve`**、**`GeminiBridge-Tunnel`** 和 **`GeminiBridge-Health`**。循环日志为纯文本，并区分端口冲突、锁冲突、非法 origin 和解释器缺失。隧道在远端转发失败时指数退避，而不是固定 5 秒重试。
3. 日常管理与公网校验：
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\deploy\windows\manage.ps1 status
   powershell -ExecutionPolicy Bypass -File .\deploy\windows\manage.ps1 logs
   powershell -ExecutionPolicy Bypass -File .\deploy\windows\manage.ps1 verify https://br-win.example.com
   ```

### 3. 无需自有 VPS 的临时隧道模式（或 Cloudflare Named Tunnel）

```bash
gemini-bridge tunnel
# 或指定 localhost.run：
gemini-bridge tunnel --tunnel-provider localhost.run
  ```
  Cloudflare Named Tunnel 固定域名配置见 [docs/CLOUDFLARE_NAMED_TUNNEL.md](docs/CLOUDFLARE_NAMED_TUNNEL.md)。

---

## 六、日常运维与安全建议

### 1. 常驻服务管理命令

```bash
# 查看 launchd 运行状态与本地监听端口
bash deploy/macos/manage.sh status

# 实时查看错误/运行日志
bash deploy/macos/manage.sh logs

# 重启 / 停止 / 启动
bash deploy/macos/manage.sh restart
bash deploy/macos/manage.sh stop
bash deploy/macos/manage.sh start

# 校验公网 HTTPS 端点是否正常响应
bash deploy/macos/manage.sh verify https://br-mac.example.com
```

### 2. 工作区管理命令

```bash
# 注册新项目并设为默认
gemini-bridge add /path/to/another-project --default

# 查看已注册项目
gemini-bridge projects

# 移除项目
gemini-bridge remove <project-name>
```

### 3. 权限与流量说明
- **推荐权限基线**：在 Gemini 页面控制岛设置中保持 **读取 = 允许（Allow）**、**写入 / 命令 = 询问（Ask）**，避免未审阅的写操作或危险命令直接落地。
- **流量说明**：每次工具调用本质是几 KB～几十 KB 的 JSON 文本；VPS 侧同时计入入站和出站，总流量约为纯文本的 2 倍。让 Gemini 查日志或跑测试时尽量限制输出行数（如 `head`/`tail` 或单测过滤），可进一步降低流量与上下文消耗。
- **隐私安全**：切勿将 `~/.ssh/*.pem`、`~/Library/Application Support/Gemini Bridge/owner.sqlite3` 等本地密钥和凭证文件同步到云盘或提交进 Git 仓库。

---

## 七、常见问题排查

| 现象 | 原因 | 解决方法 |
| :--- | :--- | :--- |
| `gemini-bridge serve` 报错 `[Errno 48] Address already in use` | `~/.ssh/config` 误写成了 `LocalForward` 占用本机端口 | 改为 `RemoteForward 127.0.0.1:47645 127.0.0.1:47645`，清理旧 `ssh` 进程（若曾 `Ctrl+Z` 挂起需 `kill -9`） |
| 隧道日志反复出现 `remote port forwarding failed` | VPS 上旧 SSH 会话仍占用 `127.0.0.1:<port>` | 客户端会指数退避重连。需要人工回收时，先在 VPS 上确认监听进程属于这条 Gemini Bridge 转发，再结束该会话；这是可选运维步骤，循环脚本不会自动杀远端监听 |
| `launchd` 日志报 `Load key ... Operation not permitted` | macOS TCC 限制后台进程读取 `~/Downloads/` 或 `~/Documents/` | 将私钥移入 `~/.ssh/` 并执行 `chmod 600` |
| 添加 MCP 提示「此网址似乎不是有效的 MCP 服务器」或弹出要求填客户 ID/密钥 | 多为链路丢包超时导致 4 步 OAuth 握手失败，或 Nginx 未关闭缓冲 | 不需要手填 Client ID/Secret；检查 Mac ↔ VPS 链路稳定性、确认 Nginx 已设 `proxy_buffering off;` 并使用标准 `443` 端口 |
| 非 443 端口（如 `:8443`）无法接入 | Google Custom Connected Apps 仅允许标准 `443` 端口 | 使用 Nginx 在 `443` 上按 `server_name`（或 `stream` SNI）多域名共存 |
| 点击控制岛 `Activate` 提示 `"Gemini Bridge" not found in @ menu` | 自定义连接器实际名称与默认搜索词不一致或页面未刷新 | 在输入框敲 `@` 查看实际连接器名称，填回弹窗点击 **Save & activate**（或先刷新网页） |
| Chrome 打开 `gemini.google.com` 报连接不安全 | 浏览器旧连接池缓存或启用了安全 DNS（DoH）绕过本机代理 | 访问 `chrome://net-internals/#sockets` 点击 Flush，或在 `chrome://settings/security` 关闭「使用安全 DNS」 |
