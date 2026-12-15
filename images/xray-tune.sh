#!/usr/bin/env bash
set -euo pipefail

# 检查 root 权限
if [[ $EUID -ne 0 ]]; then
    echo "错误：请使用 root 权限运行此脚本 (sudo bash $0)"
    exit 1
fi

TOTAL_MEM=$(free -m | awk '/^Mem:/{print $2}')
echo "=================================================="
echo "  Debian/Ubuntu Xray 内核与 zram 一键调优"
echo "  当前检测到物理内存：约 ${TOTAL_MEM} MB"
echo "=================================================="
echo "请选择 VPS 内存档位："
echo "  1) 512MB 内存 (单连接缓冲区 4MB，极致防 OOM)"
echo "  2) 1GB   内存 (单连接缓冲区 8MB，均衡转发)"
echo "  3) 2GB   内存 (单连接缓冲区 16MB，高带宽大并发)"
echo "  0) 退出"
read -rp "请输入选项 [1-3]: " MEM_CHOICE

case "$MEM_CHOICE" in
    1)
        TIER="512MB"
        RMEM_DEF=65536
        WMEM_DEF=65536
        BUF_MAX=4194304        # 4MB
        TCP_RMEM="4096 65536 4194304"
        TCP_WMEM="4096 65536 4194304"
        SOMAXCONN=2048
        BACKLOG=4096
        TW_BUCKETS=32768
        FIN_TIMEOUT=10
        FILE_MAX=262144
        ZRAM_PERCENT=75        # 约 384MB 压缩池
        SWAPPINESS_ZRAM=60
        VFS_PRESSURE=150
        JOURNAL_SYS="30M"
        JOURNAL_RUN="15M"
        ;;
    2)
        TIER="1GB"
        RMEM_DEF=131072
        WMEM_DEF=131072
        BUF_MAX=8388608        # 8MB
        TCP_RMEM="4096 65536 8388608"
        TCP_WMEM="4096 65536 8388608"
        SOMAXCONN=4096
        BACKLOG=8192
        TW_BUCKETS=65536
        FIN_TIMEOUT=10
        FILE_MAX=524288
        ZRAM_PERCENT=50        # 约 512MB 压缩池
        SWAPPINESS_ZRAM=60
        VFS_PRESSURE=150
        JOURNAL_SYS="50M"
        JOURNAL_RUN="30M"
        ;;
    3)
        TIER="2GB"
        RMEM_DEF=262144
        WMEM_DEF=262144
        BUF_MAX=16777216       # 16MB
        TCP_RMEM="4096 87380 16777216"
        TCP_WMEM="4096 65536 16777216"
        SOMAXCONN=8192
        BACKLOG=16384
        TW_BUCKETS=131072
        FIN_TIMEOUT=15
        FILE_MAX=1048576
        ZRAM_PERCENT=50        # 约 1GB 压缩池
        SWAPPINESS_ZRAM=40
        VFS_PRESSURE=100
        JOURNAL_SYS="100M"
        JOURNAL_RUN="50M"
        ;;
    0)
        echo "已退出。"
        exit 0
        ;;
    *)
        echo "无效选项，退出脚本。"
        exit 1
        ;;
esac

echo ""
read -rp "是否开启并配置 zram 内存压缩？(推荐 ${TIER} 设为 ${ZRAM_PERCENT}% zstd) [y/N]: " ENABLE_ZRAM

if [[ "$ENABLE_ZRAM" =~ ^[Yy]$ ]]; then
    SWAPPINESS=$SWAPPINESS_ZRAM
else
    SWAPPINESS=10
fi

echo ""
echo "[1/4] 正在写入 ${TIER} 档位 sysctl 网络内核参数..."
cat << SYSCTL_EOF > /etc/sysctl.d/99-xray-tuning.conf
# ==============================================================================
# Xray 流量转发与高并发网络内核优化 (${TIER} 内存档位)
# ==============================================================================

# 1. 核心拥塞控制与队列调度
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr

# 2. 开启 IPv4 / IPv6 流量转发
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv6.conf.default.forwarding = 1

# 3. 套接字缓冲区
net.core.rmem_default = ${RMEM_DEF}
net.core.wmem_default = ${WMEM_DEF}
net.core.rmem_max = ${BUF_MAX}
net.core.wmem_max = ${BUF_MAX}
net.ipv4.tcp_rmem = ${TCP_RMEM}
net.ipv4.tcp_wmem = ${TCP_WMEM}
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192

# 4. 并发连接队列与端口复用
net.core.somaxconn = ${SOMAXCONN}
net.core.netdev_max_backlog = ${BACKLOG}
net.ipv4.tcp_max_syn_backlog = ${SOMAXCONN}
net.ipv4.tcp_max_tw_buckets = ${TW_BUCKETS}
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = ${FIN_TIMEOUT}
net.ipv4.ip_local_port_range = 10240 65535

# 5. TCP 传输特性与长连接保活
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl =
