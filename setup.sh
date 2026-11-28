#!/bin/bash
set -e
export LC_ALL=C LANG=C

echo "Starting deployment of PRoot Ubuntu and VM setup..."

HOME_DIR="$HOME"
ROOT_DIR="$HOME_DIR/ubuntu-root"
PROOT_BIN="$ROOT_DIR/usr/local/bin/proot"
RELEASE_BASE="https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu"
IMG_URL="$RELEASE_BASE/jammy-server-cloudimg-arm64.img"
IMG_PATH="$HOME_DIR/jammy-server-cloudimg-arm64.img"

mkdir -p "$ROOT_DIR/usr/local/bin" "$ROOT_DIR/rootfs" "$HOME_DIR/cloud-init"
cd "$ROOT_DIR"

if [ ! -s "$IMG_PATH" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 Cloud Image to $IMG_PATH..."
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 2 "$IMG_URL" -o "$IMG_PATH" || true
    elif command -v wget >/dev/null 2>&1; then
        wget -t 2 -O "$IMG_PATH" "$IMG_URL" || true
    fi
fi

if [ ! -x "$PROOT_BIN" ]; then
    echo "Downloading PRoot aarch64..."
    curl -fL "$RELEASE_BASE/proot-aarch64" -o "$ROOT_DIR/proot-aarch64"
    chmod +x "$ROOT_DIR/proot-aarch64"
    cp -f "$ROOT_DIR/proot-aarch64" "$PROOT_BIN"
    chmod +x "$PROOT_BIN"
fi

if [ ! -x "$ROOT_DIR/rootfs/bin/bash" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 RootFS..."
    curl -fL "$RELEASE_BASE/ubuntu-base-22.04-base-arm64.tar.gz" -o "$ROOT_DIR/rootfs.tar.gz"
    tar -xzf "$ROOT_DIR/rootfs.tar.gz" -C "$ROOT_DIR/rootfs"
fi

mkdir -p "$ROOT_DIR/rootfs/etc/apt/apt.conf.d"
echo "nameserver 8.8.8.8" > "$ROOT_DIR/rootfs/etc/resolv.conf"
chmod -R a+r "$ROOT_DIR/rootfs/etc/apt/trusted.gpg.d/" 2>/dev/null || true
cat << 'EOF' > "$ROOT_DIR/rootfs/etc/apt/apt.conf.d/99unauthenticated"
APT::Get::AllowUnauthenticated "true";
Acquire::AllowInsecureRepositories "true";
Acquire::AllowDowngradeToInsecureRepositories "true";
EOF

ALIAS_CMD="alias root='export LC_ALL=C LANG=C; PROOT_TMP_DIR=\"\$HOME\" $PROOT_BIN -0 -r $ROOT_DIR/rootfs -b /dev -b /proc -b /sys -b $HOME_DIR:$HOME_DIR -w /root /bin/bash --login'"
sed -i '/^alias root=/d' "$HOME_DIR/.bashrc"
echo "$ALIAS_CMD" >> "$HOME_DIR/.bashrc"

cat << 'EOF' > "$HOME_DIR/vps.sh"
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

# ഡിഫോൾട്ട് മൂല്യങ്ങൾ
VPS_NAME="my-vps"
VM_HOSTNAME="ubuntu-vps"
VM_USER="ubuntu"
VM_PASS="ubuntu123"
VM_RAM="1024"
VM_CPU="2"
VM_DISK="10G"

if [ -f "$CFG_FILE" ]; then
    source "$CFG_FILE"
fi

save_config() {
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
        echo ""
        echo "================ ARM64 VPS CONFIGURATION MENU ================"
        echo "1) VPS Name     : $VPS_NAME"
        echo "2) Hostname     : $VM_HOSTNAME"
        echo "3) Username     : $VM_USER"
        echo "4) Password     : $VM_PASS"
        echo "5) RAM (MB)     : ${VM_RAM}M"
        echo "6) CPU Cores    : $VM_CPU"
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
            5) read -rp "Enter RAM in MB (e.g. 1024, 2048) [$VM_RAM]: " v; [ -n "$v" ] && VM_RAM="$v" ;;
            6) read -rp "Enter CPU Cores (e.g. 1, 2, 4) [$VM_CPU]: " v; [ -n "$v" ] && VM_CPU="$v" ;;
            7) read -rp "Enter Disk Size (e.g. 10G, 20G) [$VM_DISK]: " v; [ -n "$v" ] && VM_DISK="$v" ;;
            8) save_config; break ;;
            9) exit 0 ;;
            *) echo "Invalid option." ;;
        esac
    done
}

# ആദ്യം കോൺഫിഗറേഷൻ മെനു തുറക്കുന്നു
configure_menu

if [ ! -s "$BASE_IMG" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 Cloud Image..."
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 2 "$IMG_URL" -o "$BASE_IMG" || true
    elif command -v wget >/dev/null 2>&1; then
        wget -t 2 -O "$BASE_IMG" "$IMG_URL" || true
    fi
fi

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

# Cloud-Init metadata & userdata (Username, Password, Hostname)
cat << EOF > "$META_DATA"
instance-id: ${VPS_NAME}-$(date +%s)
local-hostname: ${VM_HOSTNAME}
EOF

cat << EOF > "$USER_DATA"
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
  - systemctl restart ssh || service ssh restart || true
EOF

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

# ഓട്ടോ-ബൂട്ട് / റീബൂട്ട് ലൂപ്പ് (VM reboot ചെയ്താൽ വീണ്ടും ബൂട്ട് ചെയ്ത് ലോഗിൻ സ്ക്രീനിലേക്ക് വരും)
while true; do
    echo "========================================================"
    echo "Booting VPS: $VPS_NAME ($VM_HOSTNAME)"
    echo "CPU: $VM_CPU | RAM: ${VM_RAM}M | Disk: $VM_DISK"
    echo "Login: $VM_USER / $VM_PASS  (or root / $VM_PASS)"
    echo "Exit QEMU completely: Ctrl+A then X"
    echo "========================================================"

    set +e
    qemu-system-aarch64 \
        -M virt \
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
EOF
chmod +x "$HOME_DIR/vps.sh"

echo "--------------------------------------------------------"
echo "Setup completed! Run: source ~/.bashrc && root && bash \$HOME/vps.sh"
echo "--------------------------------------------------------"
