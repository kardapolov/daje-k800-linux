# 在 DAJE K800 上运行 Ubuntu

[English](README.md) · [Русский](README.ru.md) · [简体中文](README.zh-CN.md)

本项目为 DAJE K800（Y57A）提供原生 ARM64 Ubuntu 桌面。Android 11 的动态系统更新（DSU）使用平板原有的内核和厂商驱动启动 Ubuntu。软件包和用户主目录保存在内置 eMMC 上的同一个 16 GiB 可写 ext4 卷中。

移植工作在一台固件版本为 `K800_V01_25092818` 的 K800 上完成。已验证电池供电冷启动、Android 与 Ubuntu 启动选择、1024×600 触摸屏、Wi-Fi、Oklick 845M 蓝牙低功耗键盘及 A4Tech FB10C 鼠标。首次公开发布提供构建源码。本次全新构建尚待在实机上安装验证。

上一版桌面从源码构建的镜像已通过 ext4 和 AVB 校验。在电脑上模拟运行其 ARM64 桌面时，Xfce 面板正常显示，通过桌面菜单项成功打开了 Galculator 和 Aisleriot（Klondike）窗口，Midnight Commander 报告的版本为 4.8.30。

## 在电脑上构建

使用 x86-64 Ubuntu 22.04 或 WSL2，需要 Linux 文件系统上的临时目录、root 权限、网络和 binfmt 支持。在仓库根目录执行以下命令。再次构建前，请先移走 `out/` 中的旧文件。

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

脚本验证 Ubuntu 签名和软件包归档的 SHA-256，安装[软件包列表](packages.list)中的软件，编译启动程序，检查 ext4 文件系统并验证 Android Verified Boot 签名。产物为 `out/k800-ubuntu.img.gz` 和校验和文件。初次启动使用英文，在 **Language & Time** 中可以切换到简体中文或俄语并选择时区。预装应用包括 Galculator 计算器、Midnight Commander（`mc`）以及 Aisleriot 纸牌游戏（`sol`）。

默认关闭 USB SSH。构建个人专用镜像时可以运行 `sudo bash build.sh --ssh-public-key /path/to/owner.pub`，传入自己的 Ed25519 公钥。`tablet` 账户具有免密码 sudo 权限，请将这种镜像留作个人使用。Windows 上的 `Connect-K800.ps1 -IdentityFile PATH` 会通过平板的 USB 报告核对主机密钥。通过 USB 连接时，可以安装 Pillow、pyserial、Tk 并运行 `python screen/viewer.py` 查看屏幕。

## 从 Android 安装

在连接平板的 Windows 电脑上使用 Android platform-tools。要求 K800 **已经解锁**，并在 A 槽运行上述版本的原厂 Android。替换 DSU 前，先备份数据，确认可以独立恢复到 Android。给平板充电并保持 USB 连接。第一条命令只检查所选设备及可用空间。运行第二条命令时，将 `YOUR_ADB_SERIAL` 替换为 `adb devices` 显示的序列号。

```powershell
.\Install-K800Dsu.ps1
.\Install-K800Dsu.ps1 -Serial YOUR_ADB_SERIAL -Install
```

基础系统需要 2592 MiB，可写卷需要 16 GiB，另外还要预留存放压缩文件的空间。如果已有停用的 DSU，替换时必须指定 `-ReplaceDsu` 并手动输入含平板序列号的确认文字。替换会清除原 Ubuntu 系统和主目录。若平板弹出安装提示，请在设备上确认。首次启动使用 Android 的 DSU 通知。DSU 安装程序保留原有启动分区。

首次启动会识别 `userdata_gsi` 并检查容量。只有在完整读取新卷且确认每个字节均为零后，才会创建 ext4 文件系统。如果新分配的 16 GiB 卷含有无法识别的非零数据，桌面可能在内存中启动。保存文件前请先检查根文件系统。其他文件系统签名或标识不符会阻止从持久卷启动。

```sh
uname -m
findmnt -T / -o SOURCE,FSTYPE,OPTIONS
df -h /
dpkg-query -W galculator mc aisleriot
```

应看到 `aarch64`、可读写的 ext4 根文件系统以及约 16 GiB 的总容量。若根文件系统为 overlay，当前会话只在内存中运行。在持久化 Ubuntu 中运行 `k800-android` 可返回 Android。在 Android 中删除 DSU 会清除 Ubuntu 数据。

## 使用桌面

点按时钟旁的扬声器图标。上方滑块调节扬声器音量，下方滑块调节麦克风输入音量。两个滑块各有一个静音开关。打开 **平板电脑设置 → 声音 → 麦克风音量** 即可查看输入电平。

将平板竖起，向左或向右转动 90 度。桌面根据 `mir3da` 加速度计的读数在 1024×600 和 600×1024 之间切换，触摸坐标和屏幕键盘的位置也会随之调整。平放平板时会保持原有方向。

首次使用持久化主目录启动时，**Tablet Setup** 会以英语打开。可选择显示语言、连接 Wi-Fi、配对蓝牙键盘或鼠标，以及设置时区。每一步均可跳过，完成后可在 **设置 → 平板电脑设置** 中重新打开。向导语言立即切换，桌面语言在下次登录时生效。

在应用程序菜单中打开 **Wi-Fi**，选择网络并输入密码。首次联网后运行 `sudo apt update`。打开**屏幕键盘**即可触摸输入。开机时会显示桌面面板，终端可按需打开。

在 **平板电脑设置 → 键盘和鼠标** 中配对 BLE 键盘或鼠标。已配对的设备连接后，桌面会自动识别。也可以在终端运行 `sudo bluetoothctl`，依次输入 `power on`、`agent on`、`default-agent` 和 `scan on`。将设备名称旁的地址代入 `pair ADDRESS`、`trust ADDRESS` 和 `connect ADDRESS`。按提示完成配对，然后执行 `scan off` 和 `quit`。

## 可选的开机菜单

首次测试可以使用 DSU 通知。构建开机菜单需要将**自己设备的原厂** `boot_a.img` 放入 `inputs/originals/`，并准备 Windows Python、安装了 `liblz4-1` 的 WSL2 Ubuntu-22.04 和 Windows Android NDK 28.2.13676358。打包工具会核对原厂镜像的 SHA-256。请指定目标平板的序列号，生成的菜单仅用于该设备。

```powershell
python boot-menu/build-gsi-selector.py YOUR_ADB_SERIAL
wsl -d Ubuntu-22.04 -- python3 boot-menu/pack-gsi-selector.py --prefer-selector
```

上述命令在电脑上构建并重新检查候选镜像。测试平板显示 **Volume + Ubuntu / Volume − Android**，超时后启动 Ubuntu。安装菜单会修改启动分区，需要事先验证硬件恢复方式并保存原厂备份。DSU 安装程序仅负责安装 Ubuntu。

## 许可证

项目原创代码采用 [MIT](LICENSE) 许可证。AOSP avbtool 保留其 MIT 声明。位于 `dsu/probe4/` 的帧缓冲区文字显示程序和 U-Boot 字体采用 [GPL-2.0-or-later](dsu/probe4/COPYING)。Ubuntu 软件包以及可选菜单依赖的上游 AOSP 组件均遵循各自的许可证。

[Ubuntu Base](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/) · [Android DSU](https://source.android.com/docs/core/ota/dynamic-system-updates) · [AOSP libgsi](https://android.googlesource.com/platform/system/gsid/+/refs/tags/android-11.0.0_r48/)
