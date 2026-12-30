# Archinstall

Полностью автоматическая установка Arch Linux с установочного ISO (UEFI и Legacy BIOS, ext4, GRUB, NetworkManager). Скрипт не задаёт вопросов и сам размечает, форматирует и настраивает систему.

> **ВНИМАНИЕ!** Скрипт полностью стирает целевой диск без запроса подтверждения.
> Запускайте только с установочного ISO Arch Linux и на всякий случай указывайте
> нужный диск через `DISK=...`. Не запускайте скрипт на уже установленной системе.

## Использование

Загрузитесь с ISO Arch Linux, подключитесь к интернету (например, `iwctl` для Wi-Fi) и выполните:

```bash
lsblk                     # посмотрите, какие диски есть в системе
chmod +x archinstall.sh
./archinstall.sh          # если диск один — он выберется автоматически
```

Если дисков несколько или нужен конкретный (в том числе съёмный), укажите его явно:

```bash
DISK=/dev/sda ./archinstall.sh          # SATA/SCSI
DISK=/dev/sdb ./archinstall.sh          # второй SATA/SCSI
DISK=/dev/nvme0n1 ./archinstall.sh      # NVMe
DISK=/dev/vda ./archinstall.sh          # виртуальный диск (QEMU/VirtIO)
DISK=/dev/mmcblk0 ./archinstall.sh      # eMMC/SD-карта
```

Имена разделов определяются автоматически по типу диска:

- `/dev/sda` → `/dev/sda1`, `/dev/sda2`;
- `/dev/sdb` → `/dev/sdb1`, `/dev/sdb2`;
- `/dev/nvme0n1` → `/dev/nvme0n1p1`, `/dev/nvme0n1p2`;
- `/dev/mmcblk0` → `/dev/mmcblk0p1`, `/dev/mmcblk0p2`.

После завершения система перезагрузится сама.

## Настройки

Все параметры задаются переменными окружения при запуске (значения по умолчанию — в начале `archinstall.sh`):

| Переменная | По умолчанию | Описание |
|---|---|---|
| `DISK` | автоопределение | Целевой диск (будет стёрт целиком). Если не задан и подходящий диск один — выбирается он; если дисков несколько — скрипт остановится и попросит указать `DISK` |
| `TARGET_HOSTNAME` | `arch` | Имя компьютера |
| `USERNAME` | `arch` | Основной пользователь (входит в группу `wheel`, есть `sudo`) |
| `USER_PASSWORD` | `arch` | Пароль пользователя |
| `ROOT_PASSWORD` | `archlinux` | Пароль root |
| `TIMEZONE` | `Europe/Moscow` | Часовой пояс |
| `LOCALE` | `ru_RU.UTF-8` | Локаль системы |
| `KEYMAP` | `ru` | Раскладка консоли |
| `FONT` | `cyr-sun16` | Шрифт консоли |
| `REBOOT` | `1` | `1` — перезагрузиться в конце, `0` — не перезагружать |
| `ALLOW_MOUNTED` | `0` | `1` — разрешить установку на диск со смонтированными разделами |
| `EFI_SIZE` | `1GiB` | Размер EFI-раздела (для UEFI/GPT) |

Пример с собственными данными:

```bash
DISK=/dev/nvme0n1 TARGET_HOSTNAME=myarch USER_PASSWORD='Secret123' ROOT_PASSWORD='RootSecret123' ./archinstall.sh
```

Если `DISK` не задан и в системе один подходящий диск (например, `/dev/nvme0n1`), скрипт сам его выберет и создаст разделы `/dev/nvme0n1p1` и `/dev/nvme0n1p2`.

## Что делает скрипт

1. Проверяет права root, диск, режим загрузки (UEFI/BIOS), отсутствие смонтированных разделов и наличие интернета. Если `DISK` не указан — находит единственный подходящий целый диск (не съёмный, не read-only, не live-носитель и без смонтированных разделов); при нескольких дисках просит указать `DISK` явно.
2. Самостоятельно устанавливает недостающие утилиты в live-окружение (`dosfstools`, `util-linux`, `arch-install-scripts`).
3. Стирает таблицу разделов и создаёт новую (поддерживаются любые имена дисков: `/dev/sdX`, `/dev/nvmeXnY`, `/dev/mmcblkX`, `/dev/vdX` и т.д., а разделы находятся через `lsblk`, поэтому корректно работают и `/dev/sda1`, и `/dev/nvme0n1p1`):
   - UEFI: GPT, EFI-раздел 1 GiB (FAT32) + корневой раздел ext4;
   - BIOS: MBR, один корневой раздел ext4 с флагом bootable.
4. Монтирует разделы и устанавливает базовую систему через `pacstrap`: `base`, `base-devel`, `linux-zen` (+ headers), `linux-firmware`, `intel-ucode`, `amd-ucode`, `networkmanager`, `grub`, `efibootmgr`, `sudo`, `nano`, `git`, `curl` и др.
5. Генерирует `/etc/fstab` по UUID.
6. В chroot настраивает часовой пояс, локали, консоль, hostname, `/etc/hosts`, пересобирает initramfs, задаёт пароли root и пользователя, настраивает `sudo`, устанавливает GRUB (UEFI или BIOS) и включает `NetworkManager`, `systemd-timesyncd`, `fstrim.timer`.
7. Размонтирует систему и перезагружается.

Лог установки сохраняется в `/var/log/archinstall.log` в live-окружении.
