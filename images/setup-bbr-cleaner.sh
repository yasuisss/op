#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "请使用 root 权限运行此脚本（例如：sudo bash <(curl -fsSL 你的Raw链接)）"
  exit 1
fi

echo "正在安装 BBRv3 旧内核自动清理工具..."

# 1. 创建清理脚本
cat << 'EOF' > /usr/local/bin/clean-bbr-kernels.sh
#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "请使用 root 权限运行此脚本（例如：sudo $0）"
  exit 1
fi

AUTO_YES=false
if [[ "${1:-}" == "-y" || "${1:-}" == "--yes" ]]; then
  AUTO_YES=true
fi

CURRENT_KERNEL="$(uname -r)"

LATEST_BBR_KERNEL=""
mapfile -t INSTALLED_IMAGES < <(
  dpkg-query -W -f='${Status}\t${Package}\n' 'linux-image-*joeyblog-bbrv3*' 2>/dev/null \
    | awk -F'\t' '$1 == "install ok installed" {print $2}' \
    | sort -V
)

if [[ ${#INSTALLED_IMAGES[@]} -gt 0 ]]; then
  LATEST_PKG="${INSTALLED_IMAGES[-1]}"
  LATEST_BBR_KERNEL="${LATEST_PKG#linux-image-}"
fi

mapfile -t ALL_PKGS < <(
  dpkg-query -W -f='${Status}\t${Package}\n' 'linux-image-*joeyblog-bbrv3*' 'linux-headers-*joeyblog-bbrv3*' 2>/dev/null \
    | awk -F'\t' '$1 ~ /installed|config-files/ {print $2}' \
    | sort -Vu
)

TO_REMOVE=()
for pkg in "${ALL_PKGS[@]}"; do
  ver="${pkg#linux-image-}"
  ver="${ver#linux-headers-}"
  if [[ "$ver" == "$CURRENT_KERNEL" || "$ver" == "$LATEST_BBR_KERNEL" ]]; then
    continue
  fi
  TO_REMOVE+=("$pkg")
done

echo "当前运行内核: $CURRENT_KERNEL"
echo "最新 BBRv3 内核: ${LATEST_BBR_KERNEL:-未检测到}"
echo "----------------------------------------"

if [[ ${#TO_REMOVE[@]} -eq 0 ]]; then
  echo "没有发现可清理的旧版 joeyblog-bbrv3 内核或头文件。"
  exit 0
fi

echo "以下旧版内核/头文件将被彻底清理（共 ${#TO_REMOVE[@]} 个）："
printf '  - %s\n' "${TO_REMOVE[@]}"
echo "----------------------------------------"

if [[ "$AUTO_YES" == false ]]; then
  read -r -p "确认清理以上包吗？[y/N] " confirm
  if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
    echo "已取消操作。"
    exit 0
  fi
fi

apt-get purge -y "${TO_REMOVE[@]}"
apt-get autoremove --purge -y
update-grub

echo "----------------------------------------"
echo "清理完成！当前根分区占用情况："
df -h /
EOF
chmod +x /usr/local/bin/clean-bbr-kernels.sh

# 2. 创建重启后单次清理的 systemd 服务
cat << 'EOF' > /etc/systemd/system/clean-bbr-once.service
[Unit]
Description=Clean old joeyblog-bbrv3 kernels once after reboot
After=local-fs.target
ConditionPathExists=/var/lib/bbr-clean-pending

[Service]
Type=oneshot
ExecStart=/usr/local/bin/clean-bbr-kernels.sh -y
ExecStartPost=/bin/rm -f /var/lib/bbr-clean-pending

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable clean-bbr-once.service

# 3. 创建升级封装命令 update-bbr
cat << 'EOF' > /usr/local/bin/update-bbr
#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "请使用 root 权限运行（例如：sudo s）"
  exit 1
fi

touch /var/lib/bbr-clean-pending
bash <(curl -fsSL https://raw.githubusercontent.com/byJoey/Actions-bbr-v3/main/install.sh)
EOF
chmod +x /usr/local/bin/update-bbr

# 4. 创建短命令软链接
ln -sf /usr/local/bin/update-bbr /usr/local/bin/s
ln -sf /usr/local/bin/clean-bbr-kernels.sh /usr/local/bin/s.sh

# 5. 清理不再需要的依赖包
echo "正在清理不再需要的依赖包 (apt autoremove)..."
apt-get autoremove -y

echo "========================================"
echo "安装完成！日常快捷命令："
echo "1. 升级 BBRv3（重启后自动清理旧内核）：sudo s"
echo "2. 手动立即清理现有旧内核：sudo s.sh"
echo "========================================"
