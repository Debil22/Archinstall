#!/usr/bin/env bash
# ==============================================================================
# Полностью автоматическая установка Arch Linux (UEFI и Legacy BIOS).
#
# ВНИМАНИЕ! СКРИПТ ПОЛНОСТЬЮ СТИРАЕТ ДИСК $DISK (по умолчанию /dev/sda)
# БЕЗ ЗАПРОСА ПОДТВЕРЖДЕНИЯ. Запускать только с установочного ISO Arch Linux,
# выбрав правильный диск:  DISK=/dev/nvme0n1 ./archinstall.sh
# ==============================================================================
set -Eeuo pipefail

# ============================== НАСТРОЙКИ =====================================
# Любую переменную можно переопределить из окружения, например:
# DISK=/dev/nvme0n1 TARGET_HOSTNAME=myarch ./archinstall.sh

DISK="${DISK:-}"                               # целевой диск ('' = автоопределение, будет стёрт целиком)
TARGET_HOSTNAME="${TARGET_HOSTNAME:-arch}"     # имя компьютера
USERNAME="${USERNAME:-arch}"                   # основной пользователь (с sudo)
USER_PASSWORD="${USER_PASSWORD:-arch}"         # пароль пользователя
ROOT_PASSWORD="${ROOT_PASSWORD:-archlinux}"    # пароль root
TIMEZONE="${TIMEZONE:-Europe/Moscow}"          # часовой пояс
LOCALE="${LOCALE:-ru_RU.UTF-8}"                # локаль системы
KEYMAP="${KEYMAP:-ru}"                         # раскладка консоли
FONT="${FONT:-cyr-sun16}"                      # шрифт консоли
REBOOT="${REBOOT:-1}"                          # 1 = перезагрузиться после установки
ALLOW_MOUNTED="${ALLOW_MOUNTED:-0}"            # 1 = разрешить смонтированный диск
EFI_SIZE="${EFI_SIZE:-1GiB}"                   # размер EFI-раздела (GPT/UEFI)
# ==============================================================================

MNT=/mnt
LOG_FILE=/var/log/archinstall.log
UEFI=0

