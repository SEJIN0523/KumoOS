#!/usr/bin/env bash
# Install the KumoOS live image to an internal disk in amd64 UEFI mode.
set -euo pipefail

fail() {
    printf '오류: %s\n' "$*" >&2
    exit 1
}

(( EUID == 0 )) || fail 'sudo로 설치기를 실행하세요.'
[[ $(uname -m) == x86_64 && -d /sys/firmware/efi ]] || fail 'amd64 UEFI 모드로 부팅한 Live 환경이 필요합니다.'
[[ -t 0 && -t 1 ]] || fail '대화형 터미널에서 설치기를 실행하세요.'

live_medium=/run/live/medium
live_image="$live_medium/live/filesystem.squashfs"
mapper=kumoos_crypt
crypt_device="/dev/mapper/$mapper"

for command in flock findmnt lsblk blkid swapon wipefs parted partprobe udevadm \
    cryptsetup mkfs.vfat mkfs.ext4 mount umount chroot rsync; do
    command -v "$command" >/dev/null || fail "필수 명령을 찾을 수 없습니다: $command"
done

exec 9>/run/kumoos-install.lock
flock -n 9 || fail '다른 KumoOS 설치기가 실행 중입니다.'
[[ -s $live_image ]] || fail 'Live USB에서 원본 KumoOS 시스템 이미지를 찾을 수 없습니다.'
live_device="$(findmnt -nro SOURCE --mountpoint "$live_medium")" ||
    fail 'Live USB의 장치를 식별할 수 없습니다.'
live_device="${live_device%%\[*}"
[[ -b $live_device ]] || fail 'Live USB가 연결된 블록 장치를 식별할 수 없습니다.'

work_dir="$(mktemp -d /run/kumoos-install.XXXXXXXX)"
source_root="$work_dir/source"
target_root="$work_dir/target"
mounts=()
mapper_open=false
installed=false

