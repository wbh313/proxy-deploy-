#!/usr/bin/env bash
#===============================================================================
# 🛡️  双跳代理架构 — 全自动终极版 v3.0
#===============================================================================

set -euo pipefail
trap 'echo -e "\n${RED}❌ 安装中断${NC}"; exit 1' ERR

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'
BLUE='\033[0;34m'; PURPLE='\033[0;35m'; CYAN='\033[0;36m'
WHITE='\033[1;37m'; GRAY='\033[0;90m'; NC='\033[0m'
BOLD='\033[1m'

OK()   { echo -e "  ${GREEN}✅${NC} $1"; }
FAIL() { echo -e "  ${RED}❌${NC} $1"; }
WARN() { echo -e "  ${YELLOW}⚠️${NC} $1"; }
INFO() { echo -e "  ${CYAN}ℹ️${NC} $1"; }
STEP() { echo -e "\n${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}\n  ${BOLD}${PURPLE}▶ $1${NC}\n${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}\n"; }
ASK()  { echo -en "  ${CYAN}➜${NC} $1: "; }
HR()   { echo -e "${GRAY}$(printf '─%.0s' $(seq 1 58))${NC}"; }

BANNER() {
    clear
    echo -e "${CYAN}"
    echo "╔══════════════════════════════════════════════════════════════════╗"
    echo "║                                                                  ║"
    echo "║     🛡️  双跳代理架构 — 全自动终极版 v3.0                      ║"
    echo "║                                                                  ║"
    echo "║     🔷 架构: macOS → 中转机 → 落地机 → 互联网                 ║"
    echo "║     🔷 协议: VLESS+REALITY + WireGuard 双重封装               ║"
    echo "║     🔷 特点: 零配置 · 全自动 · 一键部署                        ║"
    echo "║                                                                  ║"
    echo "╚══════════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
}

INSTALL_DEPS() {
    STEP "安装系统依赖"
    
    export DEBIAN_FRONTEND=noninteractive
    
    INFO "更新软件包..."
    apt update -qq 2>&1 | grep -v "^Reading\|^Get\|^Hit" || true
    
    INFO "安装基础软件..."
    apt install -y -qq curl wget unzip git gnupg lsb-release bc jq dnsutils net-tools ufw software-properties-common 2>&1 | grep -v "^Reading\|^Get\|^Hit\|^Selecting\|^Preparing\|^Unpacking" || true
    
    INFO "安装 WireGuard..."
    apt install -y -qq wireguard wireguard-tools 2>&1 | grep -v "^Reading\|^Get\|^Hit\|^Selecting\|^Unpacking" || true
    
    INFO "安装 Xray..."
    if ! command -v /usr/local/xray/xray &>/dev/null; then
        local tmp="/tmp/xray-$$"
        mkdir -p "$tmp"
        local arch
        case $(uname -m) in
            x86_64)  arch="64" ;;
            aarch64) arch="arm64-v8a" ;;
            armv7l)  arch="armv7" ;;
            *)       echo "不支持的架构: $(uname -m)"; exit 1 ;;
        esac
        
        local ver="v24.11.30"
        local url="https://github.com/XTLS/Xray-core/releases/download/${ver}/Xray-linux-${arch}.zip"
        
        curl -fsSL "$url" -o "$tmp/xray.zip" || \
        curl -fsSL "https://github.moeyy.xyz/https://github.com/XTLS/Xray-core/releases/download/${ver}/Xray-linux-${arch}.zip" -o "$tmp/xray.zip"
        
        unzip -q "$tmp/xray.zip" -d /usr/local/xray/
        chmod +x /usr/local/xray/xray
        rm -rf "$tmp"
    fi
    
    timedatectl set-timezone Asia/Shanghai 2>/dev/null || true
    OK "所有依赖安装完成"
}

GEN_KEYS() {
    local keys; keys=$(/usr/local/xray/xray x25519 2>/dev/null)
    XRAY_PRIV=$(echo "$keys" | grep "Private key:" | awk '{print $3}')
    XRAY_PUB=$(echo "$keys" | grep "Public key:" | awk '{print $3}')
    WG_PRIV=$(wg genkey)
    WG_PUB=$(echo "$WG_PRIV" | wg pubkey)
    UUID=$(cat /proc/sys/kernel/random/uuid)
    REALITY_SNI="www.microsoft.com"
    SHORT_ID=$(openssl rand -hex 8)
    WG_SUBNET="10.88.88.0/24"
    WG_PORT="51820"
}

