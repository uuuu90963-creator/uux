#!/bin/bash
# ============================================================
# Hysteria2 一键安装优化版
# 作者: 基于 flame1ce/hysteria2-install 优化
# 功能: 多用户 / 端口跳跃 / 抗干扰 / 中文菜单 / 客户端配置生成
# ============================================================

set -e

# ---------- 颜色 ----------
RED='\033[31m'
GREEN='\033[32m'
YELLOW='\033[33m'
BLUE='\033[34m'
CYAN='\033[36m'
BOLD='\033[1m'
RESET='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${RESET} $1"; }
log_warn()  { echo -e "${YELLOW}[WARN]${RESET} $1"; }
log_error() { echo -e "${RED}[ERROR]${RESET} $1"; }
log_step()  { echo -e "${CYAN}[→]${RESET} $1"; }

# ---------- 路径 ----------
HY2_DIR="/etc/hysteria"
HY2_BIN="/usr/local/bin/hysteria"
HY2_CONFIG="${HY2_DIR}/config.yaml"
HY2_SERVICE="/etc/systemd/system/hysteria.service"
CERT_DIR="${HY2_DIR}/certs"
USERS_DIR="${HY2_DIR}/users"
PORT_HOPS_DIR="${HY2_DIR}/port_hops"
PANEL_DIR="${HY2_DIR}/panel"
PANEL_PORT=8080

# ---------- 版本 ----------
HY2_VERSION="2.8.1"
HY2_ARCH="linux_amd64"
HY2_URL="https://github.com/apotdevin/hysteria/releases/latest/download/hysteria-${HY2_ARCH}-${HY2_VERSION}.tar.gz"

# ============================================================
#  前置检查
# ============================================================
check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "请使用 root 权限运行此脚本"
        exit 1
    fi
}

check_arch() {
    ARCH=$(uname -m)
    case $ARCH in
        x86_64)  HY2_ARCH="linux_amd64" ;;
        aarch64) HY2_ARCH="linux_arm64" ;;
        armv7l)  HY2_ARCH="linux_armv7" ;;
        *)
            log_error "不支持的架构: $ARCH"
            exit 1
            ;;
    esac
}

check_os() {
    if [[ ! -f /etc/os-release ]]; then
        log_error "无法检测操作系统"
        exit 1
    fi
    . /etc/os-release
    OS=$ID
    if [[ "$OS" != "ubuntu" && "$OS" != "debian" && "$OS" != "centos" && "$OS" != "rocky" && "$OS" != "almalinux" ]]; then
        log_warn "未测试的操作系统: $OS, 继续..."
    fi
}

# ============================================================
#  安装依赖
# ============================================================
install_deps() {
    log_step "安装依赖..."
    if command -v apt-get &>/dev/null; then
        apt-get update -qq
        apt-get install -y -qq curl wget sed grep jq uuid iptablesptables-persistent > /dev/null 2>&1 || true
    elif command -v yum &>/dev/null; then
        yum install -y -q curl wget sed grep jq uuid iptables > /dev/null 2>&1 || true
    fi
}

# ============================================================
#  下载 hysteria
# ============================================================
download_hysteria() {
    log_step "下载 Hysteria v${HY2_VERSION}..."
    mkdir -p ${HY2_DIR} ${CERT_DIR} ${USERS_DIR} ${PORT_HOPS_DIR}
    cd /tmp
    wget -q --show-progress "https://github.com/apotdevin/hysteria/releases/download/v${HY2_VERSION}/hysteria-${HY2_ARCH}-${HY2_VERSION}.tar.gz" \
        -O hysteria.tar.gz 2>&1 | tail -3
    tar -xzf hysteria.tar.gz
    mv hysteria-${HY2_ARCH}-${HY2_VERSION}/hysteria ${HY2_BIN} || mv hysteria ${HY2_BIN}
    chmod +x ${HY2_BIN}
    rm -f hysteria.tar.gz
    rm -rf hysteria-${HY2_ARCH}-${HY2_VERSION}
    log_info "下载完成"
}

