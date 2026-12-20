#!/bin/sh
set -eu
# Raw repository templates must never run directly.
if grep -q '[@][@]CID_' "$0" 2>/dev/null; then echo 'Use the generated relay bundle'; exit 1; fi
umask 077
base=/root/cid-relay-stage
if test -e "$base"; then test -f "$base/.cid-staging"; else mkdir -m 700 "$base"; touch "$base/.cid-staging"; fi
cd "$base"
if ! test -s pkg.tar.gz; then curl -fsSL --retry 2 --max-time 65 -o pkg.download https://github.com/fatedier/frp/releases/download/v0.72.1/frp_0.72.1_linux_amd64.tar.gz; mv pkg.download pkg.tar.gz; fi
echo '2cd1ea94ad059d457d52a74a5346fa7807ed196187405e834f5547df20ee4394  pkg.tar.gz' | sha256sum -c -
tar -xzf pkg.tar.gz --strip-components=1 frp_0.72.1_linux_amd64/frps
./frps --version
test "$(getent ahostsv4 @@CID_HOST@@ | awk 'NR==1{print $1}')" = '@@CID_IPV4@@'
nft list set inet @@CID_TABLE@@ @@CID_SET@@ | head -10
for p in /etc/cid-relay /opt/cid-relay /etc/caddy/sites.d/@@CID_HOST@@.caddy; do if test -e "$p";then echo "conflict $p";exit 1;fi;done
echo 'Staging OK'
