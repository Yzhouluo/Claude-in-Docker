# Claude-in-Docker · CǐD

CǐD gives one Windows user a persistent Debian 13/Xfce workspace with a Selkies desktop, Chrome, Claude Desktop and Claude Code. Use the native WebView2 client or a local browser. This is an independent community project. Bring your own service account and a permitted network connection.

[Releases](https://github.com/Yzhouluo/Claude-in-Docker/releases) · [中文说明](../README.md) · [Security](../SECURITY.md) · [Architecture](architecture.md)

## Install

1. Start Docker Desktop on Windows x64 with the WSL 2 Linux engine and Compose 2.24.4 or newer. Install Microsoft Edge WebView2 Runtime. Make sure your system can run the .NET Framework x64 compiler and `curl.exe`.
2. Download the Windows x64 ZIP and `SHA256SUMS` from the same release. Run `Get-FileHash -Algorithm SHA256` on the ZIP and compare the full digest. The bootstrap is unsigned. Extract the entire archive to a trusted, writable local path. Keep the installation directory after setup.
3. Run **CID-Setup.exe**. From source, run **Setup.cmd**. The Chinese-language wizard accepts one VLESS TCP Reality endpoint and its trusted public IPv4. It can optionally resolve a hostname once. Never post the node URI or your local configuration. A VPS relay is optional and disabled by default.
4. The first setup fetches software and builds both Linux images locally. Choose CPU-only to keep the GPU out of the desktop. Launch **Claude-in-Docker · CǐD** from Windows or use [the local browser entry](http://127.0.0.1:13300/). Retrieve the local password from **CǐD 控制台 → 密码与验证器**. Claude authentication is separate.

## Daily use

Run these commands from the installation directory. `check` performs external connectivity tests. Save all open work before any backup, rebuild, restore or upgrade.

```powershell
.\cid.cmd doctor
.\cid.cmd start
.\cid.cmd open
.\cid.cmd check
.\cid.cmd system status
```

- Normal starts and upgrades keep the existing CPU/GPU allocation. Save your work before switching with `.\cid.cmd start -Cpu` or `.\cid.cmd start -Gpu`. Enabling GPU access exposes the device to desktop applications.
- **F11** toggles fullscreen. **Ctrl+Alt+Home** opens the local console. Use the left sidebar for display, input and transfers. Copy and paste use **Ctrl+C/V** or **Ctrl+Shift+C/V** in terminals.
- Keep projects in `/workspace`. The persistent exchange folder is `/workspace/Transfer`. The Windows client can transfer text, PNG images and small files on user action. Browser downloads require a click.
- New installations disable passwordless sudo. [Enabling it](control.md#容器内管理权限) gives every process running as the desktop user administrative access to that container. Windows SSH and public relay modes cannot be active together.
- Use `.\cid.cmd system backup` and the [managed recovery process](persistence-plan.md). Removing the container in Docker Desktop or forcing a Compose recreate skips capture of recent OS changes. Backups depend on your Windows account. Keep a separate copy of important user files.
- The local browser and optional remote relay share one desktop. Never publish port 13300 or upload your running directory, private images or user data.

This project is released under [PolyForm Noncommercial 1.0.0](../LICENSE). See [third-party notices](../REFERENCES.md).
