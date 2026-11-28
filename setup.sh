#!/bin/bash
set -e

echo "Starting deployment of PRoot Ubuntu and VM setup..."

HOME_DIR="$HOME"
ROOT_DIR="$HOME_DIR/ubuntu-root"
PROOT_BIN="$ROOT_DIR/usr/local/bin/proot"
RELEASE_BASE="https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu"

mkdir -p "$ROOT_DIR/usr/local/bin" "$ROOT_DIR/rootfs"
cd "$ROOT_DIR"

# 1. PRoot aarch64 ബൈനറി ഡൗൺലോഡ് ചെയ്ത് സജ്ജമാക്കുന്നു
if [ ! -x "$PROOT_BIN" ]; then
    echo "Downloading PRoot aarch64..."
    curl -fL "$RELEASE_BASE/proot-aarch64" -o "$ROOT_DIR/proot-aarch64"
    chmod +x "$ROOT_DIR/proot-aarch64"
    cp -f "$ROOT_DIR/proot-aarch64" "$PROOT_BIN"
    chmod +x "$PROOT_BIN"
fi

# 2. Ubuntu 22.04 ARM64 RootFS ഡൗൺലോഡ് ചെയ്ത് എക്സ്ട്രാക്റ്റ് ചെയ്യുന്നു
if [ ! -x "$ROOT_DIR/rootfs/bin/bash" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 RootFS..."
    curl -fL "$RELEASE_BASE/ubuntu-base-22.04-base-arm64.tar.gz" -o "$ROOT_DIR/rootfs.tar.gz"
    tar -xzf "$ROOT_DIR/rootfs.tar.gz" -C "$ROOT_DIR/rootfs"
fi

# 3. DNS ഉം gpg ഇല്ലാതെ apt update/install പ്രവർത്തിക്കാനുള്ള APT കോൺഫിഗറേഷനും സജ്ജമാക്കുന്നു
mkdir -p "$ROOT_DIR/rootfs/etc/apt/apt.conf.d"
echo "nameserver 8.8.8.8" > "$ROOT_DIR/rootfs/etc/resolv.conf"
chmod -R a+r "$ROOT_DIR/rootfs/etc/apt/trusted.gpg.d/" 2>/dev/null || true
cat << 'EOF' > "$ROOT_DIR/rootfs/etc/apt/apt.conf.d/99unauthenticated"
APT::Get::AllowUnauthenticated "true";
Acquire::AllowInsecureRepositories "true";
Acquire::AllowDowngradeToInsecureRepositories "true";
EOF

# 4. Cloud-Init കോൺഫിഗറേഷൻ ഫയലുകൾ ($HOME/cloud-init) തയ്യാറാക്കുന്നു
mkdir -p "$HOME_DIR/cloud-init"
cat << 'EOF' > "$HOME_DIR/cloud-init/meta-data"
instance-id: domcloud-vm-01
local-hostname: ubuntu-vm
EOF

cat << 'EOF' > "$HOME_DIR/cloud-init/user-data"
#cloud-config
hostname: ubuntu-vm
manage_etc_hosts: true
users:
  - name: root
    plain_text_passwd: 'root123'
    lock_passwd: false
    shell: /bin/bash
ssh_pwauth: true
chpasswd:
  list: |
    root:root123
  expire: false
runcmd:
  - sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
  - systemctl restart ssh || service ssh restart || true
EOF

# 5. ഏത് DOM Cloud യൂസറിലും ($HOME) പ്രവർത്തിക്കുന്ന root alias ക്രമീകരിക്കുന്നു
ALIAS_CMD="alias root='PROOT_TMP_DIR=\"\$HOME\" $PROOT_BIN -0 -r $ROOT_DIR/rootfs -b /dev -b /proc -b /sys -b $HOME_DIR:$HOME_DIR -w /root /bin/bash --login'"
sed -i '/^alias root=/d' "$HOME_DIR/.bashrc"
echo "$ALIAS_CMD" >> "$HOME_DIR/.bashrc"

# 6. NoKVM സ്ക്രിപ്റ്റ് ഡൗൺലോഡ് ചെയ്ത് arm64 ഇമേജും boot hang പരിഹാരവും ചേർക്കുന്നു
echo "Preparing NoKVM script..."
curl -fsSL "https://raw.githubusercontent.com/hopingboyz/vms/main/nokvm.sh" -o "$HOME_DIR/nokvm.sh"
cp -f "$HOME_DIR/nokvm.sh" "$HOME_DIR/nokvm.sh.bak"
sed -i "s|https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img|$RELEASE_BASE/jammy-server-cloudimg-arm64.img|g" "$HOME_DIR/nokvm.sh"
sed -i "s|https://cloud-images.ubuntu.com|$RELEASE_BASE|g" "$HOME_DIR/nokvm.sh"
sed -i 's|jammy-server-cloudimg-amd64.img|jammy-server-cloudimg-arm64.img|g' "$HOME_DIR/nokvm.sh"
chmod +x "$HOME_DIR/nokvm.sh"

# 7. Booting from Hard Disk ഹാംഗ് ഒഴിവാക്കാൻ start-vm.sh സജ്ജമാക്കുന്നു
cat << 'EOF' > "$HOME_DIR/start-vm.sh"
#!/bin/bash
set -e

IMG_PATH="${1:-$HOME/jammy-server-cloudimg-arm64.img}"
SEED_ISO="$HOME/cloud-init/seed.iso"
CORES="$(nproc 2>/dev/null || echo 2)"
[ "$CORES" -gt 4 ] && CORES=4
MEM_MB="${2:-1024}"

if [ ! -f "$IMG_PATH" ]; then
    echo "Downloading arm64 cloud image to $IMG_PATH..."
    curl -fL "https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/jammy-server-cloudimg-arm64.img" -o "$IMG_PATH"
fi

if [ ! -f "$SEED_ISO" ]; then
    if command -v cloud-localds >/dev/null 2>&1; then
        cloud-localds "$SEED_ISO" "$HOME/cloud-init/user-data" "$HOME/cloud-init/meta-data"
    elif command -v genisoimage >/dev/null 2>&1; then
        genisoimage -output "$SEED_ISO" -volid cidata -joliet -rock "$HOME/cloud-init/user-data" "$HOME/cloud-init/meta-data"
    fi
fi

ARCH="$(uname -m)"
if [ "$ARCH" = "aarch64" ]; then
    EFI_FD="/usr/share/AAVMF/AAVMF_CODE.fd"
    [ ! -f "$EFI_FD" ] && EFI_FD="$(find /usr/share -name "*AAVMF*CODE*.fd" -o -name "*QEMU_EFI*.fd" 2>/dev/null | head -n 1)"
    DRIVE_ARGS="-drive file=$IMG_PATH,if=virtio,cache=unsafe"
    [ -f "$SEED_ISO" ] && DRIVE_ARGS="$DRIVE_ARGS -drive file=$SEED_ISO,if=virtio,format=raw,readonly=on"
    echo "Booting ARM64 VM (Cores: $CORES, RAM: ${MEM_MB}MB)..."
    exec qemu-system-aarch64 \
        -M virt \
        -cpu max \
        -smp "$CORES" \
        -m "${MEM_MB}M" \
        -bios "$EFI_FD" \
        $DRIVE_ARGS \
        -netdev user,id=net0 \
        -device virtio-net-pci,netdev=net0 \
        -nographic
else
    DRIVE_ARGS="-drive file=$IMG_PATH,if=virtio,cache=unsafe"
    [ -f "$SEED_ISO" ] && DRIVE_ARGS="$DRIVE_ARGS -drive file=$SEED_ISO,if=virtio,format=raw,readonly=on"
    echo "Booting x86_64 VM (Cores: $CORES, RAM: ${MEM_MB}MB)..."
    exec qemu-system-x86_64 \
        -enable-kvm -cpu host 2>/dev/null || exec qemu-system-x86_64 \
        -cpu max \
        -smp "$CORES" \
        -m "${MEM_MB}M" \
        $DRIVE_ARGS \
        -netdev user,id=net0 \
        -device virtio-net-pci,netdev=net0 \
        -nographic
fi
EOF
chmod +x "$HOME_DIR/start-vm.sh"

echo "--------------------------------------------------------"
echo "Setup completed successfully!"
echo "Run: source ~/.bashrc && root"
echo "Inside root shell, run: apt-get update -y && apt-get install -y --allow-unauthenticated wget cloud-image-utils qemu-system-aarch64 qemu-efi-aarch64"
echo "Then boot VM via: bash \$HOME/start-vm.sh"
echo "--------------------------------------------------------"
