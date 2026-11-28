#!/bin/bash
set -e

echo "Starting deployment of PRoot Ubuntu and VM setup..."

HOME_DIR="$HOME"
ROOT_DIR="$HOME_DIR/ubuntu-root"
PROOT_BIN="$ROOT_DIR/usr/local/bin/proot"

mkdir -p "$ROOT_DIR/usr/local/bin" "$ROOT_DIR/rootfs"
cd "$ROOT_DIR"

# 1. aarch64 PRoot ബൈനറി എടുക്കുന്നു
if [ ! -x "$PROOT_BIN" ]; then
    echo "Downloading PRoot aarch64..."
    curl -fL "https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/proot-aarch64" -o "$ROOT_DIR/proot-aarch64" || \
    curl -fL "https://github.com/termux/proot-bin/raw/master/proot-aarch64" -o "$ROOT_DIR/proot-aarch64" || \
    curl -fL "https://raw.githubusercontent.com/dxdiag32/proot-static/main/proot-aarch64" -o "$ROOT_DIR/proot-aarch64"
    chmod +x "$ROOT_DIR/proot-aarch64"
    cp -f "$ROOT_DIR/proot-aarch64" "$PROOT_BIN"
    chmod +x "$PROOT_BIN"
fi

# 2. നിങ്ങളുടെ റിലീസിലെ ubuntu-base-22.04-base-arm64.tar.gz ഡൗൺലോഡ് ചെയ്ത് എക്സ്ട്രാക്റ്റ് ചെയ്യുന്നു
if [ ! -x "$ROOT_DIR/rootfs/bin/bash" ]; then
    echo "Downloading Ubuntu 22.04 ARM64 RootFS..."
    curl -fL "https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/ubuntu-base-22.04-base-arm64.tar.gz" -o "$ROOT_DIR/rootfs.tar.gz"
    tar -xzf "$ROOT_DIR/rootfs.tar.gz" -C "$ROOT_DIR/rootfs"
fi

mkdir -p "$ROOT_DIR/rootfs/etc"
echo "nameserver 8.8.8.8" > "$ROOT_DIR/rootfs/etc/resolv.conf"

# 3. ഏത് DOM Cloud യൂസറിലും ($HOME) പ്രവർത്തിക്കുന്ന root alias ക്രമീകരിക്കുന്നു
ALIAS_CMD="alias root='PROOT_TMP_DIR=\"\$HOME\" $PROOT_BIN -0 -r $ROOT_DIR/rootfs -b /dev -b /proc -b /sys -b $HOME_DIR:$HOME_DIR -w /root /bin/bash --login'"
sed -i '/^alias root=/d' "$HOME_DIR/.bashrc"
echo "$ALIAS_CMD" >> "$HOME_DIR/.bashrc"

# 4. NoKVM സ്ക്രിപ്റ്റ് ഡൗൺലോഡ് ചെയ്ത് jammy-server-cloudimg-arm64.img ലിങ്ക് സെറ്റ് ചെയ്യുന്നു
echo "Preparing NoKVM script..."
curl -fsSL "https://raw.githubusercontent.com/hopingboyz/vms/main/nokvm.sh" -o "$HOME_DIR/nokvm.sh"
cp -f "$HOME_DIR/nokvm.sh" "$HOME_DIR/nokvm.sh.bak"
sed -i 's|https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img|https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/jammy-server-cloudimg-arm64.img|g' "$HOME_DIR/nokvm.sh"
sed -i 's|https://cloud-images.ubuntu.com|https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu|g' "$HOME_DIR/nokvm.sh"
sed -i 's|jammy-server-cloudimg-amd64.img|jammy-server-cloudimg-arm64.img|g' "$HOME_DIR/nokvm.sh"
chmod +x "$HOME_DIR/nokvm.sh"

echo "--------------------------------------------------------"
echo "Setup completed successfully!"
echo "Now run: source ~/.bashrc && root"
echo "Inside root shell, run: bash \$HOME/nokvm.sh"
echo "--------------------------------------------------------"
