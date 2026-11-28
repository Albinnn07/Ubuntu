#!/bin/bash
set -e
export LC_ALL=C LANG=C

HOME_DIR="$HOME"
CFG_FILE="$HOME_DIR/cloud-init/vm.conf"
BASE_IMG="$HOME_DIR/jammy-server-cloudimg-arm64.img"
SEED_ISO="$HOME_DIR/cloud-init/seed.iso"
USER_DATA="$HOME_DIR/cloud-init/user-data"
META_DATA="$HOME_DIR/cloud-init/meta-data"
IMG_URL="https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/jammy-server-cloudimg-arm64.img"

mkdir -p "$HOME_DIR/cloud-init" "$HOME_DIR/vms"

VPS_NAME="CloudGen"
VM_HOSTNAME="CloudGen"
VM_USER="root"
VM_PASS="root"
VM_RAM="8192"
VM_CPU="4"
VM_DISK="150G"

if [ -f "$CFG_FILE" ]; then
    source "$CFG_FILE"
fi

[ "${VM_CPU:-8}" -gt 8 ] 2>/dev/null && VM_CPU=8
[ "${VM_RAM:-8192}" -lt 8192 ] 2>/dev/null && VM_RAM=8192

save_config() {
    [ "${VM_CPU:-8}" -gt 8 ] 2>/dev/null && VM_CPU=8
    [ "${VM_RAM:-8192}" -lt 8192 ] 2>/dev/null && VM_RAM=8192
    cat << CONF > "$CFG_FILE"
VPS_NAME="$VPS_NAME"
VM_HOSTNAME="$VM_HOSTNAME"
VM_USER="$VM_USER"
VM_PASS="$VM_PASS"
VM_RAM="$VM_RAM"
VM_CPU="$VM_CPU"
VM_DISK="$VM_DISK"
CONF
}

configure_menu() {
    while true; do
        [ "${VM_CPU:-8}" -gt 8 ] 2>/dev/null && VM_CPU=8
        [ "${VM_RAM:-8192}" -lt 8192 ] 2>/dev/null && VM_RAM=8192
        echo ""
        echo "================ ARM64 VPS CONFIGURATION MENU ================"
        echo "1) VPS Name     : $VPS_NAME"
        echo "2) Hostname     : $VM_HOSTNAME"
        echo "3) Username     : $VM_USER"
        echo "4) Password     : $VM_PASS"
        echo "5) RAM (MB)     : ${VM_RAM}M (min 8192M / 8GB)"
        echo "6) CPU Cores    : $VM_CPU (max 8 for mach-virt)"
        echo "7) Disk Size    : $VM_DISK"
        echo "8) Save & Boot VM Now"
        echo "9) Exit"
        echo "=============================================================="
        read -rp "Select an option [1-9]: " opt

        case "$opt" in
            1) read -rp "Enter VPS Name [$VPS_NAME]: " v; [ -n "$v" ] && VPS_NAME="$v" ;;
            2) read -rp "Enter Hostname [$VM_HOSTNAME]: " v; [ -n "$v" ] && VM_HOSTNAME="$v" ;;
            3) read -rp "Enter Username [$VM_USER]: " v; [ -n "$v" ] && VM_USER="$v" ;;
            4) read -rp "Enter Password [$VM_PASS]: " v; [ -n "$v" ] && VM_PASS="$v" ;;
            5)
                read -rp "Enter RAM in MB (min 8192, e.g. 8192, 15000) [$VM_RAM]: " v
                v="${v%M}"
                if [ -n "$v" ]; then
                    if [ "$v" -lt 8192 ] 2>/dev/null; then
                        echo "Minimum RAM is 8192M (8GB). Setting RAM to 8192M."
                        VM_RAM=8192
                    else
                        VM_RAM="$v"
                    fi
                fi
                ;;
            6)
                read -rp "Enter CPU Cores (1-8) [$VM_CPU]: " v
                if [ -n "$v" ]; then
                    if [ "$v" -gt 8 ] 2>/dev/null; then
                        echo "mach-virt supports max 8 CPUs. Setting CPU Cores to 8."
                        VM_CPU=8
                    else
                        VM_CPU="$v"
                    fi
                fi
                ;;
            7) read -rp "Enter Disk Size (e.g. 10G, 150G) [$VM_DISK]: " v; [ -n "$v" ] && VM_DISK="$v" ;;
            8) save_config; break ;;
            9) exit 0 ;;
            *) echo "Invalid option." ;;
        esac
    done
}

