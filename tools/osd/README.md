# snx_osd

Draws the date and time into the camera picture. `data/etc/scripts/22-osd` runs it with the settings from
`data/etc/osd.conf`, which the web interface writes.

## How it works

```
sensor -> ISP (/dev/video0) -> H.264 encoder (/dev/video1) -> RTSP
           ^ text is added here, in hardware
```

The text is part of the picture before it is encoded, so it appears in the stream and the preview.
`snx_osd` only writes a short text to `/proc/isp/osd/0` once per second.

## Driver notes

- `txt-transparent` and `bgd-transparent` are opacity values: `0x0` is invisible, `0xff` is solid.
  Nothing is drawn if both are `0x0`.
- A line holds 32 characters. The driver does not check the length, and longer text overwrites kernel memory.
  `snx_osd` shortens the text.
- `template` lists the characters in font order (32 at most). Unknown characters appear as spaces.
- `size` selects the character width: 0 = 8, 1 = 12, 2 = 16 pixels. The height is always 16.
- Each font row holds the text bits, then the outline bits. The lowest bit is the left pixel. A pixel with both
  bits set gets `bgd-color`.
- Colors are `0xRRGGBB`, `gain` scales the characters, and `x` and `y` are even pixel values.
- Never write to `/proc/codec/*/ds_datastamp`: it can crash the kernel.

## Font

`gen_glyphs.py` renders Noto Sans Bold to 32 pixels high characters. Overlay line 0 shows the top halves and
line 1 the bottom halves. Edge pixels use a color between text and outline to look smoother.

| `OSD_SIZE` | Character size |
|---|---|
| 1 | 12 × 32 |
| 2 | 16 × 32 |
| 3 (default) | 24 × 64 |
| 4 | 32 × 64 |

To change the font, run `python3 gen_glyphs.py <font.ttf> > osd_glyphs.h` (needs Pillow) and rebuild.

## Build

The finished program is included in `data/usr/bin/`. To change it, first run the
[video files build](../rtsp-server/README.md#option-2-build), which also unpacks the SDK with the compiler. Then, in the
main folder of this project:

```sh
export PATH=$PWD/tools/rtsp-server/sdk/build/snx_sdk/toolchain/crosstool-4.5.2/bin:$PATH
arm-linux-gcc -Wall -O2 -o data/usr/bin/snx_osd tools/osd/snx_osd.c
arm-linux-strip data/usr/bin/snx_osd
```
