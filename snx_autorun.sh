#!/bin/sh
# =====================================================================
# snx_autorun.sh - the one robust boot orchestrator.
#
# Runs whenever the card is mounted (hotplug), and as a guaranteed
# fallback from fang_hacks.sh at every boot.  With the card inserted
# BEFORE power on this happens early in boot, so a fresh card just works:
#   rescue cfg -> mount data -> free port 80 -> network (AP fallback)
#   -> link web UI -> start/verify Boa -> keep everything alive.
#
# It VERIFIES its own work and repairs it in a keep-alive loop, so a
# outdated script on the flash or a vendor app cannot take down the web
# UI or the network.
# =====================================================================

LOG=/tmp/hacks.log
log() { echo "$(date) - snx_autorun.sh: $*" >> "$LOG"; }

# if MDEV wasn't provided (e.g. run directly for debugging), find the
# card's vfat partition ourselves
if [ -z "$MDEV" ] || [ ! -d "/media/$MDEV" ]; then
  for m in mmcblk0p1 mmcblk1p1; do
    if [ -d "/media/$m" ] || [ -e "/dev/$m" ]; then
      MDEV=$m
      break
    fi
  done
fi
[ -z "$MDEV" ] && exit 0

# device bus derived from $MDEV: "mmcblk1p1" -> mmcblk1
MMC="${MDEV%%p*}"                 # mmcblk0 / mmcblk1
DATA_DEV="/dev/${MMC}p2"
DATA_MP="/media/${MMC}p2"
MNT1="/media/$MDEV"               # where the vfat partition is mounted

# ------------------------------------------------------------------
# find_p2_data: locate the data partition (p2) wherever it is mounted.
# The VENDOR firmware frequently auto-mounts the sd-card p2 somewhere
# else, so mounting it again fails with "Device or resource busy" and
# /media/mmcblk0p2/data is invisible.  Accept any of these:
#  * /media/mmcblk0p2  or  /media/mmcblk1p2
#  * anywhere /proc/mounts says mmcblk*p2 is mounted
# Sets HACKS_HOME (=mountpoint/data).
# ------------------------------------------------------------------
find_p2_data()
{
  # 1. already at the conventional place?
  for mp in /media/mmcblk0p2 /media/mmcblk1p2; do
    if [ -d "$mp/data/etc/scripts" ]; then HACKS_HOME="$mp/data"; return 0; fi
  done
  # 2. search the running mount table
  while read -r _p1 _p2 _typ _rest; do
    case "$_p1" in
      /dev/mmcblk*p2)
        if [ -d "$_p2/data/etc/scripts" ]; then HACKS_HOME="$_p2/data"; return 0; fi
        ;;
    esac
  done < /proc/mounts 2>/dev/null
  # 3. fall back to the conventional path (will be empty if not mounted)
  HACKS_HOME="$DATA_MP/data"
  return 1
}

# ------------------------------------------------------------------
# data_present: is the data partition usable at HACKS_HOME?
# ------------------------------------------------------------------
data_present()
{
  [ -n "$HACKS_HOME" ] && [ -d "$HACKS_HOME/etc/scripts" ]
}

find_p2_data

# -- eager marker: proof that the autorun started at all -----------------
eager_log() {
  echo "$(date) - snx_autorun.sh: $*" >> "$LOG"
  echo "$(date) - snx_autorun.sh: $*" >> "$MNT1/autorun.log" 2>/dev/null || true
}
eager_log "autorun started (MDEV=$MDEV MMC=$MMC)"

mkdir -p /tmp/www/cgi-bin
# marker so fang_hacks.sh / 01-network know the autorun owns network+web
touch /tmp/www/.autorun_active

