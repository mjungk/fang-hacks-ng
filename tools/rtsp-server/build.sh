#!/bin/bash
# =====================================================================
# build.sh - build the RTSP server with password support, take the two
# SONiX libraries from the SDK, and place all three in data/.
#
# Usage: ./tools/rtsp-server/build.sh      (no root needed)
#
# Put the SDK file into tools/rtsp-server/sdk/ first, see README.md.
# =====================================================================
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="$HERE/sdk/build"
SDK_NAME="SN986_1.50_037a_20151022_1049"
SDK_SHA="e4831e5f3ca98e4e2fdb3aab55c1d9b9bc3b02927571c83d17477f236c9b9a2a"
VC_SHA="e1be232c913eb691d41dc5871dfef5e56154b87e3adf26ea732f3a3909d9960e"
RC_SHA="9e890feb3d9bf1b24dcdf7182ee44b3655921c50e15b290ac3fddb2d26785b24"
SRV_SHA="66ad28696d6d550bf6fb54cac3030ade04a3f47cda8dc36af318b2da107204e3"

step() { echo; echo ">>> $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }
sha_ok() { echo "$2  $1" | sha256sum -c --status 2>/dev/null; }

step "1/5 Checking the tools"
for t in gcc make patch tar; do command -v "$t" >/dev/null || die "'$t' is not installed"; done

step "2/5 Checking the SDK file"
SDK_FILE=""
for f in "$HERE"/sdk/*; do
  [ -f "$f" ] || continue
  if sha_ok "$f" "$SDK_SHA"; then SDK_FILE="$f"; break; fi
done
[ -n "$SDK_FILE" ] || die "no valid SDK file in tools/rtsp-server/sdk/ - wrong version or incomplete download?"
echo "$(basename "$SDK_FILE"): OK"

step "3/5 Unpacking the SDK"
rm -rf "$WORK"; mkdir -p "$WORK"
tar xzf "$SDK_FILE" -C "$WORK"
SDK="$WORK/snx_sdk"
cd "$WORK/$SDK_NAME/package"
find . -name '*.tgz' | while read -r f; do
  mkdir -p "$SDK/$(dirname "$f")"
  tar xzf "$f" -C "$SDK/$(dirname "$f")"
done
export PATH="$SDK/toolchain/crosstool-4.5.2/bin:$PATH"
arm-linux-gcc --version >/dev/null || die "the SDK compiler does not start - are the 32-bit libraries installed?"

step "4/5 Preparing the libraries"
# this script needs bash, but /bin/sh is another shell on Debian and Ubuntu
cd "$SDK/buildscript"
sed -i '1s|^#!/bin/sh|#!/bin/bash|' setup_env.sh
# the flash settings are only for firmware images and would need extra Perl modules
find "$SDK/board-info" -path '*/nvram/Makefile' | while read -r f; do
  printf 'all:\n\ttouch nvram.h nvram.bin\n' > "$f"
done
make sn98600_360mhz_sf_defconfig
make silentoldconfig            # writes snx_sdk_conf.h
# the SDK contains the finished libraries and their headers
mkdir -p "$SDK/middleware/_install"
for dir in "$SDK"/middleware/*/middleware; do cp -a "$dir/." "$SDK/middleware/_install/"; done
for lib in libsnx_vc.so libsnx_rc.so; do
  arm-linux-strip -o "$WORK/$lib" "$SDK/middleware/_install/lib/$lib"
done
sha_ok "$WORK/libsnx_vc.so" "$VC_SHA" || die "libsnx_vc.so differs from the tested version"
sha_ok "$WORK/libsnx_rc.so" "$RC_SHA" || die "libsnx_rc.so differs from the tested version"

step "5/5 Building the RTSP server"
cd "$SDK/app/example/src/ipc_func/rtsp_server"
patch -p1 < "$HERE/patches/0002-project-main-auth.patch"
patch -p1 -d live/liveMedia < "$HERE/patches/0001-live555-SETUP-reauth.patch"
make
sha_ok snx_rtsp_server "$SRV_SHA" || die "snx_rtsp_server differs from the tested version"

# only replace the files in data/ when everything worked
install -D -m 755 snx_rtsp_server "$ROOT/data/usr/bin/snx_rtsp_server"
install -D -m 644 "$WORK/libsnx_vc.so" "$ROOT/data/usr/lib/libsnx_vc.so"
install -D -m 644 "$WORK/libsnx_rc.so" "$ROOT/data/usr/lib/libsnx_rc.so"

echo
echo "Done. The three video files are in data/. You can delete tools/rtsp-server/sdk/."
