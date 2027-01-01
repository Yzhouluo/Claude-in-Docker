ARG DEBIAN_BASE=debian:trixie-slim@sha256:353279db7fe205451ab3aaf24621c31ce51c344b72fc8a1e9e8003dc03833747
FROM ${DEBIAN_BASE} AS system
ENV LANG=C.UTF-8 LC_ALL=C.UTF-8 TZ=Etc/UTC
RUN printf '%s\n' 'Acquire::Retries "4";' 'Acquire::http::Timeout "30";' 'Acquire::https::Timeout "30";' > /etc/apt/apt.conf.d/80cid && \
    rm -f /etc/apt/apt.conf.d/docker-clean
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked,id=cid-cache \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked,id=cid-lists \
    set -eu; export DEBIAN_FRONTEND=noninteractive; apt-get update -o APT::Update::Error-Mode=any; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg git openssh-client jq iproute2 procps \
        dbus-x11 dbus-user-session fonts-noto-cjk fonts-noto-color-emoji \
        fonts-dejavu-core fonts-liberation fonts-noto-core locales tzdata \
        xfce4 xfce4-terminal xfce4-whiskermenu-plugin xfce4-screenshooter \
        mousepad thunar-archive-plugin xarchiver unzip xauth x11-utils x11-xserver-utils \
        xdg-utils xdg-user-dirs libasound2t64 libnss3 libgbm1 libgtk-3-0t64 \
        pulseaudio-utils gnome-keyring libsecret-tools libsecret-1-0 \
        fcitx5 fcitx5-chinese-addons fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 \
        fcitx5-config-qt im-config python3 python3-venv python3-pip; \
    sed -i -E 's/^# (zh_CN.UTF-8 UTF-8|en_US.UTF-8 UTF-8)$/\1/' /etc/locale.gen; locale-gen

FROM system AS apps
ARG DEBIAN_MIRROR=https://deb.debian.org
RUN --mount=type=bind,source=cache,target=/assets \
    --mount=type=cache,target=/var/cache/apt,sharing=locked,id=cid-cache \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked,id=cid-lists \
    set -eu; export DEBIAN_FRONTEND=noninteractive; \
    case "$DEBIAN_MIRROR" in https://deb.debian.org|https://mirrors.ustc.edu.cn|https://mirrors.tuna.tsinghua.edu.cn) ;; *) exit 2;; esac; \
    sed -i "s|http://deb.debian.org|$DEBIAN_MIRROR|g" /etc/apt/sources.list.d/debian.sources; \
    apt-get update -o APT::Update::Error-Mode=any; \
    apt-get install -y --no-install-recommends /assets/chrome.deb /assets/desktop.deb /assets/selkies.deb \
        libglib2.0-bin xdg-desktop-portal-gtk libpipewire-0.3-0t64 \
        xvfb x11-xkb-utils xterm xclip wmctrl xdotool imagemagick mesa-utils \
        libgl1-mesa-dri libegl1 libxkbcommon-x11-0 alsa-utils; \
    install -m 0755 /assets/claude /usr/local/bin/claude; \
    mkdir -p /etc/apt/keyrings; \
    for key in google claude; do gpg --batch --dearmor -o /etc/apt/keyrings/cid-$key.gpg /assets/$key.asc; done; \
    rm -f /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/claude-desktop.list; \
    echo 'deb [arch=amd64 signed-by=/etc/apt/keyrings/cid-google.gpg] https://dl.google.com/linux/chrome/deb/ stable main' > /etc/apt/sources.list.d/cid-google.list; \
    echo 'deb [arch=amd64 signed-by=/etc/apt/keyrings/cid-claude.gpg] https://downloads.claude.ai/claude-desktop/apt/stable stable main' > /etc/apt/sources.list.d/cid-claude.list; \
    useradd --create-home --uid 1000 --shell /bin/bash --user-group cid; \
    install -d -o 1000 -g 1000 /workspace; \
    selkies --version; google-chrome-stable --version; claude --version

FROM apps AS toolbase
COPY packages.list /etc/cid/packages.list
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked,id=cid-cache \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked,id=cid-lists \
    set -eu; export DEBIAN_FRONTEND=noninteractive; \
    rm -f /etc/apt/sources.list.d/google-chrome.sources; \
    if grep -vE '^(#.*|[a-z0-9][a-z0-9+.-]*|)$' /etc/cid/packages.list; then exit 2; fi; \
    if grep -q '^[a-z0-9]' /etc/cid/packages.list; then \
      apt-get update -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/debian.sources -o Dir::Etc::sourceparts=- -o APT::Update::Error-Mode=any; \
      grep -E '^[a-z0-9]' /etc/cid/packages.list | xargs -r apt-get install -y --no-install-recommends; \
    fi