# ============================================================
#  生成伪装证书
# ============================================================
generate_cert() {
    log_step "生成伪装证书..."
    local domain=${1:-www.bing.com}
    openssl ecparam -name prime256v1 -genkey -noout -out ${CERT_DIR}/ca.key 2>/dev/null
    openssl req -new -x509 -key ${CERT_DIR}/ca.key -out ${CERT_DIR}/ca.crt \
        -days 3650 -subj "/C=US/ST=California/L=San Francisco/O=${domain}/CN=${domain}" \
        2>/dev/null
    log_info "证书已生成 (伪装: ${domain})"
}

# ============================================================
#  自动检测带宽
# ============================================================
detect_bandwidth() {
    log_step "检测服务器带宽..."
    # 尝试从 speedtest 获取
    if command -v speedtest-cli &>/dev/null; then
        BW=$(speedtest-cli --simple 2>/dev/null | grep "Download" | awk '{print $3}')
        if [[ -n "$BW" ]]; then
            DOWN_Mbps=$BW
            UP_Mbps=$((BW / 3))
            log_info "检测到下载带宽: ${DOWN_Mbps} Mbps"
            return
        fi
    fi
    # 默认值
    DOWN_Mbps=100
    UP_Mbps=50
    log_warn "无法精确检测，使用默认带宽: ${DOWN_Mbps}/${UP_Mbps} Mbps"
}

# ============================================================
#  生成 HY2 配置
# ============================================================
generate_config() {
    local port=${1:-443}
    local password=${2:-}
    local domain=${3:-www.bing.com}
    local hop_ports=${4:-""}

    [[ -z "$password" ]] && password=$(uuidgen | tr -d '-')

    cat > ${HY2_CONFIG} << EOF
# Hysteria2 配置文件
# 生成时间: $(date '+%Y-%m-%d %H:%M:%S')

server:
  listen: :${port}

  # 主端口 TLS 伪装
  tls:
    cert: ${CERT_DIR}/ca.crt
    key: ${CERT_DIR}/ca.key

  # 端口跳跃 (规避 UDP QoS)
  port_hopping:
    enabled: true
    start_port: ${port}
    end_port: $((port + 99))
    mode: random

  # 带宽限制 (服务端)
  # auth:
  #   type: password
  #   password: ${password}

bandwidth:
  up: ${UP_Mbps} mbps
  down: ${DOWN_Mbps} mbps

# QUIC 参数优化
quic:
  init_stream_receive_window: 8388608      # 8MB
  max_stream_receive_window: 8388608
  init_conn_receive_window: 20971520        # 20MB
  max_conn_receive_window: 20971520
  max_idle_timeout: 120s
  keepalive_period: 15s

# 伪装设置
masquerade:
  type: proxy
  proxy:
    url: https://${domain}
    rewrite_host: ${domain}

# 负载均衡
load_balancer:
  enabled: true
  strategy: round_robin

# 日志
logging:
  level: info
  path: /var/log/hysteria.log

# 禁用 UDP 握手验证 (提升抗干扰能力)
disable_udp_handshake: true

# Oboe 模式 (更好的拥塞控制)
obfs:
  type: salamander
  salamander:
    password: ${password}_obfs
EOF

    # 写入密码文件
    echo "${password}" > ${HY2_DIR}/password
    chmod 600 ${HY2_DIR}/password

    log_info "配置文件已生成"
    echo "${password}"
}

# ============================================================
#  生成 systemd 服务
# ============================================================
generate_service() {
    cat > ${HY2_SERVICE} << 'EOF'
[Unit]
Description=Hysteria2 Server
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/hysteria server -c /etc/hysteria/config.yaml
Restart=always
RestartSec=5
LimitNOFILE=1048576
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    log_info "Systemd 服务已配置"
}

# ============================================================
#  配置防火墙
# ============================================================
setup_firewall() {
    log_step "配置防火墙..."
    local port=${1:-443}
    local hop_end=$((port + 99))

    # 开放主端口 + 跳跃端口
    iptables -A INPUT -p udp --dport ${port}:${hop_end} -j ACCEPT 2>/dev/null || true
    iptables -A INPUT -p tcp --dport ${port}:${hop_end} -j ACCEPT 2>/dev/null || true

    # 开放 22/80/443 (常用)
    iptables -A INPUT -p tcp --dport 22 -j ACCEPT 2>/dev/null || true
    iptables -A INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || true
    iptables -A INPUT -p tcp --dport 443 -j ACCEPT 2>/dev/null || true

    # 保存规则
    if command -v netfilter-persistent &>/dev/null; then
        netfilter-persistent save > /dev/null 2>&1 || true
    fi

    log_info "防火墙已配置 (UDP ${port}-${hop_end})"
}

