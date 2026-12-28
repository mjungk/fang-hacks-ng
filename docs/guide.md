# Guide

## How it works

The SD card has two partitions:

| Partition | Format | Content |
|---|---|---|
| 1 | vfat | `snx_autorun.sh` and `bootstrap/` (startup scripts, web interface) |
| 2 | ext2 | `data/` (programs, services, settings) |

`snx_autorun.sh` controls the startup: it mounts the card, sets up the network and starts the web interface.
Then `fang_hacks.sh` starts the services in `data/etc/scripts/`.

## Services

Start, stop and autostart are on the **Services** page.

| Service | Port | Default |
|---|---|---|
| RTSP stream | 554 | On |
| Night vision | - | On |
| Time sync (NTP) | - | On |
| SSH, SCP, SFTP | 22 | On |
| Telnet | 2323 | Off (unencrypted) |
| FTP | 21 | Off (unencrypted) |

## Settings files

The web interface stores settings on the data partition in `data/etc/`:

| File | Content |
|---|---|
| `wpa_supplicant.conf`, `hostapd.conf` | WiFi and hotspot details |
| `network.conf` | Waiting time before the hotspot starts |
| `services.conf` | Autostart choices |
| `video.conf`, `osd.conf`, `time.conf` | Video, overlay and time settings |
| `rtsp.auth` | RTSP user name and password |

The network mode, web password, cloud blocker and startup switch are in `/etc/fang_hacks.cfg` on the camera.

## SSH keys

```sh
ssh-keygen -t ecdsa -f ~/.ssh/id_fangcam
cat ~/.ssh/id_fangcam.pub | ssh root@<camera-ip> \
  'cat >> /media/mmcblk0p2/data/etc/dropbear/authorized_keys'
```

Restart the camera, then log in with `ssh -i ~/.ssh/id_fangcam root@<camera-ip>`. Use an ECDSA key: the included
SSH server does not support Ed25519, and current SSH clients reject its older RSA signatures.
A key does not turn off password login, so also change the root password with `passwd`.

## Updating

```sh
git pull
sudo ./tools/update_sd.sh /dev/sdX
```

Your settings on the data partition are kept.

Then start the camera and select **Settings → Maintenance → Update**. This resets `/etc/fang_hacks.cfg`:
check the network mode and set the web password again before you restart.

## Rescue mode

Rescue mode makes a wrongly configured camera reachable again. It resets the camera to access point mode,
blocks the cloud apps, removes the web password and reinstalls the startup scripts.

To use it, copy `fang_hacks_rescue.cfg.tmpl` to `fang_hacks_rescue.cfg` in the `bootstrap` folder on the first
partition and start the camera. It runs once and then turns itself off by renaming the file to
`fang_hacks_rescue.cfg.done`. A new card uses it for the first start. If a file could not be installed, it stays on
and tries again at the next start.

## Using a larger SD card

After copying a card image to a larger card, select **Settings → Maintenance → Expand** and restart the
camera. If it fails, search for `resize:` in `boot.log` on the card.

## Returning to the vendor apps

In **Settings → General**, turn off both **Run FangHacks at startup** and **Block manufacturer cloud apps**.
Restart, then remove the card. The replaced startup scripts stay on the camera.
There is no stock firmware image to restore, and recovering a camera that no longer starts needs a serial console.

## Troubleshooting

| Problem | Solution |
|---|---|
| No hotspot after 30 seconds | Read `boot.log` on the first partition of the card. If it is missing, prepare the card again. |
| Hotspot returns after every restart | Rescue mode could not turn itself off. Search for `rescue` in `boot.log`, or delete `bootstrap/fang_hacks_rescue.cfg` on the card. |
| Camera does not join the WiFi | Check the name and password. The hotspot starts after the waiting time (90 seconds by default). |
| No password option for the stream | The original RTSP server is installed. [Build the patched one](../tools/rtsp-server/README.md#option-2-build). |
| No preview or stream | Check that the RTSP service is running and read `/tmp/rtsp-server.log`. If it stays down, unplug the camera for 10 seconds. |
| Stream stutters | Lower the bitrate or frame rate under **Settings → Video**. |
| Wrong date (1970) | The camera has no clock battery. Enable NTP or select **Set clock from this device**. |
| Forgotten web password | Use [rescue mode](#rescue-mode), or clear `WEB_PASSWORD` in `/etc/fang_hacks.cfg` over SSH. |