link_cgi()
{
  for i in "$1"/*; do
    [ -e "$i" ] || continue
    base=$(basename "$i")
    ln -sf "$i" "/tmp/www/cgi-bin/$base"
  done
  log "linked cgi-bin from $1"
}

link_index()
{
  if [ -f "$MNT1/bootstrap/www/index.html" ]; then
    cp -f "$MNT1/bootstrap/www/index.html" /tmp/www/index.html
  else
    printf '<meta http-equiv="refresh" content="0; url=/cgi-bin/status">' > /tmp/www/index.html
  fi
}

# ---- Boa management ----------------------------------------------------
# The vendor firmware can start its OWN boa (vendor docroot -> 404 for
# /cgi-bin/status).  We always kill every boa and start ours from /tmp.
#
# IMPORTANT: use the VENDOR boa.conf (/usr/boa -> /tmp) unchanged.  Boa
# 0.94 exits immediately when it meets a config keyword it does not
# know, so writing our own config here is NOT safe.
ensure_boa()
{
  killall boa 2>/dev/null
  sleep 1
  cp /usr/boa/* /tmp 2>/dev/null
  /tmp/boa >/dev/null 2>&1 &
  sleep 2
  if pidof boa >/dev/null 2>&1; then
    log "boa running (pid $(pidof boa))"
    return 0
  fi
  log "boa did NOT stay up - killing vendors + retrying"
  stop_vendor_stack
  killall boa 2>/dev/null
  sleep 1
  cp /usr/boa/* /tmp 2>/dev/null
  /tmp/boa >/dev/null 2>&1 &
  sleep 2
  if pidof boa >/dev/null 2>&1; then
    log "boa running after retry (pid $(pidof boa))"
    return 0
  fi
  log "boa still not staying up"
  return 1
}

# ---- vendor app / port-80 cleanup --------------------------------------
stop_vendor_stack()
{
  for app in test_UP iCamera iSC3S miio_client; do
    pid=$(pidof "$app" 2>/dev/null)
    if [ -n "$pid" ]; then
      log "stopping vendor $app ($pid)"
      kill "$pid" 2>/dev/null
      sleep 1
      pidof "$app" >/dev/null 2>&1 && kill -9 "$pid" 2>/dev/null
    fi
  done
}

# ---- inline AP fallback ------------------------------------------------
# Brings up the hotspot directly from the config files, so a missing or
# stale (unparseable) 01-network can NEVER strand the camera.
ap_fallback()
{
  AP_CFG="$HACKS_HOME/etc/hostapd.conf"
  DHCP_CFG="$HACKS_HOME/etc/udhcpd.conf"
  [ -f "$AP_CFG" ] || { log "ap_fallback: $AP_CFG missing"; return 1; }
  [ -f "$DHCP_CFG" ] || { log "ap_fallback: $DHCP_CFG missing"; return 1; }
  [ -n "$hostapd_bin" ] || return 1

  ap_addr=$(sed -n 's/^opt[[:space:]]*router[[:space:]]*//p' "$DHCP_CFG" | head -n1)
  case "$ap_addr" in
    *.*.*.*) ;;
    *) ap_addr=192.168.42.1 ;;
  esac

  log "ap_fallback: setting $ap_addr on wlan0"
  killall wpa_supplicant 2>/dev/null
  killall udhcpc 2>/dev/null
  killall hostapd 2>/dev/null
  sleep 1
  pidof hostapd >/dev/null 2>&1 && killall -9 hostapd 2>/dev/null
  rm -rf /var/run/hostapd /var/run/wpa_supplicant 2>/dev/null
  rm -f /var/run/hostapd.pid /var/run/wpa_supplicant.pid 2>/dev/null
  ifconfig wlan0 "$ap_addr" netmask 255.255.255.0 up 2>>"$LOG"

  "$hostapd_bin" -B -P /var/run/hostapd.pid "$AP_CFG" >>"$LOG" 2>&1
  sleep 2
  ip2="$(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')"
  if [ -n "$ip2" ] && pidof hostapd >/dev/null 2>&1; then
    log "ap_fallback: AP is up at $ip2"
    # DHCP for clients
    ( udhcpd "$DHCP_CFG" >>"$LOG" 2>&1 || udhcpd -f "$DHCP_CFG" >>"$LOG" 2>&1 ) &
    return 0
  fi
  log "ap_fallback: AP still not up (hostapd error above)"
  return 1
}

# ---- web UI self-check -------------------------------------------------
webui_ok()
{
  # returns 0 only when our status page is really being served
  [ -e /tmp/www/cgi-bin/status ] || { log "ui-broken: /tmp/www/cgi-bin/status missing"; return 1; }
  if pidof boa >/dev/null 2>&1; then :; else log "ui-broken: boa not running"; return 1; fi
  # best-effort HTTP check (curl exists on the data partition)
  if [ -x "$HACKS_HOME/usr/bin/curl" ] || command -v curl >/dev/null 2>&1; then
    curl -s -o /tmp/ui.check "http://127.0.0.1/cgi-bin/status" 2>/dev/null
    if [ -s /tmp/ui.check ] && grep -q "Fang Hacks" /tmp/ui.check 2>/dev/null; then
      return 0
    fi
    log "ui-broken: curl returned $(head -c 60 /tmp/ui.check 2>/dev/null)"
    return 1
  fi
  # no curl: fall back to file + process check only
  return 0
}

