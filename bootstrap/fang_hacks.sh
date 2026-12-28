#!/bin/sh
# =====================================================================
# fang_hacks.sh - main entry point, run from rc.local / Apply button.
# =====================================================================
# shellcheck disable=SC1091
. /etc/fang_hacks.cfg

HACKS_HOME="${HACKS_HOME:-/media/mmcblk0p2/data}"
LOG=/tmp/hacks.log

logmsg()
{
  echo "$(date) - $0: $*" >> "$LOG"
  # Always leave an on-card marker so even a failed boot is diagnosable
  for _m in /media/mmcblk0p1 /media/mmcblk1p1; do
    [ -d "$_m" ] && echo "$(date) - $0: $*" >> "$_m/hacks.log" 2>/dev/null
  done
}

# rotate the log so /tmp (tiny RAM disk) never fills up
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 65536 ]; then
  tail -c 32768 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
  logmsg "Rotated logfile"
fi

mkdir -p /tmp/www/cgi-bin

logmsg "Executing script (enabled: $HACKS_ENABLED, cloud: $DISABLE_CLOUD, network: $NETWORK_MODE)"

# ------------------------------------------------------------------
# RESCUE: a fang_hacks_rescue.cfg on the vfat partition overrides
# /etc/fang_hacks.cfg so that a wrong config on the flash cannot make
# the camera unreachable. snx_autorun.sh switches it off afterwards.
# ------------------------------------------------------------------
for _p in /media/mmcblk0p1/bootstrap/fang_hacks_rescue.cfg \
          /media/mmcblk1p1/bootstrap/fang_hacks_rescue.cfg
do
  if [ -f "$_p" ]; then
    logmsg "Applying rescue configuration ($_p)"
    cp -f "$_p" /etc/fang_hacks.cfg
    break
  fi
done
unset _p
# shellcheck disable=SC1091
. /etc/fang_hacks.cfg

# ------------------------------------------------------------------
# Mount the card partitions (either mmcblk0 or mmcblk1).  We must not
# depend on the (possibly stale) /etc/hotplug/sdcard - mount p1 + p2
# here so the autorun/web files are always reachable at boot.
# ------------------------------------------------------------------
P1DIR=""; P2DIR=""
for bus in mmcblk0 mmcblk1; do
  if [ -e "/dev/${bus}p1" ]; then
    mkdir -p "/media/${bus}p1"
    if [ ! -e "/media/${bus}p1/SNX_VFAT_MARK" ]; then
      mount "/dev/${bus}p1" "/media/${bus}p1" 2>/dev/null || true
      mount -t vfat -o rw "/dev/${bus}p1" "/media/${bus}p1" 2>/dev/null || true
    fi
    if [ -d "/media/${bus}p1/bootstrap" ]; then P1DIR="/media/${bus}p1"; break; fi
  fi
done
for bus in mmcblk0 mmcblk1; do
  if [ -e "/dev/${bus}p2" ]; then
    mkdir -p "/media/${bus}p2"
    mount "/dev/${bus}p2" "/media/${bus}p2" 2>/dev/null || true
    if [ -d "/media/${bus}p2/data" ]; then P2DIR="/media/${bus}p2"; break; fi
  fi
done
if [ -n "$P1DIR" ]; then
  logmsg "vfat partition at $P1DIR"
else
  logmsg "WARNING: no vfat bootstrap partition found"
fi
if [ -n "$P2DIR" ]; then
  HACKS_HOME="$P2DIR/data"
  logmsg "data partition at $HACKS_HOME"
  # PATH/LD_LIBRARY_PATH for the card's busybox/dropbear/RTSP tools
  [ -f "$HACKS_HOME/etc/profile" ] && . "$HACKS_HOME/etc/profile" >/dev/null 2>&1
else
  logmsg "WARNING: no data partition found (services unavailable)"
fi

# ------------------------------------------------------------------
# Wait for vendor cloud apps (only relevant when cloud is left on).
# We mostly boot fully-local now, so this block is skipped quickly.
# ------------------------------------------------------------------
if [ "$DISABLE_CLOUD" -eq 0 ]; then
  logmsg "Waiting for cloud app..."
  OS_MAJOR="$(cat /etc/os-release 2>/dev/null | cut -d'=' -f2 | cut -d'.' -f1 | head -n1)"
  CLOUD_PID=""
  i=0
  while [ "$i" -lt 30 ]; do
    case "$OS_MAJOR" in
      3) CLOUD_PID="$(pidof iCamera)" ;;
      *) CLOUD_PID="$(pidof iSC3S)" ;;
    esac
    if [ -n "$CLOUD_PID" ]; then break; fi
    i=$((i+1)); sleep 1
  done
  [ -n "$CLOUD_PID" ] && logmsg "Cloud app running (pid $CLOUD_PID)"
fi

