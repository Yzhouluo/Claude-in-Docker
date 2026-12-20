# One disposable build toolchain. No host distro or Docker socket required.
FROM debian:trixie-slim@sha256:353279db7fe205451ab3aaf24621c31ce51c344b72fc8a1e9e8003dc03833747
ARG DEBIAN_MIRROR=https://deb.debian.org
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked,id=cid-cache \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked,id=cid-lists \
    set -eu; export DEBIAN_FRONTEND=noninteractive; \
    case "$DEBIAN_MIRROR" in https://deb.debian.org|https://mirrors.ustc.edu.cn|https://mirrors.tuna.tsinghua.edu.cn) ;; *) exit 2;; esac; \
    echo 'Acquire::Retries "3"; Acquire::http::Timeout "25";' > /etc/apt/apt.conf.d/80cid; \
    sed -i "s|http://deb.debian.org|http://${DEBIAN_MIRROR#https://}|g" /etc/apt/sources.list.d/debian.sources; \
    apt-get update -o APT::Update::Error-Mode=any; \
    apt-get install -y --no-install-recommends ca-certificates; \
    sed -i "s|http://|https://|g" /etc/apt/sources.list.d/debian.sources; \
    apt-get update -o APT::Update::Error-Mode=any; \
    apt-get install -y --no-install-recommends g++ libfcitx5core-dev pkg-config binutils gpg gpgv; \
    pkg-config --modversion Fcitx5Core
ENV HOME=/tmp GNUPGHOME=/tmp/gnupg
WORKDIR /tmp
USER 65534:65534
