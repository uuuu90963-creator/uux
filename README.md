# Hysteria2 安装优化版

基于 [flame1ce/hysteria2-install](https://github.com/flame1ce/hysteria2-install) 的深度优化版本，针对中国网络环境专项调优。

## 核心优化

| 功能 | 原版 | 优化版 |
|------|------|--------|
| 端口跳跃 | ❌ 无 | ✅ UDP 端口随机跳跃 (规避 QoS) |
| 混淆协议 | Salamander | ✅ Salamander + 带宽自适应 |
| 多用户 | ❌ 单人 | ✅ 独立密码 + 用户管理 |
| **Web 管理面板** | ❌ 无 | ✅ **状态监控 / 用户管理 / 流量统计** |
| **流量监控** | ❌ 无 | ✅ **实时上传/下载流量 / 每用户流量** |
| 客户端配置 | ❌ 手动 | ✅ 自动生成 Stash/Clash/SingBox |
| 防火墙 | ❌ 手动 | ✅ 自动配置 iptables |
| 伪装证书 | 自签 | ✅ 伪装域名证书 |
| QUIC 参数 | 默认 | ✅ 8MB/20MB 窗口优化 |
| 日志 | 无 | ✅ journalctl 实时日志 |
| OOM 防护 | ❌ | ✅ systemd 进程守护 |
| 带宽检测 | ❌ 手动 | ✅ 自动检测服务器带宽 |

## 支持的系统

- ✅ Ubuntu 18.04+
- ✅ Debian 10+
- ✅ CentOS 7+
- ✅ Rocky Linux
- ✅ Almalinux

## 快速安装

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/uuuu90963-creator/uux/main/install.sh)
```

## 交互式安装

```bash
wget https://raw.githubusercontent.com/uuuu90963-creator/uux/main/install.sh
chmod +x install.sh
./install.sh
```

菜单选项：

```
1) 安装 Hysteria2 + 管理面板
2) 卸载 Hysteria2
3) 查看状态
4) 查看日志
5) 重启服务
6) 生成客户端配置
7) 多用户管理
8) Web 管理面板
```

## 命令行用法

```bash
# 全自动安装
./install.sh install

# 安装后安装 Web 管理面板
./install.sh panel

# 查看面板状态
./install.sh panel-status

# 启动/停止面板
./install.sh panel-start
./install.sh panel-stop

# 查看状态
./install.sh status

# 重启
./install.sh restart

# 查看日志
./install.sh logs

# 生成客户端配置
./install.sh config

# 多用户管理
./install.sh users

# 卸载
./install.sh uninstall
```

## 🌐 Web 管理面板

安装后访问 `http://YOUR_SERVER_IP:8080`

### 功能

- **📊 实时状态** — HY2 服务状态、CPU、内存、负载、磁盘
- **📈 流量监控** — 总上传/下载流量、实时带宽、流量条
- **👥 用户管理** — 添加/删除用户、查看密码、查看流量
- **⚙️ 配置查看** — 原始 YAML 配置、关键参数展示
- **📋 日志查看** — journalctl 实时日志

### 截图预览

```
┌─────────────────────────────────────────────┐
│  🌀 Hysteria2 管理面板                      │
├─────────────────────────────────────────────┤
│  [概览] [配置文件] [日志]                   │
├─────────────────────────────────────────────┤
│  ┌──────────┐ ┌──────────┐ ┌──────────┐    │
│  │ HY2 状态 │ │ 服务器   │ │ 磁盘使用 │    │
│  │ ● 运行中 │ │ 负载 0.3 │ │ 45%      │    │
│  └──────────┘ └──────────┘ └──────────┘    │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐    │
│  │ 总上传   │ │ 总下载   │ │ 当前连接 │    │
│  │ 12.5 GB │ │ 89.3 GB │ │ 3        │    │
│  └──────────┘ └──────────┘ └──────────┘    │
│  ┌─────────────────────────────────────┐  │
│  │ 👥 用户管理                          │  │
│  │ [用户名输入] [添加用户] [删除用户]    │  │
│  │ 用户名 │ 密码 │ 创建时间 │ 操作      │  │
│  │ user1  │ **** │ 2026-04 │ [删除]    │  │
│  └─────────────────────────────────────┘  │
└─────────────────────────────────────────────┘
```

## 端口跳跃说明

端口跳跃是本优化的核心功能，用于**绕过中国运营商的 UDP QoS 限制**：

- 主端口: `443` (或自定义)
- 跳跃范围: `443` ~ `542` (100个端口随机)
- 工作原理: Hysteria2 会在跳跃范围内随机切换端口，运营商无法追踪和限速

```
客户端 → [随机跳跃端口] → 服务器
         443-542/udp
```

## 多用户管理

```bash
# 进入用户管理
./install.sh users

# 添加用户 → 生成独立密码
# 删除用户 → 删除配置
# 生成单人配置 → 直接获取 Stash YAML
```

## 客户端配置示例

自动生成的 Stash/Clash Meta 配置：

```yaml
proxies:
  - name: "HY2-Optimized"
    type: hysteria2
    server: your-server-ip
    port: 443
    password: your-password
    obfs: salamander
    obfs-password: your-password_obfs
    sni: www.bing.com
    skip-cert-verify: false
    up: 100 Mbps
    down: 100 Mbps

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
```

## 技术参数

| 参数 | 值 | 说明 |
|------|----|------|
| HY2 版本 | 2.8.1 | 官方最新 |
| QUIC 窗口 | 8MB/20MB | 优化抗丢包 |
| Keep-Alive | 15s | 保持连接 |
| Idle Timeout | 120s | 空闲断开 |
| 混淆 | Salamander | 抗深度包检测 |
| TLS 伪装 | www.bing.com | 可自定义 |
| Web 面板端口 | 8080 | 浏览器访问 |

## 常见问题

**Q: 安装后无法连接？**

```bash
# 检查服务状态
./install.sh status

# 检查日志
./install.sh logs

# 检查端口是否开放
nc -zvu your-server-ip 443
```

**Q: Web 面板打不开？**

```bash
# 检查面板状态
./install.sh panel-status

# 重启面板
./install.sh panel-stop
./install.sh panel-start
```

**Q: 中国联通/移动 UDP 不通？**

本版本默认开启端口跳跃，可有效规避运营商 UDP QoS。如果仍不通，建议：
1. 换用 WireGuard (端口 51820)
2. 换用 VLESS+Reality (端口 443)

**Q: 如何更新 HY2 版本？**

```bash
# 重新安装即可，自动覆盖
./install.sh install
```

## 目录结构

```
/etc/hysteria/
├── config.yaml      # 主配置文件
├── password         # 主密码
├── certs/
│   ├── ca.crt       # TLS 证书
│   └── ca.key       # TLS 密钥
├── users/           # 多用户配置
└── panel/           # Web 管理面板
    ├── server.py    # Flask 服务
    └── templates/   # HTML 模板
```

## License

MIT

## Star History

[![Star History Chart](https://api.star-history.com/svg?repos=uuuu90963-creator/uux&type=Date)](https://star-history.com/#uuuu90963-creator/uux&Date)
