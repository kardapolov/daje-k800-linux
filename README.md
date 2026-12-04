# Ubuntu on the DAJE K800

[English](README.md) · [Русский](README.ru.md) · [简体中文](README.zh-CN.md)

A native ARM64 Ubuntu desktop for the DAJE K800 (Y57A). Android 11 Dynamic System Updates (DSU) starts Ubuntu with the tablet’s existing kernel and vendor drivers. Ubuntu packages and the home directory share a writable 16 GiB ext4 volume on eMMC.

The port has run on one K800 with build `K800_V01_25092818`. Cold boot from battery, Android/Ubuntu selection, the 1024×600 touchscreen, Wi-Fi, the Oklick 845M BLE keyboard and the A4Tech FB10C mouse were tested on that tablet. This first public version contains the build sources. Installation of this clean build on hardware is still pending.

A clean build of the earlier desktop passed ext4 and AVB verification. In its emulated ARM64 desktop session on a PC, the Xfce panel appeared, the Galculator and Aisleriot desktop entries opened visible windows, and Midnight Commander reported version 4.8.30.

## Build on a PC

Use an x86-64 Ubuntu 22.04 host or WSL2 with a Linux filesystem for temporary files, root access, working network and binfmt support. Run from the repository root. Start a new build with an empty `out/` directory.

```bash
sudo apt-get install gcc-aarch64-linux-gnu libc6-dev-arm64-cross qemu-user-static \
  e2fsprogs dosfstools mtools openssl openssh-client gpgv ubuntu-keyring \
  libglib2.0-bin util-linux python3 curl ca-certificates
mkdir -p ubuntu-base
url=https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release
for f in SHA256SUMS SHA256SUMS.gpg ubuntu-base-24.04.5-base-arm64.tar.gz; do
  curl -fL --retry 2 "$url/$f" -o "ubuntu-base/$f" || exit 1
done
sudo bash build.sh
```

The builder checks Ubuntu’s signature and archive checksum, installs the [package list](packages.list), compiles the startup programs, checks ext4 and verifies the Android Verified Boot footer. The output is `out/k800-ubuntu.img.gz` and its SHA-256 manifest. The tablet starts in English. Open **Language & Time** for Russian or Simplified Chinese and a time zone. The package list includes Galculator, Midnight Commander (`mc`) and Aisleriot (`sol`).

USB SSH is off by default. For a personal build, run `sudo bash build.sh --ssh-public-key /path/to/owner.pub` with your own Ed25519 public key. The account `tablet` has passwordless sudo. Keep that image for the owner. On Windows, `Connect-K800.ps1 -IdentityFile PATH` checks the current SSH host key against the tablet’s USB report. The USB screen viewer (`python screen/viewer.py`, with Pillow, pyserial and Tk installed) can read the display when physically connected.

## Install from Android

Use Android platform-tools on the connected Windows PC. This procedure requires an **already unlocked** K800 running the matching stock Android build on slot A. Back up your data and verify an independent return to Android before replacing a DSU. Keep the tablet connected and charged. The first command only inspects the selected device and free space. In the second, replace `YOUR_ADB_SERIAL` with the serial shown by `adb devices`.

```powershell
.\Install-K800Dsu.ps1
.\Install-K800Dsu.ps1 -Serial YOUR_ADB_SERIAL -Install
```

The installer requests 2592 MiB for the base and 16 GiB for writable data, plus staging space for the compressed file. An existing disabled DSU requires the additional switch `-ReplaceDsu` and a typed confirmation naming the tablet. Replacement erases the previous Ubuntu system and home. Approve the Android DSU prompt if shown. Use the Android DSU notification for the first boot. The installer leaves boot partitions alone.

On first boot the startup code identifies `userdata_gsi` and checks its size. It initializes a new filesystem only after reading an entirely zero-filled volume. If a new 16 GiB mapping contains unrecognized nonzero data, the desktop can start in RAM. Check storage before saving files. Other filesystem signatures or mismatched identities stop persistent startup.

```sh
uname -m
findmnt -T / -o SOURCE,FSTYPE,OPTIONS
df -h /
dpkg-query -W galculator mc aisleriot
```

Expect `aarch64`, ext4 mounted read/write and roughly 16 GiB total on the persistent system. A root on overlay means this session is temporary. To return to Android from a persistent Ubuntu session run `k800-android`. In Android, discarding the DSU deletes its Ubuntu data.

## Using the desktop

Tap the speaker icon next to the clock. The upper slider controls speaker volume and the lower slider controls microphone input level. Each has a mute switch. Open **Tablet Setup → Sound → Microphone level** to see the input meter.

Hold the tablet upright and turn it a quarter turn. The `mir3da` accelerometer controls desktop orientation. The desktop switches between 1024×600 and 600×1024, and the touch coordinates and on-screen keyboard follow the orientation. Laying the tablet flat keeps the last orientation.

On the first boot with a persistent home directory, **Tablet Setup** opens in English. Choose a language, join Wi-Fi, pair a Bluetooth keyboard or mouse, and set the time zone. You can skip any step and reopen **Settings → Tablet Setup** at any time. The wizard changes language immediately. The desktop uses the new language at the next sign-in.

Open **Wi-Fi** from the applications menu, select a network and enter its password. Run `sudo apt update` after the first connection. Open **On-Screen Keyboard** for touch input. The first boot starts the panel without opening a terminal.

Pair a BLE keyboard or mouse in **Tablet Setup → Keyboard & mouse**. Once a paired device connects, the desktop picks it up automatically. To pair from a terminal, run `sudo bluetoothctl`, then `power on`, `agent on`, `default-agent` and `scan on`. Use the address shown next to the device name for `pair ADDRESS`, `trust ADDRESS` and `connect ADDRESS`. Follow the pairing prompt, then enter `scan off` and `quit`.

## Optional early boot menu

The stock DSU notification is sufficient for a first test. The separate boot-menu build requires **your own** stock `boot_a.img` in `inputs/originals/`, Windows Python, WSL2 Ubuntu-22.04 with `liblz4-1` and Windows Android NDK 28.2.13676358. The packer checks the stock SHA-256 against the supported build. Supply your tablet’s serial to scope the selector to that device.

```powershell
python boot-menu/build-gsi-selector.py YOUR_ADB_SERIAL
wsl -d Ubuntu-22.04 -- python3 boot-menu/pack-gsi-selector.py --prefer-selector
```

This only builds and reopens a local candidate. The original tablet showed **Volume + Ubuntu / Volume − Android** and booted Ubuntu on timeout. Installing a candidate changes the boot partition and requires a separately verified hardware recovery path and stock backup. The DSU installer does not install this menu.

## Licensing

Original project code is [MIT](LICENSE). AOSP avbtool retains its MIT notice. The framebuffer reporter and U-Boot font in `dsu/probe4/` are [GPL-2.0-or-later](dsu/probe4/COPYING). Ubuntu packages and the upstream AOSP components used by the optional menu carry their respective licenses.

[Ubuntu Base](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/) · [Android DSU](https://source.android.com/docs/core/ota/dynamic-system-updates) · [AOSP libgsi](https://android.googlesource.com/platform/system/gsid/+/refs/tags/android-11.0.0_r48/)
