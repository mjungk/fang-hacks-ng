#!/bin/bash
# =====================================================================
# update_sd.sh - update a Fang Hacks SD-card without re-formatting it.
# Keeps your wifi settings / recordings, only copies updated files.
#
# Usage: sudo ./update_sd.sh /dev/sdX [bootstrap|data|all]
# =====================================================================
set -euo pipefail

DEV="${1:-}"
WHAT="${2:-all}"
if [ -z "$DEV" ]; then
  echo "Usage: $0 /dev/sdX [bootstrap|data|all]"
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# partition names differ: /dev/sde1 vs /dev/mmcblk0p1, /dev/nvme0n1p1
if [[ "$DEV" == /dev/nvme* || "$DEV" == /dev/mmcblk* ]]; then
  P1="${DEV}p1"; P2="${DEV}p2"
else
  P1="${DEV}1"; P2="${DEV}2"
fi
if [ ! -e "$P1" ]; then echo "Cannot find partition $P1 on $DEV"; exit 1; fi

# copy_tree: copy a file or directory tree.
# - creates the destination directory first (cp will NOT create paths on
#   its own)
# - tolerates FAT's lack of ownership/modes (cp -a would return non-zero
#   under `set -e` due to "cannot preserve owner")
copy_tree()
{
  local src="$1" dst="$2"

  if [ -d "$src" ]; then
    # directory source: ensure the target exists, then merge
    mkdir -p "$dst" 2>/dev/null
  else
    # single file: ensure the PARENT exists
    mkdir -p "$(dirname "$dst")" 2>/dev/null
  fi

  if [ -d "$src" ]; then
    # copy contents into the (now existing) destination directory
    if ! cp -a "$src/." "$dst/" 2>/dev/null; then
      cp -r "$src/." "$dst/" 2>/dev/null || { echo "ERROR: copying $src -> $dst failed"; return 1; }
    fi
  else
    # FAT cannot store ownership/modes/xattrs; fall back to a plain copy.
    cp -a "$src" "$dst" 2>/dev/null || cp "$src" "$dst" 2>/dev/null || { echo "ERROR: copying $src -> $dst failed"; return 1; }
  fi
  return 0
}

mount_one() { M=$(mktemp -d); mount "$1" "$M" || { echo "mount $1 failed"; exit 1; }; }
unmount_one() { sync; umount "$M"; rmdir "$M"; unset M; }

case "$WHAT" in
  bootstrap|all)
    echo ">>> Updating bootstrap (vfat partition $P1)"
    mount_one "$P1";   # $M
    copy_tree "$ROOT/bootstrap" "$M/bootstrap"
    # snx_autorun.sh lives at the vfat ROOT; force-overwrite it and
    # verify that it was copied.
    if [ -f "$ROOT/snx_autorun.sh" ]; then
      cp -f "$ROOT/snx_autorun.sh" "$M/snx_autorun.sh"
      chmod +x "$M/snx_autorun.sh"
      if cmp -s "$ROOT/snx_autorun.sh" "$M/snx_autorun.sh"; then
        echo "    snx_autorun.sh updated"
      else
        echo "    ERROR: snx_autorun.sh copy did NOT verify!"; sync
      fi
    fi
    # FAT cannot store exec bits, so nothing to fix here
    unmount_one
    ;;
esac

case "$WHAT" in
  data|all)
    echo ">>> Updating data (ext2 partition $P2) - keeping your configs"
    mount_one "$P2"
    # scripts + binaries (these are what change between releases)
    for dir in bin sbin usr; do
      [ -d "$ROOT/data/$dir" ] && copy_tree "$ROOT/data/$dir" "$M/data/$dir"
    done
    [ -d "$ROOT/data/etc/scripts" ] && copy_tree "$ROOT/data/etc/scripts" "$M/data/etc/scripts/"
    [ -f "$ROOT/data/etc/profile" ] && copy_tree "$ROOT/data/etc/profile" "$M/data/etc/"
    # Seed config files only if missing (never overwrite existing settings).
    mkdir -p "$M/data/etc/dropbear" 2>/dev/null
    for f in hostapd.conf udhcpd.conf wpa_supplicant.conf \
             dropbear/authorized_keys.example; do
      if [ -f "$ROOT/data/etc/$f" ] && [ ! -f "$M/data/etc/$f" ]; then
        cp -f "$ROOT/data/etc/$f" "$M/data/etc/$f"
      fi
    done
    # Configs: never clobber the user's real settings, BUT if the card
    # only has the placeholder template (ssid="XXXXXXXXX"), seed a real
    # wpa_supplicant.conf so WiFi-client can be configured.
    if [ -f "$M/data/etc/wpa_supplicant.conf" ] && grep -q 'ssid="XXXXXXXXX"' "$M/data/etc/wpa_supplicant.conf"; then
      cp -f "$ROOT/data/etc/wpa_supplicant.conf" "$M/data/etc/wpa_supplicant.conf"
      echo "    (re-seeded placeholder wpa_supplicant.conf - use the web UI to set your wifi)"
    fi
    chmod +x "$M"/data/etc/scripts/* 2>/dev/null || true
    # verify the network script: without it the camera is unreachable
    if cmp -s "$ROOT/data/etc/scripts/01-network" "$M/data/etc/scripts/01-network"; then
      echo "    01-network verified on card"
    else
      echo "    ERROR: 01-network NOT updated on card!"; sync
    fi
    sync
    unmount_one
    ;;
esac

echo
echo "Done. Put the card back in the camera and open:"
echo "   http://camera-ip/cgi-bin/status   ->  Update"
