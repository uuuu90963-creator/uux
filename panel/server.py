#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Hysteria2 Web 管理面板
功能: 状态监控 / 用户管理 / 流量统计 / 配置管理
"""

import os
import sys
import json
import time
import uuid
import subprocess
import threading
import re
from datetime import datetime, timedelta
from flask import Flask, render_template, request, jsonify, redirect, url_for

app = Flask(__name__)
app.secret_key = os.environ.get('SECRET_KEY', uuid.uuid4().hex)
app.config['JSON_AS_ASCII'] = False

# ---------- 路径 ----------
HY2_DIR = "/etc/hysteria"
CONFIG_FILE = f"{HY2_DIR}/config.yaml"
USERS_DIR = f"{HY2_DIR}/users"
TRAFFIC_FILE = f"{HY2_DIR}/traffic.json"
PANEL_PORT = 8080

# ---------- 全局状态 ----------
traffic_lock = threading.Lock()
traffic_data = {}  # {username: {"up": bytes, "down": bytes, "last_update": timestamp}}

# ============================================================
#  工具函数
# ============================================================
def load_traffic():
    try:
        with open(TRAFFIC_FILE, 'r') as f:
            return json.load(f)
    except:
        return {}

def save_traffic(data):
    with open(TRAFFIC_FILE, 'w') as f:
        json.dump(data, f, indent=2)

def load_users():
    users = []
    if not os.path.exists(USERS_DIR):
        return users
    for f in os.listdir(USERS_DIR):
        if f.endswith('.json'):
            try:
                with open(f"{USERS_DIR}/{f}") as fp:
                    users.append(json.load(fp))
            except:
                pass
    return users

def save_user(username, password):
    os.makedirs(USERS_DIR, exist_ok=True)
    userfile = f"{USERS_DIR}/{username}.json"
    with open(userfile, 'w') as f:
        json.dump({
            "username": username,
            "password": password,
            "created": datetime.now().isoformat(),
            "up": 0,
            "down": 0
        }, f, indent=2)
    return password

def del_user(username):
    userfile = f"{USERS_DIR}/{username}.json"
    if os.path.exists(userfile):
        os.remove(userfile)
        return True
    return False

def get_system_status():
    try:
        # CPU 使用率
        cpu = subprocess.check_output(
            "top -bn1 | grep 'Cpu(s)' | awk '{print $2}' | cut -d'%' -f1",
            shell=True
        ).decode().strip()

        # 内存
        mem = subprocess.check_output(
            "free -m | awk '/Mem:/ {print $3\"MB / \"$2\"MB\"}'",
            shell=True
        ).decode().strip()

        # 负载
        load = subprocess.check_output(
            "uptime | awk -F'load average:' '{print $2}'",
            shell=True
        ).decode().strip()

        # 磁盘
        disk = subprocess.check_output(
            "df -h / | awk 'NR==2 {print $3\" / \"$2\" (\"$5\")\"}'",
            shell=True
        ).decode().strip()

        # 网络带宽
        net = subprocess.check_output(
            "cat /proc/net/dev | awk '/eth0:/ {print $2\" \"$10}'",
            shell=True
        ).decode().strip().split()
        net_up = int(net[0]) if len(net) > 0 else 0
        net_down = int(net[1]) if len(net) > 1 else 0

        return {
            "cpu": cpu + "%",
            "memory": mem,
            "load": load,
            "disk": disk,
            "net_up": net_up,
            "net_down": net_down,
            "uptime": subprocess.check_output("uptime -p", shell=True).decode().strip()
        }
    except:
        return {"cpu": "N/A", "memory": "N/A", "load": "N/A", "disk": "N/A"}

def get_hysteria_status():
    try:
        result = subprocess.check_output(
            "systemctl is-active hysteria", shell=True
        ).decode().strip()
        return "running" if result == "active" else "stopped"
    except:
        return "unknown"

def get_hysteria_config():
    config = {}
    try:
        with open(CONFIG_FILE, 'r') as f:
            content = f.read()
            # 解析端口
            port_match = re.search(r'listen:\s*:(?P<port>\d+)', content)
            config['port'] = port_match.group('port') if port_match else 'N/A'
            # 解析伪装域名
            sni_match = re.search(r'rewrite_host:\s*(?P<sni>\S+)', content)
            config['sni'] = sni_match.group('sni') if sni_match else 'N/A'
            # 解析带宽
            up_match = re.search(r'up:\s*(?P<up>\d+)\s*mbps', content)
            down_match = re.search(r'down:\s*(?P<down>\d+)\s*mbps', content)
            config['up'] = up_match.group('up') + " Mbps" if up_match else 'N/A'
            config['down'] = down_match.group('down') + " Mbps" if down_match else 'N/A'
    except:
        pass
    return config

def get_connections():
    """获取当前连接数"""
    try:
        result = subprocess.check_output(
            "ss -un src :443 | grep -c ESTAB || ss -un dst :443 | grep -c ESTAB || echo 0",
            shell=True, stderr=subprocess.DEVNULL
        ).decode().strip()
        return int(result)
    except:
        return 0

def format_bytes(b):
    for unit in ['B', 'KB', 'MB', 'GB', 'TB']:
        if b < 1024:
            return f"{b:.2f} {unit}"
        b /= 1024
    return f"{b:.2f} PB"

# ============================================================
#  流量监控线程
# ============================================================
def traffic_monitor():
    """后台线程: 定时读取 /proc/net/dev 更新流量"""
    while True:
        try:
            with open('/proc/net/dev', 'r') as f:
                lines = f.readlines()

            total_up = 0
            total_down = 0
            for line in lines[2:]:
                parts = line.split()
                if len(parts) > 9:
                    iface = parts[0].rstrip(':')
                    if iface in ['eth0', 'ens3', 'ens33', 'venet0']:
                        total_up += int(parts[9])
                        total_down += int(parts[1])

            now = time.time()
            with traffic_lock:
                traffic_data['__total__'] = {
                    'up': total_up,
                    'down': total_down,
                    'last_update': now
                }
        except:
            pass
        time.sleep(3)

# ============================================================
#  路由
# ============================================================
@app.route('/')
def index():
    status = get_hysteria_status()
    sys_status = get_system_status()
    hy2_config = get_hysteria_config()
    users = load_users()
    connections = get_connections()
    traffic = load_traffic()

    return render_template('dashboard.html',
        status=status,
        sys=sys_status,
        config=hy2_config,
        users=users,
        connections=connections,
        traffic=traffic,
        format_bytes=format_bytes
    )

@app.route('/api/status')
def api_status():
    return jsonify({
        "hysteria": get_hysteria_status(),
        "system": get_system_status(),
        "connections": get_connections(),
        "config": get_hysteria_config()
    })

@app.route('/api/users')
def api_users():
    return jsonify(load_users())

@app.route('/api/user/add', methods=['POST'])
def api_user_add():
    data = request.json
    username = data.get('username', '').strip()
    if not username:
        return jsonify({"error": "用户名不能为空"}), 400

    password = uuid.uuid4().hex[:12]
    save_user(username, password)
    return jsonify({"username": username, "password": password})

@app.route('/api/user/del', methods=['POST'])
def api_user_del():
    data = request.json
    username = data.get('username', '')
    if del_user(username):
        return jsonify({"success": True})
    return jsonify({"error": "用户不存在"}), 404

@app.route('/api/restart', methods=['POST'])
def api_restart():
    try:
        subprocess.run("systemctl restart hysteria", shell=True, check=True)
        return jsonify({"success": True})
    except:
        return jsonify({"error": "重启失败"}), 500

@app.route('/api/traffic')
def api_traffic():
    return jsonify(load_traffic())

@app.route('/config')
def config_page():
    hy2_config = get_hysteria_config()
    try:
        with open(CONFIG_FILE, 'r') as f:
            raw_config = f.read()
    except:
        raw_config = "无法读取配置文件"
    return render_template('config.html', config=hy2_config, raw_config=raw_config)

@app.route('/logs')
def logs_page():
    try:
        log = subprocess.check_output(
            "journalctl -u hysteria --no-pager -n 200", shell=True
        ).decode('utf-8', errors='replace')
    except:
        log = "无法读取日志"
    return render_template('logs.html', log=log[-50000:])

# ============================================================
#  启动
# ============================================================
if __name__ == '__main__':
    # 启动流量监控线程
    monitor_thread = threading.Thread(target=traffic_monitor, daemon=True)
    monitor_thread.start()

    print(f"启动管理面板: http://0.0.0.0:{PANEL_PORT}")
    app.run(host='0.0.0.0', port=PANEL_PORT, debug=False)
