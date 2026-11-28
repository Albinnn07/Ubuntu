#!/usr/bin/env bash
set -euo pipefail

# Core VM Settings
VM_NAME="${VM_NAME:-cloudgen-arm64}"
VM_CPU="4"
VM_RAM="8G"
VM_DISK_SIZE="${VM_DISK_SIZE:-20G}"
SSH_HOST_PORT="${SSH_HOST_PORT:-2222}"

# Fast mirror & DNS settings for ARM64 Ubuntu ports
FAST_MIRROR="${FAST_MIRROR:-http://mirror.in.th/ubuntu-ports/}"
FALLBACK_MIRROR="${FALLBACK_MIRROR:-http://ports.ubuntu.com/ubuntu-ports/}"
DNS_PRIMARY="${DNS_PRIMARY:-1.1.1.1}"
DNS_SECONDARY="${DNS_SECONDARY:-8.8.8.8}"

IMG_URL="https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-arm64.img"
WORK_DIR="$HOME/${VM_NAME}-vm"
BASE_IMG="$WORK_DIR/jammy-server-cloudimg-arm64.img"
DISK_IMG="$WORK_DIR/${VM_NAME}.qcow2"
SEED_ISO="$WORK_DIR/seed.iso"
USER_DATA="$WORK_DIR/user-data"
META_DATA="$WORK_DIR/meta-data"
PID_FILE="$WORK_DIR/qemu.pid"
LOG_FILE="$WORK_DIR/qemu.log"

mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

install_host_deps() {
  local pkgs=()
  command -v qemu-system-aarch64 >/dev/null 2>&1 || pkgs+=(qemu-system-aarch64 qemu-efi-aarch64)
  command -v qemu-img >/dev/null 2>&1 || pkgs+=(qemu-utils)
  command -v cloud-localds >/dev/null 2>&1 || pkgs+=(cloud-image-utils)
  command -v curl >/dev/null 2>&1 || pkgs+=(curl)

  if [ "${#pkgs[@]}" -gt 0 ]; then
    echo "[*] Installing required host packages: ${pkgs[*]}"
    sudo apt-get update -y
    DEBIAN_FRONTEND=noninteractive sudo apt-get install -y --no-install-recommends "${pkgs[@]}"
  fi
}

prepare_disk() {
  if [ ! -f "$BASE_IMG" ]; then
    echo "[*] Downloading Ubuntu 22.04 ARM64 cloud image..."
    curl -L --fail -C - -o "$BASE_IMG" "$IMG_URL"
  fi

  if [ ! -f "$DISK_IMG" ]; then
    echo "[*] Creating ${VM_DISK_SIZE} QCOW2 disk..."
    qemu-img create -f qcow2 -F qcow2 -b "$BASE_IMG" "$DISK_IMG" "$VM_DISK_SIZE"
  fi
}

prepare_cloud_init() {
  cat >"$META_DATA" <<EOF
instance-id: ${VM_NAME}-01
local-hostname: ${VM_NAME}
EOF

  cat >"$USER_DATA" <<EOF
#cloud-config
hostname: ${VM_NAME}
manage_etc_hosts: true
ssh_pwauth: true
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: false
    plain_text_passwd: ubuntu
write_files:
  - path: /etc/resolv.conf
    permissions: '0644'
    content: |
      nameserver ${DNS_PRIMARY}
      nameserver ${DNS_SECONDARY}
  - path: /usr/local/bin/fast-mirror.sh
    permissions: '0755'
    content: |
      #!/usr/bin/env bash
      set -e
      cat >/etc/resolv.conf <<DNS
      nameserver ${DNS_PRIMARY}
      nameserver ${DNS_SECONDARY}
      DNS
      if [ -f /etc/apt/sources.list ]; then
        cp -n /etc/apt/sources.list /etc/apt/sources.list.bak || true
        sed -i "s|http://ports.ubuntu.com/ubuntu-ports/|${FAST_MIRROR}|g; s|http://ports.ubuntu-ports.com/ubuntu-ports/|${FAST_MIRROR}|g" /etc/apt/sources.list
      fi
      apt-get update -y || {
        echo "[!] Fast mirror failed, switching to fallback mirror..."
        sed -i "s|${FAST_MIRROR}|${FALLBACK_MIRROR}|g" /etc/apt/sources.list
        apt-get update -y
      }
runcmd:
  - /usr/local/bin/fast-mirror.sh
EOF

  cloud-localds "$SEED_ISO" "$USER_DATA" "$META_DATA"
}

find_efi_vars() {
  local vars_src="/usr/share/AAVMF/AAVMF_VARS.fd"
  local vars_dst="$WORK_DIR/AAVMF_VARS.fd"
  if [ -f "$vars_src" ] && [ ! -f "$vars_dst" ]; then
    cp "$vars_src" "$vars_dst"
  fi
  if [ -f "/usr/share/AAVMF/AAVMF_CODE.fd" ] && [ -f "$vars_dst" ]; then
    echo "-drive if=pflash,format=raw,readonly=on,file=/usr/share/AAVMF/AAVMF_CODE.fd -drive if=pflash,format=raw,file=$vars_dst"
  fi
}

start_vm_bg() {
  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    echo "[!] VM already running with PID $(cat "$PID_FILE")."
    return 0
  fi

  local efi_args
  efi_args="$(find_efi_vars)"

  echo "[*] Starting ${VM_NAME} in background (CPU=${VM_CPU}, RAM=${VM_RAM}, TCG, SSH port ${SSH_HOST_PORT} -> 22)..."
  nohup qemu-system-aarch64 \
    -machine virt,accel=tcg \
    -cpu cortex-a72 \
    -smp "${VM_CPU}" \
    -m "${VM_RAM}" \
    $efi_args \
    -drive file="$DISK_IMG",format=qcow2,if=none,id=hd0 \
    -device virtio-blk-pci,drive=hd0 \
    -cdrom "$SEED_ISO" \
    -netdev user,id=net0,hostfwd=tcp::"${SSH_HOST_PORT}"-:22 \
    -device virtio-net-pci,netdev=net0 \
    -nographic \
    >"$LOG_FILE" 2>&1 < /dev/null &

  echo $! >"$PID_FILE"
  echo "[+] VM started in background. PID: $(cat "$PID_FILE")"
  echo "[+] Console log: $LOG_FILE"
}

stop_vm() {
  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    kill "$(cat "$PID_FILE")"
    rm -f "$PID_FILE"
    echo "[+] VM stopped."
  else
    echo "[!] No running VM PID found."
  fi
}

status_vm() {
  ps aux | grep "[q]emu-system-aarch64" || echo "[!] No QEMU process running."
  echo "--- RAM & CPU on host ---"
  free -h
  nproc
}

menu() {
  install_host_deps
  prepare_disk
  prepare_cloud_init

  while true; do
    echo ""
    echo "=== ${VM_NAME} Manager (4 vCPU | 8G RAM | TCG) ==="
    echo "1) Start VM in background"
    echo "2) Stop VM"
    echo "3) Check status & processes"
    echo "4) Tail QEMU console log"
    echo "5) Exit"
    read -rp "Choose [1-5]: " choice
    case "$choice" in
      1) start_vm_bg ;;
      2) stop_vm ;;
      3) status_vm ;;
      4) tail -n 40 "$LOG_FILE" ;;
      5) exit 0 ;;
      *) echo "Invalid option." ;;
    esac
  done
}

case "${1:-menu}" in
  start)
    install_host_deps
    prepare_disk
    prepare_cloud_init
    start_vm_bg
    ;;
  stop) stop_vm ;;
  status) status_vm ;;
  *) menu ;;
esac
