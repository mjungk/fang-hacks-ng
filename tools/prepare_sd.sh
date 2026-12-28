#!/bin/bash
# =====================================================================
# prepare_sd.sh - build a fully-local Fang Hacks SD-card from this repo.
#
#   1. Creates two partitions on the SD-card
#        p1  vfat  ~128MB   bootstrap/  (web-if & boot scripts)
#        p2  ext2  rest     data/       (binaries & configs)
#   2. Copies bootstrap/ + snx_autorun.sh -> p1
#   3. Copies data/ -> p2
#
# Usage:  sudo ./prepare_sd.sh /dev/sdX
#
# !! DANGER !!  This wipes the whole target device. Double-check the
# device name! Use `lsblk` first.
# =====================================================================
set -euo pipefail

DEV="${1:-}"
if [ -z "$DEV" ]; then
  echo "Usage: $0 /dev/sdX"
  exit 1
fi

# sanity
case "$DEV" in
  /dev/mmcblk*|/dev/sd[a-z]|/dev/nvme*) ;;
  *) echo "Refusing to use '${DEV}' as device."; exit 1 ;;
esac

# partition names differ: /dev/sde1 vs /dev/mmcblk0p1, /dev/nvme0n1p1
if [[ "$DEV" == /dev/nvme* || "$DEV" == /dev/mmcblk* ]]; then
  P1="${DEV}p1"; P2="${DEV}p2"
else
  P1="${DEV}1"; P2="${DEV}2"
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ -d "$ROOT/bootstrap" ] || { echo "bootstrap/ not found in $ROOT"; exit 1; }
[ -d "$ROOT/data" ]     || { echo "data/ not found in $ROOT"; exit 1; }
for f in usr/bin/snx_rtsp_server usr/lib/libsnx_vc.so usr/lib/libsnx_rc.so; do
  [ -f "$ROOT/data/$f" ] || { echo "data/$f is missing - see tools/rtsp-server/README.md"; exit 1; }
done

if [ -e "$P1" ] || [ -e "$P2" ]; then
  read -r -p "Device $DEV has existing partitions - wipe anyway? (yes/NO) " R
  [ "$R" = "yes" ] || { echo "Aborted."; exit 1; }
fi

echo ">>> Unmounting old partitions..."
for p in "$P1" "$P2"; do
  umount "$p" 2>/dev/null || true
done

echo ">>> Creating partition table..."
# p1: vfat ~128MB (type c), p2: ext2 (type 83), rest of the card.
# Use plain relative partition names; sfdisk assigns 1/2 automatically.
sfdisk --wipe always "$DEV" <<EOF
label: dos
unit: sectors
1 : start=2048, size=262144, type=c
2 : type=83
EOF

sync
partprobe "$DEV" 2>/dev/null || sleep 2

if [ ! -e "$P1" ]; then echo "Partition 1 ($P1) not found after repartition!"; exit 1; fi
if [ ! -e "$P2" ]; then echo "Partition 2 ($P2) not found after repartition!"; exit 1; fi

echo ">>> Formatting $P1 (vfat) ..."
mkfs.vfat -n FANG "$P1"

echo ">>> Formatting $P2 (ext2) ..."
mkfs.ext2 -L fangdata "$P2"

sync

M1=$(mktemp -d)
M2=$(mktemp -d)
cleanup() { umount "$M1" "$M2" 2>/dev/null || true; rmdir "$M1" "$M2" 2>/dev/null || true; }
trap cleanup EXIT

# ------------------------------------------------------------------
# copy_tree: copy a file or directory tree.
# - creates the destination directory first (cp will NOT create paths on
#   its own)
# - tolerates FAT's lack of ownership/modes (cp -a would EXIT non-zero
#   under `set -e` due to "cannot preserve owner")
# ------------------------------------------------------------------
copy_tree()
{
  local src="$1" dst="$2"

  if [ -d "$src" ]; then
    mkdir -p "$dst" 2>/dev/null
  else
    mkdir -p "$(dirname "$dst")" 2>/dev/null
  fi

  if [ -d "$src" ]; then
    if ! cp -a "$src/." "$dst/" 2>/dev/null; then
      cp -r "$src/." "$dst/" 2>/dev/null || { echo "ERROR: copying $src -> $dst failed"; return 1; }
    fi
  else
    # FAT cannot store ownership/modes/xattrs; cp -a returns non-zero
    # there, so fall back to a plain copy (no -a/-p).
    cp -a "$src" "$dst" 2>/dev/null || cp "$src" "$dst" 2>/dev/null || { echo "ERROR: copying $src -> $dst failed"; return 1; }
  fi
  return 0
}

echo ">>> Copying bootstrap -> $M1 (p1, vfat)"
mount "$P1" "$M1"
# p1 must contain the bootstrap/ subfolder (scripts expect /bootstrap/...)
copy_tree "$ROOT/bootstrap" "$M1/bootstrap"
copy_tree "$ROOT/snx_autorun.sh" "$M1/snx_autorun.sh"
# verify that snx_autorun.sh was copied
if cmp -s "$ROOT/snx_autorun.sh" "$M1/snx_autorun.sh"; then
  echo "    snx_autorun.sh verified"
else
  echo "    ERROR: snx_autorun.sh copy failed!"; sync
fi
# Activate the rescue configuration by default so a FRESH card always
# boots to a reachable AP hotspot with the cloud disabled - even when
# the camera flash still carries scripts from a previous installation.
# The camera applies it once and then switches it off.
if [ -f "$M1/bootstrap/fang_hacks_rescue.cfg.tmpl" ] && [ ! -f "$M1/bootstrap/fang_hacks_rescue.cfg" ]; then
  cp -f "$M1/bootstrap/fang_hacks_rescue.cfg.tmpl" "$M1/bootstrap/fang_hacks_rescue.cfg"
  echo ">>> activated bootstrap/fang_hacks_rescue.cfg (AP + cloud off on the first boot)"
fi
sync
umount "$M1"

echo ">>> Copying data -> $M2 (p2, ext2)"
mount "$P2" "$M2"
# p2 must contain the data/ subfolder (scripts expect $P2/data/etc/...)
copy_tree "$ROOT/data" "$M2/data"
# ext2 honors modes: make every service script executable
# (note: the data partition stores the data/ subfolder)
if [ -d "$M2/data/etc/scripts" ]; then
  chmod -R u+rwX "$M2/data" 2>/dev/null || true
  chmod +x "$M2"/data/etc/scripts/* 2>/dev/null || true
fi
sync
umount "$M2"

# quick sanity
P1OK=0; P2OK=0
M=$(mktemp -d); mount "$P1" "$M"; [ -f "$M/snx_autorun.sh" ] && [ -d "$M/bootstrap/www" ] && P1OK=1; umount "$M"; rmdir "$M"
M=$(mktemp -d); mount "$P2" "$M"; [ -d "$M/data/etc/scripts" ] && [ -f "$M/data/etc/profile" ] && P2OK=1; umount "$M"; rmdir "$M"

echo
echo "Sanity: p1 bootstrap=$P1OK  p2 data=$P2OK"
[ "$P1OK" = 1 ] && [ "$P2OK" = 1 ] || { echo "One of the partitions did not verify - please check."; exit 1; }
echo
echo "Done. Eject the card, insert it into an OFF camera and boot it."
echo "The first boot can take up to ~30s. Then open:"
echo "    http://camera-ip/cgi-bin/status"
