# 版本记录

## [1.11.0](docs/releases/v1.11.0.md)

- 同版本重发，新增中英文地区搜索、常用时区和城市别名推荐。

- 支持在安装向导和网络代理页选择 Debian 时区。同步系统时区文件和 TZ，按地区规则自动处理夏令时。
- 已有安装请完整升级，保留原时区。

## [1.10.0](docs/releases/v1.10.0.md)

- 新增 SSH 宿主机独立页面、交互式 PowerShell、文件传输和 Windows 客户端更新。
- 支持公网双重验证与 SSH 联用，修复中文文档和旧入口终端乱码。

## [1.9.0](docs/releases/v1.9.0.md)

Windows 安装时可选择公网转发，桌面页可管理中转。代理节点与中转支持同 IP 分端口部署。

## [1.8.0](docs/releases/v1.8.0.md)

Windows 控制台改用左侧导航。启停、网络与代理、密码与验证器、维护与更新、系统与备份共用一个窗口。桌面与网络网关保持双容器架构。

首页增加默认浏览器入口。客户端自动连接时隐藏密码表单。节点导入新增 Shadowsocks、VMess TLS、VLESS TLS，支持粘贴单节点 JSON。

## [1.7.0](https://github.com/Yzhouluo/Claude-in-Docker/releases/tag/v1.7.0) · 2026-12-21

[发行说明](docs/releases/v1.7.0.md) · [升级步骤](windows/README.md#升级整个-cǐd-版本) · [验收范围](docs/verification.md)

- 控制台和子窗口随显示器缩放、分辨率与可用工作区调整。修复输入框被遮挡、按钮截断、启停状态和长报告显示问题。
- 停止桌面后可添加、切换和移除节点。支持 Windows SOCKS5、专用 SOCKS5、VLESS TCP Reality 与 Trojan TCP TLS。
- 优化剪贴板同步，支持粘贴 Win+V 选中的内容。可选将桌面文字和图片加入本机历史，默认关闭。

## [1.6.0](https://github.com/Yzhouluo/Claude-in-Docker/releases/tag/v1.6.0) · 2026-12-20

[发行说明](docs/releases/v1.6.0.md) · [从 1.5.1 升级](windows/README.md#升级整个-cǐd-版本) · [验收范围](docs/verification.md)

- Windows 统一为单一控制台入口，支持独立桌面窗口、单实例唤回和可关闭的托盘驻留。修复高缩放下恢复按钮被截断、检查状态高亮错误及加载时误报没有备份的问题。
- 新装随机分配本机回环端口。客户端、浏览器、网关校验、健康检查与中转共用安装配置，保留已有安装端口。
- 维护面板显示更新结果、网络检查进度与风险，发现新版后可直接确认更新。Debian 的 CǐD 快捷操作提供应用检查与更新入口。

## [1.5.1](https://github.com/Yzhouluo/Claude-in-Docker/releases/tag/v1.5.1) · 2026-12-20

首次公开发布。附 [Windows 安装手册](windows/README.md)、[验收记录](docs/verification.md)和[发行说明](docs/releases/v1.5.1.md)。

- 首次安装仅启用本机入口。公网地址由每台电脑私有配置，域名、节点、防火墙和证书目标在准备中转前校验。VPS 模板支持选择 nftables 表、集合和服务。
- 整理 Windows 安装、路径处理、配对保护和按需中转。未配置公网的用户也可以执行关闭中转命令。
- 安装向导和 DNS 故障测试共用节点策略。延长可选 Quad9 的首次请求等待时间，保留未缓存查询失败时的阻断行为。
- 新增基于提交快照的构建流程。Windows ZIP 在源码包基础上仅增加安装向导，另附 SHA-256 清单。
- 修复仅 CPU 安装在普通启动、重建或更新后可能重新申请 GPU 的问题。恢复时沿用已有设备分配，可显式用 `start -Gpu` 重新申请。
- 继承 1.5 的系统恢复点、软件迁移和快捷剪贴板。已装实例要保留本机配置和原有卷，不要覆盖或删除运行目录。较早的中转部署请参照[迁移说明](remote/README.md#已安装实例)。

## 1.5.0 · 内部版本

- 加入 Debian 系统变更备份、离线试恢复、更新迁移、失败回退、固定恢复点和 Windows 控制台管理。
- 在 Windows 客户端与浏览器支持按键触发的文字、图片和小文件传输，保留 Selkies 原生手动侧栏。

## 早期内部版本

- 建立双容器网络架构、独立代理、DNS 控制、可选 Windows SSH 与独立公网中转。
- 加入自适应显示、中文输入、窗口管理、可选免密 sudo、Windows 密钥环托管与磁盘空间提醒。