GET_PUBLIC_IP() {
    curl -4 -s --connect-timeout 5 ifconfig.me 2>/dev/null || \
    curl -4 -s --connect-timeout 5 ipinfo.io/ip 2>/dev/null || \
    curl -4 -s --connect-timeout 5 icanhazip.com 2>/dev/null || \
    echo "unknown"
}

DEPLOY_TRANSIT() {
    local LANDING_IP="$1"
    
    STEP "🚀 部署中转机"
    GEN_KEYS
    
    [[ $EUID -ne 0 ]] && { FAIL "需要 root 权限"; exit 1; }
    
    [[ -f /etc/xray/config.json ]] && cp /etc/xray/config.json "/etc/xray/config.json.bak.$(date +%Y%m%d%H%M%S)"
    [[ -f /etc/wireguard/wg0.conf ]] && cp /etc/wireguard/wg0.conf "/etc/wireguard/wg0.conf.bak.$(date +%Y%m%d%H%M%S)"
    
    INFO "配置 WireGuard 服务端..."
    mkdir -p /etc/wireguard
    local IFACE; IFACE=$(ip route | grep default | awk '{print $5}' | head -1)
    
    cat > /etc/wireguard/wg0.conf << WGEOF
[Interface]
PrivateKey = ${WG_PRIV}
Address = 10.88.88.1/24
ListenPort = ${WG_PORT}
PostUp = iptables -A FORWARD -i wg0 -j ACCEPT
PostUp = iptables -A FORWARD -o wg0 -j ACCEPT
PostUp = iptables -t nat -A POSTROUTING -o ${IFACE} -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT
PostDown = iptables -D FORWARD -o wg0 -j ACCEPT
PostDown = iptables -t nat -D POSTROUTING -o ${IFACE} -j MASQUERADE

[Peer]
PublicKey = ${LANDING_WG_PUB:-REPLACE_WITH_LANDING_PUB}
Endpoint = ${LANDING_IP}:${WG_PORT}
AllowedIPs = 10.88.88.2/32
PersistentKeepalive = 25
WGEOF
    chmod 600 /etc/wireguard/wg0.conf
    
    INFO "配置 Xray (VLESS+REALITY)..."
    mkdir -p /etc/xray /var/log/xray
    
    cat > /etc/xray/config.json << XRAYEOF
{
  "log": {
    "access": "/var/log/xray/access.log",
    "error": "/var/log/xray/error.log",
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "clients": [{"id": "${UUID}", "flow": "xtls-rprx-vision"}],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_SNI}:443",
          "xver": 0,
          "serverNames": ["${REALITY_SNI}", "www.microsoft.com", "www.apple.com", "www.bing.com"],
          "privateKey": "${XRAY_PRIV}",
          "shortIds": ["${SHORT_ID}", ""]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"],
        "routeOnly": false
      }
    },
    {
      "listen": "0.0.0.0",
      "port": 2053,
      "protocol": "vless",
      "settings": {
        "clients": [{"id": "${UUID}", "level": 0}],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_SNI}:443",
          "xver": 0,
          "serverNames": ["${REALITY_SNI}"],
          "privateKey": "${XRAY_PRIV}",
          "shortIds": ["${SHORT_ID}"]
        }
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "wireguard",
      "settings": {
        "address": ["10.88.88.2"],
        "workers": 2,
        "secretKey": "${WG_PRIV}",
        "peer": [{"publicKey": "${LANDING_WG_PUB:-REPLACE_WITH_LANDING_PUB}", "endpoint": "${LANDING_IP}:${WG_PORT}"}],
        "localAddress": ["10.88.88.1/32"],
        "mtu": 1420
      }
    },
    {"protocol": "freedom", "tag": "direct"},
    {"protocol": "blackhole", "tag": "block"}
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
      {"type": "field", "ip": ["geoip:private"], "outboundTag": "direct"},
      {"type": "field", "protocol": ["bittorrent"], "outboundTag": "block"}
    ]
  }
}
XRAYEOF

    cat > /etc/systemd/system/xray.service << SVCEOF
