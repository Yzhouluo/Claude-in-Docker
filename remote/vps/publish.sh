#!/bin/sh
set -eu
# Raw repository templates must never run directly.
if grep -q '[@][@]CID_' "$0" 2>/dev/null; then echo 'Use the generated relay bundle'; exit 1; fi
cd /root/cid-relay-stage
umask 077
loc=/etc/caddy/sites.d/@@CID_HOST@@.caddy
cmp -s cid-challenge.caddy "$loc" || { echo 'Unexpected Caddy site. Aborting.';exit 1; }
test "$(systemctl is-active cid-frp)" = active
test "$(getent ahostsv4 @@CID_HOST@@ |awk 'NR==1{print $1}')" = @@CID_IPV4@@
expect() {
 code=$(curl --noproxy '*' --max-time 15 -sS --connect-to "@@CID_HOST@@:14443:127.0.0.1:$1" -w '%{http_code}' -o /dev/null "https://@@CID_HOST@@:14443/$2")
 echo "$1 status $code"
 test "$code" = 401
}
expect 17443 ''
expect 17443 api/session
if nft get element inet @@CID_TABLE@@ @@CID_SET@@ '{ 14443 }' >/dev/null 2>&1; then echo 'Unexpected open port';exit 1;fi
rollback(){
 systemctl disable --now cid-web-port.service cid-https.socket >/dev/null 2>&1 || true
 install -m 0644 cid-challenge.caddy "$loc"
 caddy validate --config /etc/caddy/Caddyfile >validation.log 2>&1 && systemctl reload caddy
}
trap 'rollback' EXIT
systemctl enable --now cid-https.socket
expect 14443 ''
install -m 0644 cid.caddy "$loc"
caddy validate --config /etc/caddy/Caddyfile >validation.log 2>&1
systemctl reload caddy
systemctl enable --now cid-web-port.service
for unit in caddy cid-frp cid-control-port cid-web-port cid-https.socket; do
 systemctl is-active --quiet "$unit"
done
expect 14443 api/websockets
test "$(curl -sS -o /dev/null -w '%{http_code}' -H 'Host: @@CID_HOST@@' http://127.0.0.1/)" = 302
trap - EXIT
echo 'Published CID TLS passthrough'