configure_menu

if [ ! -s "$BASE_IMG" ]; then
    echo "Error: Image not found at $BASE_IMG."
    echo "Exit root shell and run on host:"
    echo "  curl -fL \"$IMG_URL\" -o \"\$HOME/jammy-server-cloudimg-arm64.img\""
    exit 1
fi

if ! command -v qemu-system-aarch64 >/dev/null 2>&1; then
    echo "Installing qemu-system-aarch64, qemu-img, and UEFI firmware..."
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-unauthenticated curl genisoimage qemu-system-aarch64 qemu-efi-aarch64 qemu-utils cloud-image-utils || true
fi

VM_DISK_FILE="$HOME_DIR/vms/${VPS_NAME}.qcow2"
if [ ! -f "$VM_DISK_FILE" ]; then
    echo "Creating VM disk ($VM_DISK) at $VM_DISK_FILE..."
    if command -v qemu-img >/dev/null 2>&1; then
        qemu-img convert -f qcow2 -O qcow2 "$BASE_IMG" "$VM_DISK_FILE"
        qemu-img resize "$VM_DISK_FILE" "$VM_DISK" >/dev/null 2>&1 || true
    else
        cp -f "$BASE_IMG" "$VM_DISK_FILE"
    fi
fi

cat << META > "$META_DATA"
instance-id: ${VPS_NAME}-$(date +%s)
local-hostname: ${VM_HOSTNAME}
META

cat << USERDATA > "$USER_DATA"
#cloud-config
hostname: ${VM_HOSTNAME}
fqdn: ${VM_HOSTNAME}.local
manage_etc_hosts: true
users:
  - name: ${VM_USER}
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: users, admin, sudo
    shell: /bin/bash
    lock_passwd: false
    plain_text_passwd: '${VM_PASS}'
  - name: root
    lock_passwd: false
    plain_text_passwd: '${VM_PASS}'
ssh_pwauth: true
chpasswd:
  list: |
    ${VM_USER}:${VM_PASS}
    root:${VM_PASS}
  expire: false
runcmd:
  - sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
  - systemctl enable --now serial-getty@ttyAMA0.service || systemctl restart serial-getty@ttyAMA0.service || true
  - systemctl restart ssh || service ssh restart || true
USERDATA

rm -f "$SEED_ISO"
if command -v cloud-localds >/dev/null 2>&1; then
    cloud-localds "$SEED_ISO" "$USER_DATA" "$META_DATA" || true
elif command -v genisoimage >/dev/null 2>&1; then
    genisoimage -output "$SEED_ISO" -volid cidata -joliet -rock "$USER_DATA" "$META_DATA" || true
fi

EFI_FD="/usr/share/AAVMF/AAVMF_CODE.fd"
[ ! -f "$EFI_FD" ] && EFI_FD="$(find /usr/share -name "*AAVMF*CODE*.fd" -o -name "*QEMU_EFI*.fd" 2>/dev/null | head -n 1)"
if [ -z "$EFI_FD" ]; then
    echo "Error: ARM64 UEFI firmware not found."
    exit 1
fi

DRIVE_ARGS="-drive file=$VM_DISK_FILE,if=virtio,format=qcow2,cache=unsafe"
[ -f "$SEED_ISO" ] && DRIVE_ARGS="$DRIVE_ARGS -drive file=$SEED_ISO,if=virtio,format=raw,readonly=on"

while true; do
    echo "========================================================"
    echo "Booting VPS: $VPS_NAME ($VM_HOSTNAME)"
    echo "CPU: $VM_CPU | RAM: ${VM_RAM}M | Disk: $VM_DISK"
    echo "Login: $VM_USER / $VM_PASS  (or root / $VM_PASS)"
    echo "Exit QEMU completely: Ctrl+A then X"
    echo "========================================================"

    set +e
    qemu-system-aarch64 \
        -M virt,highmem=on \
        -cpu max \
        -smp "$VM_CPU" \
        -m "${VM_RAM}M" \
        -bios "$EFI_FD" \
        $DRIVE_ARGS \
        -netdev user,id=net0,hostfwd=tcp::2222-:22 \
        -device virtio-net-pci,netdev=net0 \
        -nographic
    RC=$?
    set -e

    echo ""
    echo "VM exited/rebooted (code $RC). Rebooting into login prompt in 2 seconds... (Ctrl+C to stop)"
    sleep 2
done