[Unit]
Description=Xray Service
After=network.target nss-lookup.target
[Service]
Type=simple
ExecStart=/usr/local/xray/xray run -config /etc/xray/config.json
Restart=on-failure
RestartSec=10
LimitNOFILE=65535
[Install]
WantedBy=multi-user.target
SVCEOF

    INFO "启动 WireGuard..."
    systemctl enable wg-quick@wg0 2>/dev/null || true
    wg-quick up wg0 2>/dev/null || systemctl restart wg-quick@wg0
    
    INFO "启动 Xray..."
    systemctl daemon-reload
    systemctl enable xray
    systemctl restart xray
    
    INFO "配置防火墙..."
    command -v ufw &>/dev/null && {
        ufw --force disable 2>/dev/null || true
        ufw --force reset 2>/dev/null || true
        ufw default deny incoming 2>/dev/null || true
        ufw default allow outgoing 2>/dev/null || true
        ufw allow 22/tcp comment 'SSH' 2>/dev/null || true
        ufw allow 443/tcp comment 'Xray' 2>/dev/null || true
        ufw allow 2053/tcp comment 'Xray-alt' 2>/dev/null || true
        ufw allow ${WG_PORT}/udp comment 'WireGuard' 2>/dev/null || true
        ufw allow in on wg0 2>/dev/null || true
        ufw --force enable 2>/dev/null || true
    }
    
    local MY_IP; MY_IP=$(GET_PUBLIC_IP)
    cat > /root/.proxy-config.env << ENVEOF
ROLE=transit
SERVER_IP=${MY_IP}
LANDING_IP=${LANDING_IP}
UUID=${UUID}
REALITY_SNI=${REALITY_SNI}
SHORT_ID=${SHORT_ID}
XRAY_PUB=${XRAY_PUB}
XRAY_PRIV=${XRAY_PRIV}
WG_PUB=${WG_PUB}
WG_PRIV=${WG_PRIV}
WG_PORT=${WG_PORT}
WG_SUBNET=${WG_SUBNET}
LOCAL_WG_IP=10.88.88.1
REMOTE_WG_IP=10.88.88.2
ENVEOF
    chmod 600 /root/.proxy-config.env
    
    STEP "✅ 中转机部署完成"
    HR
    echo -e "  ${CYAN}中转机公网IP:${NC}  ${BOLD}${MY_IP}${NC}"
    echo -e "  ${CYAN}落地机公网IP:${NC}  ${BOLD}${LANDING_IP}${NC}"
    echo -e "  ${CYAN}REALITY 端口:${NC}  ${BOLD}443${NC}"
    echo -e "  ${CYAN}UUID:${NC}         ${BOLD}${UUID}${NC}"
    echo -e "  ${CYAN}REALITY SNI:${NC}  ${BOLD}${REALITY_SNI}${NC}"
    echo -e "  ${CYAN}X25519 公钥:${NC}  ${BOLD}${XRAY_PUB}${NC}"
    echo -e "  ${CYAN}WG 公钥:${NC}      ${BOLD}${WG_PUB}${NC}"
    echo -e "  ${CYAN}Short ID:${NC}     ${BOLD}${SHORT_ID}${NC}"
    HR
    echo ""
    WARN "请将落地机 WG 公钥填入 /etc/wireguard/wg0.conf 的 PublicKey 字段"
    echo ""
}

