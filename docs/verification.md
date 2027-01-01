# CǐD 1.13.0 Windows 验收记录

- SSH 第二跳已在配对环境中实测到目标密码提示。未提交目标密码。Windows 上的非 SSH 程序、非授权端口、未授权地址和第一跳端口转发均被拒绝。授权变更和异常输入使用合成策略测试。
- 本机 SSH 与免密 sudo 联用通过。旧设置不自动扩大权限，公网与 SSH 同时启用时禁用 sudo。隔离副本通过 APT 更新、安装 hello 和 Claude Desktop 自主升级测试。验证了网络、DNS 和上游失效时的出站限制。
- 使用独立剪贴板对象验证快捷键、右键、单击复制、手动模式及双向 128 MiB 文件摘要。上限加一字节在两端均被拒绝。模拟中转首次出现一次 PNG 类型异常，随后复测及连续五轮通过。未使用公网账号或真实剪贴板数据。
- 独立数据卷通过原地重启、离线重建、跨版本迁移、三方合并、回滚和中断恢复测试。安装向导、时区、控制台布局与维护报告均采用测试模式验证。

## 1.12.0 Windows 验收记录

- SSH 项目权限：使用临时项目和已配对的 Windows 工作账户，实测只读、读写、暂停、恢复、换路径和移除。验证默认工作区挂载、hostrun、SCP、SFTP 及未授权项目、控制台进程、Docker 管道和回环访问限制。检查范围见 tests/Test-ProjectAccess.ps1 和 tests/Test-ProjectChanges.ps1。
- 剪贴板：使用 tests/Test-Clipboard.ps1 -NativeFixture 在隔离桌面测试 WebView2、X11、快捷键、右键、重复粘贴、手动模式和 128 MiB 文件摘要。此模式用独立数据对象，避免覆盖用户剪贴板。中转测试采用本机模拟入口，覆盖跨来源拒绝、退出会话和分块传输。
- 更新与恢复：使用独立数据卷测试重建、版本迁移、异常中断与恢复。安装向导采用预览测试。
- 网络：测试专用节点的 DNS、TCP、UDP 和上游断开保护。匿名探测不能代替登录验收，本轮未使用 Claude 账户。

## 1.11.0 Windows 验收记录

- 使用 tests/Test-TimeZone.ps1 验证时区目录、夏令时、配置写入及失败回滚。脚本使用独立配置副本和模拟启动，容器测试只读。
- 本机 Debian 已核对 XFCE、Node.js、TZ 和 /etc/localtime 的洛杉矶时区。安装器采用预览验收。

## 1.10.0 Windows 验收记录

- 在已配对桌面测试两个 SSH 入口、中文编辑、方向键、hostrun、SFTP 和 SCP。
- 验证公网联用时的宿主机命令、登录入口及 DNS 和出口隔离。验证工作账户对控制台进程和安装目录的访问限制。

## 1.9.0 Windows 验收记录

- Windows 客户端自检、安装向导四个预览状态、五个导航页面和公网转发子页通过检查。
- 安装器、节点增删和切换、配置保护、中转地址校验、三种启动模式和网关回归测试通过。
- 在独立网关中把中转防火墙地址设置为实际专用节点 IP。DNS、HTTPS 正常，桌面不能直连代理或中转端口，切断上游后无法直连。正式中转未迁移到代理所在主机。
- Edge 模拟响应测试覆盖自动登录、过期票据、手动密码和远程双重验证。

- 本机升级前完成独立恢复验证。升级后两容器健康，控制台可进入公网转发页、返回并打开桌面。密钥环自动解锁，工作区可写，网络与中转隔离检查通过。公网登录页返回 HTTP 200，未使用个人验证码测试外网登录。

## CǐD 1.8.0 验收记录

- 使用模拟数据验证五个控制台页面、页内确认和 100% 至 200% 缩放。真实桌面检查了登录跳转、托盘唤醒与重连。
- [浏览器测试](../tests/login.cjs)使用 Edge 和模拟响应覆盖自动登录、票据失效、手动密码和远程双重验证表单。
- [节点测试](../tests/Test-NodeManager.ps1)使用独立加密存储和离线 sing-box 校验。新增协议没有逐一连接真实上游。
- [网关测试](../tests/Test-NodeGateway.ps1)在隔离容器验证已有专用线路的 DNS、TCP、UDP 和上游断开保护。

## 1.7.0 历史验收记录

| 范围 | 验收方法 |
|---|---|
| Windows 控制台 | 在 175% 缩放的 Windows 客户端查看节点页和已停止状态。运行 [布局测试](../tests/Test-ConsoleLayout.ps1)，模拟 100% 至 200% 缩放、跨屏往返、长报告和输入校验。跨屏用例不涉及真实显示器切换 |
| 节点管理 | [模拟节点](../tests/Test-NodeManager.ps1)单独保存，验证添加、选用、移除、加密存储与敏感字段过滤 |
| 代理可用性 | 在[独立网关](../tests/Test-NodeGateway.ps1)上复用现有专用节点，验证 DNS 与 HTTPS。切断该临时网关的上游后，直接 HTTPS 连接失败 |
| 安装与发布 | [安装策略](../tests/Test-Installer.ps1)、[发布文件检查](../tests/Test-ReleaseFiles.ps1)与 [ZIP 验证](../tests/verify_release.py) |

