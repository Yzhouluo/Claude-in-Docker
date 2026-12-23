# 网络与 DNS

## 启动与外连

[net/start](start) 先原子安装 [nftables 规则](filter.nft)，随后检查 TUN、节点和路由。固定地址来自 `local/secrets/node.pin`，运行配置生成在内存文件系统。镜像内不放节点密码、UUID 或 Windows 的代理配置。网关执行 `sing-box check` 后才放行上游。只有网关的 root 套接字加标记 1933 才能通过 eth0 直连指定的 IPv4 与 TCP 端口。普通桌面用户没有 NET_ADMIN。

默认丢弃未授权的入站、出站及转发。保留本机入口的响应、回环和 tun0 中的受限 IPv4 TCP/UDP。阻断直接访问内网、宿主机、元数据、Docker DNS、已配置的中转 IPv4、IPv6、DoT 端口和常用多播发现端口。仅 hostrun 模式会把固定 Windows SSH 地址及 22 端口加入 worker 集合。

`desktop` 等待网关健康才启动。[健康探针](egress-ready) 检查 tun0、出站默认策略、实际解析和经代理 HTTPS。运行时健康状态变差不一定会触发 Docker 重启，阻断直连依赖防火墙规则。节点故障时不要添加 direct 出站、删除规则或自动放行其他出口。

## DNS 路径

1. 桌面和网关各自挂载只读 [resolv.conf](resolv.conf)。发往外部地址的 UDP/TCP 53 会被 TUN 接管。Docker 的 127.0.0.11 在 DNAT 之前阻断。
2. sing-box 通过专用代理请求 1.1.1.1 的 DoH，遇到错误再走 1.0.0.1。两个端点属于同一运营方，共享服务故障时仍可能一起不可用。已缓存结果可在短暂故障时继续使用，乐观缓存窗口为 5 分钟。
3. 拒绝内网域名和已配置的中转域名。AAAA 返回空结果，拒绝指回私网或回环的应答。Chrome 管理策略关闭浏览器自带 DoH，WebRTC 策略限制非代理 UDP。
4. 应用自行把 DNS 封装到 HTTPS 时，网关无法可靠区分它与其他 HTTPS。此类流量仍应经指定代理，不能据此声称每个应用都使用同一解析器。

安装向导可选用 [Quad9](https://quad9.net/service/service-addresses-and-features/) 的 9.9.9.9 作为第二解析器。该模式验证 `dns.quad9.net` 并通过同一专用节点连接。选择它会将部分查询交给另一运营方，且其过滤策略可能影响个别站点。新建配置中主查询限时 3 秒，Quad9 备用查询限时 5 秒，整次查询预算 8 秒。默认 Cloudflare 配置的备用查询限时 3 秒，整次预算 5 秒。已有节点文件不会因代码更新自动改写。两条 DoH 路径同时不可用时，未缓存域名应解析失败，代理仍可传输直接指定 IP 的 HTTPS。

向导中的“自动解析一次”仅用于安装前获取节点地址。Windows 使用自己的网络向 Cloudflare 的 HTTPS 接口发送节点域名，服务商可看到该域名。不会将节点凭据、完整分享链接或登录信息提交给解析器。运行中的桌面不会重复这一步。

## 管理节点

Windows 控制台的「网络代理 → 管理节点」可查看当前节点。先停止容器，再添加、切换或移除节点。控制台保存时只做格式与 sing-box 离线检查，启动时再验证加密 DNS 和 HTTPS。失败时停止容器并切回原节点，不会自动选择其他出口。

| 类型 | 配置 | 注意事项 |
|---|---|---|
| Windows 宿主机 SOCKS5 | 控制台填写监听端口，安装向导使用 `socks5://127.0.0.1:10808` 这样的链接 | 示例端口需按实际设置修改。出口随宿主机代理、分流和直连设置变化。Docker 必须能通过 host.docker.internal 访问该监听，勿为此关闭系统防火墙 |
| 专用 SOCKS5 | `socks5://地址:端口` 或 `socks5://<用户名>:<密码>@<地址>:<端口>`，也接受 socks:// 和 Base64 用户信息 | 特殊字符需 URL 编码。SOCKS5 自身不加密认证信息，仅使用可信链路 |
| Shadowsocks | SIP002 格式，用户信息使用 Base64 编码 | 支持 aes-128-gcm、aes-256-gcm、chacha20-ietf-poly1305，仅 TCP，不支持插件 |
| VMess | Base64 编码的 JSON 分享链接 | TCP + TLS，alterId 为 0，需要合法的服务器域名 |
| VLESS | TCP Reality 或 TCP TLS | TLS 模式不接受 Reality 参数或 flow |
| Trojan | TCP TLS | 使用域名验证证书 |

在「网络与代理」选择「自动识别」，粘贴一个链接或一份 sing-box 单节点 JSON。也可用「粘贴」读取多行 JSON。多节点订阅、WS、gRPC 和跳过证书验证不在支持范围内。填写节点名称，使用域名时选择加密解析或填写固定公网 IPv4。保存后下次启动生效。Windows 本机端口请使用专门的 Windows 代理选项。

两种 SOCKS5 模式均只转发 TCP。DNS 仍在 TUN 中接管，经 SOCKS5 走 DoH。HTTP/3 和 UDP STUN 不可用。宿主机模式仅由网关从 Docker 的 hosts 映射中取出 IPv4，放行指定标记的网关套接字到这一个端口。桌面不能直接连接该端口。公网中转隔离继续生效。主机代理自身的转发与最终地址由其配置决定。

控制台用当前账户的 Windows DPAPI 保存备选节点，最多 32 项。当前使用的配置和固定地址仍在受权限限制的 `local/secrets/node.json` 和 `node.pin` 中，仅只读挂给网关。不要共享该目录或把密钥写入节点名称。命令行修改不会自动清理已经保存的节点。

## 更新独立节点

在 Windows 主机上准备仅含一个受支持出站的 sing-box JSON 或仅含一条分享链接的文本文件，以及可信的节点公网 IPv4。避免把分享链接写入命令历史。更新前保存并停止 CǐD，替换完成后再启动。在下面的更新命令末尾可加 `-BackupDNS Quad9`，省略时使用 Cloudflare 的两个地址。

```powershell
.\cid.cmd stop
.\cid.cmd node update -NodeFile $NodeConfig -NodeIP $NodeIPv4
.\cid.cmd start
.\cid.cmd check
```

`$NodeConfig` 是主机私有文件路径，`$NodeIPv4` 是对应固定地址。项目只提取拨号参数，自行生成路由和 DNS。节点换地址时需要显式更新。故障排查时不要把整个 JSON、容器环境、证书或节点凭据发给他人。

## 复验

日常执行 `.\cid.cmd check`。故障注入脚本仅启动临时客户端与网关，复用本机专用代理，不改正式实例的规则。详见 [验收记录](../docs/verification.md)。