DEPLOY_LANDING() {
    local TRANSIT_IP="$1"
    local TRANSIT_WG_PUB="${2:-}"
    
    STEP "🟡 部署落地机"
    GEN_KEYS
    
    [[ $EUID -ne 0 ]] && { FAIL "需要 root 权限"; exit 1; }
    
    [[ -f /etc/xray/config.json ]] && cp /etc/xray/config.json "/etc/xray/config.json.bak.$(date +%Y%m%d%H%M%S)"
    [[ -f /etc/wireguard/wg0.conf ]] && cp /etc/wireguard/wg0.conf "/etc/wireguard/wg0.conf.bak.$(date +%Y%m%d%H%M%S)"
    
    if [[ -z "$TRANSIT_WG_PUB" ]]; then
        echo ""
        WARN "需要中转机的 WG 公钥"
        ASK "输入中转机 WG 公钥" && read -r TRANSIT_WG_PUB
        [[ -z "$TRANSIT_WG_PUB" ]] && { FAIL "缺少中转机 WG 公钥"; exit 1; }
    fi
    
    INFO "配置 WireGuard 客户端..."
    mkdir -p /etc/wireguard
    local IFACE; IFACE=$(ip route | grep default | awk '{print $5}' | head -1)
    
    cat > /etc/wireguard/wg0.conf << WGEOF
[Interface]
PrivateKey = ${WG_PRIV}
Address = 10.88.88.2/24
DNS = 8.8.8.8, 1.1.1.1
MTU = 1420
PostUp = iptables -A FORWARD -i wg0 -j ACCEPT
PostUp = iptables -A FORWARD -o wg0 -j ACCEPT
PostUp = iptables -t nat -A POSTROUTING -o ${IFACE} -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT
PostDown = iptables -D FORWARD -o wg0 -j ACCEPT
PostDown = iptables -t nat -D POSTROUTING -o ${IFACE} -j MASQUERADE

[Peer]
PublicKey = ${TRANSIT_WG_PUB}
Endpoint = ${TRANSIT_IP}:${WG_PORT}
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
WGEOF
    chmod 600 /etc/wireguard/wg0.conf
    
    INFO "启用 IP 转发..."
    echo 1 > /proc/sys/net/ipv4/ip_forward
    grep -q "net.ipv4.ip_forward" /etc/sysctl.conf || echo "net.ipv4.ip_forward = 1" >> /etc/sysctl.conf
    
    INFO "配置 Xray 出口代理..."
    mkdir -p /etc/xray /var/log/xray
    
    cat > /etc/xray/config.json << XRAYEOF
{
  "log": {
    "access": "/var/log/xray/access.log",
    "error": "/var/log/xray/error.log",
    "loglevel": "warning"
  },
  "inbounds": [
    {"listen": "127.0.0.1", "port": 1080, "protocol": "socks", "settings": {"auth": "noauth", "udp": true}},
    {"listen": "127.0.0.1", "port": 1081, "protocol": "http", "settings": {"auth": "noauth"}}
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "settings": {"domainStrategy": "UseIP", "redirect": "0.0.0.0:0"},
      "tag": "direct"
    },
    {"protocol": "blackhole", "tag": "block"}
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
      {"type": "field", "ip": ["geoip:private"], "outboundTag": "block"},
      {"type": "field", "protocol": ["bittorrent"], "outboundTag": "block"}
    ]
  }
}
XRAYEOF

    cat > /etc/systemd/system/xray.service << SVCEOF
[Unit]
Description=Xray Service
After=network.target nss-lookup.target
[Service]
Type=simple
ExecStart=/usr/local/xray/xray run -config /etc/xray/config.json
Restart=on-failure
RestartSec=10
LimitNOFILE=65535
[Install]
WantedBy=multi-user.target
SVCEOF

    INFO "启动 WireGuard..."
    systemctl enable wg-quick@wg0 2>/dev/null || true
    wg-quick up wg0 2>/dev/null || systemctl restart wg-quick@wg0
    
    INFO "启动 Xray..."
    systemctl daemon-reload
    systemctl enable xray
    systemctl restart xray
    
    INFO "配置防火墙..."
    command -v ufw &>/dev/null && {
        ufw --force disable 2>/dev/null || true
        ufw --force reset 2>/dev/null || true
        ufw default deny incoming 2>/dev/null || true
        ufw default allow outgoing 2>/dev/null || true
        ufw allow 22/tcp comment 'SSH' 2>/dev/null || true
        ufw allow ${WG_PORT}/udp comment 'WireGuard' 2>/dev/null || true
        ufw allow in on wg0 2>/dev/null || true
        ufw --force enable 2>/dev/null || true
    }
    
    local MY_IP; MY_IP=$(GET_PUBLIC_IP)
    cat > /root/.proxy-config.env << ENVEOF
