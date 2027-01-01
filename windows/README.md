# Windows 操作手册

在 PowerShell 中操作。示例安装目录为 `C:\Apps\Claude-in-Docker`，请替换为自己的目录。已安装的电脑从“日常使用”开始。首次构建和安装中转属于部署步骤，日常使用不需要重复执行。

## 验证下载

**单文件安装**　从同一版本下载 [Setup.exe](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe) 和 [Setup.exe.sha256](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe.sha256)。在下载目录打开 PowerShell，核验成功后启动向导。

~~~powershell
$expected = ((Get-Content -Raw ./Setup.exe.sha256).Trim() -split '\s+')[0]
if ((Get-FileHash ./Setup.exe -Algorithm SHA256).Hash -ne $expected) { throw '安装包校验失败' }
./Setup.exe
~~~

默认安装到 `%LOCALAPPDATA%\Programs\Claude-in-Docker`。请保留该目录。首次安装仍需准备 Docker Desktop 和 WebView2，并联网下载软件和构建镜像。已有安装请按[原目录升级步骤](#升级整个-cǐd-版本)操作。单文件安装器不会覆盖不同版本或已修改的安装文件。

**ZIP 安装**　适合自选目录。

把 ZIP 和同一版本的 `SHA256SUMS` 放在一个目录。可在 PowerShell 中运行下列命令，输入本次下载的 ZIP 文件名。GitHub 自动生成的 “Source code” 归档使用不同格式，校验文件仅对应项目发布的两个命名 ZIP。

```powershell
$zip = Get-Item -LiteralPath (Read-Host 'ZIP 文件名')
$lines = Get-Content -LiteralPath (Join-Path $zip.DirectoryName SHA256SUMS)
$want = @($lines | Where-Object { $_.EndsWith('  ' + $zip.Name) })
if ($want.Count -ne 1 -or ($want[0] -split '  ')[0] -ne (Get-FileHash -LiteralPath $zip.FullName -Algorithm SHA256).Hash) {
    throw '文件名或 SHA-256 不匹配，请勿运行'
}
'校验通过'
```

安装向导没有商业代码签名。请确认仓库为 `Yzhouluo/Claude-in-Docker`，核对完整版本和校验结果。不要为运行包关闭系统安全防护。也可以从相同标签的源码自行构建。

## 第一次安装

1. 在 x64 Windows 上安装并打开 [Docker Desktop](https://docs.docker.com/desktop/setup/install/windows-install/)，接受其协议，确认 Linux 引擎已经就绪。需要 WSL 2 后端和 Compose 2.24.4 或更高版本。Windows 客户端依赖 [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)、系统自带的 .NET Framework 4.x 64 位编译器和 `curl.exe`。
2. 选择一个由可信用户管理、可写的本地短路径。安装目录本身就是运行目录，请完整解压后保留。下载自其他设备时先核对来源与 SHA-256。不要把新包覆盖到已有实例的 `local`、`.env` 或 `dist` 上。
3. Windows x64 包双击 **CID-Setup.exe**。独立源码包双击 **Setup.cmd**，会用 Windows 编译器生成同一向导。已有 PowerShell 7.4+ x64 时可直接使用，缺少时向导下载并校验便携版到 `local\tools\shell`。本机安装无需 Git、Python、单独的 Ubuntu 发行版或第二个 Docker 服务。
4. 选择 **SOCKS5、Shadowsocks、VMess TLS、VLESS TLS / Reality 或 Trojan TLS** 节点。宿主机模式请参阅[网络说明](../net/README.md#管理节点)。可选择 sing-box 单出站 JSON、单行文本文件或直接粘贴链接。安装器只提取拨号字段。可与中转共用 IP，节点端口请避开 80、443、14443、17444。完整链接不会作为命令行参数传给脚本。
5. 节点为域名时，优先填写服务商提供的可信公网 IPv4。勾选 **自动解析一次并固定地址** 时，向导经 Windows 网络向 Cloudflare 发送节点域名，固定本次得到的地址。备用解析器可改用 Quad9，见 [DNS 路径](../net/README.md)。日常使用和构建下载的网络路径不同。
6. 需要时选择 **使用中科大 Debian 镜像**。默认尝试 NVIDIA 硬编并在桌面启动失败时尝试 CPU。选择 **仅使用 CPU** 可不分配 GPU。点 **下一步**，默认仅本机访问。如需公网转发，填写指向中转 VPS 的域名和对应 IPv4。点 **开始安装**，等待下载、校验、构建和实际联网检查完成。
7. 点击 **打开控制台**。以后只需双击 **Claude-in-Docker · CǐD**。先在 **桌面 → 解锁设置** 选择是否由 Windows 托管，也可留待首次打开 Chrome 或 Claude 时手动设置。需要浏览器密码时选择 **密码与验证器**，用原生客户端时直接点 **打开桌面**。

新安装只在 `127.0.0.1` 发布一个端口，从 20000 到 48999 中随机选取并检查可用性，写入本机 `.env` 的 `CID_LOCAL_PORT`。控制台顶部显示实际地址。重启、更新和重建沿用该值，旧安装没有此项时沿用 13300。不要复制其他设备的 `.env`、设置同名系统环境变量或将这个端口映射到公网。安装不会自动配对 SSH 或开通公网中转。

![配置专用节点的 Windows 安装界面](../docs/preview/setup.png)

### 遇到问题时

| 现象 | 处理 |
|---|---|
| Docker 未启动或协议未接受 | 打开 Docker Desktop 完成首次设置，确认 WSL 2 Linux 引擎就绪后重试 |
| 节点未通过检查 | 核对传输方式、Reality 参数和公网 IPv4。只在私有输入框中填写，避免复制到终端或日志 |
| 下载、构建失败 | 检查 Windows 网络、系统时间、磁盘空间和软件源。重启原目录中的向导以继续，镜像构建日志保存在 `local\logs` |
| 已找到另一个目录的 CǐD | 从原目录启动。不会接管其他安装，也不会覆盖已有卷 |
| 本机入口验证失败 | 核对控制台地址、`.env` 和 `cid.cmd status`。已安装的端口若被其他进程占用，请先释放端口，勿关闭身份校验或直接改映射 |
| 桌面未就绪 | 先在原目录运行 `.\cid.cmd status` 和 `.\cid.cmd doctor`。若固定地址已变化，保存工作后按 [更新节点](../net/README.md) 处理 |
| Chrome 提示配置被另一台电脑占用 | 先退出提示，检查同一主目录是否被其他实例使用。确认旧实例已停止且数据已备份后，才能选择由 Chrome 解锁并重启。请勿手动清空配置目录 |
| 出现密钥环提示 | 新装可先打开 **CǐD 控制台 → 桌面 → 解锁设置**，为尚未创建的登录密钥环启用自动解锁。手动创建过的密钥环仍须使用原密码。[管理与恢复](../docs/control.md) |

## 日常使用

```powershell
Set-Location -LiteralPath C:\Apps\Claude-in-Docker
.\cid.cmd status
.\cid.cmd doctor
.\cid.cmd start
.\cid.cmd open
.\cid.cmd display status
```

- `status` 显示所用模式、容器、端口和健康状态。`doctor` 增加静态检查和本地工具版本。`check` 会主动进行网络测试，hostrun 模式另用工作账户测试。
- `open` 与 `console` 均打开控制台。重复启动会唤回现有窗口。关闭窗口后默认驻留托盘，可在控制台取消勾选。右键托盘图标可打开桌面或退出客户端。
- `desktop` 直接打开桌面。连接时程序会尝试启动已安装的 Docker Desktop 和属于当前目录的已停止服务。启动前核对端口、身份、容器权限、挂载和运行模式，发现偏差时不提交登录凭据。运行 `.\windows\Open-Cid.ps1 -Tab` 可选择本机浏览器。客户端重新连接时会自动接管同一入口的旧本机会话。
- `credentials` 打开本机凭据窗口。密码默认遮挡，失去焦点后重新隐藏。遗失验证器时可用尚未消费的恢复码。不要向他人展示二维码。
- `display light`、`display dark`、`display stock`、`display standard`、`display larger` 和 `display restore` 对应快捷面板中的浅色、深色、原生壁纸、175%、200% 和恢复原外观。`stock` 保留现有主题。`restore` 同时复原部分应用偏好。
- `stop` 停止本项目的 desktop 与 net。不会停止其他 Compose 项目。已安装的中转服务仍可能在线，桌面未就绪时返回 503。若需要连中转一起停用，请先执行 `.\cid.cmd remote disable`。

### 保留或切换显卡授权

首次安装勾选 **仅使用 CPU**，或显卡启动失败后回退到 CPU，之后的启动、重建和应用更新会沿用这个选择。只有需要变更时才使用下列开关，两项互斥。切换配置可能重建桌面，请先保存工作。

- `.\cid.cmd start -Cpu` 让桌面不再申请 GPU。
- `.\cid.cmd start -Gpu` 重新申请 GPU。显卡接口会对容器内程序可见。没有可用设备时可回退到 CPU。
- `.\cid.cmd start` 保留现有分配。恢复缺失的桌面时优先使用受保护的部署记录。旧记录无法确认授权时按 CPU 启动。

## 软件更新与数据恢复

在 Windows 窗口按 **Ctrl+Alt+Home → 系统维护 → 检查更新**。面板从 Debian 查询 Chrome、Claude Desktop 和 Claude Code 的稳定版。发现新版后可点 **立即更新**。确认前请保存工作，系统会重新核对版本、下载、构建、备份并切换桌面。无更新、版本未确认或本机版本更高时不会自动切换。若只准备某个应用，打开 **更多操作**，准备后选择 **安装已准备的更新**。

**检查网络隔离** 会分别报告已发现的风险与未完成的检查。HTTP 状态码只反映未登录请求的结果，不能证明 Claude 账号或模型可用。

如下各项按需选择。`apps add` 和 `apps remove` 每次接受一个 Debian 包名，修改 [packages.list](../desktop/packages.list) 并构建候选镜像。移除功能仅适用于这个清单中的软件。Orchis、Papirus、SVG 运行库、GTK 绑定和 GVfs 是桌面及启动器的依赖，管理脚本会提示保留。不能传入任意 shell 命令或 apt 选项。

```powershell
.\cid.cmd apps list
.\cid.cmd apps versions
.\cid.cmd apps refresh  # 有更新时会直接备份并重启，请先保存工作
.\cid.cmd apps upgrade chrome
.\cid.cmd apps upgrade desktop
.\cid.cmd apps upgrade cli
.\cid.cmd apps upgrade nodejs
.\cid.cmd apps upgrade selkies
.\cid.cmd apps upgrade all
.\cid.cmd apps add tree
.\cid.cmd apps remove tree
```

`desktop` 在 `apps upgrade desktop` 中指 Claude Desktop 软件包。`selkies` 按已审核的固定版本下载。每次构建覆盖同一个 candidate 标签。要同步桌面源代码、Linux 认证网关和网络镜像，执行 `.\cid.cmd build`。`-OfflineIndex` 复用本地发行索引并验证签名，不保证 Docker、apt 或缺失的构建工具完全离线。

保存工作后运行 `.\cid.cmd apps apply`。CǐD 会创建恢复点，在独立副本上验证系统和数据，再切换到新版本。此前用 `sudo apt install` 安装的软件和常规系统配置纳入迁移。检查失败时请先看提示，勿直接删除桌面容器。

在 **控制台 → 更新与备份** 选择 **创建备份**、**预览迁移** 或 **重建桌面**。检查旧版本可选择恢复点并点击 **校验备份**。希望只回退软件时选择 **只恢复系统**。**恢复系统和数据** 会连同当时的个人资料一起恢复到新卷。

```powershell
.\cid.cmd system status
.\cid.cmd system backup
.\cid.cmd system verify <id>
```

手动备份默认固定并自动恢复原先的运行状态，重要版本请保留固定。恢复依赖本机 Windows 账户和 `local/system`。Windows 共享目录、远程凭据、节点文件、密钥环密码与中转证书需另行保管。详见 [Debian 持久化、备份与故障处理](../docs/persistence-plan.md)。

### 升级整个 CǐD 版本

**升级到 1.13.0** 请更新完整目录并重建桌面镜像。保留 `local/hostrun/`，新版本在这里单独保存主机和项目授权。已有 `cid-sudo-v1` 设置不会自动启用 SSH 模式下的免密 sudo。需要同时使用时，请参阅[容器内管理权限](../docs/control.md#容器内管理权限)。如果更新报告 SSH 配置冲突，请先核对两份配置和文件权限，不要删除授权记录或关闭安全检查。

**升级到 1.12.0** 请按下方步骤更新原目录、桌面镜像和 Windows 客户端。不要遗漏 `compose.work.yaml`、`windows/Projects.ps1` 和配套授权文件。保留 `local/hostrun` 下的配对与项目授权记录。旧版已配对用户首次保存项目权限或重新配对时会初始化策略，需要管理员确认。建议升级后在「SSH 宿主机」中核对默认项目权限。

在「桌面」开启「右键预载文字和图片」即可在 Debian 右键粘贴 Windows 新内容。开启「同步按钮复制的文字」后，应用内单击复制的普通文字也会传入 Windows。文件使用 Ctrl+V，浏览器版仍为每批 8 MiB。详见[剪贴板使用方法](../docs/control.md#快捷剪贴板)。

**升级到 1.11.0** 请按下方步骤完整升级。仅更新 Windows 客户端不会安装时区脚本和列表。升级沿用原有 CID_TZ，未配置时使用 UTC。

**升级到 1.10.0** 请按下方步骤更新完整项目、桌面镜像和客户端。已配对的用户请先关闭 SSH，升级后重新配对以授权交互式终端。仅更新客户端无法更新脚本或镜像。

**从 1.8.0 升级到 1.9.0** 请按下方步骤更新网络镜像和客户端，再配置同 IP 的代理节点与中转。原有配置无需重新配对。

**从 1.7.0 升级到 1.8.0** 请按下方步骤更新。新版客户端可连接原桌面。浏览器自动登录页的显示优化随桌面镜像更新，单独升级客户端不会替换原有网关页面。

**从 1.6.0 升级到 1.7.0** 请完成以下四步，同时更新网络镜像、桌面和客户端。旧版网络容器不支持 Windows SOCKS5。升级后仍使用原节点，切换前请先在控制台停止桌面。

**从 1.5.1 升级** 时，保留原有端口。原 `.env` 没有 `CID_LOCAL_PORT` 时继续使用 13300，无需手动添加。旧客户端没有托盘菜单时，关闭桌面和控制台窗口即可。第 4 步会更新唯一的 **Claude-in-Docker · CǐD** 快捷方式，并移除指向本安装的旧控制台快捷方式。此后双击先打开控制台。控制台中的 **系统维护** 负责桌面应用，升级 CǐD 本身仍需以下步骤。

1. 先读目标版本的 [发布记录](../CHANGELOG.md)。在原目录检查 `.\cid.cmd doctor`，保存桌面文件，从托盘选择 **退出客户端**。执行 `.\cid.cmd system backup` 并核对新恢复点。操作可能关闭应用。另行备份安装目录、私有凭据、密钥环恢复密码及重要文件。只有 1.5 及以上版本提供系统恢复点。
2. Git 安装请在干净工作树核对并切换到目标标签。ZIP 安装先校验，再解压到临时目录，比较后将发布包中的项目文件更新到原目录。若改过 `desktop/packages.list`，先合并本地增补。不要以镜像同步方式删除未包含在发行包中的文件。保留原 `local/`、`.env`、`dist/`、Docker 卷和本地镜像。不要在临时目录另行安装。
3. 有中转的用户先核对[中转迁移说明](../remote/README.md#已安装实例)，中转程序维护按该手册单独进行。执行 `.\cid.cmd build`，构建完成后用 `.\cid.cmd system preview` 查看迁移情况。校验失败时保留原容器、备份和配置，先解决报告的问题。
4. 准备切换时运行 `.\cid.cmd apps apply`。随后在 PowerShell 7 运行 `.\windows\client\Build-Client.ps1 -Shortcut` 更新 Windows 客户端。最后执行 `.\cid.cmd check` 与 `.\cid.cmd open`，核对个人软件、配置及文件。旧版源码目录内自行编译的 `CID-Setup.exe` 不随 Git 变更，若需要新向导，请使用已核对的同版 Windows 包。

## 从旧的 desktop 用户升级到 cid

仅当旧版本仍在运行并且 `id -un` 返回 `desktop` 时执行。保存应用，撤销 hostrun，构建新版后运行 `.\cid.cmd migrate`。命令使用旧镜像备份，创建新主目录卷，逐项核对普通文件和链接，定向迁移 Xfce、GTK 及必要的路径配置，保留原工作区与旧主目录。旧镜像另标记为 `pre-cid`。UID/GID 均保持 1000。只读旧数据不会因迁移而重写。已是 `cid` 会直接返回。

不要手动全局替换用户文档中的 `/home/desktop`。自编脚本、书签或第三方程序若使用硬编码旧路径，应逐项确认。新脚本优先使用 `$HOME` 和 `xdg-user-dir DESKTOP`。

## 桌面时区

在安装向导第二步或网络代理页，点击时区框直接输入中英文城市、国家或地区，从推荐项中选择。留空显示 10 个常用时区。例如输入「美西」「加州」或 Los Angeles，选择洛杉矶。输入「北京」可选择中国标准时间 Asia/Shanghai。新安装默认使用 UTC。洛杉矶请选择 `America/Los_Angeles`，会自动切换太平洋标准时间和夏令时。已有安装请先保存工作，在「桌面」停止容器，然后在「网络代理 → 桌面时区」选择城市，点击「应用并启动」。变更会重建桌面，可能需要几分钟。时区不会改变 Windows 时间、网络出口或代理节点。

## Windows SSH 协同

Windows 工作账户默认关闭。请按需开启。第一次配对需要可用的 Windows OpenSSH Server、公钥身份验证、PowerShell 和管理员确认。协同使用固定的 Windows 主机网关 `192.168.65.254` 与回环来源限制，不应为此开放公网 SSH。

1. 在 **SSH 宿主机** 阅读授权范围，保存工作后开启，也可执行 `.\cid.cmd hostrun pair`。配对需要管理员确认。首次配置公网转发前请关闭 SSH，配置公网密码和验证器后可以联用。公网与 SSH 联用时桌面不提供 sudo。仅本机 SSH 支持[单独授权 sudo](../docs/control.md#容器内管理权限)。所有已登录的远程用户和桌面程序都能以工作账户在 Windows 执行命令。
2. 使用 ssh host-windows 打开交互式 PowerShell，或用 sftp host-windows 管理文件。详见 Debian 桌面《Windows SSH 使用说明》。在 Linux 终端执行 `hostrun --check`。再按需运行 `hostrun '(Get-Location).Path'`。默认共享目录为 `/workspace/code`，对应 `C:\CIDWork\code`。`hostrun -C <目录>` 只接受共享范围内的路径。也支持 `-d`、`--ls`、`--log` 和 `--kill`。
3. 在同一页面关闭或执行 `.\cid.cmd hostrun revoke`，停止工作账户任务并撤销授权。公网转发保持原状态。

工作账户 `cid_hostrun` 没有管理员权限。单独的出站防火墙规则限制其对外连接。SSH 主机公钥固定，拒绝端口转发。配对脚本检查本安装目录和已存在的 `C:\Projects\goldcage` 目录是否拒绝该工作账户 SID。若旧目录尚未保护，会保持账户禁用。仅在你拥有该目录并接受为此账户添加拒绝规则时，在 PowerShell 7 运行 `.\windows\Prepare-Worker.ps1 -Action test -ProtectExistingGoldCage`，等待测试账户撤销后再配对。Windows 仍会依据实际 ACL 决定其他本机资源的读写范围。

### 授权主机

1. 用自己的 Windows 账户连接目标 IPv4 地址和端口。先与管理员核对公钥指纹，再接受并保存到 `%USERPROFILE%\.ssh\known_hosts`。
2. 开启 **SSH 宿主机**，选择 **授权主机 → 添加主机**，填写单个 IPv4、端口和默认用户名。保存工作，确认授权和管理员提示。
3. 点击 **测试连接** 核对主机公钥和 SSH 服务，再点 **复制命令**。在 Debian 终端执行 `ssh host-windows`，进入 PowerShell 后粘贴命令，例如 `ssh developer@192.0.2.10`。其他端口可用 `ssh -p 2222 developer@192.0.2.10`。请替换示例地址。仅在目标提示时输入密码，依次执行两次 `exit` 可逐级返回。
4. 在列表选择已有主机，可以修改、暂停、恢复或移除。更改授权会断开工作账户的所有会话和任务。若公钥变化，请先独立核实服务器身份，再更新 Windows 记录并重新保存。

最多保存 32 项，不接受域名、网段或通配符。授权仅允许工作账户的系统 OpenSSH 客户端连接指定 IPv4 和 TCP 端口。用户名用于生成命令，目标服务器决定登录权限。Debian 不能直接连接该局域网目标。第一跳仍禁止 `ssh -J`、代理转发和端口转发。

### 项目权限

打开 **SSH 宿主机 → 项目权限**。按名称、路径或备注搜索，在列表中选择项目。可以复制路径、打开目录、查看最近 100 条变更或通过真实 SSH 检查项目根目录的列举和创建权限。检查不写入测试文件，也不代表逐个检查了子文件。

- **添加项目**。选择本地 NTFS 固定盘的一级项目目录，例如 <code>D:\Projects\Example</code>。首次授权为只读。需要写入或删除文件时选读写。禁止添加 CǐD 安装目录、保留项目、路径别名和包含链接或独立子项权限的目录。请使用可信、专用的工作副本。
- **修改**。编辑名称、备注、路径或权限并保存。换路径前请保留原目录，系统需先撤销原路径的权限。修改需经 Windows 管理员确认，会结束工作账户的 SSH 会话和任务。请先保存。
- **暂停或移除**。暂停保留原配置，可以恢复。移除仅取消授权，不删除文件。在 Windows 中直接移动目录可能会带走访问规则，移动前应先移除授权。
- **默认项目**。<code>C:\CIDWork\code</code> 默认读写，路径固定，可暂停，不可移除。更改默认项目访问级别或暂停前，先在「桌面」停止容器。应用时重新配置并启动，只有该目录可映射到 <code>/workspace/code</code>，只读时挂载也只读，暂停时不挂载。挂载切换失败请从 CǐD 重新启动，勿从 Docker Desktop 直接启动旧容器。
- **其他项目**。不挂载到 Debian。在 PowerShell 中用 <code>Set-Location -LiteralPath 'D:\Projects\Example'</code>，在 SFTP 中用 <code>cd /D:/Projects/Example</code>。授权列表保存在 Windows 安装目录的 <code>local\hostrun</code>，独立于桌面恢复点。已有配对升级后，首次保存授权或重新配对会初始化保护策略。

如需防止误选其他专用项目，可在安装目录的 `local\hostrun\reserved-projects.txt` 中逐行填写需要保留的项目路径，例如 `D:\Projects\Reserved`。请使用 UTF-8。此列表只用于阻止授权，不会撤销已授予的访问权限，请先移除原授权。

项目保护按工作账户 SID 在 <code>C:\Projects</code> 和已纳管盘的 Projects 根目录设置继承拒绝，只对授权项目写入更具体的权限。应用策略时同步安装工作账户的 IPv4、IPv6 出站过滤，包括回环连接。其他 Windows 账户不使用这些规则。原生 PowerShell 仍有 Windows 普通用户的系统权限。独立或显式 ACL、已复制的数据、其他磁盘目录、系统代理服务和本地 IPC 不受项目列表统一管辖。不要用此模式运行不可信代码。

## 命令行安装与复验

需要 PowerShell 7.4 或更新版本。可将下列命令中的 `pwsh` 换成已经下载的 `.\local\tools\shell\pwsh.exe`。第一条只检查先决条件、Compose 配置、访问权限和模拟节点输入。第二条用于尚未安装的新目录。已安装的桌面无需再次初始化。

```powershell
pwsh -NoProfile -File .\windows\Setup.ps1 -CheckOnly
$NodeConfig = Read-Host '输入单节点文件的完整路径'
$NodeIPv4 = Read-Host '输入节点公网 IPv4'
pwsh -NoProfile -File .\windows\Setup.ps1 -NodeFile $NodeConfig -NodeIP $NodeIPv4
.\cid.cmd open
.\cid.cmd check
```

向导和脚本使用同一个安装流程。GnuPG、编译器和链接器由短时构建容器提供。签名验证和本地编译时使用独立的无网络容器。Chrome 与 Claude Desktop 通过发布索引签名和包摘要验证，Selkies、Node.js、Go、便携 PowerShell、WebView2 SDK 固定摘要，Claude Code 按发行清单核对。`CID_FETCH_PROXY` 可为部分构建下载指定 Windows 回环代理，运行中的桌面使用控制台选定的节点。

更新 Windows 客户端前先从托盘退出，运行 `.\windows\client\Build-Client.ps1 -Shortcut`。重新生成图标可用 `.\windows\client\Build-Icon.ps1`。开发机在独立 Git 工作树运行 `.\windows\Build-Release.ps1`，会重新生成源码包和 Windows 安装包及其校验文件。压缩包不含镜像、本机凭据、用户资料、私有节点或预装第三方软件包，首次构建仍需联网。

公网接入和 Windows 工作账户需单独配置。首次中转见[中转手册](../remote/README.md)，开发、构建与测试见[开发指南](../CONTRIBUTING.md)。

## 构建单文件安装器

以下为 1.9.0 历史构建示例。新版请同时替换版本号和对应 ZIP 的 SHA-256。在仓库根目录使用 PowerShell 7.4+，将已核验的 Windows 发布 ZIP 放入 `dist/release/v1.9.0/`，使用原发布包的 SHA-256 构建。

~~~powershell
./windows/Build-Standalone.ps1 -Version 1.9.0 -Sha256 385fb837194469c32a47dcadd477f2505e3a1c65e3bd27bf2c6d8092ee6ed966
~~~

产物位于 `dist/standalone/v1.9.0/`。将 Setup.exe 单独复制到空目录，运行 `./Setup.exe --preview` 可在该目录下预览向导，不会启动 Docker 部署。
