# mybox — 个人 DIY 服务器管理工具箱（单文件版）

参照 `kejilion.sh` 的双模式入口与快捷命令设计，并完整整合 [`vps-stealth-init` (`Firewall`)](https://github.com/a1195992737/Firewall) 隐身防火墙与 [`snell-v6` (`snell.sh`)](https://github.com/a1195992737/snell-v6) Snell v6 代理节点管理能力。全部功能整合在单个 `mybox.sh` 中，无统计上报，可直接通过 GitHub 一键运行。

## 一键安装与使用

```bash
# 一键运行
bash <(curl -sL https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh)
```

```bash
# 安装为快捷命令 mb（同时自动配置 fw / snell，并无缝迁移已安装的旧版 vps-init.sh 与 snell.sh）
curl -fsSL https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh -o /usr/local/bin/mb && chmod +x /usr/local/bin/mb && mb install
```

```bash
# 在线检查并更新脚本自身（自动查 GitHub 最新 commit SHA 绕过 CDN 缓存；也可在主菜单选 88）
mb self-update
```

> 默认已内置更新源 `https://raw.githubusercontent.com/a1195992737/mybox-vps-/main/mybox.sh`，如需临时更换地址可传入参数或设置 `MYBOX_URL` 环境变量。

---

## 从旧版 `vps-init.sh` (`Firewall`) 无缝迁移

若 VPS 此前已安装过 `vps-init.sh`（`/usr/local/bin/vps-init` 与 `/usr/local/bin/fw`），直接执行 `mb self-update`、`mb install` 或 `mb fw migrate` 即可自动完成无缝迁移：

- **100% 沿用原有状态与规则**：直接读取并兼容 `/etc/vps-stealth-init.conf`、`/etc/vps-stealth-ports.tsv`、`/etc/vps-stealth-notes.tsv`、`/etc/nftables.conf` 与 `/etc/systemd/system/zram-swap.service`，不丢任何白名单、端口限定、备注、ASN 配置或当前生效的防火墙规则。
- **保留原有命令习惯**：自动备份旧脚本至 `/etc/vps-stealth-init.legacy.bak`，并将 `/usr/local/bin/fw` 与 `/usr/local/bin/vps-init` 软链到 `/usr/local/bin/mb`。
  - 直接输入 `fw` 或 `vps-init`：直达「防火墙与隐身加固管理面板」（按 `m` 可随时切换到 `mybox` 完整主菜单）。
  - 继续使用无交互参数（如 `vps-init --allow-ip ... --only-firewall` 或 `mb fw --allow-ip ...`）：完整兼容。
- **统一维护更新**：以后只需执行 `mb self-update`（或主菜单 `88`），`mb`、`fw`、`vps-init`、`snell` 同步更新。

---

## 从旧版 `snell.sh` (`snell-v6`) 无缝迁移

若 VPS 此前已通过 [`snell-v6`](https://github.com/a1195992737/snell-v6) 安装过 Snell v6（`/usr/local/bin/snell` 或 `/usr/bin/snell` + `/etc/snell`），直接执行 `mb self-update`、`mb install` 或 `mb snell migrate` 即可自动完成无缝迁移：

- **零中断、100% 沿用原有节点与状态**：直接读取并兼容 `/etc/snell/snell-server`、`/etc/snell/snell-server.conf`、`/etc/snell/.node`、`/etc/snell/snell.log`、`snell.service` / `/etc/init.d/snell`，以及旧版写入的系统级 IPv4 优先标记（`/etc/snell/.gai.managed`、`/etc/snell/gai.conf.bak`、`/etc/snell/.v6sysctl.managed`、`/etc/sysctl.d/99-snell-ipv4.conf`）。迁移过程**不重启、不中断运行中的 Snell 服务**。
- **保留全部原有命令与环境变量**：自动备份旧脚本至 `/etc/snell-v6.legacy.bak`，并将 `/usr/local/bin/snell`（以及曾安装过的 `/usr/bin/snell`）切换为指向 `/usr/local/bin/mb` 的软链。
  - 直接输入 `snell`：直达「Snell v6 代理节点管理面板」（按 `m` 可随时切换到 `mybox` 完整主菜单）。
  - 继续使用原有子命令与环境变量（如 `snell info`、`snell port`、`snell restart`、`snell log`、`snell update`、`snell network`、`snell ipv4-on/off`、`SB_PORT=... SB_NONINTERACTIVE=1 snell`）：100% 兼容。

---

## 功能概览（`v0.11.0`）

> 已在 **Debian / Ubuntu (systemd)** 与 **Alpine Linux (OpenRC)** 上验证通过。

### 1. 系统管理
- 系统信息查询（OS / 内核 / 虚拟化 / CPU / 内存 / Swap+ZRAM / 磁盘 / 网卡 / IP / 流量 / 常用服务）
- 系统更新、系统清理（兼容 `dnf` / `yum` / `apt` / `apk` / `pacman` / `zypper` / `opkg`；Alpine 升级内核包后自动提示重启）
- 修改登录密码
- 开启 root 密码登录（安全处理 `sshd_config.d/*.conf` 覆盖项，保留原有密钥登录，兼容 Alpine `sshd.pam` 校验与复核）
- 修改 SSH 连接端口（校验占用 + `sshd -t` / `sshd.pam -t` + 兼容 `ssh.socket` `override.conf` 与 OpenRC `sshd` + 自动联动 ufw/firewalld/隐身 nftables 放行 + 监听检测 + 失败自动回滚）
- 修改主机名、修改系统时区
- 开启 / 调整 / 关闭 ZRAM 交换空间（`zramctl --find` 动态创建，Alpine 自动补装 `util-linux-misc`，优选 `zstd` 回退 `lz4`，支持 systemd `zram-swap.service` 与 Alpine OpenRC `/etc/init.d/zram-swap` 开机自启）

### 2. 网络管理
- 顶部默认展示：系统版本、架构、当前内核、BBR 状态、TCP 算法、IPv6 状态（区分公网与内网/ULA）、当前 DNS、防火墙状态（隐身模式实时展示拦截包数）
- 更新内核 / 删除指定内核（多选 + 防删光保护；LXC 容器环境与 Alpine `apk` 单内核包自动提示）
- 开启 / 卸载 BBR + FQ（独立 drop-in 文件，自动兼容清理旧版 `99-bbr.conf`，不清空原有 `sysctl.conf`）
- 开启 / 关闭 IPv6（兼容 Debian / Ubuntu / RHEL 与 Alpine OpenRC，实测校验内核生效并识别 LXC 只读 `/proc/sys`；Alpine 开启时自动无中断恢复静态 `inet6` 地址与默认路由；关闭时自动联动已安装的 Snell 切为纯 IPv4 监听与出口）
- 优化 DNS（`Google` / `Cloudflare` / `Cisco` / 手动编辑 / 解锁 `chattr -i`）
- 打开 / 关闭防火墙（Alpine 下自动阻止误启无 SSH 放行的默认 `/etc/nftables.nft`，关闭时同步清空 nftables 规则集），并可直达隐身防火墙白名单管理

### 3. 网站管理
- **1. Docker 管理**：安装/更新、全局状态、容器 / 镜像 / 网络 / 数据卷管理、资源清理、编辑 `daemon.json`、Docker IPv6 开关、卸载
- **2. 反向代理（Caddy）`[仅 KVM]`**：
  - 安装 / 更新 Caddy（自动检测 80/443 冲突并放行防火墙）
  - 添加反代（支持 **自动申请 HTTPS** / **自定义 Cloudflare 源站证书** / **纯 HTTP** 三选一）
  - 顶部默认展示使用中的站点与证书徽标（`[● 生效中]` / `[○ 未使用]`），自动显示备用证书及到期天数
  - 站点编号选择、校验配置并重载、手动续期证书（备份 + 失败自动回滚）、证书模式一键切换

### 4. 防火墙与隐身加固（原 `vps-stealth-init`）
- 顶部实时状态面板：系统、本机 IP、当前 SSH 来源 IP（兼容 Alpine `doas`/`su` 剥离环境变量时从祖先进程兜底识别）、SSH 端口、BBR/FQ、ZRAM、防火墙运行状态与开机自启状态（兼容 systemd 与 OpenRC）、已静默拦截包数、ASN 白名单、竖向编号固定白名单（含 `[全端口]` / `[端口: xxx]`、`[当前SSH]` 与 `# 备注`）以及第三方脏表残留提示
- **一键全新 VPS 初始化**：交互确认 SSH 端口（默认 `55555`）、ZRAM（默认 `1G`）、BBR+FQ、固定白名单 IP、可选 ASN 白名单与 90 秒防锁死自动回滚（systemd 与 OpenRC 均支持），Alpine 自动同步 `/etc/conf.d/nftables` 并启用 OpenRC `nftables` 开机自启
- **固定白名单管理**：追加 IP（可单独指定放行端口与备注，自动去重合并）、批量删除（`4,5,6` / `4-6`，防删当前 SSH）、批量修改放行端口（支持 `+41253` 追加、`-35222` 移除、覆盖、`all` 全端口，防锁死当前 SSH）、批量备注、覆盖重设
- **ASN 白名单管理**：自动从 RIPEstat 拉取最新 BGP 前缀并聚合 IPv4/IPv6，支持端口限定与 `+`/`-` 增删、一键清空
- **脏表清理与验收**：一键清理第三方脚本生成的 `iptables-nft` 脏表并重载、查看完整 `nftables` 规则与实时计数、系统全量状态验收（`ss` 缺失时自动回退 `netstat`）、防火墙开关/还原配置与旧版迁移

### 5. Snell v6 代理节点（原 `snell-v6` / `snell.sh`）
- **跨发行版支持**：兼容 Alpine Linux（OpenRC，自动补装 `gcompat` + `libstdc++`）与 Debian / Ubuntu / RHEL（systemd）
- **一键部署与全客户端配置输出**：自动下载校验 `snell-server` 并做运行前烟雾测试，输出 **Surge / Clash (Mihomo) / Throne / V2rayN / sing-box** 五种客户端配置，完整支持非交互环境变量（`SB_PORT` / `SB_PSK` / `SB_NAME` / `SB_HOST` / `SB_MODE` / `SB_NETMODE` / `SB_VER` / `SB_NONINTERACTIVE=1`）
- **日常运维与安全更新**：修改端口 / PSK / 节点名 / 协议模式（`default` / `unshaped` / `unsafe-raw`）、重启、查看日志、内核原子更新（失败自动回滚）、**冲突端口一键接管**（自动识别占用服务如 `sing-box.service`，二次确认停用并重启 Snell，内置防停 `sshd` 保护）、离线卸载（自动清理旧版 `snell.sh` 遗留的 IPv4 优先标记）
- **IPv6 统一管理**：IPv6 开关统一在「2. 网络管理」操作，避免重复配置与冲突；关闭 IPv6 时自动联动 Snell 仅 IPv4 监听与出口

### 6. Vaultwarden 密码库
- **状态面板**：实时展示容器健康状态、Vaultwarden 版本、域名与本地端口、公开注册/邀请开关、真实 IP 头、Caddy 反代（自动识别 Cloudflare AOP mTLS）、内存/CPU、已注册用户数、数据库大小、自动备份计划与最近备份概览
- **一致性热备份**：自动生成独立备份脚本 `/usr/local/bin/vw-backup`，优先 `sqlite3 .backup`（回退容器内置 `backup`）+ `PRAGMA integrity_check` 校验，打包数据库、密钥、附件与配置文件（`chmod 600`）并自动轮转清理旧备份
- **定时自动备份与恢复**：支持每天/每 12 小时/每周/自定义 cron 周期与保留份数配置（默认每天 `03:30`、保留 14 份），交互式备份恢复（恢复前自动先备份当前状态）
- **阿里云 OSS 异地备份（`ossutil`）**：内置一键安装 `ossutil`、RAM AK/SK 与 AES-256-PBKDF2 上传前加密配置（仅本地 `600` 权限）、测试上传、远端列表查看与开关；自动备份后无缝同步至 OSS（失败不影响本地备份）
- **日常运维**：一键切换 `SIGNUPS_ALLOWED` 开关并重建容器、重启容器、查看最近运行日志

### 其他
- **9. 安装 / 更新快捷命令 (`mb` / `fw` / `snell`)**
- **88. 更新脚本**（自动通过 GitHub API 获取最新 commit SHA 绕过 CDN 缓存、校验语法与 SHA256、原子替换并同步 `fw`/`vps-init`/`snell`）
- **99. 强制重启服务器**（交互确认 + `sync` + 强制重启）

---

## 命令行用法

### 快捷命令 (`mb` / `fw` / `vps-init` / `snell`)

```bash
mb                             # 打开交互式主菜单
fw                             # 直达防火墙与隐身加固面板（同 vps-init / mb fw）
snell                          # 直达 Snell v6 管理面板（同 mb snell）
mb sys                         # 1. 系统管理
mb info [--no-ip]              # 系统信息查询（--no-ip 跳过公网 IP）
mb update [--dry-run]          # 系统更新（--dry-run 仅预览）
mb clean [--dry-run]           # 系统清理（可选 --rebuild-db）
mb passwd [user]               # 修改登录密码（默认 root）
mb root-pw [--dry-run]         # 开启 root 密码登录（保留密钥登录）
mb ssh-port [port]             # 修改 SSH 连接端口（自动校验与回滚）
mb hostname [name]             # 修改主机名
mb tz [timezone]               # 修改系统时区
mb zram [SIZE|off|status]      # 开启 / 调整 / 关闭 ZRAM 交换空间
mb reboot [--dry-run]          # 99. 强制重启服务器
mb install [URL]               # 安装/更新快捷命令并无缝迁移旧版 vps-init / snell.sh
mb self-update [--force]       # 88. 从 GitHub 更新脚本自身
mb uninstall                   # 卸载快捷命令 (mb / fw / vps-init / snell)
mb version                     # 显示版本号
mb help                        # 查看帮助
```

### Snell v6 代理节点

```bash
mb snell                                        # 进入 Snell v6 管理面板（同 snell）
snell status                                    # 查看 Snell v6 状态面板
snell install                                   # 安装 Snell v6（支持 SB_* 非交互环境变量）
snell info                                      # 查看节点概览与全客户端配置
snell port                                      # 修改端口 / PSK / 名称 / 协议模式
snell restart                                   # 重启 Snell 服务
snell log [n]                                   # 查看最近 n 行日志（默认 40）
snell update [ver]                              # 更新 Snell 内核（失败自动回滚）
snell takeover [port]                           # 释放冲突端口（停用占用服务如 sing-box）并重启 Snell
snell migrate                                   # 无缝迁移旧版 snell.sh 到 mybox
snell uninstall                                 # 离线卸载 Snell v6 及配置

# 非交互一键安装示例（与原 snell.sh 环境变量 100% 兼容）
SB_PORT=24433 SB_PSK=YourStrongPsk123456 SB_NAME=HK SB_NETMODE=prefer-ipv4 SB_NONINTERACTIVE=1 snell install
```

### 防火墙与隐身加固

```bash
mb fw                                           # 进入隐身防火墙面板（同 fw）
mb fw status                                    # 查看防火墙与白名单状态面板
mb fw init                                      # 一键全新 VPS 初始化向导
mb fw verify                                    # 系统全量状态验收
mb fw rules                                     # 查看当前完整 nftables 规则与计数
mb fw clean-dirty                               # 重载 /etc/nftables.conf 并清理外部脏表
mb fw migrate                                   # 无缝迁移旧版 vps-init / fw 到 mybox
mb fw reset                                     # 防火墙开关与还原配置菜单

# 兼容原 vps-init.sh 无交互命令行参数（mb fw / fw / vps-init 均可直接使用）
fw --allow-ip 47.76.142.39,89.185.26.73 --ssh-port 55555
fw --allow-ip 47.76.142.39 --allow-asn AS134972 --asn-ports 23666 --only-firewall --dry-run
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
mb net fw-stealth                               # 进入隐身防火墙面板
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
系统管理 | 系统信息 | 更新 | 清理 | 改密码 | root密码 | 改端口 | 主机名 | 时区 | 交换
网络管理 (bbr) | 网站管理 | 容器 | 反代 | 防火墙 (隐身) | 节点 (snell) | 密码库 (vw) | 安装 | 卸载 | 强制重启 (重启) | 版本 | 帮助
```

---

## 目录结构

```text
mybox-vps-/
├── mybox.sh    # 单文件完整脚本（系统 / 网络 / Docker / Caddy 反代 / 隐身防火墙 / Snell v6 / ZRAM / 快捷命令）
└── README.md   # 项目说明文档
```
