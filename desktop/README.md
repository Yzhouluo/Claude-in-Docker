# Debian 桌面

## 文件和账户

Linux 用户及主组均为 `cid`，UID/GID 仍是 1000。`/home/cid` 是主目录，`/home/cid/Desktop` 是其中的桌面。旧版 `/home/desktop/Desktop` 里的两段分别是用户名和 XDG 桌面路径，大小写有意义。不要新建别名或把两个目录合并。

| 位置 | 保存内容 |
|---|---|
| `/home/cid` | Xfce、Chrome、Claude、输入法配置和个人文件 |
| `/home/cid/Desktop` | 五个已校验的应用与脚本启动器，以及用户文件 |
| `/workspace` | 长期工作区，独立于主目录卷 |
| `/workspace/Transfer` | 手动双向交换文件，所有会话共用 |
| `/workspace/code` | 仅 hostrun 模式映射 Windows 的 `C:\CIDWork\code`，映射期间不在工作区卷的备份内 |

日常用户级软件可装入 `~/.local`，Python 项目建议在工作区创建虚拟环境。启用 sudo 后可直接安装系统级软件。用 [CǐD 更新与备份](../docs/persistence-plan.md) 重建桌面或迁移新版。要将软件放入默认基础镜像，可在 Windows 运行 `cid.cmd apps add 包名`。

## 外观和操作