log()  { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\n\033[1;33m[!] %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31m[ОШИБКА] %s\033[0m\n' "$*" >&2; exit 1; }

cleanup() {
    local rc=$?
    if mountpoint -q "$MNT"; then
        umount -R "$MNT" 2>/dev/null || true
    fi
    if (( rc != 0 )); then
        warn "Установка прервана (код $rc). Диск $DISK мог быть уже изменён."
    fi
}
trap cleanup EXIT

# Путь к live-носителю (если загружены с ISO), чтобы никогда не стереть его
live_disk=""
if [[ -d /run/archiso ]]; then
    live_src="$(findmnt -no SOURCE /run/archiso/bootmnt 2>/dev/null || true)"
    if [[ -n "$live_src" ]]; then
        live_name="$(lsblk -no PKNAME "$live_src" 2>/dev/null | head -n1 || true)"
        [[ -n "$live_name" ]] && live_disk="/dev/$live_name"
    fi
fi

# Автовыбор диска: подходит только целый диск, не съёмный, не read-only,
# не live-носитель и без смонтированных разделов.
list_candidate_disks() {
    local path type rm ro mounted
    while read -r path type rm ro; do
        [[ "$type" == "disk" ]] || continue
        [[ "$rm" == "1" || "$ro" == "1" ]] && continue
        if [[ -n "$live_disk" && "$(readlink -f "$path")" == "$(readlink -f "$live_disk")" ]]; then
            continue
        fi
        mounted="$(lsblk -nr -o MOUNTPOINTS "$path" | tr -d '[:space:]')"
        [[ -n "$mounted" ]] && continue
        printf '%s\n' "$path"
    done < <(lsblk -dpnr -o PATH,TYPE,RM,RO)
}

# Разделы определяются через lsblk, поэтому поддерживаются любые имена:
# /dev/sda1, /dev/sdb2, /dev/nvme0n1p1, /dev/mmcblk0p1, /dev/vda1 и т.п.
list_partitions() {
    lsblk -nr -o PATH,TYPE "$DISK" | awk '$2 == "part" { print $1 }'
}

# ------------------------------ Проверки --------------------------------------
[[ $EUID -eq 0 ]] || die "Запустите скрипт от root."

mkdir -p "$(dirname "$LOG_FILE")"
exec > >(tee -a "$LOG_FILE") 2>&1

if [[ -z "$DISK" ]]; then
    mapfile -t candidates < <(list_candidate_disks)
    if ((${#candidates[@]} == 0)); then
        die "Не найден подходящий диск для установки. Укажите его вручную: DISK=/dev/nvme0n1 ./archinstall.sh"
    elif ((${#candidates[@]} > 1)); then
        die "Найдено несколько дисков: ${candidates[*]}. Укажите нужный явно: DISK=/dev/... ./archinstall.sh"
    fi
    DISK="${candidates[0]}"
    log "Диск не указан — выбран единственный подходящий: $DISK"
fi

[[ -b "$DISK" ]] || die "Диск $DISK не найден. Укажите его через DISK=/dev/... "
[[ "$(lsblk -ndo TYPE "$DISK")" == "disk" ]] || die "$DISK не является целым диском."

log "Автоустановка Arch Linux: диск $DISK, лог $LOG_FILE"

if [[ -d /sys/firmware/efi ]]; then
    UEFI=1
    log "Режим загрузки: UEFI"
else
    UEFI=0
    log "Режим загрузки: Legacy BIOS"
fi

mounted="$(lsblk -nr -o MOUNTPOINTS "$DISK" | tr -d '[:space:]')"
if [[ -n "$mounted" && "$ALLOW_MOUNTED" != "1" ]]; then
    die "На диске $DISK есть смонтированные разделы. Отмонтируйте их или задайте ALLOW_MOUNTED=1."
fi

if [[ -n "$live_disk" && ( "$(readlink -f "$live_disk")" == "$(readlink -f "$DISK")" ) ]]; then
    die "$DISK — носитель, с которого загружен live-образ. Выберите другой диск."
fi

# Недостающие утилиты из live-окружения
missing=()
for cmd in pacstrap genfstab arch-chroot sfdisk mkfs.ext4 mkfs.vfat wipefs; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done
if ((${#missing[@]})); then
    log "Установка недостающих утилит в live-окружение: ${missing[*]}"
    pacman -Sy --noconfirm --needed dosfstools util-linux arch-install-scripts
fi

log "Проверка доступа в интернет..."
network_ok=0
for _ in {1..30}; do
    if ping -c1 -W2 archlinux.org >/dev/null 2>&1; then
        network_ok=1
        break
    fi
    sleep 1
done
(( network_ok )) || die "Нет доступа в интернет. Проверьте сеть и повторите."

# ------------------------------ Разметка --------------------------------------
log "Разметка диска $DISK — ВСЕ ДАННЫЕ БУДУТ УНИЧТОЖЕНЫ"
umount -R "$MNT" 2>/dev/null || true
swapoff -a 2>/dev/null || true
wipefs -af "$DISK"

if (( UEFI )); then
    sfdisk --wipe always "$DISK" <<EOF
label: gpt
start=1MiB, size=${EFI_SIZE}, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=ARCH_EFI
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name=ARCH_ROOT
EOF
else
    sfdisk --wipe always "$DISK" <<EOF
label: dos
start=1MiB, type=83, bootable
EOF
fi

partprobe "$DISK" 2>/dev/null || true
udevadm settle

expected_parts=1
(( UEFI )) && expected_parts=2
mapfile -t PARTS < <(list_partitions)
for _ in {1..20}; do
    ((${#PARTS[@]} >= expected_parts)) && break
    sleep 0.5
    mapfile -t PARTS < <(list_partitions)
done
((${#PARTS[@]} >= expected_parts)) || die "Не удалось определить разделы на $DISK (найдено: ${#PARTS[@]}, ожидалось: $expected_parts)."

if (( UEFI )); then
    EFI_PART="${PARTS[0]}"
    ROOT_PART="${PARTS[1]}"
else
    EFI_PART=""
    ROOT_PART="${PARTS[0]}"
fi

[[ -b "$ROOT_PART" ]] || die "Не удалось найти корневой раздел $ROOT_PART."
if (( UEFI )); then
    [[ -b "$EFI_PART" ]] || die "Не удалось найти EFI-раздел $EFI_PART."
    log "EFI-раздел: $EFI_PART"
fi
log "Корневой раздел: $ROOT_PART"

log "Форматирование разделов"
if (( UEFI )); then
    mkfs.vfat -F32 -n EFI "$EFI_PART"
fi
mkfs.ext4 -F -L ROOT "$ROOT_PART"

log "Монтирование"
mount "$ROOT_PART" "$MNT"
if (( UEFI )); then
    mkdir -p "$MNT/boot"
    mount "$EFI_PART" "$MNT/boot"
fi

# ------------------------------ Установка -------------------------------------
PACKAGES=(
    base base-devel
    linux-zen linux-zen-headers linux-firmware
    intel-ucode amd-ucode
    dosfstools e2fsprogs
    networkmanager
    grub efibootmgr
    sudo nano git curl
)

log "Установка базовой системы (pacstrap)"
pacstrap -K "$MNT" "${PACKAGES[@]}"

log "Генерация /etc/fstab"
genfstab -U "$MNT" > "$MNT/etc/fstab"

log "Подготовка конфигурации для chroot"
{
    printf 'DISK=%q\n' "$DISK"
    printf 'UEFI=%q\n' "$UEFI"
    printf 'TARGET_HOSTNAME=%q\n' "$TARGET_HOSTNAME"
    printf 'USERNAME=%q\n' "$USERNAME"
    printf 'USER_PASSWORD=%q\n' "$USER_PASSWORD"
    printf 'ROOT_PASSWORD=%q\n' "$ROOT_PASSWORD"
    printf 'TIMEZONE=%q\n' "$TIMEZONE"
    printf 'LOCALE=%q\n' "$LOCALE"
    printf 'KEYMAP=%q\n' "$KEYMAP"
    printf 'FONT=%q\n' "$FONT"
} > "$MNT/root/archinstall.env"
chmod 600 "$MNT/root/archinstall.env"

cat > "$MNT/root/chroot-install.sh" <<'CHROOT'
#!/usr/bin/env bash
set -Eeuo pipefail
source /root/archinstall.env

echo "==> Часовой пояс: $TIMEZONE"
ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
hwclock --systohc

echo "==> Локали"
sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
if ! grep -q "^${LOCALE} " /etc/locale.gen; then
    sed -i "s|^#${LOCALE} |${LOCALE} |" /etc/locale.gen
fi
locale-gen
echo "LANG=$LOCALE" > /etc/locale.conf

cat > /etc/vconsole.conf <<EOF
KEYMAP=$KEYMAP
FONT=$FONT
EOF

echo "==> Сеть и имя хоста"
echo "$TARGET_HOSTNAME" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1 localhost
::1 localhost
127.0.1.1 $TARGET_HOSTNAME.localdomain $TARGET_HOSTNAME
EOF

echo "==> Пересборка initramfs"
mkinitcpio -P

echo "==> Пароли и пользователь $USERNAME"
printf 'root:%s\n' "$ROOT_PASSWORD" | chpasswd
if ! id -u "$USERNAME" >/dev/null 2>&1; then
    useradd -m -G wheel -s /bin/bash "$USERNAME"
fi
printf '%s:%s\n' "$USERNAME" "$USER_PASSWORD" | chpasswd

install -d -m 0750 /etc/sudoers.d
printf '%%wheel ALL=(ALL:ALL) ALL\n' > /etc/sudoers.d/10-wheel
chmod 0440 /etc/sudoers.d/10-wheel
visudo -cf /etc/sudoers.d/10-wheel >/dev/null

echo "==> Загрузчик GRUB"
if [[ "$UEFI" == "1" ]]; then
    grub-install --target=x86_64-efi --efi-directory=/boot --bootloader-id=GRUB --recheck
else
    grub-install --target=i386-pc --recheck "$DISK"
fi
grub-mkconfig -o /boot/grub/grub.cfg

echo "==> Включение служб"
systemctl enable NetworkManager.service
systemctl enable systemd-timesyncd.service
systemctl enable fstrim.timer

echo "==> Настройка внутри chroot завершена"
CHROOT
chmod 700 "$MNT/root/chroot-install.sh"

log "Выполнение настройки в chroot"
arch-chroot "$MNT" /bin/bash /root/chroot-install.sh

rm -f "$MNT/root/chroot-install.sh" "$MNT/root/archinstall.env"
sync

log "Размонтирование"
umount -R "$MNT"
trap - EXIT

log "Установка завершена!"
echo "Пользователь: $USERNAME / пароль: $USER_PASSWORD"
echo "Root:         пароль: $ROOT_PASSWORD"
echo "Лог установки: $LOG_FILE"

if [[ "$REBOOT" == "1" ]]; then
    log "Перезагрузка..."
    reboot
else
    log "Перезагрузка отключена (REBOOT=$REBOOT). Выполните reboot вручную."
fi
