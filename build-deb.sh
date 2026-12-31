#!/bin/sh
# Builds Debian packages that install everything under /opt/t38modem:
#
#   spandsp-next   /opt/t38modem/spandsp   spandsp 3.x with the t38_gateway patch
#   ptlib-next     /opt/t38modem/ptlib     PTLib 2.20.1
#   opal-next      /opt/t38modem/opal      OPAL 3.20.1 (+ SpanDSP fax and G.722 plugins)
#   t38modem-next  /opt/t38modem/bin       t38modem 4.6.2
#
# Nothing goes to /usr or /etc/ld.so.conf.d: the libraries are found through
# RUNPATH, so distribution packages (libspandsp2t64, ...) are not affected.
#
# Usage: ./build-deb.sh            (packages end up in dist/deb/)
#
# Build dependencies (Debian trixie):
#   apt install build-essential autoconf automake libtool pkg-config git dpkg-dev \
#     libssl-dev libexpat1-dev libtiff-dev libjpeg-dev libspeexdsp-dev \
#     libsrtp2-dev libopus-dev libspeex-dev libldap-dev libncurses-dev flex bison file
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
J=${JOBS:-$(nproc)}
BASE=/opt/t38modem
STAGE=$ROOT/build/deb-stage
OUT=$ROOT/dist/deb
LOGS=$ROOT/logs/deb
REV=${DEB_REVISION:-1}
ARCH=$(dpkg --print-architecture)
mkdir -p "$LOGS" "$OUT"
rm -rf "$STAGE"

step() { echo "==> $1"; }
run() { log=$LOGS/$1.log; shift; if ! "$@" >"$log" 2>&1; then tail -30 "$log"; echo "FAILED, see $log"; exit 1; fi; }

for m in ptlib opal t38modem spandsp; do
  [ -e "$ROOT/$m/.git" ] || { echo "submodule $m missing: git submodule update --init"; exit 1; }
done

apply_patch() { # repo patch
  if git -C "$1" apply --check --reverse "$2" 2>/dev/null; then echo "    already applied: $(basename "$2")"
  else git -C "$1" apply "$2"; echo "    applied: $(basename "$2")"; fi
}

# PTLib and OPAL configure test `cd $prefix ; pwd` = `pwd`. When $prefix does
# not exist yet (it is only created by installing the package), the cd fails,
# pwd prints the build tree, and the prefix is taken for an in-tree build: then
# configure looks for $prefix/version.h and stops. Only accept the prefix when
# the cd succeeds. The source (configure.ac / .m4) is patched as well because
# the makefiles regenerate configure from it.
fix_prefix_test() { # files... (in the current directory)
  git checkout -q -- "$@"
  for f in "$@"; do
    sed -i 's|`cd $prefix ; pwd`|"`cd $prefix 2>/dev/null \&\& pwd`"|' "$f"
    grep -q 'cd $prefix 2>/dev/null' "$f" || { echo "prefix test fix did not apply to $f"; exit 1; }
  done
  touch configure
}

SP=$BASE/spandsp
SP=$BASE/spandsp
PT=$BASE/ptlib
OP=$BASE/opal
SP_ST=$STAGE/spandsp-next
PT_ST=$STAGE/ptlib-next
OP_ST=$STAGE/opal-next
T_ST=$STAGE/t38modem-next

# ---------------------------------------------------------------- spandsp
step "spandsp"
apply_patch "$ROOT/spandsp" "$ROOT/patches/spandsp-t38-gateway-indicator-pending.patch"
cd "$ROOT/spandsp"
git clean -fdxq
run spandsp_bootstrap ./bootstrap.sh
run spandsp_configure ./configure --prefix=$SP --disable-static LDFLAGS="-Wl,-rpath,$SP/lib"
run spandsp_make make -j"$J"
run spandsp_install make install DESTDIR="$SP_ST"
find "$SP_ST" -name '*.la' -delete
SPV=$(sed -n 's/^Version: *//p' "$SP_ST$SP/lib/pkgconfig/spandsp.pc")

# ---------------------------------------------------------------- ptlib
step "ptlib"
cd "$ROOT/ptlib"
git clean -fdxq
fix_prefix_test configure.ac configure
run ptlib_configure ./configure --prefix=$PT --enable-cpp17 \
  --disable-sasl --disable-lua --disable-v8 --disable-gstreamer --disable-odbc \
  LDFLAGS="-Wl,-rpath,$PT/lib"
run ptlib_make make -j"$J"
run ptlib_install make install DESTDIR="$PT_ST"

# ---------------------------------------------------------------- opal
step "opal"
cd "$ROOT/opal"
git clean -fdxq
fix_prefix_test make/opal.m4 configure
export PTLIBDIR=$ROOT/ptlib
# Configure against the PTLib build tree and the staged spandsp, but record the
# final /opt paths in RUNPATH.
run opal_configure ./configure --prefix=$OP --enable-cpp17 --with-ptlib="$ROOT/ptlib" \
  --disable-java --disable-csharp --disable-ruby --disable-capi --disable-dahdi \
  PKG_CONFIG_PATH="$SP_ST$SP/lib/pkgconfig" \
  CPPFLAGS="-I$SP_ST$SP/include" \
  LDFLAGS="-L$SP_ST$SP/lib -Wl,-rpath,$OP/lib:$PT/lib:$SP/lib"
run opal_make make -j"$J" PTLIB_MAKE_DIR="$ROOT/ptlib/make"
run opal_install make install DESTDIR="$OP_ST" PTLIB_MAKE_DIR="$ROOT/ptlib/make"
unset PTLIBDIR
find "$OP_ST" -name 'spandsp_ptplugin.so' | grep -q . || { echo "spandsp plugin missing"; exit 1; }

