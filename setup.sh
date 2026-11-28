#!/bin/bash
set -e

echo "Starting deployment of PRoot Ubuntu and VM setup..."

# 1. ഹോം ഡയറക്ടറിയിലേക്ക് മാറുന്നു
cd ~

# 2. PRoot എൻവയോൺമെന്റ് ഡൗൺലോഡ് ചെയ്ത് സെറ്റ് ചെയ്യുന്നു
mkdir -p ~/ubuntu-root
cd ~/ubuntu-root

if [ ! -f "proot-aarch64" ]; then
    echo "Downloading PRoot aarch64..."
    curl -L https://raw.githubusercontent.com/dxdiag32/proot-static/main/proot-aarch64 -o proot-aarch64
    chmod +x proot-aarch64
fi

# 3. ARM64 Ubuntu RootFS ഡൗൺലോഡ് ചെയ്ത് എക്സ്ട്രാക്റ്റ് ചെയ്യുന്നു
if [ ! -f "rootfs.tar.gz" ]; then
    echo "Downloading Ubuntu ARM64 RootFS..."
    curl -L "https://github.com/Albinnn07/Ubuntu/releases/download/ubuntu/ubuntu-base-22.04.5-base-arm64.tar.gz" -o rootfs.tar.gz
    mkdir -p rootfs
    tar -xzf rootfs.tar.gz -C rootfs
    echo "nameserver 8.8.8.8" > rootfs/etc/resolv.conf
fi

# 4. Alias സെറ്റ് ചെയ്യുന്നു (റൂട്ടിലേക്ക് എളുപ്പത്തിൽ കയറാൻ)
echo "Setting up root alias in ~/.bashrc..."
ALIAS_CMD="alias root='PROOT_TMP_DIR=\"\$HOME\" /home/jupytervps/ubuntu-root/usr/local/bin/proot -0 -r /home/jupytervps/ubuntu-root -b /dev -b /proc -b /sys -w /root /bin/bash --login'"
if ! grep -q "alias root=" ~/.bashrc; then
    echo "$ALIAS_CMD" >> ~/.bashrc
fi

# 5. Fixing proot binary inside rootfs
mkdir -p ~/ubuntu-root/usr/local/bin
cp -f ~/ubuntu-root/proot-aarch64 ~/ubuntu-root/usr/local/bin/proot
chmod +x ~/ubuntu-root/usr/local/bin/proot

# 6. NoKVM സ്ക്രിപ്റ്റ് തയ്യാറാക്കുന്നു
echo "Preparing NoKVM script..."
cd ~
curl -fsSL https://raw.githubusercontent.com/hopingboyz/vms/main/nokvm.sh -o nokvm.sh
# DNS and permissions fix
chmod +x nokvm.sh

echo "--------------------------------------------------------"
echo "Setup completed successfully!"
echo "To enter the PRoot Ubuntu environment, simply type: root"
echo "Then you can run your VM script using: ./nokvm.sh"
echo "--------------------------------------------------------"