# ---- pending "Expand partition" (web UI) --------------------------------
# The web UI's do_expandfs only rewrites the partition table and leaves
# /etc/.resize_runonce.  The actual filesystem growth must happen at boot,
# BEFORE the data partition is mounted (a live ext2 cannot be resized).
# Grows p2 with the e2fsck/resize2fs binaries that live on the vfat p1.
maybe_resize_p2()
{
  [ -f /etc/.resize_runonce ] || return 0
  eager_log "resize: /etc/.resize_runonce found - growing data partition"

  # locate the data partition on either mmc bus
  RES_D="$DATA_DEV"
  [ -e "$RES_D" ] || {
    for _d in /dev/mmcblk0p2 /dev/mmcblk1p2; do
      [ -e "$_d" ] && RES_D="$_d" && break
    done
  }
  [ -e "$RES_D" ] || { eager_log "resize: no data partition device found - aborting (marker kept)"; return 1; }

  # the vendor firmware may already have p2 mounted; unmount it first
  # (resize2fs refuses to grow a mounted filesystem - if we cannot
  # unmount, abort and keep the marker for the next boot)
  while read -r _dev _mp _fstyp _rest; do
    case "$_dev" in
      /dev/mmcblk*p2)
        eager_log "resize: unmounting $_mp"
        if umount "$_mp" >/dev/null 2>&1; then
          eager_log "resize: unmounted $_mp"
        else
          eager_log "resize: WARNING could not unmount $_mp (busy?)"
        fi
        ;;
    esac
  done < /proc/mounts 2>/dev/null
  if grep -q "^$RES_D " /proc/mounts 2>/dev/null; then
    eager_log "resize: $RES_D is still mounted - aborting (marker kept)"
    return 1
  fi

  # the ext2 tools live on the vfat bootstrap partition
  if [ ! -x "$MNT1/bootstrap/resize2fs" ] || [ ! -x "$MNT1/bootstrap/e2fsck" ]; then
    eager_log "resize: resize2fs/e2fsck missing on p1 ($MNT1/bootstrap) - aborting (marker kept)"
    return 1
  fi

  eager_log "resize: e2fsck -f -y $RES_D"
  "$MNT1/bootstrap/e2fsck" -f -y "$RES_D" >> "$LOG" 2>&1
  eager_log "resize: resize2fs $RES_D"
  if "$MNT1/bootstrap/resize2fs" "$RES_D" >> "$LOG" 2>&1; then
    RESIZED=1
    rm -f /etc/.resize_runonce
    eager_log "resize: filesystem grown to the full card - marker cleared"
  else
    eager_log "resize: resize2fs FAILED (see $LOG) - marker kept for retry"
  fi
}

# =====================================================================
# 1. rescue config: forces AP + cloud off and installs the flash files.
# Applied once: it is switched off (renamed) when every file was installed
# correctly, otherwise it stays active for the next boot.
# =====================================================================
# compares text files without cmp, which the vendor firmware may lack
same_file() { [ -s "$1" ] && [ "$(cat "$1")" = "$(cat "$2" 2>/dev/null)" ]; }

RESCUE="$MNT1/bootstrap/fang_hacks_rescue.cfg"
if [ -f "$RESCUE" ]; then
  rescue_ok=1
  cp -f "$RESCUE" /etc/fang_hacks.cfg
  same_file "$RESCUE" /etc/fang_hacks.cfg || rescue_ok=0
  eager_log "applied rescue configuration (AP + cloud off)"
  for pair in "bootstrap/fang_hacks.sh:/etc/fang_hacks.sh" \
              "bootstrap/rcS:/etc/init.d/rcS" \
              "bootstrap/rc.local:/etc/init.d/rc.local" \
              "bootstrap/sdcard:/etc/hotplug/sdcard"; do
    src="$MNT1/${pair%%:*}"; tgt="${pair##*:}"
    if cp -f "$src" "$tgt" 2>/dev/null && chmod 755 "$tgt" 2>/dev/null && same_file "$src" "$tgt"; then
      eager_log "installed $tgt"
    else
      eager_log "ERROR: could not install $tgt"
      rescue_ok=0
    fi
  done
  sync
  if [ "$rescue_ok" = 1 ] && mv -f "$RESCUE" "$RESCUE.done" 2>/dev/null; then
    sync
    eager_log "rescue configuration done - switched off"
  else
    eager_log "WARNING: rescue configuration stays active for the next boot"
  fi
