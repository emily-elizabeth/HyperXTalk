---
group: advanced
---
# Compiling for Raspberry Pi (Linux arm64)

These instructions cover building HyperXTalk natively on a **Raspberry Pi 500**
(or any 64-bit Pi) running **Raspberry Pi OS (64-bit), based on Debian 13
"Trixie"**. They supplement the general [Compiling for Linux](build-linux.md)
guide.

## 1. Prepare the Pi

1. Flash **Raspberry Pi OS (64-bit)** (the Trixie-based release) with
   Raspberry Pi Imager. Enabling SSH in Imager's OS customisation settings lets
   you drive the build headless from another machine.
2. If possible, build on a USB 3 SSD rather than the SD card — it is much
   faster and spares the card.
3. Bring the system up to date:

        sudo apt update && sudo apt full-upgrade -y
        sudo reboot

## 2. Install dependencies

The package list in `build-linux.md` uses Ubuntu names. On Debian Trixie, use:

    sudo apt install -y build-essential automake autoconf libtool cmake nasm \
      meson ninja-build gawk git curl flex bison python3 pkg-config zip \
      libx11-dev libxext-dev libxrender-dev libxft-dev libxinerama-dev libxv-dev \
      libxcursor-dev libfreetype-dev libpopt-dev liblcms2-dev \
      libgtk2.0-dev libgtk-3-dev libpango1.0-dev libgdk-pixbuf-2.0-dev \
      libcups2-dev libidn2-dev vlc libvlc-dev vlc-plugin-video-output \
      libpq5 libpq-dev default-mysql-client default-libmysqlclient-dev \
      openjdk-25-jdk

Differences from the Ubuntu list:

| Ubuntu package       | Debian Trixie equivalent        |
|----------------------|---------------------------------|
| `mysql-client`       | `default-mysql-client` (MariaDB) |
| `libmysqlclient-dev` | `default-libmysqlclient-dev`     |
| `openjdk-26-jdk`     | `openjdk-25-jdk` (or `openjdk-21-jdk`; 21 is the minimum) |

## 3. Get the source

    git clone https://github.com/emily-elizabeth/HyperXTalk.git
    cd HyperXTalk

## 4. Build the prebuilt libraries

`prebuilt/fetch-libraries.sh` has no downloadable Linux arm64 prebuilts, so
they are built locally. On Linux only **openssl**, **curl** and **icu** are
built this way; the other third-party libraries are compiled from
`thirdparty/` by gyp during the main build.

    cd prebuilt
    ./build-libraries.sh linux arm64
    cd ..

The libraries are built in order: openssl → curl → icu. ICU is by far the
slowest step (expect 20–40 minutes on a Pi 500, longer from an SD card).

When it finishes, check the output:

    ls prebuilt/lib/linux/arm64/

You should see `libcustomssl.a`, `libcustomcrypto.a`, the curl library, and the
ICU libraries (`libicui18n.a`, `libicuio.a`, `libicutu.a`, `libicuuc.a`,
`libicudata.a`).

## 5. Configure

Generate the gyp makefiles in `build-linux-arm64/`:

    make config-linux-arm64

This must be run before compiling (and again after pulling changes to any
`.gyp` file). If it reports an error, fix that before going further — a
failed or partial configure leaves a makefile without the `default` target,
and the compile step then fails with
`No rule to make target 'default'`.

## 6. Compile

    make compile-linux-arm64 BUILDTYPE=Release -j4

(`make all-linux-arm64 BUILDTYPE=Release` runs the configure and compile steps
together.)

Notes:

* Use the explicit `-arm64` target. The suffix-less targets (`make config-linux`,
  `make compile-linux`) rely on arch detection in `Makefile.common`, which does
  not yet recognise `aarch64`.
* Prefer this make target over running gyp and the generated makefiles by hand:
  it creates the `out/*/packaged_extensions` directories the gyp makefiles
  expect.
* The Pi 500 has 4 cores and 8 GB of RAM. If the final link is killed for
  running out of memory, drop to `-j2` or add swap.
* "Required documentation not found" messages for some widgets are expected and
  do not fail the build.

Build products are placed in `linux-arm64-bin/`:

* `HyperXTalk` — the development IDE engine
* `standalone-community`
* `server-community`

To build a single target, use the gyp-generated makefile directly, e.g.:

    make -C build-linux-arm64/hyperxtalk development

## 7. Documentation

    make build-docs-api

## 8. Packaging (optional)

`packaging/linux/build-deb.sh` produces a `.deb` that uses the system WebKit and
VLC. By default it packages `build-linux-arm64/hyperxtalk/out/Release`, installs
to `/opt/hyperxtalk`, and adds a `/usr/bin/hyperxtalk` launcher. Built on
Trixie, it installs on Trixie-based Raspberry Pi OS and Debian 13 (not
Bookworm).

1. Install the packaging tools, and VLC's plugins:

       sudo apt install -y dpkg-dev rsync patchelf vlc-plugin-base vlc-plugin-video-output

   The package carries a self-contained copy of VLC and FFmpeg for the
   standalones the IDE builds, so they start and play video on systems without
   VLC. `packaging/linux/stage-vlc.sh` copies it from the Pi into
   `Runtime/Linux/arm64/vlc`, and stops with an error if `patchelf` or the
   plugins are missing.

2. For speech recognition, fetch libvosk and its model (once; they stay in
   `prebuilt/`, which git ignores):

       ./packaging/linux/fetch-vosk.sh

   It downloads libvosk 0.3.45 and the small English model
   (`vosk-model-small-en-us-0.15`) and checks both against pinned SHA-256
   hashes. Without them the package is built without speech recognition;
   `REQUIRE_VOSK=1` before `build-deb.sh` makes that an error instead, as CI
   does.

3. Build the package:

       ./packaging/linux/build-deb.sh

   It's written to `build-linux-arm64/hyperxtalk/out/`. Install it with:

       sudo apt install ./build-linux-arm64/hyperxtalk/out/hyperxtalk_*_arm64.deb

## Troubleshooting

* **`No rule to make target 'default'`** — the build directory hasn't been
  configured (or configuring failed). Run `make config-linux-arm64` and check
  its output for errors.
* **`Unrecognised platform: 'linux-arm64'`** — your checkout predates Linux
  arm64 support; pull the latest `main`.
* **Linker killed / out of memory** — reduce parallel jobs (`-j2`) or increase
  swap.
* **32-bit Raspberry Pi OS** is not supported; use the 64-bit image.
