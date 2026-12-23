# 可选的公网中转

本机使用无需安装这一部分。公网入口只适合具备 DNS、TLS、Linux 防火墙和 Windows 服务维护经验的用户。以下脚本面向 **Linux x86-64、systemd、Caddy 和 nftables**。先在自己控制的环境验证模板，再考虑发布到公网。请勿把 Docker 端口直接转到公网。

普通浏览器入口为 `https://你的域名/`。它通过 443 跳转到 `https://你的域名:14443/`。后者承载登录、文件和桌面流量。访问网络必须放行 TCP 14443。Windows 主机必须开机，Docker Desktop 和 CIDRelay 需正常运行。本机 `http://127.0.0.1:<CID_LOCAL_PORT>/` 与公网访问同一桌面，两端凭据相互独立。

本机端口以控制台显示为准。新安装首次选取可用端口，旧配置缺省值为 13300。Windows 中转程序构建时会固定此端口，VPS 无需知道这个值。请勿手动改变已部署的本机端口。

在 Windows 双击 **Claude-in-Docker · CǐD** 进入控制台，选择 **密码与验证器 → 绑定验证器**，用验证器扫码。远程密码独立于本机密码。网页只需要密码和六位动态码，`cid` 是密码管理器的账号标识。动态码与恢复码均防止重复使用。验证器密钥、二维码和恢复码留在 Windows 端。密码验证时不向 VPS 存储登录资料。

本地和公网会话有效期分别为 12 小时和 8 小时。相同入口再次登录时可能出现接管确认。若远程请求了接管，请使用下一枚动态码。主动退出会断开对应 WebSocket 并清理当前会话。退出网页不会注销 Linux 内的 Claude 账号。

## 端口和信任关系

| 监听位置 | 用途 |
|---|---|
| Windows `127.0.0.1:<CID_LOCAL_PORT>` | 本机认证入口，Docker 唯一回环发布端口 |
| Windows `127.0.0.1:13443` | CIDRelay 的 HTTPS/WSS、密码与第二因子验证 |
| Windows `127.0.0.1:13480` | HTTP-01，限证书验证 |
| VPS 80、443 | HTTP-01 路径代理和入口跳转，由既有 Caddy 托管 |
| VPS 14443 | systemd 套接字转到回环 17443，原样转发浏览器的 TLS |
| VPS 17444 | 专用 frps 控制端口，双向 TLS 与独立令牌 |
| VPS `127.0.0.1:17443`、`127.0.0.1:17480` | 限制反向映射到两个指定端口 |

CIDRelay 运行于受限 SID 的 LocalService。它持有 HTTPS 私钥并通过 frpc 主动连出。frps 和隧道认证侧不能绕过应用层第二因子。用户真实操作通过同源校验、HttpOnly 会话 Cookie 与保存在当前来源 sessionStorage 中的绑定值检查。WebSocket 在握手中携带绑定值。文件下载另需绑定具体目标、30 秒内可用一次的票据。上传单段 64 MiB，分段总长度字段上限 4 GiB。文件操作限于 `/workspace/Transfer`。

中转服务与网络出口分开。首次配置中转时请关闭 SSH，配置密码和验证器后可同时启用。中转服务只负责跳转、校验路径和 TCP 转发。共用 VPS 时，代理应使用独立进程和凭据。主机管理员可同时观察入口和出口，故障也会同时影响两项服务。它仍能控制跳转、网络可用性和 HTTP-01 路由，因此必须保护管理权限和域名解析。