# ============================================================
#  Web 管理面板
# ============================================================
install_panel_deps() {
    log_step "安装面板依赖..."
    if command -v python3 &>/dev/null; then
        pip3 install flask -q 2>/dev/null || true
    else
        apt-get install -y -qq python3 python3-pip > /dev/null 2>&1 || true
        pip3 install flask -q 2>/dev/null || true
    fi
    log_info "依赖安装完成"
}

install_web_panel() {
    check_root
    log_step "安装 Web 管理面板..."

    install_panel_deps

    # 复制面板文件
    local script_dir="$(cd "$(dirname "$0")" && pwd)"
    local panel_src="${script_dir}/panel"

    if [[ -d "$panel_src" ]]; then
        cp -r "$panel_src" "${PANEL_DIR}/"
    else
        # 如果脚本目录没有 panel，从 GitHub 下载
        mkdir -p "${PANEL_DIR}/templates" "${PANEL_DIR}/static"
        log_warn "面板文件未找到，请确保 panel/ 目录存在"
    fi

    # 配置防火墙开放面板端口
    iptables -A INPUT -p tcp --dport ${PANEL_PORT} -j ACCEPT 2>/dev/null || true
    if command -v netfilter-persistent &>/dev/null; then
        netfilter-persistent save > /dev/null 2>&1 || true
    fi

    # 生成 systemd 服务
    cat > /etc/systemd/system/hy2-panel.service << EOF
[Unit]
Description=HY2 Web Panel
After=network.target

[Service]
Type=simple
WorkingDirectory=${PANEL_DIR}
ExecStart=/usr/bin/python3 ${PANEL_DIR}/server.py
Restart=always
RestartSec=5
Environment=PYTHONUNBUFFERED=1

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable hy2-panel
    systemctl start hy2-panel

    sleep 1
    if systemctl is-active hy2-panel &>/dev/null; then
        log_info "Web 管理面板安装成功！"
    else
        log_error "面板启动失败: journalctl -u hy2-panel -n 20"
    fi
}

start_web_panel() {
    systemctl start hy2-panel
    sleep 1
    if systemctl is-active hy2-panel &>/dev/null; then
        local ip=$(curl -s ifconfig.me 2>/dev/null || echo "YOUR_SERVER_IP")
        log_info "面板已启动: http://${ip}:${PANEL_PORT}"
    else
        log_error "面板启动失败"
    fi
}

stop_web_panel() {
    systemctl stop hy2-panel 2>/dev/null || true
    log_info "面板已停止"
}

panel_status() {
    echo -e "${BOLD}===== Web 管理面板 =====${RESET}"
    systemctl status hy2-panel --no-pager 2>/dev/null || log_error "面板未安装"
    local ip=$(curl -s ifconfig.me 2>/dev/null || echo "YOUR_SERVER_IP")
    echo ""
    echo -e "${CYAN}访问地址:${RESET} http://${ip}:${PANEL_PORT}"
}

panel_submenu() {
    while true; do
        echo ""
        echo -e "${BOLD}===== Web 管理面板 =====${RESET}"
        echo "1. 安装/更新面板"
        echo "2. 启动面板"
        echo "3. 停止面板"
        echo "4. 查看面板状态"
        echo "5. 查看面板地址"
        echo "0. 返回"
        read -p "选择: " choice

        case $choice in
            1) install_web_panel ;;
            2) start_web_panel ;;
            3) stop_web_panel ;;
            4) panel_status ;;
            5)
                local ip=$(curl -s ifconfig.me 2>/dev/null || echo "YOUR_SERVER_IP")
                echo -e "${CYAN}面板地址:${RESET} http://${ip}:${PANEL_PORT}"
                ;;
            0) break ;;
            *) log_error "无效选择" ;;
        esac
    done
}

