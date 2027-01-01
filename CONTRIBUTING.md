# 开发和发布指南

先阅读 [安全边界](SECURITY.md) 和 [架构说明](docs/architecture.md)。软件按 [PolyForm Noncommercial 1.0.0](LICENSE) 授权。贡献者应确认自己有权按该许可提交改动，并保留原作者和第三方声明。

## 开发环境

使用 Git、PowerShell 7.4+、Docker Desktop 的 Linux 引擎和 WebView2。Windows x64 版本从本机 .NET Framework 编译器构建。Python 3.11+ 可运行额外校验，涉及中转证书的测试需要 `cryptography`。浏览器端测试需要 Node.js、可供 `require("playwright")` 加载的 Playwright 和本机 Chrome。测试使用独立浏览器配置。

**一个 Docker Desktop 引擎只运行一套正式部署。** 在开发分支中修改源码，勿在第二份克隆运行常规安装、重建或接管主实例。首次部署参见 [Windows 手册](windows/README.md)。不要用生产账户、备份卷或打开的个人桌面当测试数据。

| 目录 | 修改范围 |
|---|---|
| [desktop](desktop/) | Debian 镜像、启动器、Xfce、输入法、密钥环与文件管理器 |
| [net](net/) | 出口、防火墙、健康探针和 DNS |
| [remote/gateway](remote/gateway/) | Linux 网关、Windows 中转及浏览器脚本 |
| [windows](windows/) | 安装、构建、状态过渡、备份和 Windows 客户端 |
| [tests](tests/) | 测试脚本与隔离夹具 |

## 提交前

在项目根目录打开 PowerShell 7。不同测试需要的环境见 [验收记录](docs/verification.md)。每条命令均需成功。若安装或测试脚本以非零代码退出，先处理原因。

```powershell
.\tests\Test-Plan.ps1
.\tests\Test-Installer.ps1
.\tests\Test-RelayProfile.ps1
.\tests\Test-ReleaseFiles.ps1
python -B tests/test_relay.py
node tests/quality.cjs
git diff --check
```

- 展示改动的动机、用户可见行为、复验命令和限制。变更模式切换、卷、网关、节点或升级逻辑时补充失败用例。需要客户端构建时先运行 `.\windows\client\Build-Client.ps1 -Mode candidate`。这会写入 `dist/candidate`，不改正式快捷方式。
- 只暂存准备提交的文件，逐项复核 `git diff --cached` 和 `git diff --cached --check`。请在提交前检查 Git 身份和图片中的文字、元数据。禁止把登录资料、真实节点、私有域名、运行目录、虚拟磁盘或浏览器配置放进 Git。日志应只摘取已脱敏的必要几行。
- 路径和内容检查会拒绝多类意外输入，也会比对当前安装的已知私有标记。它不能识别所有密钥或图片里的隐私。发现已发布的凭据要先撤销或轮换，再按 [安全报告](SECURITY.md) 处理。删除最新提交中的字符串无法清除公开副本。
- 保持 Linux 脚本 LF、Windows 命令文件 CRLF。请勿在 Windows 上整体重写脚本换行或替换可执行位。新增入口时一并更新安装手册、包清单和测试。

## 从已审核的提交生成发行包

1. 同步 `desktop/Dockerfile` 的发行标签及 Windows 安装器、客户端和清单版本。填写 `CHANGELOG.md`、`docs/releases/v版本号.md`，确认 [引用和声明](REFERENCES.md) 完整。
2. 在独立副本完成候选镜像、桌面、网络、恢复与升级验证。合并经过检查的分支，确认 `git status --porcelain` 无输出。生成包只需 Git、PowerShell 7.4+ 与本机编译工具，打包时无需启动正式桌面。
3. 在本机运行以下命令。第一步检查候选源文件，第二步从 `HEAD` 的 Git 快照重新编译安装器并逐项核验输出，最后一步用独立的 Python 标准库程序校验两个 ZIP、CRC 和每个源码文件的 Git 对象 ID。

```powershell
.\tests\Test-ReleaseFiles.ps1
.\windows\Build-Release.ps1
python -B tests/verify_release.py
$version = '1.13.0'
$zip = "./dist/release/v$version/Claude-in-Docker-v$version-Windows-x64.zip"
.\windows\Build-Standalone.ps1 -Version $version -Sha256 (Get-FileHash -LiteralPath $zip).Hash
```

4. 检查 `dist/release/v版本号/` 中的源代码 ZIP、Windows x64 ZIP、`SHA256SUMS`、`COMMIT.txt` 和 `RELEASE.md`。Windows 包只增加 `CID-Setup.exe`。压缩包不含预构建 Docker 镜像和离线软件源。校验值针对本次构建产物，编译器时间戳可能随构建变化。
5. 在 `dist/standalone/v版本号/` 核对单文件安装器和对应的 SHA-256 文件。使用 `Setup.exe --preview` 测试安装向导，不覆盖已有安装。在干净路径解压 Windows 包，按安装说明复验。标签必须指向 `COMMIT.txt` 中的提交。只推送审查过的主分支与本版本标签，使用 `RELEASE.md` 作为发行说明。公开前核对草稿的附件，发布后重新下载校验。已有公开版本如需修改，请递增版本号。
