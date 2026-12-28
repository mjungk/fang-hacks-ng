# Add the video files

The camera needs three files for video. They contain proprietary SONiX code, so this repository cannot include them.
You add them once, before you prepare the SD card. `prepare_sd.sh` does not start without them.

## What works with which files?

| | Without the files | Option 1: Download | Option 2: Build |
|---|---|---|---|
| Web interface, WiFi, SSH, night vision | Yes | Yes | Yes |
| Video stream (RTSP) | No | Yes | Yes |
| Live preview on the Status page | No | Yes | Yes |
| Password for the web interface and preview | Yes (no preview) | Yes | Yes |
| **Password for the video stream** | No | **No** | **Yes** |
| Effort | - | Two copy-and-paste steps | Large download, then two or three commands |

**Which one should I choose?** Start with option 1. You only need option 2 if you want a password for the video stream.
You can switch later: replace the files and [update the card](../../docs/guide.md#updating).

**Do I have to build the preview?** No. The preview program `snx_jpeg` is already included. It takes a picture from the
running video stream, so it works as soon as the three files are there and the stream is running.

> [!NOTE]
> Neither option comes with a license from SONiX. Check whether you may use the files where you live, and do not
> publish them. Git ignores them, so you cannot commit them by accident.

## Option 1: Download

This gets the three files from the original fang-hacks repository. Open a terminal in the `fang-hacks-ng` folder.

First set the address of the original repository, in the form `https://github.com/<user>/<repository>`:

```sh
export ORIGINAL_REPO=<address>
```

Then paste the whole block:

```sh
(
set -e
URL="${ORIGINAL_REPO:?is not set, see the step above}"
URL="${URL%/}/raw/0d2913f11b6bcf471f97e7bb29e6d4b5777c1dbf"
curl -fL -o data/usr/bin/snx_rtsp_server "$URL/usr/bin/snx_rtsp_server"
curl -fL -o data/usr/lib/libsnx_rc.so "$URL/usr/lib/libsnx_rc.so"
curl -fL -o data/usr/lib/libsnx_vc.so "$URL/test/libsnx_vc.so"
chmod 755 data/usr/bin/snx_rtsp_server

sha256sum -c <<'SUMS'
ae2a8084abeb40751a491ed65a5fb8248e1e6e4987d3b0b55636a429262b6673  data/usr/bin/snx_rtsp_server
e1be232c913eb691d41dc5871dfef5e56154b87e3adf26ea732f3a3909d9960e  data/usr/lib/libsnx_vc.so
9e890feb3d9bf1b24dcdf7182ee44b3655921c50e15b290ac3fddb2d26785b24  data/usr/lib/libsnx_rc.so
SUMS
)
```

The last three lines must end with `OK`. Then continue with the [installation](../../README.md#installation).

Anyone in your network can watch the stream, because this server has no password option.

## Option 2: Build

A script builds the same three files from the SONiX development kit (SDK) and adds password support.

### Step 1: Download the SDK

You need exactly this version: **`SN986_1.50_037a_20151022_1049`** (323 MB). With any other version, the server crashes
on the camera.

Create the folder `tools/rtsp-server/sdk/` and move the downloaded file into it. The file name does not matter:

```sh
mkdir -p tools/rtsp-server/sdk
mv ~/Downloads/<sdk-file> tools/rtsp-server/sdk/
```

### Step 2: Run the build

Choose **one** of these and run it in the `fang-hacks-ng` folder.

**Docker** (any Linux PC with an Intel or AMD processor, installs nothing else on your system):

```sh
docker build -t fang-hacks-build tools/rtsp-server
docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/project" fang-hacks-build
```

**Arch Linux** (enable the `multilib` repository first):

```sh
sudo pacman -S --needed base-devel lib32-glibc lib32-gcc-libs lib32-zlib
./tools/rtsp-server/build.sh
```

**Debian or Ubuntu:**

```sh
sudo apt install gcc libc6-dev make patch libc6-i386 lib32stdc++6 lib32z1
./tools/rtsp-server/build.sh
```

The script takes the two libraries from the SDK, builds the server with password support and copies all three files to
`data/`. This takes less than a minute and needs about 1.6 GB of disk space. It is finished when you see
`Done. The three video files are in data/.` If it stops with an error, your existing files are not changed.

Now continue with the [installation](../../README.md#installation). You set the password later in the web interface under
**Settings → Security**.

### If something goes wrong

| Message | Solution |
|---|---|
| `no valid SDK file` | The file is not in `tools/rtsp-server/sdk/`, is incomplete or is another version. |
| `'...' is not installed` | Install the packages from step 2, or use Docker. |
| `the SDK compiler does not start` | Install the 32-bit libraries from step 2, or use Docker. |
| `differs from the tested version` | The result is not identical to the tested files. Try Docker. |
| `permission denied` with Docker | Run the `docker` commands with a user in the `docker` group. |

## What the patches change

| Patch | Changes | Purpose |
|---|---|---|
| `0001-live555-SETUP-reauth.patch` | LIVE555 2014.07.04 (LGPL-2.1) | Checks the password at every step of opening the stream, not only the first |
| `0002-project-main-auth.patch` | `main.cpp` | Reads the user name and password from a file (`-A <authfile>`) |

The web interface writes this file to `data/etc/rtsp.auth`. If a password is set but the server has no password support,
the stream does not start, so it is never open by accident.