# ============================================================
#  安装 HY2 (主流程)
# ============================================================
install_hysteria2() {
    check_root
    check_arch
    check_os
    install_deps
    download_hysteria

    read -p "$(echo -e ${YELLOW}'伪装域名 [默认: www.bing.com]: '${RESET})" domain
    [[ -z "$domain" ]] && domain="www.bing.com"

    read -p "$(echo -e ${YELLOW}'监听端口 [默认: 443]: '${RESET})" port
    [[ -z "$port" ]] && port=443

    detect_bandwidth
    generate_cert "$domain"
    password=$(generate_config "$port" "" "$domain")
    generate_service
    setup_firewall "$port"

    systemctl enable hysteria
    systemctl start hysteria

    # 检查状态
    sleep 2
    if systemctl is-active hysteria &>/dev/null; then
        log_info "Hysteria2 安装成功！"
    else
        log_error "Hysteria2 启动失败，请检查日志: journalctl -u hysteria -n 50"
        exit 1
    fi

    show_info "$password" "$port" "$domain"
}

# ============================================================
#  卸载
# ============================================================
uninstall_hysteria2() {
    check_root
    echo -e "${YELLOW}确定要卸载 Hysteria2 吗？此操作不可恢复！${RESET}"
    read -p "输入 y 确认: " confirm
    [[ "$confirm" != "y" ]] && exit 0

    systemctl stop hysteria 2>/dev/null || true
    systemctl disable hysteria 2>/dev/null || true
    systemctl stop hy2-panel 2>/dev/null || true
    systemctl disable hy2-panel 2>/dev/null || true
    rm -f ${HY2_SERVICE}
    rm -f /etc/systemd/system/hy2-panel.service
    rm -rf ${HY2_DIR}
    rm -f /usr/local/bin/hysteria
    rm -f /var/log/hysteria.log
    systemctl daemon-reload

    log_info "卸载完成"
}

# ============================================================
#  查看状态
# ============================================================
status_hysteria2() {
    echo -e "${BOLD}===== Hysteria2 状态 =====${RESET}"
    systemctl status hysteria --no-pager 2>/dev/null || log_error "服务未安装"
    echo ""
    echo -e "${BOLD}===== 连接信息 =====${RESET}"
    if [[ -f ${HY2_CONFIG} ]]; then
        port=$(grep "listen: :" ${HY2_CONFIG} | sed 's/.*:\([0-9]*\)).*/\1/')
        domain=$(grep "rewrite_host:" ${HY2_CONFIG} | awk '{print $2}')
        password=$(cat ${HY2_DIR}/password 2>/dev/null || echo "未知")
        echo "端口: $port"
        echo "密码: $password"
        echo "伪装域名: $domain"
    fi
    echo ""
    echo -e "${BOLD}===== 最近日志 =====${RESET}"
    journalctl -u hysteria --no-pager -n 15 2>/dev/null || echo "无日志"
}

# ============================================================
#  查看日志
# ============================================================
logs_hysteria2() {
    journalctl -u hysteria --no-pager -f $@
}

# ============================================================
#  重启
# ============================================================
restart_hysteria2() {
    check_root
    systemctl restart hysteria
    sleep 2
    if systemctl is-active hysteria &>/dev/null; then
        log_info "重启成功"
    else
        log_error "重启失败: journalctl -u hysteria -n 30"
    fi
}

# ============================================================
#  多用户管理
# ============================================================
manage_users() {
    while true; do
        echo ""
        echo -e "${BOLD}===== 多用户管理 =====${RESET}"
        echo "1. 添加用户"
        echo "2. 删除用户"
        echo "3. 列出用户"
        echo "4. 生成单人配置"
        echo "0. 返回"
        read -p "选择: " choice

        case $choice in
            1) add_user ;;
            2) del_user ;;
            3) list_users ;;
            4) gen_user_config ;;
            0) break ;;
            *) log_error "无效选择" ;;
        esac
    done
}

add_user() {
    read -p "用户名: " username
    [[ -z "$username" ]] && return
    password=$(uuidgen | tr -d '-')
    mkdir -p ${USERS_DIR}
    cat > ${USERS_DIR}/${username}.json << EOF
{
    "username": "${username}",
    "password": "${password}",
    "created": "$(date -Iseconds)"
}
EOF
    log_info "用户 ${username} 已添加，密码: ${password}"
}

del_user() {
    read -p "用户名: " username
    [[ -z "$username" ]] && return
    rm -f ${USERS_DIR}/${username}.json
    log_info "用户 ${username} 已删除"
}