fi

[ -f /etc/fang_hacks.cfg ] && . /etc/fang_hacks.cfg
DISABLE_CLOUD="${DISABLE_CLOUD:-1}"
RESIZED=0

# =====================================================================
# 1.5 pending resize? The web UI's "Expand partition" only rewrites the
# partition table; grow the filesystem now, before p2 is mounted.
# =====================================================================
maybe_resize_p2

# =====================================================================
# 2. locate + mount the data partition (p2).
# The vendor firmware often mounts it already (hence "Device or resource
# busy") at some other path - resolve the real mountpoint first.
# =====================================================================
if ! data_present; then
  mkdir -p "$DATA_MP" 2>/dev/null
  mount "$DATA_DEV" "$DATA_MP" >> "$LOG" 2>&1
  find_p2_data
fi
if data_present; then
  log "data partition ok at $HACKS_HOME"
  if [ "$RESIZED" = 1 ]; then
    # the web UI checks the conventional path; stamp both bus names so
    # the hardcoded status page always sees the marker
    for _dmp in /media/mmcblk0p2/data /media/mmcblk1p2/data; do
      [ -d "$_dmp" ] && touch "$_dmp/.resize" 2>/dev/null
    done
    log "resize: stamped .resize (web UI will show 'expanded')"
  fi
  # shellcheck disable=SC1091
  . "$HACKS_HOME/etc/profile" >/dev/null 2>&1
else
  # last try: wait for the vendor/late hotplug then re-resolve
  i=0
  while [ $i -lt 6 ]; do
    sleep 2
    find_p2_data
    data_present && break
    i=$((i+1))
  done
  if data_present; then
    log "data partition ok (late) at $HACKS_HOME"
    # shellcheck disable=SC1091
    . "$HACKS_HOME/etc/profile" >/dev/null 2>&1
  else
    log "WARNING: data partition not found ($DATA_DEV) - services unavailable"
  fi
fi

# =====================================================================
# 3. free port 80 + bring up the network:
#    - if wlan0 already has an IP, keep that network
#    - otherwise start the AP hotspot (fresh card, or wifi lost)
# =====================================================================
stop_vendor_stack
netscript="$HACKS_HOME/etc/scripts/01-network"

# wifi driver may still be initializing; give it a moment
w=0
while [ $w -lt 10 ]; do
  ifconfig wlan0 >/dev/null 2>&1 && break
  w=$((w+1)); sleep 1
done

have_ip=""
ifconfig wlan0 2>/dev/null | grep -q "inet addr" && have_ip=1

hostapd_bin=""
for p in /usr/sbin/hostapd /usr/bin/hostapd /sbin/hostapd /bin/hostapd \
         "$HACKS_HOME/usr/sbin/hostapd" "$HACKS_HOME/usr/bin/hostapd" "$HACKS_HOME/sbin/hostapd"
do
  [ -x "$p" ] && hostapd_bin="$p" && break
done