cleanup() {
    local status=$? index
    set +e
    for ((index = ${#mounts[@]} - 1; index >= 0; index--)); do
        if ! umount --recursive -- "${mounts[index]}"; then
            status=1
        fi
    done
    if "$mapper_open" && ! cryptsetup close "$mapper"; then
        status=1
    fi
    rmdir -- "$target_root" "$source_root" "$work_dir" 2>/dev/null || true
    if (( status == 0 )) && "$installed"; then
        printf '\n설치 완료: %s. 시스템을 종료한 후 Live USB를 제거하세요.\n' "$target_disk"
    elif (( status != 0 )); then
        printf '\n설치가 중단되었습니다. 정리되지 않은 마운트가 있다면 %s 를 확인하세요.\n' "$work_dir" >&2
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -- "$source_root" "$target_root"
mount -t squashfs -o loop,ro -- "$live_image" "$source_root"
mounts+=("$source_root")
grep -qx 'ID=kumoos' "$source_root/etc/os-release" || fail '원본 이미지가 KumoOS가 아닙니다.'
for tool in grub-install update-grub update-initramfs useradd; do
    [[ -x $source_root/usr/sbin/$tool ]] || fail "원본 이미지에 설치 도구가 없습니다: $tool"
done
compgen -G "$source_root/boot/vmlinuz-*" >/dev/null || fail '원본 이미지에 부팅 커널이 없습니다.'

printf '\nKumoOS 내장 디스크 설치\n\n'
lsblk -d -o NAME,SIZE,MODEL,TRAN,RM,RO
read -r -p '설치할 내장 SSD 장치명 (예: nvme0n1): ' disk_name
[[ $disk_name =~ ^[a-zA-Z0-9_-]+$ ]] || fail '슬래시 없이 장치명만 입력하세요.'
target_disk="/dev/$disk_name"
[[ -b $target_disk ]] || fail "$target_disk 블록 장치를 찾을 수 없습니다."

validate_target() {
    local type read_only removable transport target_id ancestry tree mountpoints swaps name device_type
    read -r type read_only removable transport < <(lsblk -dnro TYPE,RO,RM,TRAN -- "$target_disk")
    [[ $type == disk && $read_only == 0 && $removable == 0 && $transport != usb ]] ||
        fail '쓰기 가능한 내장 디스크 전체를 선택해야 합니다.'

    target_id="$(lsblk -dnro MAJ:MIN -- "$target_disk")"
    ancestry="$(lsblk -snro MAJ:MIN -- "$live_device")"
    [[ -n $target_id && -n $ancestry ]] || fail 'Live USB와 대상의 관계를 확인할 수 없습니다.'
    if grep -Fxq "$target_id" <<< "$ancestry"; then
        fail '현재 부팅한 Live USB는 설치 대상으로 사용할 수 없습니다.'
    fi
    [[ ! -e $crypt_device ]] || fail "이미 사용 중인 암호화 매핑이 있습니다: $crypt_device"

    tree="$(lsblk -nrpo NAME,TYPE -- "$target_disk")"
    [[ -n $tree ]] || fail '대상 디스크의 파티션을 확인할 수 없습니다.'
    mountpoints="$(lsblk -nro MOUNTPOINTS -- "$target_disk")"
    [[ -z $mountpoints ]] || fail '대상 디스크에 활성 마운트 또는 스왑이 있습니다.'
    swaps="$(swapon --noheadings --raw --show=NAME)"
    while read -r name device_type; do
        [[ $device_type == disk || $device_type == part ]] ||
            fail "활성 매핑 또는 RAID가 대상 디스크를 사용 중입니다: $name"
        if findmnt --noheadings --source "$name" >/dev/null || grep -Fxq "$name" <<< "$swaps"; then
            fail "대상 디스크에 활성 마운트 또는 스왑이 있습니다: $name"
        fi
    done <<< "$tree"
}

validate_target
identity="$(lsblk -bdnro MAJ:MIN,SIZE,SERIAL,WWN -- "$target_disk")"
disk_size="$(lsblk -bdnro SIZE -- "$target_disk")"
source_size="$(du --summarize --apparent-size --block-size=1 "$source_root" | cut -f1)"
required_size=$((3 * 1024 * 1024 * 1024 + source_size + source_size / 10))
(( disk_size >= required_size )) || fail '대상 디스크에 부팅 파티션과 시스템 파일을 저장할 공간이 부족합니다.'

read -r -p '설치 후 사용할 관리자 계정 이름: ' username
[[ $username =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || fail '계정 이름은 영문 소문자로 시작하는 최대 31자의 이름이어야 합니다.'
if grep -q "^$username:" "$source_root/etc/passwd" || grep -q "^$username:" "$source_root/etc/group"; then
    fail '시스템 이미지에 이미 있는 계정이나 그룹 이름입니다.'
fi
read -r -p '컴퓨터 이름 [kumoos]: ' hostname
hostname="${hostname:-kumoos}"
[[ $hostname =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] ||
    fail '컴퓨터 이름에는 영문 소문자, 숫자, 하이픈을 사용하세요.'

echo
lsblk -d -o NAME,SIZE,MODEL,SERIAL -- "$target_disk"
printf '경고: %s의 모든 파티션과 데이터가 삭제됩니다.\n' "$target_disk"
read -r -p "계속하려면 ERASE $target_disk 를 입력하세요: " confirmation
if [[ $confirmation != "ERASE $target_disk" ]]; then
    echo '설치를 취소했습니다.'
    exit 0
fi

validate_target
[[ $(lsblk -bdnro MAJ:MIN,SIZE,SERIAL,WWN -- "$target_disk") == "$identity" ]] ||
    fail '확인 후 대상 디스크 정보가 변경되었습니다.'

echo '>>> GPT, EFI 및 부팅 파티션 생성'
wipefs --all -- "$target_disk"
parted -s "$target_disk" mklabel gpt \
    mkpart KUMO_EFI fat32 1MiB 513MiB set 1 esp on \
    mkpart KUMO_BOOT ext4 513MiB 2561MiB \
    mkpart KUMO_ROOT 2561MiB 100%
partprobe "$target_disk"
udevadm settle --timeout=15

partition() {
    local number=$1 node
    node="$(lsblk -nrpo NAME,PARTN -- "$target_disk" | awk -v n="$number" '$2 == n { print $1 }')"
    [[ -b $node ]] || fail "설치 디스크의 $number 번 파티션을 찾을 수 없습니다."
    printf '%s\n' "$node"
}
efi_partition="$(partition 1)"
boot_partition="$(partition 2)"
root_partition="$(partition 3)"

echo '>>> LUKS2 루트 암호화 및 파일시스템 생성'
mkfs.vfat -F 32 -n KUMO_EFI "$efi_partition"
mkfs.ext4 -L KUMO_BOOT "$boot_partition"
echo '부팅 때 사용할 디스크 암호를 설정하세요.'
cryptsetup luksFormat --type luks2 --pbkdf argon2id "$root_partition"
cryptsetup open "$root_partition" "$mapper"
mapper_open=true
mkfs.ext4 -L KUMO_ROOT "$crypt_device"

mount -- "$crypt_device" "$target_root"
mounts+=("$target_root")
mkdir -p -- "$target_root/boot"
mount -- "$boot_partition" "$target_root/boot"
mounts+=("$target_root/boot")

echo '>>> 깨끗한 Live 이미지에서 시스템 복사'
rsync -aHAX --numeric-ids --info=progress2 \
    --exclude='/usr/local/share/applications/kumoos-install.desktop' \
    "$source_root/" "$target_root/"

mkdir -p -- "$target_root/boot/efi"
mount -- "$efi_partition" "$target_root/boot/efi"
mounts+=("$target_root/boot/efi")

efi_uuid="$(blkid -s UUID -o value "$efi_partition")"
boot_uuid="$(blkid -s UUID -o value "$boot_partition")"
luks_uuid="$(cryptsetup luksUUID "$root_partition")"
[[ -n $efi_uuid && -n $boot_uuid && -n $luks_uuid ]] || fail '설치 파티션의 UUID를 확인할 수 없습니다.'
cat > "$target_root/etc/fstab" <<FSTAB
/dev/mapper/$mapper / ext4 defaults,noatime 0 1
UUID=$boot_uuid /boot ext4 defaults 0 2
UUID=$efi_uuid /boot/efi vfat umask=0077 0 2
FSTAB
printf '%s UUID=%s none luks,initramfs\n' "$mapper" "$luks_uuid" > "$target_root/etc/crypttab"
printf '%s\n' "$hostname" > "$target_root/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 %s\n::1 localhost ip6-localhost ip6-loopback\n' "$hostname" > "$target_root/etc/hosts"
: > "$target_root/etc/machine-id"

mkdir -p -- "$target_root/etc/default/grub.d"
cat > "$target_root/etc/default/grub.d/90-kumoos.cfg" <<'GRUB'
GRUB_DISTRIBUTOR=KumoOS
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"
GRUB_DISABLE_OS_PROBER=true
GRUB

echo '>>> 관리자 계정과 UEFI 부팅 구성'
for dir in /dev /sys; do
    mount --rbind "$dir" "$target_root$dir"
    mounts+=("$target_root$dir")
    mount --make-rslave "$target_root$dir"
done
mount -t proc proc "$target_root/proc"
mounts+=("$target_root/proc")
mount --bind /run "$target_root/run"
mounts+=("$target_root/run")
mount --make-private "$target_root/run"

chroot "$target_root" useradd --create-home --user-group --groups sudo,video --shell /bin/bash "$username"
echo "설치 후 $username 계정에 사용할 로그인 비밀번호를 설정하세요."
chroot "$target_root" passwd "$username"
chroot "$target_root" passwd --lock root
for kernel in "$target_root"/boot/vmlinuz-*; do
    version="${kernel##*/vmlinuz-}"
    if [[ -s $target_root/boot/initrd.img-$version ]]; then
        chroot "$target_root" update-initramfs -u -k "$version"
    else
        chroot "$target_root" update-initramfs -c -k "$version"
    fi
done
chroot "$target_root" grub-install --target=x86_64-efi --efi-directory=/boot/efi \
    --bootloader-id=KumoOS --removable --no-nvram --recheck
chroot "$target_root" update-grub
[[ -s $target_root/boot/efi/EFI/BOOT/BOOTX64.EFI && -s $target_root/boot/grub/grub.cfg ]] ||
    fail '설치 대상에서 UEFI 부트로더 또는 GRUB 설정을 찾을 수 없습니다.'
sync
installed=true
