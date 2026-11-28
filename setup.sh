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

# 1. Host-ൽ തന്നെ cloud image ഇല്ലെങ്കിൽ ഡൗൺലോഡ് ചെയ്യുന്നു (PRoot-നുള്ളിലെ 443 block ഒഴിവാക്കാൻ)
if [ ! -s "$IMG_PATH" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 Cloud Image to $IMG_PATH..."
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 2 "$IMG_URL" -o "$IMG_PATH" || true
    elif command -v wget >/dev/null 2>&1; then
        wget -t 2 -O "$IMG_PATH" "$IMG_URL" || true
    fi
fi

# 2. PRoot aarch64 ബൈനറി ഡൗൺലോഡ് ചെയ്ത് സജ്ജമാക്കുന്നു
if [ ! -x "$PROOT_BIN" ]; then
    echo "Downloading PRoot aarch64..."
    curl -fL "$RELEASE_BASE/proot-aarch64" -o "$ROOT_DIR/proot-aarch64"
    chmod +x "$ROOT_DIR/proot-aarch64"
    cp -f "$ROOT_DIR/proot-aarch64" "$PROOT_BIN"
    chmod +x "$PROOT_BIN"
fi

# 3. Ubuntu 22.04 ARM64 RootFS ഡൗൺലോഡ് ചെയ്ത് എക്സ്ട്രാക്റ്റ് ചെയ്യുന്നു
if [ ! -x "$ROOT_DIR/rootfs/bin/bash" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 RootFS..."
    curl -fL "$RELEASE_BASE/ubuntu-base-22.04-base-arm64.tar.gz" -o "$ROOT_DIR/rootfs.tar.gz"
    tar -xzf "$ROOT_DIR/rootfs.tar.gz" -C "$ROOT_DIR/rootfs"
fi

# 4. DNS, Locale, കൂടാതെ gpg ഇല്ലാതെ apt പ്രവർത്തിക്കാനുള്ള APT കോൺഫിഗറേഷൻ
mkdir -p "$ROOT_DIR/rootfs/etc/apt/apt.conf.d"
echo "nameserver 8.8.8.8" > "$ROOT_DIR/rootfs/etc/resolv.conf"
chmod -R a+r "$ROOT_DIR/rootfs/etc/apt/trusted.gpg.d/" 2>/dev/null || true
cat << 'EOF' > "$ROOT_DIR/rootfs/etc/apt/apt.conf.d/99unauthenticated"
APT::Get::AllowUnauthenticated "true";
Acquire::AllowInsecureRepositories "true";
Acquire::AllowDowngradeToInsecureRepositories "true";
EOF

# 5. Cloud-Init കോൺഫിഗറേഷൻ ഫയലുകൾ ($HOME/cloud-init) തയ്യാറാക്കുന്നു
cat << 'EOF' > "$HOME_DIR/cloud-init/meta-data"
instance-id: domcloud-aarch64-01
local-hostname: ubuntu-aarch64
EOF

cat << 'EOF' > "$HOME_DIR/cloud-init/user-data"
#cloud-config
hostname: ubuntu-aarch64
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

# 6. ഏത് DOM Cloud യൂസറിലും ($HOME) പ്രവർത്തിക്കുന്ന root alias ക്രമീകരിക്കുന്നു
ALIAS_CMD="alias root='export LC_ALL=C LANG=C; PROOT_TMP_DIR=\"\$HOME\" $PROOT_BIN -0 -r $ROOT_DIR/rootfs -b /dev -b /proc -b /sys -b $HOME_DIR:$HOME_DIR -w /root /bin/bash --login'"
sed -i '/^alias root=/d' "$HOME_DIR/.bashrc"
echo "$ALIAS_CMD" >> "$HOME_DIR/.bashrc"

# 7. NoKVM സ്ക്രിപ്റ്റ് ഡൗൺലോഡ് ചെയ്ത് arm64 ഇമേജ് ലിങ്ക് സെറ്റ് ചെയ്യുന്നു
echo "Preparing NoKVM script..."
curl -fsSL "https://raw.githubusercontent.com/hopingboyz/vms/main/nokvm.sh" -o "$HOME_DIR/nokvm.sh" || true
if [ -f "$HOME_DIR/nokvm.sh" ]; then
    cp -f "$HOME_DIR/nokvm.sh" "$HOME_DIR/nokvm.sh.bak"
    sed -i "s|https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img|$IMG_URL|g" "$HOME_DIR/nokvm.sh"
    sed -i "s|https://cloud-images.ubuntu.com|$RELEASE_BASE|g" "$HOME_DIR/nokvm.sh"
    sed -i 's|jammy-server-cloudimg-amd64.img|jammy-server-cloudimg-arm64.img|g' "$HOME_DIR/nokvm.sh"
    chmod +x "$HOME_DIR/nokvm.sh"
fi

# 8. Host download fallback ഉം cloud-init seed ഉം ഉള്ള vps.sh സജ്ജമാക്കുന്നു
cat << 'EOF' > "$HOME_DIR/vps.sh"
#!/bin/bash
set -e
export LC_ALL=C LANG=C

HOME_DIR="$HOME"
IMG_PATH="${1:-$HOME_DIR/jammy-server-cloudimg-arm64.img}"
SEED_ISO="$HOME_DIR/cloud-init/seed.iso"
USER_DATA="$HOME_DIR/cloud-init/user-data"
META_DATA="$HOME_DIR/cloud-init/meta-data"
IMG_URL="https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/jammy-server-cloudimg-arm64.img"

if [ ! -s "$IMG_PATH" ]; then
    echo "Cloud image not found at $IMG_PATH. Attempting download..."
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 2 "$IMG_URL" -o "$IMG_PATH" || true
    elif command -v wget >/dev/null 2>&1; then
        wget -t 2 -O "$IMG_PATH" "$IMG_URL" || true
    fi
fi

if [ ! -s "$IMG_PATH" ]; then
    echo "Error: Could not download $IMG_PATH inside PRoot."
    echo "Exit root shell and run on host:"
    echo "  curl -fL \"$IMG_URL\" -o \"\$HOME/jammy-server-cloudimg-arm64.img\""
    echo "Then run 'root' and 'bash \$HOME/vps.sh' again."
    exit 1
fi

if ! command -v qemu-system-aarch64 >/dev/null 2>&1; then
    echo "Installing qemu-system-aarch64 and UEFI firmware..."
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-unauthenticated curl genisoimage qemu-system-aarch64 qemu-efi-aarch64 || true
fi

if [ ! -f "$SEED_ISO" ] && [ -f "$USER_DATA" ] && [ -f "$META_DATA" ]; then
    if command -v cloud-localds >/dev/null 2>&1; then
        cloud-localds "$SEED_ISO" "$USER_DATA" "$META_DATA" || true
    elif command -v genisoimage >/dev/null 2>&1; then
        genisoimage -output "$SEED_ISO" -volid cidata -joliet -rock "$USER_DATA" "$META_DATA" || true
    fi
fi

EFI_FD="/usr/share/AAVMF/AAVMF_CODE.fd"
[ ! -f "$EFI_FD" ] && EFI_FD="$(find /usr/share -name "*AAVMF*CODE*.fd" -o -name "*QEMU_EFI*.fd" 2>/dev/null | head -n 1)"
if [ -z "$EFI_FD" ]; then
    echo "Error: ARM64 UEFI firmware not found. Check qemu-efi-aarch64 installation."
    exit 1
fi

CORES="$(nproc 2>/dev/null || echo 2)"
[ "$CORES" -gt 4 ] && CORES=4
MEM_MB="${2:-1024}"

DRIVE_ARGS="-drive file=$IMG_PATH,if=virtio,cache=unsafe"
[ -f "$SEED_ISO" ] && DRIVE_ARGS="$DRIVE_ARGS -drive file=$SEED_ISO,if=virtio,format=raw,readonly=on"

echo "========================================================"
echo "Booting ARM64 VM (Cores: $CORES, RAM: ${MEM_MB}MB)..."
echo "Login: root / root123"
echo "Exit QEMU console: Ctrl+A then X"
echo "========================================================"

exec qemu-system-aarch64 \
    -M virt \
    -cpu max \
    -smp "$CORES" \
    -m "${MEM_MB}M" \
    -bios "$EFI_FD" \
    $DRIVE_ARGS \
    -netdev user,id=net0,hostfwd=tcp::2222-:22 \
    -device virtio-net-pci,netdev=net0 \
    -nographic
EOF
chmod +x "$HOME_DIR/vps.sh"

echo "--------------------------------------------------------"
echo "Setup completed successfully!"
echo "If jammy-server-cloudimg-arm64.img did not download inside PRoot, run on host:"
echo "  curl -fL \"$IMG_URL\" -o \"\$HOME/jammy-server-cloudimg-arm64.img\""
echo "Then run: source ~/.bashrc && root && bash \$HOME/vps.sh"
echo "--------------------------------------------------------"
