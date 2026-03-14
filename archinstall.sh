#!/bin/bash
set -e

echo "=== АВТОУСТАНОВКА ARCH LINUX (ext4 + UEFI) ==="
echo "WARNING: ВЕСЬ диск /dev/sda будет полностью стёрт!"
read -p "Продолжить? (y/N): " confirm
if [[ ! $confirm =~ ^[Yy]$ ]]; then
    echo "Отмена."
    exit 1
fi

printf 'g\nn\n\n\n+512M\nt\n1\nef00\nn\n\n\n\nw\n' | fdisk /dev/sda

mkfs.vfat -F32 /dev/sda1
mkfs.ext4 -F /dev/sda2

mount /dev/sda2 /mnt
mkdir -p /mnt/boot
mount /dev/sda1 /mnt/boot

pacstrap /mnt base base-devel linux-zen linux-zen-headers linux-firmware dosfstools \
         intel-ucode iucode-tool nano networkmanager grub efibootmgr

genfstab -U /mnt >> /mnt/etc/fstab

cat > /mnt/chroot-install.sh << 'CHROOT'
#!/bin/bash
set -e

ln -sf /usr/share/zoneinfo/Europe/Moscow /etc/localtime
hwclock --systohc
timedatectl set-ntp true

cat > /etc/locale.gen << 'EOF'
en_US.UTF-8 UTF-8
ru_RU.UTF-8 UTF-8
EOF
locale-gen
echo 'LANG=ru_RU.UTF-8' > /etc/locale.conf

cat > /etc/vconsole.conf << 'EOF'
KEYMAP=ru
FONT=cyr-sun16
EOF

echo 'arch' > /etc/hostname

cat > /etc/hosts << 'EOF'
127.0.0.1 localhost
::1 localhost
127.0.0.1 arch.localdomain arch
EOF

mkinitcpio -P

# Пароль root (поменяй при необходимости)
echo 'root:archlinux' | chpasswd

# Установка и настройка GRUB (UEFI)
grub-install --target=x86_64-efi --efi-directory=/boot --bootloader-id=GRUB
grub-mkconfig -o /boot/grub/grub.cfg

# Включаем сеть
systemctl enable NetworkManager
CHROOT

chmod +x /mnt/chroot-install.sh

arch-chroot /mnt /chroot-install.sh

rm -f /mnt/chroot-install.sh
umount -R /mnt
echo "Установка завершена! Перезагружаюсь..."
reboot
