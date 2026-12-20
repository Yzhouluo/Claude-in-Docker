#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(uname -m)" = x86_64
mkdir -p ../out
c++ -std=c++17 -O2 -fPIC -fvisibility=hidden -D_FORTIFY_SOURCE=2 -Wall -Wextra \
    -Werror -fstack-protector-strong -shared -Wl,-z,defs,-z,now,-z,relro,-z,noexecstack \
    commit.cpp -o ../out/libcidcommit.so $(pkg-config --cflags --libs Fcitx5Core)
readelf -d ../out/libcidcommit.so | grep 'libFcitx5Core'