ROLE=landing
SERVER_IP=${MY_IP}
TRANSIT_IP=${TRANSIT_IP}
UUID=${UUID}
REALITY_SNI=${REALITY_SNI}
SHORT_ID=${SHORT_ID}
XRAY_PUB=${XRAY_PUB}
XRAY_PRIV=${XRAY_PRIV}
WG_PUB=${WG_PUB}
WG_PRIV=${WG_PRIV}
WG_PORT=${WG_PORT}
WG_SUBNET=${WG_SUBNET}
LOCAL_WG_IP=10.88.88.2
REMOTE_WG_IP=10.88.88.1
TRANSIT_WG_PUB=${TRANSIT_WG_PUB}
ENVEOF
    chmod 600 /root/.proxy-config.env
    
    STEP "✅ 落地机部署完成"
    HR
    echo -e "  ${CYAN}落地机公网IP:${NC}  ${BOLD}${MY_IP}${NC}"
    echo -e "  ${CYAN}中转机公网IP:${NC}  ${BOLD}${TRANSIT_IP}${NC}"
    echo -e "  ${CYAN}落地 WG 公钥:${NC}  ${BOLD}${WG_PUB}${NC}"
    HR
    echo ""
    WARN "请将此 WG 公钥填入中转机的 /etc/wireguard/wg0.conf"
    echo -e "${GREEN}落地机 WG 公钥: ${WG_PUB}${NC}"
    echo ""
}

VERIFY() {
    STEP "🔍 全链路验证"
    source /root/.proxy-config.env 2>/dev/null || true
    
    echo -e "${BOLD}━━━ 系统状态 ━━━${NC}"
    echo "  主机名: $(hostname)"
    echo "  公网IP: $(GET_PUBLIC_IP)"
    echo "  系统: $(lsb_release -ds 2>/dev/null || cat /etc/os-release | grep PRETTY | cut -d'"' -f2)"
    
    echo -e "\n${BOLD}━━━ 服务状态 ━━━${NC}"
    systemctl is-active --quiet xray && OK "Xray 运行中" || FAIL "Xray 未运行"
    systemctl is-active --quiet wg-quick@wg0 && OK "WireGuard 运行中" || FAIL "WireGuard 未运行"
    
    echo -e "\n${BOLD}━━━ WireGuard 状态 ━━━${NC}"
    wg show 2>/dev/null | head -8 || FAIL "WireGuard 无输出"
    
    echo -e "\n${BOLD}━━━ 出口IP检测 ━━━${NC}"
    local exit_ip; exit_ip=$(curl -4 -s --connect-timeout 5 ipinfo.io/ip 2>/dev/null || echo "unknown")
    echo -e "  出口IP: ${exit_ip}"
    
    OK "验证完成"
}

OPTIMIZE() {
    STEP "⚡ 性能优化"
    
    if sysctl net.ipv4.tcp_congestion_control 2>/dev/null | grep -q bbr; then
        OK "BBR 已启用: $(sysctl net.ipv4.tcp_congestion_control)"
    else
        echo "net.core.default_qdisc=fq" >> /etc/sysctl.conf
        echo "net.ipv4.tcp_congestion_control=bbr" >> /etc/sysctl.conf
        sysctl -p > /dev/null 2>&1
        OK "BBR 已启用"
    fi
    
    INFO "优化内核参数..."
    cat >> /etc/sysctl.conf << KERNELEOF
net.ipv4.tcp_fastopen = 3
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_max_syn_backlog = 8192
net.core.somaxconn = 8192
net.core.netdev_max_backlog = 8192
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_mtu_probing = 1
net.ipv4.conf.all.forwarding = 1
net.ipv4.conf.default.forwarding = 1
KERNELEOF
    sysctl -p > /dev/null 2>&1
    
    INFO "提升文件描述符限制..."
    echo "* soft nofile 65535" >> /etc/security/limits.conf 2>/dev/null || true
    echo "* hard nofile 65535" >> /etc/security/limits.conf 2>/dev/null || true
    ulimit -n 65535 2>/dev/null || true
    
    INFO "重启服务..."
    systemctl restart xray 2>/dev/null || true
    systemctl restart wg-quick@wg0 2>/dev/null || true
    
    OK "优化完成！建议执行: reboot"
}