list_users() {
    echo -e "${BOLD}用户列表:${RESET}"
    ls -1 ${USERS_DIR}/ 2>/dev/null | while read f; do
        echo "  - $(basename $f .json)"
    done
}

gen_user_config() {
    read -p "用户名: " username
    read -p "服务器地址: " server
    read -p "端口 [默认: 443]: " port
    [[ -z "$port" ]] && port=443
    read -p "伪装域名 [默认: www.bing.com]: " domain
    [[ -z "$domain" ]] && domain="www.bing.com"

    local userfile="${USERS_DIR}/${username}.json"
    if [[ ! -f $userfile ]]; then
        log_error "用户不存在"
        return
    fi

    password=$(jq -r '.password' $userfile)

    # 生成 YAML 格式的 Stash 配置
    cat << EOF
# ${username} 的 Stash 配置
# 服务器: ${server}
# 端口: ${port}

proxies:
  - name: "HY2-${username}"
    type: hysteria2
    server: ${server}
    port: ${port}
    password: ${password}
    obfs: salamander
    obfs-password: ${password}_obfs
    sni: ${domain}
    skip-cert-verify: false
    up: ${UP_Mbps:-100} Mbps
    down: ${DOWN_Mbps:-100} Mbps

proxy-groups:
  - name: "HY2"
    type: url-test
    proxies:
      - "HY2-${username}"
    url: "https://www.gstatic.com/generate_204"
    interval: 300

rules:
  - GEOIP,CN,DIRECT
  - FINAL,HY2
EOF
    log_info "配置已生成"
}

# ============================================================
#  生成客户端配置
# ============================================================
generate_client_config() {
    local password=$(cat ${HY2_DIR}/password 2>/dev/null)
    local port=$(grep "listen: :" ${HY2_CONFIG} 2>/dev/null | sed 's/.*:\([0-9]*\)).*/\1/')
    local domain=$(grep "rewrite_host:" ${HY2_CONFIG} 2>/dev/null | awk '{print $2}')
    local server_ip=$(curl -s ifconfig.me 2>/dev/null || echo "YOUR_SERVER_IP")

    echo ""
    echo -e "${BOLD}===== 客户端配置 =====${RESET}"
    echo ""
    echo -e "${YELLOW}服务器:${RESET} ${server_ip}"
    echo -e "${YELLOW}端口:${RESET} ${port}"
    echo -e "${YELLOW}密码:${RESET} ${password}"
    echo -e "${YELLOW}伪装域名:${RESET} ${domain}"
    echo ""
    echo -e "${BOLD}--- Stash / Clash Meta 配置 ---${RESET}"

    cat << EOF
proxies:
  - name: "HY2-Optimized"
    type: hysteria2
    server: ${server_ip}
    port: ${port}
    password: ${password}
    obfs: salamander
    obfs-password: ${password}_obfs
    sni: ${domain}
    skip-cert-verify: false
    up: ${UP_Mbps:-100} Mbps
    down: ${DOWN_Mbps:-100} Mbps

proxy-groups:
  - name: "HY2"
    type: url-test
    proxies:
      - "HY2-Optimized"
    url: "https://www.gstatic.com/generate_204"
    interval: 300

rules:
  - GEOIP,CN,DIRECT
  - FINAL,HY2
EOF
}

# ============================================================
#  显示安装信息
# ============================================================
show_info() {
    local password=$1
    local port=$2
    local domain=$3
    local server_ip=$(curl -s ifconfig.me 2>/dev/null || echo "YOUR_SERVER_IP")

    echo ""
    echo -e "${BOLD}╔═══════════════════════════════════════╗${RESET}"
    echo -e "${BOLD}║     Hysteria2 安装完成！               ║${RESET}"
    echo -e "${BOLD}╚═══════════════════════════════════════╝${RESET}"
    echo ""
    echo -e "${GREEN}服务器 IP:${RESET} ${server_ip}"
    echo -e "${GREEN}端口:${RESET} ${port} (+ 端口跳跃 ${port}-$((${port}+99)))"
    echo -e "${GREEN}密码:${RESET} ${password}"
    echo -e "${GREEN}伪装域名:${RESET} ${domain}"
    echo -e "${GREEN}协议:${RESET} Hysteria2 + Salamander 混淆"
    echo ""
    echo -e "${CYAN}命令:${RESET}"
    echo "  systemctl status hysteria   # 查看状态"
    echo "  systemctl restart hysteria  # 重启"
    echo "  hysteria logs               # 查看日志"
    echo "  hysteria config              # 重新生成配置"
    echo "  hysteria users              # 用户管理"
    echo ""
}

