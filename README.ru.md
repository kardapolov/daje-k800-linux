# Ubuntu на DAJE K800

[English](README.md) · [Русский](README.ru.md) · [简体中文](README.zh-CN.md)

Нативная Ubuntu ARM64 для планшета DAJE K800 (Y57A). Механизм Dynamic System Updates (DSU) в Android 11 запускает Ubuntu со штатным ядром и драйверами планшета. Пакеты и домашний каталог находятся на внутренней eMMC в общем записываемом томе ext4 на 16 ГиБ.

Порт проверялся на одном K800 со сборкой `K800_V01_25092818`. На этом экземпляре работали холодный старт от батареи, выбор Android или Ubuntu, сенсорный экран 1024×600, Wi-Fi, BLE-клавиатура Oklick 845M и мышь A4Tech FB10C. В первом публичном выпуске доступны исходники сборки. Установку новой чистой сборки на планшет ещё предстоит проверить.

Чистый образ прошёл проверку ext4 и AVB. В сеансе ARM64 под эмуляцией на ПК появилась панель Xfce. Запуск через файлы меню открыл окна Galculator и Aisleriot (Klondike), а Midnight Commander вывел версию 4.8.30.

## Сборка на ПК

Понадобятся Ubuntu 22.04 x86-64 или WSL2, временный каталог на файловой системе Linux, права root, сеть и поддержка binfmt. Выполняйте команды из корня репозитория. Перед повторной сборкой перенесите содержимое `out/` в другой каталог.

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

Сценарий проверяет подпись Ubuntu и SHA-256 архива, устанавливает [пакеты](packages.list), компилирует программы запуска, проверяет ext4 и подпись Android Verified Boot. Результат — `out/k800-ubuntu.img.gz` и файл с контрольными суммами. По умолчанию интерфейс английский. В **Language & Time** можно выбрать русский или упрощённый китайский и задать часовой пояс. В сборку входят калькулятор Galculator, Midnight Commander (`mc`) и пасьянсы Aisleriot (`sol`).

SSH через USB по умолчанию выключен. Для личного образа укажите свой открытый ключ Ed25519 командой `sudo bash build.sh --ssh-public-key /путь/к/owner.pub`. Учётная запись `tablet` получает права sudo без пароля. Такой образ предназначен для владельца ключа. В Windows команда `Connect-K800.ps1 -IdentityFile ПУТЬ` сверяет ключ сервера с отчётом планшета по USB. Для просмотра экрана на подключённом ПК доступны `python screen/viewer.py` и зависимости Pillow, pyserial и Tk.

## Установка из Android

Подключите планшет к Windows-ПК с Android platform-tools. Нужен **уже разблокированный** K800 со штатным Android указанной сборки в слоте A. Перед заменой DSU сохраните данные и проверьте независимый способ возврата в Android. Зарядите планшет и оставьте USB подключённым. Первая команда только проверяет выбранное устройство и свободное место. Во второй замените `YOUR_ADB_SERIAL` на номер из `adb devices`.

```powershell
.\Install-K800Dsu.ps1
.\Install-K800Dsu.ps1 -Serial YOUR_ADB_SERIAL -Install
```

Под основу требуется 2592 МиБ, под рабочий том — 16 ГиБ, ещё потребуется место для сжатого файла. Если уже установлена выключенная DSU, для её замены нужны ключ `-ReplaceDsu` и ручной ввод подтверждения с номером планшета. Замена удаляет прежнюю Ubuntu вместе с домашним каталогом. При появлении запроса подтвердите установку на планшете. Для первого запуска используйте уведомление DSU в Android. Загрузочные разделы при установке DSU сохраняются.

При первом старте код находит `userdata_gsi` и сверяет размер. Создание ext4 разрешается после чтения всего пустого тома и проверки, что каждый байт равен нулю. Если на новом томе 16 ГиБ есть ненулевые данные неизвестного формата, рабочий стол может запуститься в RAM. Проверьте корень перед сохранением файлов. Посторонняя файловая система или несовпадение идентификаторов останавливает запуск с постоянного тома.

```sh
uname -m
findmnt -T / -o SOURCE,FSTYPE,OPTIONS
df -h /
dpkg-query -W galculator mc aisleriot
```

Ожидаемый результат — `aarch64`, корень ext4 с флагом `rw` и объём около 16 ГиБ. Корень на overlay означает временный сеанс. Для возврата из постоянной Ubuntu в Android выполните `k800-android`. Удаление DSU через Android стирает данные Ubuntu.

## Работа с планшетом

В меню приложений откройте **Wi-Fi**, выберите сеть и введите пароль. После первого подключения выполните `sudo apt update`. Для сенсорного ввода откройте **Экранную клавиатуру**. При старте появляется панель рабочего стола, терминал открывается по запросу.

Для BLE-клавиатуры или мыши выполните на планшете `sudo bluetoothctl`. Введите `power on`, `agent on`, `default-agent` и `scan on`. Рядом с именем устройства появится его адрес. Подставьте его вместо ADDRESS в команды `pair ADDRESS`, `trust ADDRESS` и `connect ADDRESS`. Выполните запрос сопряжения, если он появится, затем `scan off` и `quit`. Для передачи событий в X11 сохраните адрес в `/var/lib/k800/keyboard-address` или `/var/lib/k800/mouse-address`. Создайте каталог командой `sudo mkdir -p /var/lib/k800` и выполните `printf '%s\n' ADDRESS | sudo tee /var/lib/k800/keyboard-address`, подставив адрес клавиатуры. Для мыши укажите имя файла `mouse-address`. Ввод подключится при следующем запуске Ubuntu.

## Дополнительное меню при включении

Для первого испытания достаточно уведомления DSU. Для сборки меню нужны **собственная** штатная копия `boot_a.img` в `inputs/originals/`, Python в Windows, WSL2 Ubuntu-22.04 с `liblz4-1` и Windows Android NDK 28.2.13676358. Упаковщик сверяет SHA-256 штатного образа. Серийный номер привязывает собранное меню к выбранному планшету.

```powershell
python boot-menu/build-gsi-selector.py YOUR_ADB_SERIAL
wsl -d Ubuntu-22.04 -- python3 boot-menu/pack-gsi-selector.py --prefer-selector
```

Эти команды собирают и проверяют образ на ПК. На исходном экземпляре меню показывало **Volume + Ubuntu / Volume − Android**. По тайм-ауту загружалась Ubuntu. Установка меню меняет загрузочный раздел и требует заранее проверенного аппаратного восстановления и штатной копии. Установщик DSU выполняет только установку Ubuntu.

## Лицензии

Собственный код проекта доступен под [MIT](LICENSE). Утилита avbtool сохраняет уведомление MIT от AOSP. Программа вывода текста на экран и шрифт U-Boot в `dsu/probe4/` распространяются под [GPL-2.0-or-later](dsu/probe4/COPYING). Для пакетов Ubuntu и компонентов AOSP, используемых при сборке меню, действуют их собственные лицензии.

[Ubuntu Base](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/) · [Android DSU](https://source.android.com/docs/core/ota/dynamic-system-updates) · [AOSP libgsi](https://android.googlesource.com/platform/system/gsid/+/refs/tags/android-11.0.0_r48/)