DIAGNOSE() {
    STEP "🩺 自动诊断 + 修复"
    local fixed=0
    
    echo -e "\n${BOLD}[1/4] Xray 检查${NC}"
    if systemctl is-active --quiet xray; then
        OK "Xray 运行正常"
    else
        WARN "Xray 未运行，尝试重启..."
        systemctl restart xray
        sleep 2
        if systemctl is-active --quiet xray; then
            OK "Xray 已修复"; ((fixed++))
        else
            FAIL "Xray 启动失败"
        fi
    fi
    
    echo -e "\n${BOLD}[2/4] WireGuard 检查${NC}"
    if ip link show wg0 2>/dev/null | grep -q "wg0"; then
        OK "WireGuard 接口正常"
        wg show 2>/dev/null | grep -E "peer|allowed" | head -4 || true
    else
        WARN "WireGuard 未启动，尝试启动..."
        wg-quick up wg0 2>&1 || true
        sleep 2
        if ip link show wg0 2>/dev/null | grep -q "wg0"; then
            OK "WireGuard 已修复"; ((fixed++))
        else
            FAIL "WireGuard 启动失败"
        fi
    fi
    
    echo -e "\n${BOLD}[3/4] 端口检查${NC}"
    for port in 443 2053 51820; do
        if ss -tlnp 2>/dev/null | grep -q ":$port "; then
            OK "端口 $port 监听中"
        else
            WARN "端口 $port 未监听"
        fi
    done
    
    echo -e "\n${BOLD}[4/4] 错误日志${NC}"
    journalctl -u xray --no-pager -n 3 --since "10 minutes ago" 2>/dev/null | tail -3 || INFO "无错误日志"
    
    echo ""
    if [[ $fixed -gt 0 ]]; then
        OK "已自动修复 $fixed 个问题"
    else
        INFO "未发现需要自动修复的问题"
    fi
}

GEN_CLIENT() {
    STEP "📦 生成客户端配置"
    
    source /root/.proxy-config.env 2>/dev/null || true
    
    local transit_ip="${TRANSIT_IP:-${SERVER_IP:-}}"
    
    if [[ -z "$transit_ip" ]] || [[ "$transit_ip" == "unknown" ]]; then
        ASK "请输入中转机公网IP" && read -r transit_ip
    fi
    
    [[ -z "$UUID" ]] && UUID=$(cat /proc/sys/kernel/random/uuid)
    [[ -z "$REALITY_SNI" ]] && REALITY_SNI="www.microsoft.com"
    [[ -z "$SHORT_ID" ]] && SHORT_ID=$(openssl rand -hex 8)
    [[ -z "$XRAY_PUB" ]] && XRAY_PUB="需重新生成"
    
    local out_dir="/root/client-configs"
    mkdir -p "$out_dir"
    
    cat > "$out_dir/clash-meta.yaml" << CLASHEOF
port: 7890
socks-port: 7891
mixed-port: 7892
allow-lan: false
mode: rule
log-level: info
external-controller: 127.0.0.1:9090
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  nameserver:
    - 8.8.8.8
    - 1.1.1.1
proxies:
  - name: 🔥 双跳代理
    type: vless
    server: ${transit_ip}
    port: 443
    uuid: ${UUID}
    network: tcp
    tls: true
    flow: xtls-rprx-vision
    udp: true
    client-fingerprint: chrome
    reality-opts:
      public-key: ${XRAY_PUB}
      short-id: ${SHORT_ID}
    servername: ${REALITY_SNI}
proxy-groups:
  - name: 🚀 代理
    type: select
    proxies:
      - 🔥 双跳代理
rules:
  - GEOIP,CN,🚀 直连
  - MATCH,🚀 代理
CLASHEOF

    cat > "$out_dir/v2rayn.json" << V2RAYEOF
{
  "log": {"loglevel": "warning"},
  "inbounds": [{"listen": "127.0.0.1", "port": 1080, "protocol": "socks", "settings": {"auth": "noauth", "udp": true}}],
  "outbounds": [
    {
      "protocol": "vless",
      "settings": {
        "vnext": [{"address": "${transit_ip}", "port": 443, "users": [{"id": "${UUID}", "flow": "xtls-rprx-vision", "encryption": "none"}]}]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_SNI}:443",
          "xver": 0,
          "serverNames": ["${REALITY_SNI}"],
          "publicKey": "${XRAY_PUB}",
          "shortId": "${SHORT_ID}"
        }
      },
      "tag": "proxy"
    },
    {"protocol": "freedom", "tag": "direct"},
    {"protocol": "blackhole", "tag": "block"}
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [{"type": "field", "ip": ["geoip:private"], "outboundTag": "direct"}]
  }
}
V2RAYEOF

    cat > "$out_dir/shadowrocket.txt" << SRCEOF
类型: VLESS
服务器: ${transit_ip}
端口: 443
UUID: ${UUID}
TLS: Reality
SNI: ${REALITY_SNI}
公钥: ${XRAY_PUB}
Short ID: ${SHORT_ID}
流控: xtls-rprx-vision
SRCEOF

    cat > "$out_dir/README.md" << READMEEOF