# ------------------------------------------------------------------
# ONE orchestrator: snx_autorun.sh owns network + web UI.  The hotplug
# normally triggers it when the card mounts; if that didn't happen (or a
# stale flash hotplug is broken), run it from here as a guaranteed
# fallback.  Network and web server must not be started here as
# well, two owners would keep restarting each other's processes.
# ------------------------------------------------------------------
AUTORUN_ACTIVE=0
[ -e /tmp/www/.autorun_active ] && AUTORUN_ACTIVE=1

if [ "$AUTORUN_ACTIVE" != 1 ]; then
  # The hotplug may not have fired (stale /etc/hotplug/sdcard on flash),
  # so run the autorun directly from the p1 we just mounted above.
  sleep 1
  for p in "$P1DIR/snx_autorun.sh"; do
    if [ -n "$P1DIR" ] && [ -f "$p" ]; then
      logmsg "running autorun fallback ($p)"
      case "$P1DIR" in
        /media/mmcblk0p1) export MDEV=mmcblk0p1 ;;
        /media/mmcblk1p1) export MDEV=mmcblk1p1 ;;
      esac
      sh "$p" >> "$LOG" 2>&1
      AUTORUN_ACTIVE=1
      break
    fi
  done
fi

# ------------------------------------------------------------------
# Run the boot scripts (services) from the data partition.
# 01-network brings up wifi client / AP - it is idempotent and will
# skip if the autorun already brought up a working network.
# ------------------------------------------------------------------
if [ -d "$HACKS_HOME/etc/scripts" ]; then
  logmsg "Running startup scripts"
  if command -v run-parts >/dev/null 2>&1; then
    run-parts "$HACKS_HOME/etc/scripts"
  else
    for s in "$HACKS_HOME"/etc/scripts/[0-9]*; do
      [ -x "$s" ] || continue
      logmsg "Running $s"
      "$s"
    done
  fi
fi

# ------------------------------------------------------------------
# Network + web server are owned by snx_autorun.sh (we ran it above if
# needed).  Never duplicate boa/network here.
# ------------------------------------------------------------------
if [ "$AUTORUN_ACTIVE" = 1 ]; then
  logmsg "network & web server handled by snx_autorun.sh"
else
  logmsg "WARNING: autorun not available (no card?) - no web UI this boot"
fi

# ------------------------------------------------------------------
# Link the CGI scripts from the vfat partition into the webserver dir.
# (Force re-link every boot - /tmp/www is a tmpfs, so previous links
# vanish on reboot and a lingering boa may serve stale state.)
# Works whether the card mounted as mmcblk0 or mmcblk1.
# ------------------------------------------------------------------
CGI_FILES=""
for _p in /media/mmcblk0p1/bootstrap/www /media/mmcblk1p1/bootstrap/www; do
  if [ -d "$_p" ]; then CGI_FILES="$_p"; break; fi
done
if [ -n "$CGI_FILES" ]; then
  for i in "$CGI_FILES"/*; do
    [ -e "$i" ] || continue
    base="$(basename "$i")"
    ln -sf "$i" "/tmp/www/cgi-bin/$base"
    logmsg "Linked $base"
  done
  # landing page for http://ip/ -> status page
  if [ -f "$CGI_FILES/index.html" ]; then
    cp -f "$CGI_FILES/index.html" /tmp/www/index.html
  fi
else
  logmsg "CGI scripts not found in $CGI_FILES"
fi

# stop early when the user disabled the hacks in the webif
if [ "${HACKS_ENABLED:-1}" -ne 1 ]; then
  logmsg "Hacks disabled by config - early stop"
  exit 0
fi
if [ ! -d "$HACKS_HOME" ] || [ ! -f "$HACKS_HOME/etc/profile" ]; then
  logmsg "FAILED: data partition not mounted/valid"
  exit 1
fi

# ------------------------------------------------------------------
# Seed default network configs from vfat only on first boot.  Once the
# user edits them (web interface or directly on the data partition),
# those files on vfat are left alone - we must not clobber settings.
# ------------------------------------------------------------------
if [ ! -f "$HACKS_HOME/etc/wpa_supplicant.conf" ] && [ -f "/media/mmcblk0p1/bootstrap/wpa_supplicant.conf.tmpl" ]; then
  cp -f "/media/mmcblk0p1/bootstrap/wpa_supplicant.conf.tmpl" "$HACKS_HOME/etc/wpa_supplicant.conf"
  logmsg "Seeded wpa_supplicant.conf"
fi
if [ ! -f "$HACKS_HOME/etc/hostapd.conf" ] && [ -f "/media/mmcblk0p1/bootstrap/hostapd.conf.tmpl" ]; then
  cp -f "/media/mmcblk0p1/bootstrap/hostapd.conf.tmpl" "$HACKS_HOME/etc/hostapd.conf"
  logmsg "Seeded hostapd.conf"
fi
if [ ! -f "$HACKS_HOME/etc/udhcpd.conf" ] && [ -f "/media/mmcblk0p1/bootstrap/udhcpd.conf.tmpl" ]; then
  cp -f "/media/mmcblk0p1/bootstrap/udhcpd.conf.tmpl" "$HACKS_HOME/etc/udhcpd.conf"
  logmsg "Seeded udhcpd.conf"
fi

logmsg "Finished"
