# mybox — 个人 DIY 服务器管理工具箱（单文件版）

参照 `kejilion.sh` 的双模式入口与快捷命令设计，全部功能整合在单个 `mybox.sh` 中，无外部依赖、无统计上报，可直接通过 GitHub 一键运行。

## 一键安装与使用

```bash
# 一键运行
bash <(curl -sL https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh)
```

```bash
# 安装为快捷命令 mb（之后在任意目录输入 mb 即可启动）
curl -fsSL https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh -o /usr/local/bin/mb && chmod +x /usr/local/bin/mb
```

```bash
# 在线更新脚本自身
mb self-update https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh
```

> 提示：在 `mybox.sh` 顶部填入 `SCRIPT_URL="https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh"` 后，菜单 `9` 安装快捷命令与 `mb self-update` 即可免参数直接使用。

---

## 功能概览（`v0.6.7`）

### 1. 系统管理
- 系统信息查询（OS / 内核 / 虚拟化 / CPU / 内存 / Swap / 磁盘 / 网卡 / IP / 流量 / 常用服务）
- 系统更新、系统清理（兼容 `dnf` / `yum` / `apt` / `apk` / `pacman` / `zypper` / `opkg`）
- 修改登录密码
- 开启 root 密码登录（安全处理 `sshd_config.d/*.conf` 覆盖项，保留原有密钥登录，`sshd -T` 复核生效）
- 修改 SSH 连接端口（校验占用 + `sshd -t` + 放行防火墙 + 监听检测 + 失败自动回滚）
- 修改主机名、修改系统时区

### 2. 网络管理
- 顶部默认展示：系统版本、架构、当前内核、BBR 状态、TCP 算法、IPv6 状态（区分公网与内网/ULA）、当前 DNS、防火墙状态
- 更新内核 / 删除指定内核（多选 + 防删光保护；LXC 容器环境自动提示由宿主机管理）
- 开启 / 卸载 BBR + FQ（独立 drop-in 文件，不清空原有 `sysctl.conf`）
- 开启 / 关闭 IPv6
- 优化 DNS（`Google` / `Cloudflare` / `Cisco` / 手动编辑 / 解锁 `chattr -i`）
- 打开 / 关闭防火墙（开启前自动放行当前 SSH 端口，兼容 `ufw` / `firewalld` / `nftables` systemd 与 OpenRC）

### 3. 网站管理
- **1. Docker 管理**：安装/更新、全局状态、容器 / 镜像 / 网络 / 数据卷管理、资源清理、编辑 `daemon.json`、Docker IPv6 开关、卸载
- **2. 反向代理（Caddy）`[仅 KVM]`**：
  - 安装 / 更新 Caddy（自动检测 80/443 冲突并放行防火墙）
  - 添加反代（支持 **自动申请 HTTPS** / **自定义 Cloudflare 源站证书** / **纯 HTTP** 三选一）
  - 顶部默认展示使用中的站点与证书徽标（`[● 生效中]` / `[○ 未使用]`），自动显示备用证书及到期天数
  - 站点编号选择（编辑 / 删除 / 续期 / 切换证书无需手动输域名）
  - 校验配置并重载、手动续期证书（备份 + 失败自动回滚）
  - 证书模式一键切换（自动 HTTPS ↔ CF 自定义证书，双方证书均保留且支持一键复用）

### 其他
- **9. 安装 / 更新快捷命令 (`mb`)**
- **99. 强制重启服务器**（交互确认 + `sync` + 强制重启）

---

## 命令行用法

### 本地直接运行

```bash
bash mybox.sh                  # 打开交互式菜单
bash mybox.sh install          # 安装快捷命令 (mb)
```

### 快捷命令 (`mb`)

```bash
mb                             # 打开交互式菜单（输入数字 + 回车）
mb sys                         # 1. 系统管理
mb info [--no-ip]              # 系统信息查询（--no-ip 跳过公网 IP）
mb update [--dry-run]          # 系统更新（--dry-run 仅预览）
mb clean [--dry-run]           # 系统清理（可选 --rebuild-db）
mb passwd [user]               # 修改登录密码（默认 root）
mb root-pw [--dry-run]         # 开启 root 密码登录（保留密钥登录）
mb ssh-port [port]             # 修改 SSH 连接端口（自动校验与回滚）
mb hostname [name]             # 修改主机名
mb tz [timezone]               # 修改系统时区
mb reboot [--dry-run]          # 99. 强制重启服务器
mb uninstall                   # 卸载快捷命令
mb version                     # 显示版本号
mb help                        # 查看帮助
```

### 网络管理

```bash
mb net                                          # 进入网络管理菜单
mb net status                                   # 查看网络与状态面板
mb net kernel [--dry-run]                       # 更新内核
mb net bbr-on [--dry-run]                       # 开启 BBR + FQ
mb net bbr-off [--dry-run]                      # 卸载 BBR + FQ
mb net del-kernel [--dry-run]                   # 删除指定内核
mb net ipv6-on [--dry-run]                      # 开启 IPv6
mb net ipv6-off [--dry-run]                     # 关闭 IPv6
mb net dns [google|cloudflare|cisco|unlock]     # 优化或解锁 DNS
mb net fw-on [--dry-run]                        # 打开防火墙
mb net fw-off [--dry-run]                       # 关闭防火墙
```

### 网站管理 / Docker / 反向代理

```bash
mb web                                                          # 进入网站管理菜单

mb docker                                                       # 进入 Docker 管理菜单
mb docker [install|status|ps|img|net|vol|prune]                 # 常用 Docker 操作
mb docker [ipv6-on|ipv6-off|uninstall]                          # Docker IPv6 / 卸载

mb proxy                                                        # 进入反向代理菜单 [仅 KVM]
mb proxy status                                                 # 查看 Caddy 与站点状态
mb proxy install [--dry-run]                                    # 安装 / 更新 Caddy
mb proxy add <域名> [IP] <端口> [--http|--cert <crt> --key <key>] # 添加反代
mb proxy list                                                   # 列出站点与证书信息
mb proxy del <域名> [--dry-run]                                 # 删除站点
mb proxy reload [--dry-run]                                     # 校验并重载 Caddy
mb proxy renew [域名|all] [--dry-run]                           # 手动强制续期证书
mb proxy cert <域名> [--auto|--cert <crt> --key <key>]          # 切换证书模式
mb proxy uninstall [--dry-run]                                  # 卸载 Caddy
```

### 支持的中文别名

```text
系统管理 | 系统信息 | 更新 | 清理 | 改密码 | root密码 | 改端口 | 主机名 | 时区
网络管理 (bbr) | 网站管理 | 容器 | 反代 | 安装 | 卸载 | 强制重启 (重启) | 版本 | 帮助
```

---

## 自定义配置

如需修改工具名、快捷命令或默认更新地址，编辑 `mybox.sh` 顶部变量：

```bash
TOOL_NAME="mybox"
SHORT_CMD="mb"
SCRIPT_URL="https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh"
```

---

## 目录结构

```text
mybox-vps-/
├── mybox.sh    # 单文件完整脚本（公共函数 + 1/2/3 功能 + 快捷命令）
└── README.md   # 项目说明文档
```