公网和本机均支持[快捷剪贴板](../docs/control.md#快捷剪贴板)、原生手动剪贴板、文件传输和输入法。快捷复制沿用已认证的桌面通道，公网浏览器导出小文件时点击文件名下载。服务端不读取 Windows 剪贴板。快速中文输入需要通过对应入口的同源、会话绑定和活动连接检查。每次选词开始时查询当前输入上下文，确认时再提交文字。公网链路的往返时延会影响确认速度，本机测试耗时不能用于估算外网体验。

Linux 端仅在 remote 模式挂载中转密钥的校验值。更换内部密钥时，Windows 服务和桌面的校验值必须同步更新。维护脚本的 `-RotateBackend` 选项用于将已经准备好的新密钥应用到受限服务，不重新生成公网密码或验证器。更新前记录可回退的版本，更新后分别测试旧密钥拒绝、新密钥接受、远程认证及注销断开。不要把私有材料放入源码包。

## 维护

- `.\cid.cmd remote disable` 通过 Windows 管理员确认停止并禁用 CIDRelay。本机仍可使用。
- `.\cid.cmd remote enable` 检查工作账户、桌面健康、网络隔离和挂载后启用中转。
- `.\cid.cmd build` 可重新编译服务程序，随后在没有远程用户时执行 `.\windows\Update-Relay.ps1`。它核对预期 SHA-256，保留原二进制，替换后检查回环监听，异常时回退。该脚本仅更新服务程序，密钥与证书保留。
- 浏览器证书由 Windows 使用 ACME HTTP-01 获取，余期不超过 21 天时尝试续期，定期检查。保持域名与 80 端口验证路径可用。中转双方的自建 mTLS 证书另有 730 天有效期，须在过期前重新配对并同步更换双方材料。
- 动态码使用多个 HTTPS 时间来源进行一致性校验，减少主机时钟偏差影响。若时间来源无法达成一致且已有时间参考失效，动态码可能暂时不可用。不要关闭证书或 OTP 验证。

## 首次部署

### 准备本机和服务器

- 先完成[本机安装](../windows/README.md)。准备 PowerShell 7.4+、Python 3.11+ 和 `cryptography`。保留原节点文件及固定 IPv4。中转和代理可以共用 VPS 和 IPv4，节点端口须避开 80、443、14443、17444。DNS 应将自有域名的 A 记录直接指向这台 VPS。模板不负责配置 IPv6、CDN 或通用反向代理。
- 模板要求已有 Caddy 导入 `/etc/caddy/sites.d/*.caddy`，TCP 80 与 443 可访问，存在 `/usr/lib/systemd/systemd-socket-proxyd`，并且 nftables 已有可按元素控制入站 TCP 的集合。模板默认使用 `inet filter public_tcp` 和 `nftables.service`。生成器允许指定表、集合、服务名称，完全不同的防火墙布局需自行适配和复核。脚本不会创建通用防火墙。
- 安装服务之前先备份 VPS 配置，确认 14443、17443、17444、17480 均空闲。限制 VPS 管理登录，尽量把控制端口 17444 的来源限制到受信任的网络。切勿覆盖已有 FRP、Caddy、SSH 或防火墙配置。

### 生成专用配置

以下操作用于转发 Windows 上的桌面。远程访问期间请保持 Windows 运行。

新版安装向导第二步可预填域名和 VPS 地址。已有安装可先停止桌面，在「桌面 → 公网转发设置」保存这两项。保存会启动桌面，请再次停止后继续配对。已填好这两项的用户可跳过手动编辑配置的步骤。安装好服务后，用同一页面开启或关闭转发。关闭会断开公网连接，保留本机桌面。更换已配对的域名需要重新签发证书和配对。

1. 保存应用后停止 CǐD。若配对过 SSH，先执行 `.\cid.cmd hostrun revoke`。在安装目录的私有 `.env` 内填写下面两项，保持其他值不变。每项仅出现一次，域名小写，不带协议、路径、端口或引号。以下保留示例会被校验器拒绝，请替换为实际值。

```dotenv
CID_RELAY_HOST=desktop.example.org
CID_RELAY_ADDRESS=192.0.2.1
```

2. 在本机安装目录执行以下命令。重新导入使中转域名进入 DNS 与路由拒绝策略。选择过 Quad9 时请给 `node update` 加 `-BackupDNS Quad9`。安装器的便携 PowerShell 位于 `local\tools\shell\pwsh.exe`，部分机器直接使用系统 `pwsh`。

```powershell
.\cid.cmd stop
$NodeConfig = Read-Host '原始单节点文件的完整路径'
$NodeIPv4 = Read-Host '节点公网 IPv4'
.\cid.cmd node update -NodeFile $NodeConfig -NodeIP $NodeIPv4
.\windows\Fetch-Relay.ps1
python -B remote/initialize.py check
python -B remote/initialize.py init
python -B remote/initialize.py pack
.\cid.cmd remote prepare
```

`check` 只校验本机配置、节点拦截项和模板变量。`init` 生成私有 mTLS、令牌、密码、TOTP 种子与恢复码，已有注册时拒绝覆盖。`pack` 将服务端所需材料打包。如有必要，给 `check` 和 `pack` 同时追加 `--nft-table 表名 --nft-set 集合名 --firewall-service 服务名.service`。`remote prepare` 编译本机中转、生成本机二维码，备份并切换到禁用 SSH 的远程安全桌面，校验后保持 Windows 公网服务未安装。

**`local/relay/cid-server.tar.gz` 含私钥。** 仅通过已核对主机身份的加密通道传给自己的 VPS。不要上传整个 `local`、Windows 中转目录、节点、二维码或恢复点。公开源码中的 `vps/` 文件是模板，必须用生成后的文件。

### 按顺序启用

1. 在 VPS 将私有包保存为 `/root/cid-server.tar.gz`，权限限制为 root 可读。检查归档文件和已渲染的配置。先单独解出 `stage.sh`，它会准备带标记的工作目录、校验 FRP、DNS 和防火墙。成功后再解包其余文件。以下各步仅在上一步成功时执行。

```sh
set -eu
umask 077
cd /root
tar -tzf cid-server.tar.gz
tar -xzf cid-server.tar.gz stage.sh
sh ./stage.sh
tar -xzf cid-server.tar.gz -C /root/cid-relay-stage
cd /root/cid-relay-stage
sh ./install.sh
sh ./challenge.sh
```

2. 确认 mTLS 测试、Caddy 验证和 HTTP-01 路由正常。在 Windows 安装目录运行 `.\local\relay\windows\cid-relay.exe enroll`。确认取得证书后，用项目所有者的管理员 PowerShell 安装服务。此时浏览器外部端口仍应关闭。

```powershell
$OwnerSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
.\windows\Install-Cid.ps1 -OwnerSid $OwnerSid
.\cid.cmd check
```

3. 在 Windows 控制台绑定验证器、保存独立密码和恢复码。回到 VPS 的 `/root/cid-relay-stage` 执行 `sh ./publish.sh`。脚本先检查未认证请求被拒绝，再启用 14443 和跳转。检查 TLS 证书、登录、网页桌面、文件传送和注销。清理传输的临时密钥副本，保留受保护的正式材料。遇到错误先停止并排查，禁止绕过证书检查或二次认证。

### 已安装实例

保留原注册目录。旧版本的 `.env` 可能只有 `CID_RELAY_ADDRESS`，请补上 **原域名** 的 `CID_RELAY_HOST`，再运行 `python -B remote/initialize.py check`。若原节点配置尚未拦截该域名，按上文停止桌面并更新节点。不要对已经配对的实例再次运行 `init` 或首次安装脚本。更换域名或 VPS 属于重新配对和证书迁移，不能只改一个 IP。维护前先核对[安全边界](../SECURITY.md)。
