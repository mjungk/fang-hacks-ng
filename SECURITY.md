# Security

## Improvements over fang-hacks

| Area | Original | FangHacks NG |
|---|---|---|
| Web parameters | Passed to `eval`, which allowed remote code execution as root | Names are validated and values are never run as code |
| Network settings | User input inserted into `sed` commands | Validated and written as complete files with mode 600 |
| Web interface | No login | Optional password for every page and the preview |
| RTSP stream | No login | Optional digest authentication, also enforced for `SETUP` requests (needs the [self-built server](tools/rtsp-server/README.md)) |
| Telnet and FTP | On by default | Off by default |
| SSH host key | New key at every start | Generated once and kept |
| Vendor cloud apps | Run at startup by default | Blocked by default |

## Recommended setup

1. Set a web password and an RTSP password under **Settings → Security**.
2. Change the publicly known root password (`ismart12`) over SSH with `passwd`, or turn SSH off on the **Services** page.
3. Change the default hotspot password on the **Network** page.
4. Keep the camera on a trusted network or a separate VLAN, and do not forward its ports.

## Known limitations

- **No encryption:** the web interface and the video stream are sent in plain text.
- **Simple web login:** the login cookie is an unsalted hash of the password, and attempts are not limited.
  Without a web password, other websites could send requests to the camera through your browser.
- **Preview:** the RTSP password does not cover the preview in the web interface. Set both passwords.
- **Old software:** the vendor kernel, the Boa web server and the included BusyBox, Dropbear and curl versions
  no longer receive security fixes.
- **Physical access:** the camera runs the scripts on the SD card, and the card stores passwords in plain text.
