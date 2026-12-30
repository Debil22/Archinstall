# Archinstall

Полностью автоматическая установка Arch Linux с установочного ISO (UEFI и Legacy BIOS, ext4, GRUB, NetworkManager). Скрипт не задаёт вопросов и сам размечает, форматирует и настраивает систему.

> **ВНИМАНИЕ!** Скрипт полностью стирает целевой диск без запроса подтверждения.
> По умолчанию это `/dev/sda`. Запускайте только с установочного ISO Arch Linux
> и обязательно указывайте нужный диск через `DISK=...`.
> Не запускайте скрипт на уже установленной системе.

## Использование

Загрузитесь с ISO Arch Linux, подключитесь к интернету (например, `iwctl` для Wi-Fi) и выполните:

```bash
lsblk                     # убедитесь, какой диск хотите стереть
chmod +x archinstall.sh
DISK=/dev/nvme0n1 ./archinstall.sh
```

Для обычного SATA-диска:

```bash
DISK=/dev/sda ./archinstall.sh
```

После завершения система перезагрузится сама.

## Настройки

Все параметры задаются переменными окружения при запуске (значения по умолчанию — в начале `archinstall.sh`):

| Переменная | По умолчанию | Описание |
|---|---|---|
| `DISK` | `/dev/sda` | Целевой диск (будет стёрт целиком) |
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

## Что делает скрипт

1. Проверяет права root, диск, режим загрузки (UEFI/BIOS), отсутствие смонтированных разделов и наличие интернета.
2. Самостоятельно устанавливает недостающие утилиты в live-окружение (`dosfstools`, `util-linux`, `arch-install-scripts`).
3. Стирает таблицу разделов и создаёт новую:
   - UEFI: GPT, EFI-раздел 1 GiB (FAT32) + корневой раздел ext4;
   - BIOS: MBR, один корневой раздел ext4 с флагом bootable.
4. Монтирует разделы и устанавливает базовую систему через `pacstrap`: `base`, `base-devel`, `linux-zen` (+ headers), `linux-firmware`, `intel-ucode`, `amd-ucode`, `networkmanager`, `grub`, `efibootmgr`, `sudo`, `nano`, `git`, `curl` и др.
5. Генерирует `/etc/fstab` по UUID.
6. В chroot настраивает часовой пояс, локали, консоль, hostname, `/etc/hosts`, пересобирает initramfs, задаёт пароли root и пользователя, настраивает `sudo`, устанавливает GRUB (UEFI или BIOS) и включает `NetworkManager`, `systemd-timesyncd`, `fstrim.timer`.
7. Размонтирует систему и перезагружается.

Лог установки сохраняется в `/var/log/archinstall.log` в live-окружении.
