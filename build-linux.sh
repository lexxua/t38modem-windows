#!/bin/sh
# Builds spandsp (patched), PTLib 2.20.1, OPAL 3.20.1 and t38modem on Linux.
# Everything stays inside this tree (build/), nothing is installed system wide.
#
# Debian/Ubuntu build dependencies:
#   apt install build-essential autoconf automake libtool pkg-config git \
#     libssl-dev libexpat1-dev libtiff-dev libjpeg-dev libspeexdsp-dev \
#     libsrtp2-dev flex bison
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
J=${JOBS:-$(nproc)}
SP=$ROOT/build/spandsp
P=$ROOT/ptlib
O=$ROOT/opal
LOGS=$ROOT/logs
mkdir -p "$LOGS"

step() { echo "==> $1"; }
run() { log=$LOGS/$1.log; shift; if ! "$@" >"$log" 2>&1; then tail -30 "$log"; echo "FAILED, see $log"; exit 1; fi; }

for m in ptlib opal t38modem spandsp; do
  [ -e "$ROOT/$m/.git" ] || { echo "submodule $m missing: git submodule update --init"; exit 1; }
done

apply_patch() { # repo patch
  if git -C "$1" apply --check --reverse "$2" 2>/dev/null; then echo "    already applied: $(basename "$2")"
  else git -C "$1" apply "$2"; echo "    applied: $(basename "$2")"; fi
}

step "spandsp"
apply_patch "$ROOT/spandsp" "$ROOT/patches/spandsp-t38-gateway-indicator-pending.patch"
cd "$ROOT/spandsp"
[ -x configure ] || run spandsp_bootstrap ./bootstrap.sh
run spandsp_configure ./configure --prefix="$SP" --disable-static
run spandsp_make make -j"$J"
run spandsp_install make install
export PKG_CONFIG_PATH=$SP/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}

step "ptlib"
cd "$P"
# The default is -std=c++03, which fails with current gcc (PAutoPtr::get).
run ptlib_configure ./configure --enable-cpp17 --disable-sasl --disable-lua --disable-v8 --disable-gstreamer --disable-odbc
run ptlib_make make -j"$J"

step "opal"
cd "$O"
export PTLIBDIR=$P
# --disable-video breaks the 3.20.1 build (m_videoContentRole), keep video on.
CPPFLAGS="-I$SP/include" LDFLAGS="-L$SP/lib -Wl,-rpath,$SP/lib" \
  run opal_configure ./configure --enable-cpp17 --with-ptlib="$P" \
    --disable-java --disable-csharp --disable-ruby --disable-capi --disable-dahdi
run opal_make make -j"$J" PTLIB_MAKE_DIR="$P/make"

PL=$(ls -d "$P"/lib_linux_* | head -1)
OL=$(ls -d "$O"/lib_linux_* | head -1)
[ -n "$PL" ] && [ -n "$OL" ] || { echo "PTLib/OPAL libraries not found"; exit 1; }
[ -n "$(find "$OL/plugins" -name "spandsp_ptplugin.so")" ] || echo "WARNING: spandsp_ptplugin.so was not built (no G.711 <-> T.38 gateway)"

step "t38modem"
apply_patch "$ROOT/t38modem" "$ROOT/patches/t38modem-windows.patch"
cd "$ROOT/t38modem"
run t38modem_make make -j"$J" \
  CPPFLAGS="-std=c++17 -I$O/include -I$P/include -DP_64BIT -D_REENTRANT -DPTRACING=2 -D__STDC_CONSTANT_MACROS -DUSE_UNIX98_PTY -pthread" \
  LDFLAGS="-rdynamic -L$OL -L$PL -lopal -lpt -lspeexdsp -lsrtp2 -pthread -Wl,-rpath,$OL:$PL:$SP/lib"

PTLIBPLUGINDIR=$OL/plugins ./t38modem --version | head -3
echo
echo "Run with: PTLIBPLUGINDIR=$OL/plugins $ROOT/t38modem/t38modem --ptty +/dev/ttyx0 ..."
