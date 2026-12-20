#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(uname -m)" = x86_64
tmp=$(mktemp -d)
trap 'rm -f "$tmp/egl.o" "$tmp/driver.so"; rmdir "$tmp"' EXIT
mkdir -p ../out/egl
as --64 -o "$tmp/egl.o" optional.s
ld -shared -z noexecstack -soname /usr/lib/x86_64-linux-gnu/libcuda.so.1 -o "$tmp/driver.so" "$tmp/egl.o"
ld -shared -z noexecstack -z relro -z now -o ../out/egl/libcuda.so.1 "$tmp/egl.o" --no-as-needed "$tmp/driver.so"
readelf -d ../out/egl/libcuda.so.1 | grep -F '[/usr/lib/x86_64-linux-gnu/libcuda.so.1]'
