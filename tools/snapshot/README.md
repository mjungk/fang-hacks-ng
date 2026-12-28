# snx_jpeg

Takes the pictures for the live preview on the Status page.

**You do not need to build it.** The finished program is included in `data/usr/bin/`. The build steps below are only for
changing it.

For the preview to work:

- The [three video files](../rtsp-server/README.md) must be on the card. Both options should work, downloaded or built.
- The video stream must be running. If it is stopped, the Status page shows no picture.

The stream password does not protect the preview. Use the web password for that.

## How it works

The video encoder offers two paths:

- **M2M path:** sensor to encoder. Only one program can use it, which is the RTSP server.
- **Capture path:** takes pictures from the running M2M stream.

`snx_jpeg` only uses the capture path, so the RTSP server must be running and its stream is not interrupted.
The hardware does the JPEG compression. The file is written under a temporary name and then renamed, so readers
never see an incomplete picture.

## Usage

```sh
snx_jpeg -o /tmp/preview.jpg -W 960 -H 540
```

| Option | Meaning | Default |
|---|---|---|
| `-o <file>` | Output file | `/tmp/preview.jpg` |
| `-W <width>`, `-H <height>` | Picture size | 960 × 540 |
| `-q <quality>` | JPEG quality | 60 |
| `-f <fps>` | Capture rate, not above the stream's rate | 10 |
| `-n <count>` | Pictures to skip first | 1 |
| `-t <seconds>` | Timeout | 5 |
| `-d <device>` | Encoder device | `/dev/video1` |

Exit codes: `0` picture saved, `1` error, `2` timeout.

## Build

First run the [video files build](../rtsp-server/README.md#option-2-build), which also unpacks the SDK. Then, in the
main folder of this project:

```sh
SDK=$PWD/tools/rtsp-server/sdk/build/snx_sdk
LIBS=$SDK/middleware/_install
export PATH=$SDK/toolchain/crosstool-4.5.2/bin:$PATH

arm-linux-gcc -Wall -O2 -I$SDK/app/example/src/video/include -I$SDK/buildscript/include \
    -I$SDK/kernel/linux-2.6.35.12/src/include -I$LIBS -I$LIBS/include/snx_vc -I$LIBS/include/snx_rc \
    -o data/usr/bin/snx_jpeg tools/snapshot/snx_jpeg.c \
    -L$LIBS/lib -lsnx_vc -lsnx_rc -lsnx_isp -Wl,--gc-sections -pthread
arm-linux-strip data/usr/bin/snx_jpeg
```