双击左列 **CǐD** 打开快捷面板。上方六个入口启动桌面应用、命令行工具、浏览器、文件交换、终端和输入法设置。下方分别控制主题与界面缩放。**原生壁纸**只切换背景。**恢复原外观**会恢复首次配置时保存的受管偏好。桌面空白处右键进入 [Xfce 桌面设置](https://docs.xfce.org/xfce/xfdesktop/preferences)，可按工作区选择图片。默认按比例填充，超宽或偏窄窗口会裁切背景边缘。

[浅色桌面](../docs/preview/light.png) · [深色桌面](../docs/preview/dark.png)

### 窗口和文字

Chrome 启动时若发现其他主机留下的配置锁，会在主界面加载前调用系统对话框。镜像提供 Zenity，仅对 Chrome 发出的对应问题移除强制单行参数，保留原文和退出选项，默认取消。其他 Zenity 调用直接转交系统程序。使用默认居中规则的 Xfce 将中等尺寸提示放在工作区中央，已改过的放置策略保留。

正常停止时，桌面先请求浏览器窗口关闭，最多等待约 5 秒，再结束会话。脚本不删除锁，也不确认任何弹窗。强制断电、崩溃、未处理的保存提示或后台驻留仍可能留下锁。请先自行保存工作，避免同时挂载同一用户卷。

采用 Debian 的 [Orchis GTK](https://packages.debian.org/trixie/orchis-gtk-theme) 和 Papirus 图标。Xfwm4 使用 [CǐD 的 SVG 窗框](root/usr/share/cid/theme/build.py)。不修改系统主题原文件。浅色和深色均可用。Chrome 等自行绘制边框的程序保留各自的窗口控件。

| 项目 | 200% 默认 | 175% |
|---|---:|---:|
| Xft DPI | 192 | 168 |
| 鼠标指针 | 48 px | 42 px |
| 桌面图标格内的图标尺寸 | 76 px | 66 px |
| 上方面板 | 56 px | 49 px |
| 下方面板 | 70 px | 61 px |
| 普通 Xfwm 窗口的标题栏和单个按钮区域 | 56 px 和 56×56 px | 56 px 和 56×56 px |

这些是远程桌面像素。客户端缩放会改变实际物理尺寸。最大化时 Xfwm 隐去外边框，实测顶部占 51 px。程序内字号、Chrome 页面缩放和串流分辨率相互独立。部分应用在重新打开后才会采用新 DPI。

- 桌面标签使用白字、透明底和轻微阴影，选中时增加衬底。图标与文本间距按 [Xfdesktop 的布局规则](https://github.com/xfce-mirror/xfdesktop/blob/xfdesktop-4.20.1/src/xfdesktop-icon-view.c#L51-L59)适配。默认八个项目在 1280×720 及以上的已测横屏中可按四行两列显示。自定义长文件名可换行，窄屏、不同面板大小或自定义字号可能触发重排。
- [快捷面板](root/usr/local/bin/cid-quick)随窗口可用高度收紧留白，保留文字大小。若空间依然不足，可纵向滚动。手动切换浅色或深色会同时切换相应湖景壁纸。已有自定义壁纸如需保留，切换后可重新选择。
- Thunar 从原来的 640×480 调整为 1140×734。侧栏默认宽度 276 px、图标 32 px，含工作区与文件交换书签。主区域为 150% 图标视图。终端采用 JetBrains Mono，保留 10,000 行滚动记录。
- [窗口适配](root/usr/local/bin/cid-fit)以普通用户在 Xfce 会话内运行。新窗口出现或可用区域变小时，仅对放不下的 Thunar、Xfce Terminal、Mousepad 及指定 Xfce 设置主窗口请求原生最大化。跳过对话框、已隐藏或已最大化的窗口。只用窗口编号、类别、状态与尺寸，无额外端口或输入事件监听。应用可能记住最大化状态，回到大屏后可点还原。切换分辨率时也会校正默认底栏的 3 px 唤起区，避免它滞留在上一块屏幕的位置。在 Xfce 的“会话和启动”中可取消该自启动项。切换到其他窗口管理器主题也会停止此适配。

### 升级与恢复

首次升级识别旧版 Greybird 值和已知启动器的 SHA-256。默认不会覆盖手工设置的壁纸、非默认窗口尺寸、终端配色、用户修改的启动器或已删除的图标。用户移动过的图标位置交由 Xfce 保管。首次设置快照在 `~/.config/cid/xfce-before-v1.json` 至 `xfce-before-v3.json`。恢复操作按新到旧的顺序读取快照，回到 175%，保留文件、启动器和书签。需回到当前推荐设置时，选浅色或深色，再选 200%。

## 已装程序与脚本

| 入口 | 用途 |
|---|---|
| `claude-desktop` | 启动官方应用，仅在新主窗口超界时调整位置或最大化。短屏限制该程序的缩放，避免最低高度超出工作区 |
| `cid-code` | 在 `/workspace` 用 Xfce Terminal 打开 Claude Code。已配对 Windows 工作账户时，使用 `/workspace/code` 并追加协同说明 |
| `cid-quick` | 启动常用程序，检查 Claude 更新，调主题、壁纸、缩放，进入 Xfce 设置 |
| `cid-updates` | 在「快捷操作 → 更新 Claude」检查 Claude Desktop 和 Claude Code 稳定版。发现新版时保存工作、退出 Claude，再点「立即更新」。需要 Debian sudo 权限，仅修改当前容器，不重启桌面。无 sudo 或需同步基础镜像时请用 Windows 控制台更新。 |
| `cid-transfer` | 打开文件交换目录，拒绝以符号链接替代交换根目录 |
| `cid-display status` | 查看当前设置。可选 `light`、`dark`、`stock`、`standard`、`larger` 和 `restore` |
| `hostrun --check` | 仅在 Windows 本地主动配对后可用 |

还提供 Chrome、Mousepad、Xarchiver、Git、OpenSSH 客户端、Python venv、Node.js、npm、GCC/G++、Make、ripgrep、`fd`、tmux、Noto CJK 和 Fcitx5 拼音。npm 的全局安装前缀是用户自己的 `~/.local`。没有添加 CǐD 全局 Linux 快捷键。

**CǐD → 开发工具** 提供 Claude 网页、Duet、检查环境和可选的 [Claude Code 连接 Chrome](https://code.claude.com/docs/en/chrome) 入口。后者使用 `claude --chrome`，按官方步骤安装扩展、登录并授权后才能使用。普通启动不自动开放浏览器控制权限。`cid-check` 可查版本、权限与输入服务状态，实际网络检查请用 Windows 的 `cid.cmd check`。只有已配对的会话才会显示 Windows 协同入口。

## 中文输入

Windows 窗口从左侧栏选择 **CǐD · 桌面管理 → 画质与输入**，浏览器用 **Ctrl+Alt+Shift+D**。默认“中文输入 · 本机选词”，Windows 负责显示候选词，确认后整段送到 Linux 当前输入上下文。切换“中文输入 · 兼容模式”可恢复 Selkies 原生处理。不同客户端各自记住选择。

终端里选词确认后再按回车。快速连续输入时，网关确认之前的回车和普通标点会排队。提交位置改变或未收到确认时停止继续发送，先看输入框再决定是否重输。对不支持的控件可把 Windows 切换为英文，再在桌面右上角启用 Fcitx5 拼音。大段粘贴或换行可通过[快捷剪贴板](../docs/control.md#快捷剪贴板)或原生手动剪贴板进行。仅仅选中文字不会向外传送。

## 实现

`cid-start` 检查身份、目录和权限，启动本地认证网关与 Selkies 会话。`cid-xfce` 在 xfdesktop 启动前调用 `cid-session-setup`，然后启动输入法与 Xfce。Selkies 在 `~/.local/state/selkies/quarantine/settings` 管理 xfconf 数据，配置更新优先使用 `xfconf-query`。图标位置缓存只在 Xfce 启动前迁移。更改 Xfce 设置不需要管理员权限。

Chrome 和 Claude 均未启用 `--no-sandbox`。Chromium 使用独立 seccomp 配置。用于 WSL 的 EGL 兼容库只向 Selkies 启动路径提供缺少的入口，Xfce 会话移除该路径。显卡用于编码，应用是否使用 3D 硬件加速须以应用自身信息为准。
