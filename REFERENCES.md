# 来源和复用边界

本仓库独立初始化，参考 GoldCage 的可观察工作流及本机部署经验。构建上下文和 Git 历史独立。Windows hostrun 和 WSL 图形兼容层沿用此前在本机开发、测试的适配思路与实现，按本项目重新配置。没有打包旧桌面的壁纸、宣传内容、账户或用户数据。本项目自有代码采用 [PolyForm Noncommercial 1.0.0](LICENSE)。公开 ZIP 只包含项目源文件和可选的 Windows 向导，不再分发桌面镜像、Chrome、Claude 或视频编解码器的安装文件。下游分发者需单独确认第三方许可。

- [GoldCage](https://github.com/jidouqie/goldcage) 本地参考版本 01632c7c19316e2a6d0ae79ee4167742060f6125，原项目使用 [PolyForm Noncommercial 1.0.0](https://spdx.org/licenses/PolyForm-Noncommercial-1.0.0.html)。随项目保留原许可正文和 Required Notice。
- [Debian 稳定版](https://www.debian.org/releases/stable/) 与 [Xfce 软件包](https://packages.debian.org/trixie/xfce4)。
- [Selkies 主项目](https://github.com/selkies-project/selkies)、[2.3.1 发布](https://github.com/selkies-project/selkies/releases/tag/2.3.1)、[原生安装](https://github.com/selkies-project/selkies/blob/main/docs/native.md)、[组件和编码器](https://github.com/selkies-project/selkies/blob/main/docs/components/index.md)。
- [Chromium 的 Linux 配置锁对话框实现](https://chromium.googlesource.com/chromium/src/+/739445011a124dc0c6a2221e99ac01749f512b3f)、[Debian Zenity](https://packages.debian.org/trixie/zenity) 和 [Fcitx5 输入上下文](https://github.com/fcitx/fcitx5/blob/5.1.12/src/lib/fcitx/inputcontext.h)。
- [Node.js 版本](https://nodejs.org/en/about/previous-releases)、[Claude Code 浏览器集成](https://code.claude.com/docs/en/chrome) 和 [Quad9 服务地址](https://quad9.net/service/service-addresses-and-features/)。
- [Docker Desktop 安装](https://docs.docker.com/desktop/setup/install/windows-install/)、[PowerShell 便携安装](https://learn.microsoft.com/en-us/powershell/scripting/install/install-powershell-on-windows) 和 [WebView2 运行时](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution)。
- [Docker Compose 服务](https://docs.docker.com/reference/compose-file/services/)、[Docker Desktop GPU](https://docs.docker.com/desktop/features/gpu/) 和 [Docker 安全](https://docs.docker.com/engine/security/)。
- [sing-box 1.14.10 TUN](https://github.com/SagerNet/sing-box/blob/v1.14.10/docs/configuration/inbound/tun.md)、[拨号参数](https://github.com/SagerNet/sing-box/blob/v1.14.10/docs/configuration/shared/dial.md)。
- [frp TLS](https://gofrp.org/en/docs/features/common/network/network-tls/)、[frps 端口及绑定地址](https://gofrp.org/en/docs/reference/server-configures/)、[OWASP WebSocket](https://cheatsheetseries.owasp.org/cheatsheets/WebSocket_Security_Cheat_Sheet.html)。

- 桌面 GTK 基础为 Debian 的 [Orchis](https://packages.debian.org/trixie/orchis-gtk-theme)，[上游仓库](https://github.com/vinceliuice/Orchis-theme)说明其设计与兼容范围。保留 [Greybird](https://github.com/shimmerproject/Greybird) 供选择，另比较过 [Xfwm4 HiDPI](https://github.com/CouldBeThis/xfwm4-themes-HiDPI) 的做法。自制 Xfwm4 窗框由本地脚本生成。Papirus 通过 Debian 的 [SVG 加载组件](https://packages.debian.org/trixie/librsvg2-common)显示。
- [Chromium seccomp 配置](desktop/seccomp/chromium.json)基于 [Moby profiles](https://github.com/moby/profiles/tree/8c7b0d245fcc96dcb12ded02e1c2a976933cda90) 修改，附 [上游许可证](desktop/seccomp/LICENSE)。Windows 客户端使用 [Microsoft Edge WebView2](https://learn.microsoft.com/microsoft-edge/webview2/)。
- 本机标识、背景原图、生成记录和图标制作说明见 [素材说明](assets/README.md)。Claude、Docker、Chrome 及其他产品名称或标识由相应权利人保留。项目不代表这些厂商。

## 版权声明

Required Notice: Copyright 2026 Yzhouluo (https://github.com/Yzhouluo)


Required Notice: Copyright 2026 jidouqie (https://github.com/jidouqie)

## Time zone names

City and territory names in windows/zone-names.txt are derived from [Unicode CLDR](https://cldr.unicode.org/) via Babel. See [Unicode License v3](windows/CLDR-LICENSE.txt).
