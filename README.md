# mybox — 个人 DIY 服务器管理工具箱（单文件版）

参照 `kejilion.sh` 的双模式入口与快捷命令设计，全部功能整合在单个 `mybox.sh` 中，无外部依赖、无统计上报，可直接上传 GitHub 做成一键脚本。

## 目录结构

```text
mybox/
├── mybox.sh    # 单文件完整脚本（公共函数 + 1/2/3 功能 + 快捷命令）
└── README.md
```

## 当前功能概览（`v0.6.7`）

- **1. 系统管理**：系统信息查询、系统更新、系统清理、修改登录密码、开启 root 密码登录（兼容 `sshd_config.d` 且保留密钥登录）、修改 SSH 连接端口（校验+监听检查+自动回滚）、修改主机名、修改系统时区
- **2. 网络管理**（顶部显示 OS/架构/内核/BBR/TCP 算法/IPv6/当前 DNS/防火墙状态）：更新内核（LXC 自动提示）、开启/卸载 BBR+FQ、删除指定内核（多选+防变砖保护）、开启/关闭 IPv6、优化 DNS（Google / Cloudflare / Cisco / 手动编辑 / 解锁）、打开/关闭防火墙（自动放行 SSH 端口，兼容 `ufw` / `firewalld` / `nftables` OpenRC & systemd）
- **3. 网站管理**：
  - `1. Docker 管理`：安装/更新、全局状态、容器/镜像/网络/数据卷管理、清理无用资源、编辑 `daemon.json`、Docker IPv6 开关、卸载
  - `2. 反向代理（Caddy）[仅 KVM]`：安装/更新 Caddy、添加反代（自动 HTTPS / 自定义 CF 证书 / 纯 HTTP 三选一）、顶部默认展示生效中与备用证书徽标（`[● 生效中]` / `[○ 未使用]`）、站点编号选择、编辑/删除/校验重载、手动续期证书（失败自动回滚）、证书模式一键切换（保留并一键复用已存 CF 证书）
- **9. 安装/更新快捷命令 (`mb`)**
- **99. 强制重启服务器**（交互确认 + `sync` + 强制重启）

## 上传到 GitHub 做成一键脚本

1. 将 `mybox.sh` 推送到你的 GitHub 仓库：`https://github.com/a1195992737/mybox-vps-`
2. （已配置）`mybox.sh` 顶部的 `SCRIPT_URL` 已填入 Raw 地址：
   ```bash
   SCRIPT_URL="${MYBOX_URL:-https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh}"
   ```
3. 在任意 Linux 服务器上运行：
   ```bash
   bash <(curl -sL https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh)
   ```
4. 选菜单 `9` 或执行 `mb install` 即可把快捷命令安装到 `/usr/local/bin/mb`；以后在线更新只需：
   ```bash
   mb self-update
   ```

## 本地 / 命令行用法

```bash
bash mybox.sh                  # 打开交互式菜单
bash mybox.sh install          # 安装快捷命令 (mb)

mb                             # 打开交互式菜单（输入数字 + 回车）
mb sys                         # 1. 系统管理（信息/更新/清理/密码/SSH端口/主机名/时区）
mb info [--no-ip]              # 系统信息查询（--no-ip 跳过公网 IP）
mb update [--dry-run]          # 系统更新（--dry-run 仅预览）
mb clean [--dry-run]           # 系统清理（可选 --rebuild-db）
mb passwd [user]               # 修改登录密码（默认 root）
mb root-pw [--dry-run]         # 开启 root 密码登录（保留密钥登录）
mb ssh-port [port]             # 修改 SSH 连接端口（自动校验与回滚）
mb hostname [name]             # 修改主机名
mb tz [timezone]               # 修改系统时区
mb net [子命令]                # 2. 网络管理（默认进菜单）
#  子命令: status | kernel | bbr-on | bbr-off | del-kernel
#          ipv6-on | ipv6-off | dns [google|cloudflare|cisco|unlock]
#          fw-on | fw-off
mb web                         # 3. 网站管理（默认进菜单）
mb docker [子命令]             # Docker 管理（默认进菜单）
#  子命令: install | status | ps | img | net | vol | prune
#          ipv6-on | ipv6-off | uninstall
mb proxy [子命令]              # 反向代理 Caddy [仅 KVM]（默认进菜单）
#  子命令: status | install | add <域名> [IP] <端口> [--http|--cert/--key]
#          list | del <域名> | reload | renew [域名|all]
#          cert <域名> [--auto|--cert <crt> --key <key>] | uninstall
mb self-update [URL]           # 从 GitHub 更新脚本自身
mb uninstall                   # 卸载快捷命令
mb reboot [--dry-run]          # 99. 强制重启服务器
mb version                     # 显示版本号
mb help                        # 查看帮助
```

支持中文别名：`mb 系统管理` / `mb 系统信息` / `mb 更新` / `mb 清理` / `mb 改密码` / `mb root密码` / `mb 改端口` / `mb 主机名` / `mb 时区` / `mb 网络管理`（或 `mb bbr`） / `mb 网站管理` / `mb 容器` / `mb 反代` / `mb 安装` / `mb 卸载` / `mb 强制重启` / `mb 版本` / `mb 帮助`。

> 想修改工具名或短命令，只需修改 `mybox.sh` 顶部的 `TOOL_NAME="mybox"` 和 `SHORT_CMD="mb"`。
