# Third-party components

The [project license](LICENSE) does not cover these components. They keep their own licenses.

| Component | Files | License | Source |
|---|---|---|---|
| BusyBox 1.22.1 | `data/bin/busybox` | [GPL-2.0](licenses/GPL-2.0.txt) | [busybox.net](https://busybox.net/downloads/busybox-1.22.1.tar.bz2) |
| e2fsprogs 1.43.3 | `bootstrap/e2fsck`, `bootstrap/resize2fs` | [GPL-2.0, parts LGPL-2.0, BSD and MIT](licenses/e2fsprogs.txt) | [kernel.org](https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v1.43.3/) |
| Dropbear 2016.74 | `data/sbin/dropbearmulti` | [MIT-style](licenses/dropbear.txt) | [matt.ucc.asn.au](https://matt.ucc.asn.au/dropbear/releases/) |
| OpenSSH SFTP server | `data/sbin/sftp-server` | [BSD-style](licenses/openssh.txt) | [openssh.com](https://www.openssh.com/portable.html) |
| curl 7.56.0-DEV | `data/usr/bin/curl`, `data/usr/lib/libcurl.so*` | [curl license](licenses/curl.txt) | [curl.se](https://curl.se/) |
| uClibc | `data/usr/lib/libutil.so.0` | [LGPL-2.1](licenses/LGPL-2.1.txt) | [uclibc.org](https://www.uclibc.org/) |
| Noto Sans Bold | characters in `data/usr/bin/snx_osd` | [OFL-1.1](licenses/noto-sans.txt) | [notofonts.github.io](https://notofonts.github.io/) |

## Not included

`snx_rtsp_server`, `libsnx_vc.so` and `libsnx_rc.so` contain proprietary SONiX code. This repository neither includes
nor licenses them, see [tools/rtsp-server](tools/rtsp-server/README.md).

The patch `0001-live555-SETUP-reauth.patch` changes [LIVE555](http://www.live555.com/liveMedia/) and is licensed under
the [LGPL-2.1](licenses/LGPL-2.1.txt) like LIVE555 itself.