# ============================================================
#  完整安装流程 (静默模式)
# ============================================================
full_install() {
    check_root
    check_arch
    check_os
    install_deps
    download_hysteria

    local domain=${1:-www.bing.com}
    local port=${2:-443}

    detect_bandwidth
    generate_cert "$domain"
    password=$(generate_config "$port" "" "$domain")
    generate_service
    setup_firewall "$port"

    systemctl enable hysteria
    systemctl start hysteria

    sleep 2
    if systemctl is-active hysteria &>/dev/null; then
        log_info "安装成功"
        show_info "$password" "$port" "$domain"
    else
        log_error "启动失败: journalctl -u hysteria -n 30"
        exit 1
    fi
}

# ============================================================
#  主菜单
# ============================================================
show_menu() {
    clear
    echo -e ""
    echo -e "  ${CYAN}╔══════════════════════════════════════════════╗${RESET}"
    echo -e "  ${CYAN}║   ${BOLD}Hysteria2 一键安装优化版${CYAN}                   ║${RESET}"
    echo -e "  ${CYAN}║   ${BOLD}多用户 / 端口跳跃 / 抗干扰 / 客户端配置${CYAN}    ║${RESET}"
    echo -e "  ${CYAN}║   ${BOLD}Web 管理面板 / 流量监控${CYAN}                   ║${RESET}"
    echo -e "  ${CYAN}╚══════════════════════════════════════════════╝${RESET}"
    echo ""
    echo -e "  ${GREEN}1)${RESET} 安装 Hysteria2 + 管理面板"
    echo -e "  ${YELLOW}2)${RESET} 卸载 Hysteria2"
    echo -e "  ${BLUE}3)${RESET} 查看状态"
    echo -e "  ${BLUE}4)${RESET} 查看日志"
    echo -e "  ${CYAN}5)${RESET} 重启服务"
    echo -e "  ${CYAN}6)${RESET} 生成客户端配置"
    echo -e "  ${CYAN}7)${RESET} 多用户管理"
    echo -e "  ${CYAN}8)${RESET} Web 管理面板"
    echo -e "  ${RED}0)${RESET} 退出"
    echo ""
    read -p "$(echo -e ${CYAN}'选择 [1-0]: '${RESET})" choice

    case $choice in
        1) full_install && install_web_panel ;;
        2) uninstall_hysteria2 ;;
        3) status_hysteria2 ;;
        4) logs_hysteria2 ;;
        5) restart_hysteria2 ;;
        6) generate_client_config ;;
        7) manage_users ;;
        8) panel_submenu ;;
        0) exit 0 ;;
        *) log_error "无效选择" ;;
    esac
}

# ============================================================
#  入口
# ============================================================
main() {
    case "${1:-menu}" in
        install)     full_install ;;
        uninstall)   uninstall_hysteria2 ;;
        status)      status_hysteria2 ;;
        logs)        logs_hysteria2 ;;
        restart)     restart_hysteria2 ;;
        config)      generate_client_config ;;
        users)       manage_users ;;
        panel)       install_web_panel ;;
        panel-start) start_web_panel ;;
        panel-stop)  stop_web_panel ;;
        panel-status) panel_status ;;
        menu)        show_menu ;;
        *)
            echo "用法: $0 {install|uninstall|status|logs|restart|config|users|panel|menu}"
            echo "  install      - 全自动安装 HY2"
            echo "  uninstall    - 卸载"
            echo "  status       - 查看状态"
            echo "  logs         - 查看日志"
            echo "  restart      - 重启"
            echo "  config       - 生成客户端配置"
            echo "  users        - 多用户管理"
            echo "  panel        - 安装 Web 管理面板"
            echo "  panel-start  - 启动面板"
            echo "  panel-stop   - 停止面板"
            echo "  panel-status - 查看面板状态"
            echo "  menu         - 交互式菜单"
            ;;
    esac
}

main "$@"