# 🛡️ 双跳代理 — 客户端配置

## 架构
\`\`\`
macOS → 中转机(${transit_ip}:443) → 落地机 → 互联网
\`\`\`

## 连接参数

| 参数 | 值 |
|------|-----|
| 服务器 | **${transit_ip}** |
| 端口 | **443** |
| 协议 | **VLESS + REALITY** |
| UUID | **${UUID}** |
| 流控 | **xtls-rprx-vision** |
| SNI | **${REALITY_SNI}** |
| 公钥 | **${XRAY_PUB}** |
| Short ID | **${SHORT_ID}** |

## 客户端导入

### Clash Meta（推荐）
- 文件: \`clash-meta.yaml\`
- 软件: Clash Verge / ClashX Meta

### V2rayN（推荐）
- 文件: \`v2rayn.json\`

### Shadowrocket
- 手动填写上方参数
READMEEOF

    STEP "✅ 客户端配置已生成"
    echo -e "  ${CYAN}📁 目录: ${out_dir}${NC}"
    echo -e "  ${GREEN}clash-meta.yaml${NC} — Clash Verge / ClashX Meta"
    echo -e "  ${GREEN}v2rayn.json${NC}     — V2rayN / QV2ray"
    echo -e "  ${GREEN}shadowrocket.txt${NC}— 小火箭"
    echo ""
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "中转机: ${transit_ip}  |  UUID: ${UUID}"
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

INTERACTIVE_MENU() {
    BANNER
    echo -e "${BOLD}请选择操作：${NC}\n"
    echo -e "  ${GREEN}[1]${NC}  🚀 部署中转机"
    echo -e "  ${YELLOW}[2]${NC}  🟡 部署落地机"
    echo -e "  ${BLUE}[3]${NC}  🔍 全链路验证"
    echo -e "  ${PURPLE}[4]${NC}  ⚡ 性能优化"
    echo -e "  ${RED}[5]${NC}   🩺 自动诊断"
    echo -e "  ${CYAN}[6]${NC}  📦 生成客户端配置"
    echo -e "  ${GRAY}[0]${NC}  ❌ 退出"
    echo ""
    ASK "选择 [0-6]" && read -r choice
    
    case "$choice" in
        1)
            ASK "落地机公网IP" && read -r LANDING_IP
            [[ -z "$LANDING_IP" ]] && { FAIL "不能为空"; exit 1; }
            DEPLOY_TRANSIT "$LANDING_IP"
            ;;
        2)
            ASK "中转机公网IP" && read -r TRANSIT_IP
            [[ -z "$TRANSIT_IP" ]] && { FAIL "不能为空"; exit 1; }
            ASK "中转机 WG 公钥（留空稍后手动填）" && read -r TWG
            DEPLOY_LANDING "$TRANSIT_IP" "$TWG"
            ;;
        3) VERIFY ;;
        4) OPTIMIZE ;;
        5) DIAGNOSE ;;
        6) GEN_CLIENT ;;
        0) echo "已退出"; exit 0 ;;
        *)
            WARN "无效选择"
            sleep 1
            INTERACTIVE_MENU
            ;;
    esac
}

main() {
    case "${1:-interactive}" in
        transit|1)
            [[ -z "${2:-}" ]] && { echo "用法: bash install.sh transit <落地机IP>"; exit 1; }
            INSTALL_DEPS
            DEPLOY_TRANSIT "$2"
            ;;
        landing|2)
            [[ -z "${2:-}" ]] && { echo "用法: bash install.sh landing <中转机IP>"; exit 1; }
            INSTALL_DEPS
            DEPLOY_LANDING "$2" "$3"
            ;;
        verify|3) VERIFY ;;
        optimize|4) OPTIMIZE ;;
        diagnose|5) DIAGNOSE ;;
        client|6) GEN_CLIENT ;;
        interactive|menu|"") INSTALL_DEPS; INTERACTIVE_MENU ;;
        help) echo "用法: $0 [transit IP|landing IP|verify|optimize|diagnose|client]";;
        *) echo -e "${RED}未知命令: $1${NC}"; echo "运行: $0 help"; exit 1 ;;
    esac
}

main "$@"
