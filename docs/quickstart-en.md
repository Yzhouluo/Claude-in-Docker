# Claude-in-Docker · CǐD

CǐD gives one Windows user a persistent Debian 13/Xfce workspace with a Selkies desktop, Chrome, Claude Desktop and Claude Code. Use the native WebView2 client or a local browser. This is an independent community project. Bring your own service account and a permitted network connection.

[Releases](https://github.com/Yzhouluo/Claude-in-Docker/releases) · [中文说明](../README.md) · [Security](../SECURITY.md) · [Architecture](architecture.md)

## Install

1. Start Docker Desktop on Windows x64 with the WSL 2 Linux engine and Compose 2.24.4 or newer. Install Microsoft Edge WebView2 Runtime. Make sure your system can run the .NET Framework x64 compiler and `curl.exe`.
2. Download [Setup.exe](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe) and [its SHA-256 checksum](https://github.com/Yzhouluo/Claude-in-Docker/releases/download/v1.13.0/Setup.exe.sha256). Compare the full digest with `Get-FileHash ./Setup.exe -Algorithm SHA256`. The installer is unsigned. It extracts the wizard to `%LOCALAPPDATA%\Programs\Claude-in-Docker`. Keep this directory. Initial setup requires internet access.
3. Run **Setup.exe**. For a custom location, verify the Windows ZIP against SHA256SUMS, extract it and run **CID-Setup.exe**. From source, run **Setup.cmd**. The Chinese-language wizard accepts SOCKS5, VLESS TCP Reality or Trojan TCP TLS. Dedicated nodes use a trusted public IPv4. A loopback SOCKS5 link follows the Windows proxy and may use direct routes. It can optionally resolve a hostname once. Never post the node URI or your local configuration. A VPS relay is optional and disabled by default.
4. The first setup fetches software and builds both Linux images locally. Choose CPU-only to keep the GPU out of the desktop. The Windows shortcut **Claude-in-Docker · CǐD** opens the console. Review the optional keyring setting, then choose **启动并打开** or **打开桌面** to connect. The console shows the local browser address. New installs save a randomly selected free loopback port in `.env`. Older installations retain 13300. Retrieve the local password from **CǐD 控制台 → 密码与验证器**. Claude authentication is separate. Closing all windows leaves the client in the tray by default. Double-click the tray icon to reopen the console or right-click to quit.

## Upgrading from v1.5.1

Save your work, close the old viewer and console, then run `.\cid.cmd system backup` in the original installation directory. Keep a separate copy of your data and private configuration. Follow the [in-place upgrade steps](../windows/README.md#升级整个-cǐd-版本) to build, preview and apply the update. Rebuild the Windows client with `-Shortcut`. Keep the old `.env` and `local/` directory. Application updates inside the console do not upgrade CǐD itself.

## Daily use

Run these commands from the installation directory. `check` performs external connectivity tests. Save all open work before any backup, rebuild, restore or upgrade.

```powershell
.\cid.cmd doctor
.\cid.cmd start
.\cid.cmd open     # Console
.\cid.cmd desktop  # Direct connection
.\cid.cmd check
.\cid.cmd system status
```

- Normal starts and upgrades keep the existing CPU/GPU allocation. Save your work before switching with `.\cid.cmd start -Cpu` or `.\cid.cmd start -Gpu`. Enabling GPU access exposes the device to desktop applications.
- **F11** toggles fullscreen. **Ctrl+Alt+Home** opens the local console. Use the left sidebar for display, input and transfers. Copy and paste use **Ctrl+C/V** or **Ctrl+Shift+C/V** in terminals.
- Keep projects in `/workspace`. The persistent exchange folder is `/workspace/Transfer`. The Windows client can transfer text, PNG images and small files on user action. Browser downloads require a click.
- To connect onward from Windows, verify the host key in Windows first. Under **SSH 宿主机 → 授权主机**, add one IPv4 address and port. Run `ssh host-windows` in Debian, then paste the generated SSH command into PowerShell. The destination authenticates the user. Changing a grant disconnects worker sessions.
- Under **桌面**, button text sync is optional. Other text written around the same click can be shared. Use manual mode with sensitive content. The Windows client supports up to 8 files totaling 128 MiB per transfer.
- The Debian **更新应用** tool supports Claude Desktop, Claude Code and Chrome. Local SSH requires a separate sudo grant (`cid-sudo-ssh-v1`). Combined public access and SSH still disable sudo.
- New installations disable passwordless sudo. [Enabling it](control.md#容器内管理权限) gives every process running as the desktop user administrative access to that container. After setting up the relay password and authenticator, you can enable Windows SSH alongside public access. Remote desktop users can then execute Windows commands as cid_hostrun. Manage approved folders under **SSH 宿主机 → 项目权限**. Additional projects stay on Windows. Check the account's effective permissions before granting access.
- The Windows viewer supports up to eight files totaling 128 MiB per copy. The browser limit is 8 MiB. Optional right-click preloading transfers new text and images when the menu opens, even if you cancel. Files require an explicit paste. Temporary copies expire after about 15 minutes.
- Use `.\cid.cmd system backup` and the [managed recovery process](persistence-plan.md). Removing the container in Docker Desktop or forcing a Compose recreate skips capture of recent OS changes. Backups depend on your Windows account. Keep a separate copy of important user files.
- The local browser and optional remote relay share one desktop. Never publish the loopback port or upload your running directory, private images or user data.

This project is released under [PolyForm Noncommercial 1.0.0](../LICENSE). See [third-party notices](../REFERENCES.md).

## Debian time zone

In setup step 2, type a city or region in English or Chinese and select a suggestion. Clear the search to see ten common zones. UTC is the default. To change it later, save your work, stop the desktop, then select **网络代理 → 桌面时区 → 应用并启动**. Use America/Los_Angeles for Pacific time with daylight saving. This does not change the Windows clock or proxy. Upgrade the full Windows bundle to install the settings script and zone list.