本次发布复验不使用 Claude 账号，也不在现有用户环境中重新安装。复验命令见下方“发布包复验”。

# CǐD 1.6.0 历史验收记录

## 本版变更

在 Windows x64、Docker Desktop 和 WebView2 环境中，使用独立容器与合成数据验证下列功能。安装测试使用已授权的专用代理。涉及真实桌面的检查保留原有实例和数据。

| 范围 | 验收内容 | 复验入口 |
|---|---|---|
| 本机入口 | 新安装选择空闲回环端口。重启后保持端口，拒绝错误 Host 与跨源访问。已有实例沿用 13300 | [安装策略](../tests/Test-Installer.ps1)、[会话](../tests/access.py) |
| 窗口与托盘 | 重复启动唤回控制台。维护窗口打开时桌面可交互。关闭查看器释放连接，托盘可重连和切换驻留设置 | [托盘测试](../windows/client/TrayTest.cs) |
| 全屏 | 左侧栏、F11、Ctrl+Alt+Home、Alt+空格和关闭控制台后恢复焦点。快捷键未传入来宾桌面 | [窗口测试](../windows/client/WindowTest.cs) |
| 维护 | 检查版本与下载失败提示，区分网络风险与未完成的检查，复核高缩放下按钮及恢复点状态 | [维护测试](../tests/maintenance.py) |

### 发布包复验

在干净的同版 Git 工作树运行 `python tests/verify_release.py --directory 下载目录`。目录应包含两个具名 ZIP、`SHA256SUMS` 和 `COMMIT.txt`。此脚本逐项比对提交和压缩包。Windows 包额外包含安装向导。首次安装需联网，第三方应用版本可能随下载时间变化。本版测试不包含 Claude 账号登录或付费模型请求。

---

# CǐD 1.5.1 历史验收记录

2026-12-20，在一台 Windows x64 电脑上使用 Docker Desktop 的 WSL 2 Linux 引擎、Debian 13 和 Selkies 2.3.1 验收。硬件编码测试使用 RTX 4070。测试使用临时身份与独立数据卷，涉及网络的用例复用获准使用的专用节点。正式桌面只做无接管检查，测试实例均使用独立名称或端口。

## 实测结果

| 范围 | 通过的检查 | 复验入口 |
|---|---|---|
| 安装和构建 | 在新目录获取并验证软件包、编译 Windows 组件及 Linux 网关，构建两个镜像并在独立回环端口启动。两个服务健康，匿名访问返回 401。另用公开源文件和校验过的缓存重建 | [Setup](../windows/Setup.ps1)、[Test-Rebuild](../tests/Test-Rebuild.ps1) |
| 登录与会话 | 拒绝错误密码、伪造头、跨源请求和缺失绑定。登录后成功升级 WebSocket，退出使会话和打开的连接同时失效 | [access](../tests/access.py)、[Test-Gateway](../tests/Test-Gateway.ps1) |
| 访问网络 | TCP 与 UDP DNS、HTTP/1.1、HTTP/2、HTTP/3、TLS 1.3、GitHub SSH 与 STUN。可比较出口的测试结果一致。阻断 Docker DNS、私网回指、元数据、宿主代理、直接 DoT 和 IPv6 | [network](../tests/network.py)、[Test-FailClosed](../tests/Test-FailClosed.ps1) |
| DNS 故障 | 默认线路一轮、Quad9 连续三轮。主 DoH 失败时备用可用，两条都失败时未缓存查询失败。测试时仍能经专用出口访问给定 IP 的 HTTPS | [Test-DNSFailover](../tests/Test-DNSFailover.ps1) |
| 桌面和编码 | CPU x264、NVIDIA NVENC H.264 4:4:4 均收到视频帧。验证分辨率切换、小屏布局、175% 与 200% 缩放、深浅色按钮和 Claude 窗口适配 | [Test-Stream](../tests/Test-Stream.ps1)、[Test-Controls](../tests/Test-Controls.ps1)、[Test-ClaudeWindow](../tests/Test-ClaudeWindow.ps1) |
| 输入与交互 | 浏览器模拟输入法组合、取消、重复、确认后立即回车、长中文和英文，核对容器内 Chrome 实收文本。密码框、超长输入和无连接提交受限。实际点击侧栏切换主题与缩放。在独立 WebView2 测试窗口验证进入与退出全屏、F11、Ctrl+Alt+Home、Alt+空格，来宾桌面未收到这些快捷键 | [browser-ime](../tests/browser-ime.cjs)、[input-focus](../tests/input-focus.py)、[sidebar](../tests/sidebar.cjs) |
| 剪贴板与文件 | 合成 UTF-8 文本、PNG 像素和小文件摘要往返。独立 TLS 中转测试通过。手动侧栏上传下载超过 65 MiB、中文名和目录压缩包，复用下载令牌和越界符号链接被拒绝 | [Test-Clipboard](../tests/Test-Clipboard.ps1)、[Test-RelayClipboard](../tests/Test-RelayClipboard.ps1)、[transfer](../tests/transfer.py) |
| 权限与工具 | 新装标准账户 UID 1000、有效和边界 capability 集为空、禁止提权。单独启用管理模式后，可用 sudo 和 APT 安装 hello，仍无网络管理等能力。验证 Git、C++、Python、npm 和文件编辑 | [Test-Admin](../tests/Test-Admin.ps1)、[Test-Workbench](../tests/Test-Workbench.ps1) |
| 浏览器和密钥环 | Chrome 已占用配置保护、遗留锁处理与正常重启。独立测试密钥环重启后受锁，Windows 托管解锁并找回合成条目 | [Test-ChromeProfile](../tests/Test-ChromeProfile.ps1)、[Test-Keyring](../tests/Test-Keyring.ps1) |
| 系统恢复 | 1.5.0 到 1.5.1 的隔离演练包含 20 项检查，其中两项专门验证升级和丢失容器恢复后继续维持仅 CPU 分配。其余涵盖原容器重启、固定备份、同版重建、试迁移、正式切换、软件和配置权限、系统回退保留新工作、整对新卷恢复、降权、缺失容器重建和事务提交 | [Test-Lifecycle](../tests/Test-Lifecycle.ps1)、[Test-Persistence](../tests/Test-Persistence.ps1)、[Test-StateFailures](../tests/Test-StateFailures.ps1) |
| 中转与模式 | 拒绝缺失、重复和冲突的配置。使用合成证书与测试域名检查服务端包的内容，验证本机、远程和 SSH 三种模式的启动限制。已配对的网关另测中转域名及端口阻断 | [Test-RelayProfile](../tests/Test-RelayProfile.ps1)、[test_relay](../tests/test_relay.py)、[Test-Installer](../tests/Test-Installer.ps1) |

