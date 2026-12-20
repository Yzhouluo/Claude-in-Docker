#!/bin/sh
# One-off, scoped installation on the configured VPS. Do not replace
# established frps or the Caddy listener. No new HTTP or TLS site until publish.
set -eu
# Raw repository templates must never run directly.
if grep -q '[@][@]CID_' "$0" 2>/dev/null; then echo 'Use the generated relay bundle'; exit 1; fi
umask 077
cd /root/cid-relay-stage
test -f .cid-staging
test "$(id -u)" = 0
test "$(./frps --version)" = 0.72.1
test ! -e /opt/cid-relay
test ! -e /etc/cid-relay
test ! -e /etc/caddy/sites.d/@@CID_HOST@@.caddy
test -x /usr/lib/systemd/systemd-socket-proxyd
for name in cid-frp.service cid-https.socket cid-https.service cid-control-port.service cid-web-port.service; do
  test ! -e "/etc/systemd/system/$name"
done
for port in 14443 17443 17444 17480; do
  test -z "$(ss -Htl "sport = :$port")"
  if nft get element inet @@CID_TABLE@@ @@CID_SET@@ "{ $port }" >/dev/null 2>&1; then exit 1; fi
done
nft list set inet @@CID_TABLE@@ @@CID_SET@@ >/dev/null
if getent passwd cid-frp >/dev/null; then echo 'Account conflict';exit 1;fi
useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin --user-group cid-frp
install -d -o root -g cid-frp -m 0750 /etc/cid-relay
install -d -o root -g root -m 0755 /opt/cid-relay
install -o root -g root -m 0755 ./frps /opt/cid-relay/frps
for f in frps.toml tunnel.pem tunnel.key peer-ca.pem; do
    install -o root -g cid-frp -m 0640 "$f" "/etc/cid-relay/$f"
done
runuser -u cid-frp -- /opt/cid-relay/frps verify -c /etc/cid-relay/frps.toml
for name in cid-frp.service cid-https.socket cid-https.service cid-control-port.service cid-web-port.service; do
  install -o root -g root -m 0644 "$name" "/etc/systemd/system/$name"
done
systemctl daemon-reload
systemd-analyze verify /etc/systemd/system/cid-frp.service /etc/systemd/system/cid-https.socket /etc/systemd/system/cid-web-port.service /etc/systemd/system/cid-control-port.service >/dev/null
systemctl enable --now cid-frp.service
sleep 1
systemctl is-active cid-frp.service
ss -lntH "sport = :17444" | grep -q ':17444'
if timeout 5 openssl s_client -connect 127.0.0.1:17444 -servername tunnel.cid.invalid -brief -quiet </dev/null >mtls-check.log 2>&1; then echo 'Client certificate enforcement not confirmed';exit 1;fi
grep -qiE 'certificate required|handshake failure|bad certificate' mtls-check.log || { echo 'mTLS validation inconclusive'; exit 1; }
systemctl enable --now cid-control-port.service
echo 'CID tunnel service online, browser port still closed'