# ---------------------------------------------------------------- t38modem
step "t38modem"
apply_patch "$ROOT/t38modem" "$ROOT/patches/t38modem-windows.patch"
cd "$ROOT/t38modem"
make clean >/dev/null 2>&1 || true
OL=$ROOT/opal/lib_linux_*; OL=$(echo $OL)
PL=$ROOT/ptlib/lib_linux_*; PL=$(echo $PL)
run t38modem_make make -j"$J" \
  CPPFLAGS="-std=c++17 -I$ROOT/opal/include -I$ROOT/ptlib/include -DP_64BIT -D_REENTRANT -DPTRACING=2 -D__STDC_CONSTANT_MACROS -DUSE_UNIX98_PTY -pthread" \
  LDFLAGS="-rdynamic -L$OL -L$PL -lopal -lpt -lspeexdsp -lsrtp2 -pthread -Wl,-rpath,$OP/lib:$PT/lib:$SP/lib"
install -D -m 0755 t38modem "$T_ST$BASE/bin/t38modem"
install -D -m 0644 ReadMe.txt "$T_ST/usr/share/doc/t38modem-next/ReadMe.txt"
install -D -m 0644 "$ROOT/README.md" "$T_ST/usr/share/doc/t38modem-next/README.md"
# systemd template unit, one instance per /etc/t38modem/<name>.conf
SD=$ROOT/packaging/systemd
install -D -m 0644 "$SD/t38modem@.service" "$T_ST/usr/lib/systemd/system/t38modem@.service"
install -D -m 0640 "$SD/example.conf" "$T_ST/etc/t38modem/example.conf"
chmod 0750 "$T_ST/etc/t38modem"
mkdir -p "$T_ST/DEBIAN"
for s in postinst prerm postrm; do install -m 0755 "$SD/$s" "$T_ST/DEBIAN/$s"; done
echo /etc/t38modem/example.conf > "$T_ST/DEBIAN/conffiles"

# ---------------------------------------------------------------- packages
step "packages"
# Static libraries and detached debug files make the packages ~100 MB; drop
# them and strip the ELF files.
find "$STAGE" \( -name '*.a' -o -name '*.la' -o -name '*.debug' \) -delete
find "$STAGE" -type f \( -name '*.so*' -o -perm -u+x \) -exec sh -c 'file -b "$1" | grep -q ELF && strip --strip-unneeded "$1"' _ {} \;
PTV=2.20.1; OPV=3.20.1; TV=4.6.2
MAINT=${DEB_MAINTAINER:-"t38modem-windows <https://github.com/lexxua/t38modem-windows>"}

# Depends on distribution libraries from dpkg-shlibdeps; our own /opt libraries
# are covered by explicit Depends between the -next packages.
shdeps() { # stage-dir
  bins=$(find "$1" -type f \( -name '*.so*' -o -perm -u+x \) -exec sh -c 'file -b "$1" | grep -q ELF' _ {} \; -print)
  [ -n "$bins" ] || return 0
  tmp=$(mktemp -d); mkdir -p "$tmp/debian"
  printf 'Source: x\n\nPackage: x\nArchitecture: any\n' > "$tmp/debian/control"
  (cd "$tmp" && dpkg-shlibdeps -O --ignore-missing-info -l"$SP_ST$SP/lib" -l"$PT_ST$PT/lib" -l"$OP_ST$OP/lib" $bins 2>/dev/null) \
    | sed -n 's/^shlibs:Depends=//p'
  rm -rf "$tmp"
}

mkdeb() { # name version stage description extra-depends
  name=$1; ver=$2; st=$3; desc=$4; extra=$5
  deps=$(shdeps "$st")
  deps=$(printf '%s' "$deps" | tr ',' '\n' | sed 's/^ *//' | grep -v -E '^(libspandsp|libpt|libopal)' | paste -sd, - | sed 's/,/, /g')
  [ -n "$extra" ] && deps="${deps:+$deps, }$extra"
  mkdir -p "$st/DEBIAN"
  size=$(du -sk "$st" | cut -f1)
  {
    echo "Package: $name"
    echo "Version: $ver-$REV"
    echo "Architecture: $ARCH"
    echo "Maintainer: $MAINT"
    echo "Installed-Size: $size"
    [ -n "$deps" ] && echo "Depends: $deps"
    echo "Section: comm"
    echo "Priority: optional"
    echo "Homepage: https://github.com/lexxua/t38modem-windows"
    printf 'Description: %s\n' "$desc"
    echo " Installed under $BASE so that it does not interfere with"
    echo " distribution packages."
  } > "$st/DEBIAN/control"
  (cd "$st" && find . -path ./DEBIAN -prune -o -type f -print | sed 's|^\./||' | sort | xargs -r md5sum) > "$st/DEBIAN/md5sums"
  dpkg-deb --root-owner-group -Zxz --build "$st" "$OUT/${name}_${ver}-${REV}_${ARCH}.deb" >/dev/null
  echo "    $OUT/${name}_${ver}-${REV}_${ARCH}.deb"
}

mkdeb spandsp-next "$SPV" "$SP_ST" "spandsp $SPV with the t38_gateway ECM fix (in $SP)" ""
mkdeb ptlib-next "$PTV" "$PT_ST" "PTLib $PTV portable tools library (in $PT)" ""
mkdeb opal-next "$OPV" "$OP_ST" "OPAL $OPV VoIP library with SpanDSP fax and G.722 plugins (in $OP)" \
  "ptlib-next (= $PTV-$REV), spandsp-next (= $SPV-$REV)"
mkdeb t38modem-next "$TV" "$T_ST" "t38modem $TV class 1 fax modem for SIP/T.38 (in $BASE/bin)" \
  "opal-next (= $OPV-$REV), ptlib-next (= $PTV-$REV)"

ls -la "$OUT"