RUN --mount=type=bind,source=out/node.tar.xz,target=/tmp/node.tar.xz \
    set -eu; mkdir /opt/node; tar -xJf /tmp/node.tar.xz -C /opt/node --strip-components=1 --no-same-owner; \
    for cmd in node npm npx; do ln -s "/opt/node/bin/$cmd" "/usr/local/bin/$cmd"; done; \
    if command -v fdfind >/dev/null; then ln -s /usr/bin/fdfind /usr/local/bin/fd; fi; \
    node -v && npm -v
FROM toolbase AS desktop
COPY root/ /
COPY --chmod=0755 out/cid-gate /usr/local/bin/cid-gate
COPY --chmod=0644 out/libcidcommit.so /usr/lib/x86_64-linux-gnu/fcitx5/libcidcommit.so
LABEL io.cid.verifiers="2"
COPY --chmod=0755 out/egl/libcuda.so.1 /opt/cid/wsl/libcuda.so.1
RUN set -eu; chmod 0644 /usr/share/icons/hicolor/256x256/apps/cid.png /usr/share/backgrounds/cid/*.png /usr/share/applications/cid-*.desktop /usr/share/cid/desktop/google-chrome.desktop; \
    chmod 0644 /usr/share/icons/hicolor/scalable/apps/cid-code.svg /usr/share/cid/theme/*; \
    /usr/bin/python3 /usr/share/cid/theme/build.py; \
    gtk-update-icon-cache --force /usr/share/icons/hicolor; \
    chmod 0755 /usr/local/bin/cid-* /usr/local/bin/hostrun /usr/local/bin/claude-desktop /usr/local/bin/zenity; \
    test -x /usr/bin/zenity; \
    sed -i 's|^Exec=claude-desktop|Exec=/usr/local/bin/claude-desktop|' /usr/share/applications/com.anthropic.Claude.desktop; \
    test -x /usr/bin/claude-desktop && test -x /usr/local/bin/claude && test -x /usr/bin/google-chrome-stable
RUN set -eu; : >/etc/machine-id; rm -f /var/lib/dbus/machine-id; ln -s /etc/machine-id /var/lib/dbus/machine-id; \
    ! ldd /usr/lib/x86_64-linux-gnu/fcitx5/libcidcommit.so | grep -q 'not found'
USER 1000:1000
ENV HOME=/home/cid USER=cid LOGNAME=cid
ENV NPM_CONFIG_PREFIX=/home/cid/.local NPM_CONFIG_UPDATE_NOTIFIER=false
WORKDIR /workspace
ENTRYPOINT ["/usr/local/bin/cid-start"]

FROM toolbase AS extension-build
USER root
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked,id=cid-cache \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked,id=cid-lists \
    set -eu; export DEBIAN_FRONTEND=noninteractive; \
    opts="-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/debian.sources -o Dir::Etc::sourceparts=-"; \
    apt-get update $opts -o APT::Update::Error-Mode=any; \
    apt-get install $opts -y --no-install-recommends libthunarx-3-dev
COPY capacity.c /tmp/capacity.c
RUN cc -Wall -Werror=implicit-function-declaration -O2 -shared -fPIC -Wl,-z,relro,-z,now -o /tmp/cid-capacity.so /tmp/capacity.c $(pkg-config --libs --cflags thunarx-3)

FROM desktop AS release
LABEL io.cid.release="1.13.0" io.cid.storage="1"
USER root
COPY --from=extension-build /tmp/cid-capacity.so /usr/lib/x86_64-linux-gnu/thunarx-3/cid-capacity.so
RUN set -eu; printf '%s\n' 'cid ALL=(ALL:ALL) NOPASSWD: ALL' >/etc/sudoers.d/cid; \
    chmod 0644 /etc/cid/ssh_config /etc/ssh/ssh_config.d/10-cid.conf; \
    chmod 0440 /etc/sudoers.d/cid; visudo -cf /etc/sudoers; \
    setcap -r /usr/bin/ping || test -z "$(getcap /usr/bin/ping)"; \
    test -u /usr/bin/sudo
USER 1000:1000