## 如何解读

- 验收时下载到 Chrome 159.0.8154.112、Claude Desktop 19.39161.4 和 Claude Code 2.1.352。以后从上游获取的实际版本可能变化。
- 测试出口匿名访问 `claude.ai` 返回 HTTP 403，访问 `api.anthropic.com/` 返回 404。仅确认有 HTTP 响应、应用能启动、测试文件和命令可工作。未登录 Claude，未消费模型额度，无法据此确认具体账号或地区能否使用服务。
- 未改动在用的公网中转、SSH 账户或外部域名。回环 TLS 和策略用例不能代替实际 VPS 上的 DNS、证书签发、续期、防火墙和外网登录验收。启用协同前还需在目标 Windows 主机验证 SSH 公钥、权限和撤销。
- 画面测试覆盖样机上的编码路径与布局。配置的最高帧率不代表实际收到的连续帧率。未测外网端到端操作延时、所有显卡或所有输入法。快捷剪贴板有数据类型、大小和浏览器权限限制，见 [使用手册](control.md#快捷剪贴板)。
- 升级依赖包源和配置兼容性。不能保证任意自建服务、改动过的系统组件或已下架软件都能自动迁移。请保留独立备份，参见 [恢复边界](persistence-plan.md#保留范围和异常处理)。

## 本机复验

常规使用时先运行以下命令。`check` 会向 DNS、HTTPS、STUN 等外部服务发送测试请求，可能消耗流量。不同出口会得到不同的 HTTP 状态码。

```powershell
.\cid.cmd status
.\cid.cmd doctor
.\cid.cmd check
.\cid.cmd system status
```

以下为开发测试，需要 PowerShell 7.4+、本地工具、可信镜像和独立测试空间。先看 [开发指南](../CONTRIBUTING.md)。需要候选镜像时先在测试安装目录构建 `.\cid.cmd build`，不要与升级任务并发。网络测试需要可用节点。没有适配的显卡时改用 `-Mode cpu`。

```powershell
.\tests\Test-Gateway.ps1
.\tests\Test-Admin.ps1 -Tag candidate
.\tests\Test-Workbench.ps1 -Tag candidate
.\tests\Test-DNSFailover.ps1
.\tests\Test-DNSFailover.ps1 -Alternate
.\tests\Test-Stream.ps1 -Mode both -Image 'claude-in-docker/desktop:candidate'
.\tests\Test-StateFailures.ps1
.\tests\Test-Persistence.ps1
```

`Test-Lifecycle.ps1` 会占用本机 13306 端口并创建额外镜像、容器和卷。应当准备好运行中的基线安装、不同的候选镜像、可用的源及足够空间。它在临时副本中模拟中转模式，不接管公网服务。独立桌面交互测试使用 `Test-UX.ps1 start` 和 13301 端口，完成后执行 `Test-UX.ps1 stop`，只清理本轮自己启动的副本。需要测试传输时显式指定 `python -B tests/transfer.py lab`。请勿用真实私人文件或正式会话测试。
