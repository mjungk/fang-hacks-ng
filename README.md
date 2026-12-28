# FangHacks NG

Run your XiaoFang camera fully locally: RTSP video, a modern web interface and SSH.

FangHacks NG is based on [samtap/fang-hacks](https://github.com/samtap/fang-hacks). It is a modernized version with more features and improvements.

<p align="center">
  <img src="docs/screenshots/status.jpg" alt="Status page"
       height="300" />
  <img src="docs/screenshots/settings.png" alt="Settings page"
       height="300" />
</p>

## Supported cameras

| Camera | Support |
|---|---|
| Original Xiaomi XiaoFang (SONiX SN98600) | Supported |
| Other SONiX-based IP cameras | May be compatible, not tested |
| Ingenic T20/T20L/T20X-based cameras, including newer XiaoFang revisions and Xiaomi Dafang | **Not supported** |


## Features

- RTSP stream with H.264 video and audio, up to 1080p at 25 fps
- Adjustable resolution, frame rate, bitrate and orientation
- Date and time overlay
- Automatic night vision
- Automatic hotspot if the WiFi is unavailable, so the camera stays reachable
- Time zone and NTP support
- Optional passwords for the web interface and the RTSP stream (stream password only with [option 2](tools/rtsp-server/README.md))

## Installation

You need a microSD card (1 GB or more) and a Linux PC.

> [!WARNING]
> The setup script erases the whole card. FangHacks NG also replaces startup scripts in the camera's
> flash memory, and there is no automatic uninstall. Use it at your own risk.

1. Download the project:

   ```sh
   git clone https://github.com/mjungk/fang-hacks-ng.git
   cd fang-hacks-ng
   ```

2. Add the three video files. They contain proprietary code and are not included. Without them, there is no video stream
   and no live preview. Choose one option:
   - [**Download**](tools/rtsp-server/README.md#option-1-download): quick and easy, but the stream cannot have a password.
   - [**Build**](tools/rtsp-server/README.md#option-2-build): more work, but the stream can have a password.
3. Find the card with `lsblk`, then prepare it (replace `/dev/sdX` with your device):

   ```sh
   sudo ./tools/prepare_sd.sh /dev/sdX
   ```

4. Insert the card into the switched-off camera and power it on.
5. After about 30 seconds, connect to the WiFi `FangHacks-AP` with the password `FangHacks-ChangeMe`.
6. Open <http://192.168.42.1/cgi-bin/status>.
7. On the **Network** page, choose a new hotspot password, enter your WiFi details and save.
8. Find the camera's new address in your router and open `http://<camera-ip>/`.
9. Set passwords for the web interface and, if supported, the stream under **Settings → Security**.
10. Secure SSH, see below.

### SSH

SSH is on by default with the user `root` and the password `ismart12`. This password is publicly known, so do one of these:

- **Change it:** log in with `ssh root@<camera-ip>` and run `passwd`.
- **Turn SSH off if you do not need it:** open **Services → SSH**, turn off **Start with the camera** and select
  **Stop**. You can start it there whenever you need it.

## Usage

| Access | Address |
|---|---|
| Web interface | `http://<camera-ip>/` |
| Video stream | `rtsp://<camera-ip>/unicast` |
| SSH | `ssh root@<camera-ip>` (default password `ismart12`) |

See the [guide](docs/guide.md) for updates, recovery, SSH keys and troubleshooting.

## Building from source

| Part | Source and instructions |
|---|---|
| RTSP server and SONiX libraries | [tools/rtsp-server](tools/rtsp-server/README.md) |
| Live preview (`snx_jpeg`) | [tools/snapshot](tools/snapshot/README.md) |
| Date and time overlay (`snx_osd`) | [tools/osd](tools/osd/README.md) |
| Time zone list | `python3 tools/timezones/gen_zones.py > bootstrap/www/zones.inc` |

You do not need to build the preview or overlay: both programs are included and ready to use. The preview needs the
video files from step 2 of the installation.

## Security

The web interface and the stream have no password until you set one, and neither is encrypted.
Keep the camera on a trusted network and never expose it to the internet. See [SECURITY.md](SECURITY.md).

## License

Based on [fang-hacks](https://github.com/samtap/fang-hacks) by samtap and, like the original, licensed under
[CC BY-SA 3.0](LICENSE). This version contains substantial changes.

Third-party components keep their own licenses, see [THIRD_PARTY.md](THIRD_PARTY.md).
This project is not affiliated with Xiaomi or SONiX.

## AI disclaimer

This project was developed with the help of AI tools (Claude Opus 5.6 and DeepSeek V3.1 Flash).
The code has been reviewed and tested, but errors or issues may still exist. Use this project at your own risk.