# client mode with saved credentials? use them; else AP hotspot
NETWORK_MODE="${NETWORK_MODE:-2}"
saved_ssid=""
if [ -f "$HACKS_HOME/etc/wpa_supplicant.conf" ]; then
  saved_ssid="$(sed -n 's/^[[:space:]]*ssid="\([^"]*\)".*/\1/p' "$HACKS_HOME/etc/wpa_supplicant.conf" 2>/dev/null | head -n1)"
fi

if [ "$have_ip" = 1 ]; then
  log "wlan0 has an address - keeping existing network"
elif [ "$NETWORK_MODE" = 1 ] && [ -n "$saved_ssid" ] && [ "$saved_ssid" != "XXXXXXXXX" ] && [ -x "$netscript" ]; then
  # Saved WiFi-Client settings exist: let 01-network join (it will fall
  # back to AP internally if the join fails, so the camera stays reachable)
  log "using saved WiFi Client '$saved_ssid'"
  "$netscript" start >> "$LOG" 2>&1
  ip2="$(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')"
  [ -n "$ip2" ] && log "network up: $ip2" || log "client join failed - AP fallback should apply"
elif [ -x "$netscript" ] && [ -n "$hostapd_bin" ]; then
  log "no IP - starting AP hotspot (hostapd: $hostapd_bin) via 01-network"
  if "$netscript" force_ap >> "$LOG" 2>&1; then
    ip2="$(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')"
    if [ -n "$ip2" ] && pidof hostapd >/dev/null 2>&1; then
      log "AP is up: http://$ip2"
    else
      log "01-network claimed AP but hostapd/IP not ok - trying inline fallback"
      ap_fallback
    fi
  else
    log "01-network failed to bring up AP - trying inline fallback"
    ap_fallback
  fi
elif [ -n "$hostapd_bin" ]; then
  # 01-network missing/broken - build the AP directly from the configs
  log "no network script - starting AP inline (hostapd: $hostapd_bin)"
  ap_fallback
else
  log "no network possible - web UI only over vendor network"
fi

# =====================================================================
# 4. link the web UI and start/verify Boa
# =====================================================================
link_cgi "$MNT1/bootstrap/www"
link_index
if ensure_boa; then
  log "web UI: http://192.168.42.1/cgi-bin/status"
else
  log "WARNING: boa did not start"
fi

# =====================================================================
# 5. keep-alive: repair network + web UI for ~40 min
# =====================================================================
(
  i=0
  while [ "$i" -lt 240 ]; do
    sleep 10
    i=$((i+1))
    # 5a. network still up? if wlan0 lost its IP (or hostapd died in AP
    # mode) -> repair.  Never interfere while a network switch/restart
    # is in progress (01-network holds /tmp/network.lock), and reload the
    # current mode because the web UI may have switched AP <-> client.
    if [ -d /tmp/network.lock ]; then
      ip=""
      need_net=0
    else
      mode="$(sed -n 's/^NETWORK_MODE=//p' /etc/fang_hacks.cfg 2>/dev/null | head -n1)"
      mode="${mode:-${NETWORK_MODE:-2}}"
      ip="$(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')"
      need_net=0
      if [ -z "$ip" ]; then
        need_net=1
      elif [ "$mode" = 2 ] && ! pidof hostapd >/dev/null 2>&1; then
        log "keep-alive: hostapd is not running - reasserting AP"
        need_net=1
      fi
    fi
    if [ "$need_net" = 1 ] && [ -n "$hostapd_bin" ]; then
      if [ -x "$netscript" ]; then
        if [ "${mode:-2}" = 1 ]; then
          # Client mode: retry the saved WiFi; 01-network falls back to
          # the AP itself if it still cannot associate/get an IP.
          log "keep-alive: wlan0 lost network - retrying WiFi client"
          "$netscript" start >> "$LOG" 2>&1 || ap_fallback >> "$LOG" 2>&1
        else
          log "keep-alive: wlan0 lost network - reasserting AP"
          "$netscript" force_ap >> "$LOG" 2>&1 || ap_fallback >> "$LOG" 2>&1
        fi
      else
        log "keep-alive: wlan0 lost network - inline AP fallback"
        ap_fallback >> "$LOG" 2>&1
      fi
    fi
    # 5b. vendor stack fighting for port 80 / re-starting?
    stop_vendor_stack
    # 5c. web UI actually serving? if not, repair it
    if ! webui_ok; then
      log "keep-alive: web UI unhealthy - repairing"
      link_cgi "$MNT1/bootstrap/www"
      link_index
      ensure_boa >/dev/null 2>&1
    fi
  done
) &

# =====================================================================
# 6. persist the log to both partitions for diagnostics
# =====================================================================
persist_log()
{
  if [ -d "$HACKS_HOME" ]; then
    mkdir -p "$HACKS_HOME/logs" 2>/dev/null
    cp "$LOG" "$HACKS_HOME/logs/boot.log" 2>/dev/null
  fi
  cp "$LOG" "$MNT1/boot.log" 2>/dev/null
  # mirror to the other mmc bus in case the mount differs
  if [ "${MNT1#/media/mmcblk0p1}" != "$MNT1" ] && [ -d /media/mmcblk1p1 ]; then
    cp "$LOG" /media/mmcblk1p1/boot.log 2>/dev/null
  elif [ "${MNT1#/media/mmcblk1p1}" != "$MNT1" ] && [ -d /media/mmcblk0p1 ]; then
    cp "$LOG" /media/mmcblk0p1/boot.log 2>/dev/null
  fi
  log "boot log saved"
}
persist_log
log "done"
exit 0
