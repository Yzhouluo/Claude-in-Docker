#!/bin/sh
set -eu
# Raw repository templates must never run directly.
if grep -q '[@][@]CID_' "$0" 2>/dev/null; then echo 'Use the generated relay bundle'; exit 1; fi
cd /root/cid-relay-stage
loc=/etc/caddy/sites.d/@@CID_HOST@@.caddy
test ! -e "$loc"
# Validate in an isolated copy of the main file with a single additional site.
cat > cid-challenge.caddy <<'EOF'
http://@@CID_HOST@@ {
    @proof {
        method GET HEAD
        path /.well-known/acme-challenge/*
    }
    handle @proof {
        reverse_proxy 127.0.0.1:17480 {
            header_up -Cookie
            header_up -Authorization
        }
    }
    handle {
        respond 404
    }
}
EOF
install -m 0644 cid-challenge.caddy "$loc"
if caddy validate --config /etc/caddy/Caddyfile >/root/cid-relay-stage/validation.log 2>&1 && systemctl reload caddy; then
 systemctl is-active caddy; curl -sS -o /dev/null -w 'cid http=%{http_code}\n' -H 'Host: @@CID_HOST@@' http://127.0.0.1/
else
 mv "$loc" /root/cid-relay-stage/disabled-cid-site
 echo 'New site disabled. Original config preserved.';exit 1
fi
