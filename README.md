<p align="center"><img src="assets/cid-256.png" alt="CǐD" width="92"></p>

# Claude-in-Docker · CǐD

在 Windows 上运行一套有独立工作区和网络出口的 Debian 桌面。打开 Windows 客户端或本机浏览器，就能使用 Claude Desktop、Claude Code、Chrome、终端和中文输入法。关闭窗口后，桌面和任务可以继续运行。

[Windows 公网转发](remote/README.md)

**[下载 Setup.exe（Windows x64）](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe)**　·　[安装手册](windows/README.md)　·　[更新与备份](docs/persistence-plan.md)　·　[安全边界](SECURITY.md)　·　[English](docs/quickstart-en.md)

![CǐD 的 Debian 桌面与快捷操作窗口](docs/preview/light.png)

[深色桌面](docs/preview/dark.png)　·　[Windows 控制台](docs/preview/control.png)　·　[侧栏与剪贴板](docs/control.md)　·　[版本记录](CHANGELOG.md)

## 开始使用

> **v1.13.0** 新增 [SSH 授权主机](windows/README.md#授权主机)，支持本机 SSH 与[容器内 sudo](docs/control.md#容器内管理权限)联用。改进应用更新、复制链接和文件粘贴。新安装按下面步骤操作。已有桌面请先阅读[原目录升级步骤](windows/README.md#升级整个-cǐd-版本)，保留 `.env` 与 `local/`。[查看本版变化](docs/releases/v1.13.0.md)

1. 准备 Windows x64、使用 WSL 2 Linux 引擎的 [Docker Desktop](https://docs.docker.com/desktop/setup/install/windows-install/) 和 [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)。先确认 Docker 正常运行。显卡可以选用 NVIDIA，也可以选 CPU 模式。
2. 选择有权使用的 SOCKS5、Shadowsocks、VMess TLS、VLESS TLS / Reality 或 Trojan TLS 节点。专用节点使用固定公网 IPv4，向导可按需加密解析一次。也可使用 Windows 本机 SOCKS5，出口将随宿主机代理变化，可能直连。
3. 首次安装下载 [Setup.exe](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe) 和 [校验文件](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe.sha256)，按[校验步骤](windows/README.md#验证下载)核对后双击运行。需要自选目录可从 [Releases](https://github.com/Yzhouluo/Claude-in-Docker/releases) 下载 Windows ZIP，完整解压后运行 **CID-Setup.exe**。
4. 在向导中导入节点，选择「下一步」。默认仅本机访问。需要公网转发时填入域名和中转 IPv4，安装后按[配对指南](remote/README.md)启用。首次运行要联网下载第三方软件并在本机构建镜像，请预留足够的时间和磁盘空间。完成后点 **打开控制台**。首次使用时，可先在 **桌面 → 解锁设置** 选择解锁方式，在 **密码与验证器** 查看凭据，再点 **打开桌面** 或 **浏览器打开**。Claude 账号、使用资格和订阅由用户自行准备。

> 新安装仅开放 Windows 回环地址。无需 VPS，无需为 Docker 单独安装 Ubuntu。公开包不附带代理节点、账号、用户镜像或第三方安装包。此项目为独立社区项目，与 Anthropic、Docker 没有官方隶属关系。

## 容器如何协作

CǐD 使用两个容器，分别运行 Debian 桌面和网络网关。

| 服务 | 职责 | 持久数据 |
|---|---|---|
| `desktop` | Debian 13、Xfce、Selkies、应用和本地认证网关 | `/home/cid` 和 `/workspace` 独立卷，另有受管理的系统恢复点 |
| `net` | 选定的代理节点、TUN、加密 DNS 和 nftables 防火墙 | 只读挂载私有节点配置，负责 Windows 回环端口映射 |

运行中的服务共享网络命名空间。桌面等待网络就绪，代理故障时阻止直接外连。安装下载与运行时流量的路径不同，详见[网络与 DNS](net/README.md)。可选的 [VPS 中转](remote/README.md)在 Windows 和 VPS 上独立部署，配置公网密码和验证器后可同时开启 [Windows SSH 协同](windows/README.md#windows-ssh-协同)。从 Windows 继续登录其他服务器时，先在控制台配置[授权主机](windows/README.md#授权主机)。

在 **更新与备份** 中，**客户端更新** 检查 GitHub 正式版，仅替换 Windows 客户端并重启窗口。**桌面应用更新** 管理 Debian 内的应用，应用更新时可能重建桌面。

## 常用入口

| 需要做什么 | 操作 |
|---|---|
| 打开控制台 | 双击 Windows 上唯一的 **Claude-in-Docker · CǐD** 快捷方式，或双击托盘图标 |
| 进入桌面 | 点击 **启动并打开** 或 **打开桌面**。浏览器使用控制台顶部显示的本机地址，新安装自动选取可用端口 |
| 查看密码、启停和恢复 | 在控制台选择相应操作。在桌面窗口按 **Ctrl+Alt+Home** 可调回控制台 |
| 退出全屏 | Windows 客户端按 **F11**，也可从 Selkies 左侧栏操作 |
| 安装 Debian 软件 | 先了解并启用[容器内管理权限](docs/control.md#容器内管理权限)，再执行 `sudo apt update` 和 `sudo apt install 包名` |
| 保存系统 | **控制台 → 更新与备份**，或在 Windows 项目目录运行 `.\cid.cmd system backup` |

关闭桌面窗口会断开本机连接，控制台仍可使用。默认关闭全部窗口后驻留托盘，右键选择 **退出客户端** 可完全退出程序。容器会继续运行。[托盘与窗口设置](docs/control.md)

**更新前先保存应用中的工作。** 通过 CǐD 重建时会备份并试恢复，升级时会尝试迁移可重装的软件及配置。不要手动删除桌面容器或用 Compose 强制重建，这会绕过保存流程。[查看持久化范围和限制](docs/persistence-plan.md#保留范围和异常处理)。

## 常用操作

- **启动应用**　桌面左列依次为 Claude、Claude Code、Chrome 和 CǐD。双击 **CǐD** 可打开工作区终端、设置输入法、切换日夜主题和缩放。右列为 Home、Transfer、File System、Trash。自定义布局会保留。
- **文件**　项目保存在 `/workspace`。在 Selkies 左侧栏选择文件上传或下载。桌面 **Transfer** 和文件管理器中的“文件交换”都指向 `/workspace/Transfer`。本机和公网看见相同的文件。交换目录会持久保存，传完敏感文件请自行移除。
- **中文输入**　默认在 Windows 选词，确认后把整段文字交给当前输入框。遇到应用不兼容时，在画面设置中切换到兼容模式，或把 Windows 切到英文后使用桌面右上角的 Fcitx5 拼音。提交时请勿切换输入框。提示未确认时先检查上屏内容，避免重复提交。
- **代理节点**　在控制台的「网络代理」查看当前选择。先停止 CǐD，再新增、切换或移除已保存的节点。参见[网络模式与限制](net/README.md#管理节点)。
- **剪贴板**　选中后按 **Ctrl+C / Ctrl+V** 互传文字、截图和文件，终端加 **Shift**。Windows 客户端每批最多传输 8 个文件，合计 128 MiB。可在 Debian 右键复制文件，再到 Windows 资源管理器粘贴。控制台可单独开启右键预载和 Win+V 历史记录，两项均仅限文字和图片。浏览器导出文件请点击文件名保存。左侧栏可切换为仅手动。详见[使用与限制](docs/control.md#快捷剪贴板)。
- **文字和流畅度**　默认 200% 缩放。希望显示更多内容时选 175%。Windows 左侧栏进入 **CǐD · 桌面管理 → 画质与输入**，浏览器按 **Ctrl+Alt+Shift+D** 打开同一面板。长期编辑代码可选“文字优先”。**F11** 切换本机全屏，**Ctrl+Alt+Home** 打开本机控制台。全屏下还可按 **Alt+空格** 打开控制台。避免同时叠加浏览器页面缩放和桌面缩放。
- **密钥环**　可在本机控制台启用 Windows 托管。已有手动密钥环仍用原密码。请单独保管密钥环恢复密码。
- **更新与备份**　通过 **Ctrl+Alt+Home → 更新与备份** 查看个人软件和配置、创建恢复点或回退。启用 sudo 后，可直接在终端安装软件。请使用 CǐD 控件或命令来重建和更新，以便先保存系统改动。直接删除 Docker 容器会丢失尚未备份的系统改动。
- **应用更新**　进入本机控制台的“系统维护”。点击 **检查更新**，有新版时保存工作，再点 **立即更新**。也可在 Debian 桌面双击 **CǐD** 检查更新。正常关机时桌面会先请浏览器关闭窗口，保留浏览器自己的配置锁保护。

## Windows 命令行

在安装目录打开 PowerShell。需要停止时先保存工作，再执行 `.\cid.cmd stop`。

```powershell
.\cid.cmd status
.\cid.cmd doctor
.\cid.cmd start
.\cid.cmd open
.\cid.cmd check
```

`check` 会实际访问外部站点。HTTP 可达不能证明 Claude 登录、订阅或模型调用成功。遇到问题请看[排查步骤](windows/README.md#遇到问题时)、[验收结果](docs/verification.md)和[架构说明](docs/architecture.md)。

## 安全与许可

- 默认以 `cid` 运行。启用免密 sudo 后，同一桌面中的应用也能成为容器 root。SSH 协同和剪贴板都会扩展数据边界，请按需使用。[风险与报告方式](SECURITY.md)
- 不要上传 `.env`、`local/`、Docker 卷、个人镜像、二维码、恢复点或完整日志。贡献前请阅读[开发和发布指南](CONTRIBUTING.md)。
- 使用 [Selkies](https://github.com/selkies-project/selkies) 呈现桌面。代码按 [PolyForm Noncommercial 1.0.0](LICENSE) 授权，仅限许可允许的非商业用途。第三方组件保留各自许可。详见[来源、素材与声明](REFERENCES.md)。
