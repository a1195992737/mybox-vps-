#!/usr/bin/env bash
# mybox.sh - 个人 DIY 服务器管理工具箱（单文件版）
# 参照 kejilion.sh 的双模式入口与快捷命令设计，无统计上报，可直接上传 GitHub 一键运行。
#
# 一键运行示例（替换下方 URL 为你的 GitHub Raw 地址）：
#   bash <(curl -sL https://raw.githubusercontent.com/<user>/<repo>/main/mybox.sh)
#
# 常用参数：
#   mb                      打开交互式菜单
#   mb info [--no-ip]       系统信息查询
#   mb update [--dry-run]   系统更新
#   mb clean [--dry-run]    系统清理
#   mb zram [SIZE|off]      开启 / 调整 / 关闭 ZRAM 交换空间
#   mb net                  网络管理（内核/BBR+FQ/删除内核/IPv6/DNS/防火墙）
#   mb fw                   隐身防火墙与一键初始化面板（兼容原 fw / vps-init）
#   mb snell                Snell v6 代理节点管理面板（兼容原 snell 命令）
#   mb vw                   Vaultwarden 密码库状态与自动备份面板
#   mb install [URL]        安装/更新快捷命令 (mb / fw / snell，自动无缝迁移旧版脚本)
#   mb self-update [URL]    从 GitHub 更新脚本自身
#   mb uninstall            卸载快捷命令
#   mb help                 查看帮助

set -u

TOOL_NAME="mybox"
SHORT_CMD="mb"
TOOL_VERSION="0.11.0"

# 默认更新源（可通过 MYBOX_URL 环境变量覆盖）
SCRIPT_REPO="a1195992737/mybox-vps-"
SCRIPT_BRANCH="main"
DEFAULT_SCRIPT_URL="https://raw.githubusercontent.com/${SCRIPT_REPO}/${SCRIPT_BRANCH}/mybox.sh"
SCRIPT_URL="${MYBOX_URL:-${DEFAULT_SCRIPT_URL}}"

# 默认安装路径：root -> /usr/local/bin/mb，普通用户 -> ~/.local/bin/mb
if [[ -n "${MYBOX_PREFIX:-}" ]]; then
    INSTALL_BIN="${MYBOX_PREFIX}/bin/${SHORT_CMD}"
elif [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    INSTALL_BIN="/usr/local/bin/${SHORT_CMD}"
else
    INSTALL_BIN="${HOME:-/tmp}/.local/bin/${SHORT_CMD}"
fi

# 隐身防火墙状态与快捷命令路径（与原 vps-stealth-init / vps-init.sh 100% 兼容）
FW_STATE_FILE="/etc/vps-stealth-init.conf"
FW_NOTES_FILE="/etc/vps-stealth-notes.tsv"
FW_PORTS_FILE="/etc/vps-stealth-ports.tsv"
FW_SHORTCUT_BIN="${INSTALL_BIN%/*}/fw"
FW_LEGACY_BIN="${INSTALL_BIN%/*}/vps-init"

# Snell v6 状态与快捷命令路径（与原 snell-v6 / snell.sh 100% 兼容）
SNELL_DIR="/etc/snell"
SNELL_BIN="${SNELL_DIR}/snell-server"
SNELL_CONF="${SNELL_DIR}/snell-server.conf"
SNELL_NODE="${SNELL_DIR}/.node"
SNELL_LOG="${SNELL_DIR}/snell.log"
SNELL_VER_DEF="6.0.0"
SNELL_SHORTCUT_BIN="${INSTALL_BIN%/*}/snell"
SNELL_ALT_BIN="/usr/bin/snell"
SNELL_LEGACY_BAK="/etc/snell-v6.legacy.bak"
SNELL_GAI_CONF="/etc/gai.conf"
SNELL_GAI_BAK="${SNELL_DIR}/gai.conf.bak"
SNELL_GAI_MARK="${SNELL_DIR}/.gai.managed"
SNELL_V6_SYSCTL_FILE="/etc/sysctl.d/99-snell-ipv4.conf"
SNELL_V6_MARK="${SNELL_DIR}/.v6sysctl.managed"

# Vaultwarden 密码库状态与自动备份路径
VW_DIR="${VW_DIR:-/opt/vaultwarden}"
VW_DATA_DIR="${VW_DATA_DIR:-${VW_DIR}/vw-data}"
VW_ENV_FILE="${VW_ENV_FILE:-${VW_DIR}/vaultwarden.env}"
VW_COMPOSE_FILE="${VW_COMPOSE_FILE:-${VW_DIR}/docker-compose.yml}"
VW_CONTAINER="${VW_CONTAINER:-vaultwarden}"
VW_BACKUP_DIR="${VW_BACKUP_DIR:-${VW_DIR}/backups}"
VW_BACKUP_SCRIPT="${VW_BACKUP_SCRIPT:-/usr/local/bin/vw-backup}"
VW_BACKUP_LOG="${VW_BACKUP_LOG:-/var/log/vaultwarden-backup.log}"
VW_BACKUP_KEEP_DEFAULT=14
VW_BACKUP_CRON_TAG="# mybox-vaultwarden-backup"
VW_OSS_ENV_FILE="${VW_OSS_ENV_FILE:-${VW_DIR}/oss.env}"
VW_OSS_CONFIG_FILE="${VW_OSS_CONFIG_FILE:-${VW_DIR}/.ossutilconfig}"
VW_OSS_ENC_PASS_FILE="${VW_OSS_ENC_PASS_FILE:-${VW_DIR}/.oss-enc-pass}"

# ============================================================================
# 公共工具层（配色、日志、系统检测、格式换算、HTTP 请求）
# ============================================================================

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RESET='\033[0m'
    C_RED='\033[31m'
    C_GREEN='\033[32m'
    C_YELLOW='\033[33m'
    C_BLUE='\033[34m'
    C_CYAN='\033[96m'
    C_GRAY='\033[90m'
    C_BOLD='\033[1m'
else
    C_RESET=''
    C_RED=''
    C_GREEN=''
    C_YELLOW=''
    C_BLUE=''
    C_CYAN=''
    C_GRAY=''
    C_BOLD=''
fi

log_info() { printf '%b[INFO]%b %s\n' "$C_CYAN" "$C_RESET" "$*"; }
log_ok()   { printf '%b[ OK ]%b %s\n' "$C_GREEN" "$C_RESET" "$*"; }
log_warn() { printf '%b[WARN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
log_err()  { printf '%b[ERR ]%b %s\n' "$C_RED" "$C_RESET" "$*" >&2; }

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

is_root() {
    [[ "${EUID:-$(id -u)}" -eq 0 ]]
}

# Alpine 若启用 openssh-server-pam 且配置 UsePAM yes，优先用 sshd.pam 校验与查询，避免刷 Unsupported option UsePAM
_ssh_bin() {
    if [[ -f /etc/alpine-release ]] && has_cmd sshd.pam \
        && grep -rEq '^[[:space:]]*UsePAM[[:space:]]+yes' /etc/ssh/sshd_config /etc/ssh/sshd_config.d 2>/dev/null; then
        printf 'sshd.pam'
    elif has_cmd sshd; then
        printf 'sshd'
    fi
}

print_line() {
    local ch="${1:--}" width="${2:-52}" out=""
    printf -v out '%*s' "$width" ''
    out=${out// /$ch}
    printf '%b%s%b\n' "$C_CYAN" "$out" "$C_RESET"
}

print_section() {
    printf '\n%b▸ %s%b\n' "${C_BOLD}${C_CYAN}" "$1" "$C_RESET"
    print_line "-" 52
}

# 按 UTF-8 字节前缀计算显示宽度（不依赖终端 locale，兼容 C/POSIX/mawk/BusyBox）
print_kv() {
    local key="$1" value="$2" target=14 disp_width pad=0 spaces=""
    disp_width=$(printf '%s' "$key" | od -An -tu1 -v | awk '{
        for (i = 1; i <= NF; i++) {
            b = $i + 0
            if (b < 128) w += 1
            else if (b >= 224 && b <= 239) w += 2
            else if (b >= 192 && b <= 223) w += 1
            else if (b >= 240) w += 2
        }
    } END { print w + 0 }' 2>/dev/null || printf '%s' "${#key}")
    pad=$(( target - disp_width ))
    (( pad < 1 )) && pad=1
    printf -v spaces '%*s' "$pad" ''
    printf '  %b%s%b%s%s\n' "$C_GRAY" "$key" "$C_RESET" "$spaces" "$value"
}

press_enter() {
    if [[ -t 0 ]]; then
        printf '\n'
        read -r -p "按回车键继续..." _ || true
    fi
}

detect_os() {
    OS_ID="unknown"
    OS_NAME="Unknown Linux"
    OS_VERSION=""
    PKG_MGR="unknown"

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        OS_ID="${ID:-unknown}"
        OS_NAME="${PRETTY_NAME:-${NAME:-Linux}}"
        OS_VERSION="${VERSION_ID:-}"
    elif has_cmd lsb_release; then
        OS_NAME="$(lsb_release -ds 2>/dev/null || echo Linux)"
    fi

    if has_cmd apt-get; then
        PKG_MGR="apt"
    elif has_cmd dnf; then
        PKG_MGR="dnf"
    elif has_cmd yum; then
        PKG_MGR="yum"
    elif has_cmd apk; then
        PKG_MGR="apk"
    elif has_cmd pacman; then
        PKG_MGR="pacman"
    elif has_cmd zypper; then
        PKG_MGR="zypper"
    fi
}

human_bytes() {
    local bytes="${1:-0}"
    awk -v b="$bytes" 'BEGIN {
        if (b < 0) b = 0
        split("B KiB MiB GiB TiB PiB", u, " ")
        i = 1
        while (b >= 1024 && i < 6) {
            b /= 1024
            i++
        }
        if (i == 1) printf "%d %s", b, u[i]
        else printf "%.2f %s", b, u[i]
    }'
}

calc_percent() {
    local used="${1:-0}" total="${2:-0}"
    awk -v u="$used" -v t="$total" 'BEGIN {
        if (t <= 0) { printf "0.0%%"; exit }
        printf "%.1f%%", (u / t) * 100
    }'
}

http_get() {
    local url="$1" timeout="${2:-3}"
    if has_cmd curl; then
        curl -fsSL --connect-timeout "$timeout" --max-time "$timeout" "$url" 2>/dev/null
    elif has_cmd wget; then
        wget -qO- -T "$timeout" "$url" 2>/dev/null
    else
        return 1
    fi
}

download_file() {
    local url="$1" dest="$2"
    if has_cmd curl; then
        curl -fsSL --connect-timeout 10 --max-time 60 -o "$dest" "$url"
    elif has_cmd wget; then
        wget -q -T 30 -O "$dest" "$url"
    else
        log_err "未找到 curl 或 wget，无法下载。"
        return 1
    fi
}

# ============================================================================
# 1. 系统信息查询
# ============================================================================

_sysinfo_cpu_usage() {
    [[ -r /proc/stat ]] || { echo "未知"; return; }
    local cpu1 cpu2 u1 n1 s1 i1 w1 ir1 si1 st1 u2 n2 s2 i2 w2 ir2 si2 st2
    read -r cpu1 u1 n1 s1 i1 w1 ir1 si1 st1 _ < /proc/stat
    sleep 0.5
    read -r cpu2 u2 n2 s2 i2 w2 ir2 si2 st2 _ < /proc/stat
    awk -v u1="$u1" -v n1="$n1" -v s1="$s1" -v i1="$i1" -v w1="$w1" -v ir1="$ir1" -v si1="$si1" -v st1="$st1" \
        -v u2="$u2" -v n2="$n2" -v s2="$s2" -v i2="$i2" -v w2="$w2" -v ir2="$ir2" -v si2="$si2" -v st2="$st2" 'BEGIN {
        idle1 = i1 + w1
        idle2 = i2 + w2
        tot1 = u1 + n1 + s1 + idle1 + ir1 + si1 + st1
        tot2 = u2 + n2 + s2 + idle2 + ir2 + si2 + st2
        dt = tot2 - tot1
        di = idle2 - idle1
        if (dt <= 0) printf "0.0%%"
        else printf "%.1f%%", ((dt - di) / dt) * 100
    }'
}

_sysinfo_cpu_model() {
    local model=""
    if [[ -r /proc/cpuinfo ]]; then
        model=$(awk -F: '/model name|Hardware|Processor/{sub(/^[ \t]+/, "", $2); sub(/[ \t]+$/, "", $2); print $2; exit}' /proc/cpuinfo)
    fi
    if [[ -z "$model" ]] && has_cmd lscpu; then
        model=$(lscpu 2>/dev/null | awk -F: '/Model name|型号名称/{sub(/^[ \t]+/, "", $2); sub(/[ \t]+$/, "", $2); print $2; exit}')
    fi
    printf '%s' "${model:-未知}"
}

_sysinfo_cpu_cores() {
    if has_cmd nproc; then
        nproc
    elif [[ -r /proc/cpuinfo ]]; then
        grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo "1"
    else
        echo "未知"
    fi
}

_sysinfo_virt() {
    local virt=""
    if has_cmd systemd-detect-virt; then
        virt=$(systemd-detect-virt 2>/dev/null || true)
    elif has_cmd virt-what; then
        virt=$(virt-what 2>/dev/null | tr '\n' ' ' | sed 's/ $//')
    fi
    if [[ -z "$virt" && -r /proc/1/cgroup ]]; then
        if grep -qaE 'docker|containerd' /proc/1/cgroup 2>/dev/null; then
            virt="docker/container"
        elif grep -qa 'lxc' /proc/1/cgroup 2>/dev/null; then
            virt="lxc"
        fi
    fi
    if [[ -z "$virt" && -r /sys/class/dmi/id/product_name ]]; then
        virt=$(tr -d '\0' < /sys/class/dmi/id/product_name 2>/dev/null || true)
    fi
    printf '%s' "${virt:-未知}"
}

_sysinfo_uptime() {
    if [[ -r /proc/uptime ]]; then
        awk '{
            s = int($1)
            d = int(s / 86400); s %= 86400
            h = int(s / 3600);  s %= 3600
            m = int(s / 60)
            if (d > 0) printf "%d 天 %d 小时 %d 分钟", d, h, m
            else if (h > 0) printf "%d 小时 %d 分钟", h, m
            else printf "%d 分钟", m
        }' /proc/uptime
    elif has_cmd uptime; then
        uptime -p 2>/dev/null || uptime
    else
        echo "未知"
    fi
}

_sysinfo_timezone() {
    local tz=""
    if has_cmd timedatectl; then
        tz=$(timedatectl show -p Timezone --value 2>/dev/null || true)
    elif [[ -r /etc/timezone ]]; then
        tz=$(cat /etc/timezone 2>/dev/null || true)
    fi
    [[ -z "$tz" ]] && tz=$(date +%Z 2>/dev/null || true)
    tz=$(printf '%s' "$tz" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    if [[ -z "$tz" ]]; then
        tz="UTC$(date +%z 2>/dev/null || true)"
    fi
    printf '%s' "$tz"
}

_sysinfo_mem() {
    [[ -r /proc/meminfo ]] || { print_kv "内存:" "未知"; return; }
    local mem_total=0 mem_avail=0 mem_free=0 buffers=0 cached=0 swap_total=0 swap_free=0
    local mem_used swap_used
    while read -r key val _; do
        case "$key" in
            MemTotal:)     mem_total="$val" ;;
            MemAvailable:) mem_avail="$val" ;;
            MemFree:)      mem_free="$val" ;;
            Buffers:)      buffers="$val" ;;
            Cached:)       cached="$val" ;;
            SwapTotal:)    swap_total="$val" ;;
            SwapFree:)     swap_free="$val" ;;
        esac
    done < /proc/meminfo

    if [[ "$mem_avail" -eq 0 ]]; then
        mem_avail=$((mem_free + buffers + cached))
    fi
    mem_used=$((mem_total - mem_avail))
    (( mem_used < 0 )) && mem_used=0

    print_kv "物理内存:" "$(human_bytes $((mem_used * 1024))) / $(human_bytes $((mem_total * 1024))) ($(calc_percent "$mem_used" "$mem_total"))  可用: $(human_bytes $((mem_avail * 1024)))"

    if [[ "$swap_total" -gt 0 ]]; then
        swap_used=$((swap_total - swap_free))
        local zram_hint=""
        if has_cmd zramctl; then
            zram_hint=$(zramctl --noheadings --output NAME,ALGORITHM,DISKSIZE 2>/dev/null | awk 'NR==1{print " [ZRAM: "$1", "$2", "$3"]"}')
        fi
        print_kv "Swap 交换:" "$(human_bytes $((swap_used * 1024))) / $(human_bytes $((swap_total * 1024))) ($(calc_percent "$swap_used" "$swap_total"))${zram_hint}"
    else
        print_kv "Swap 交换:" "未开启"
    fi
}

_sysinfo_disks() {
    if ! has_cmd df; then
        print_kv "磁盘:" "未找到 df 命令"
        return
    fi
    local df_out
    # 优先使用 -P (POSIX 单行输出)，兼容 BusyBox / ZFS / LXC 长设备名不折行
    df_out=$(df -Ph 2>/dev/null || df -h / 2>/dev/null)
    # 表头按显示宽度手工对齐（中文各占 2 宽度，与下方 %-20s %7s %7s %7s %6s 严格对齐）
    printf '  %b文件系统               容量    已用    可用   占用  挂载点%b\n' "$C_GRAY" "$C_RESET"
    printf '%s\n' "$df_out" | awk '
    NR==1 { next }
    NF == 1 { pending = $1; next }
    pending != "" { $0 = pending " " $0; pending = "" }
    NF >= 6 {
        mp = $NF; usep = $(NF-1); avail = $(NF-2); used = $(NF-3); size = $(NF-4)
        fs = $1
        for (i = 2; i <= NF - 5; i++) fs = fs " " $i
        # 过滤虚拟/临时文件系统，但始终保留根挂载点 /
        if (mp != "/" && (fs ~ /^(tmpfs|devtmpfs|udev|none|shm|efivarfs|squashfs|overlay|cgmfs)$/ || mp ~ /^\/dev(\/|$)|^\/run(\/|$)|^\/sys(\/|$)/)) next
        if (mp != "/" && fs !~ /^\/dev\// && fs !~ /^[A-Za-z]:/) next
        if (length(fs) > 20) fs = "..." substr(fs, length(fs) - 16)
        printf "  %-20s %7s %7s %7s %6s  %s\n", fs, size, used, avail, usep, mp
    }'
}

_sysinfo_network() {
    local check_public_ip="$1"
    local iface="" local_ip="" ipv4_pub="" ipv6_pub="" cc="" qdisc=""

    if has_cmd ip; then
        iface=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
        if [[ -n "$iface" ]]; then
            local_ip=$(ip -4 addr show dev "$iface" 2>/dev/null | awk '/inet /{sub(/\/.*/, "", $2); print $2; exit}')
        fi
    elif has_cmd hostname; then
        local_ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    fi

    [[ -r /proc/sys/net/ipv4/tcp_congestion_control ]] && cc=$(< /proc/sys/net/ipv4/tcp_congestion_control)
    [[ -r /proc/sys/net/core/default_qdisc ]] && qdisc=$(< /proc/sys/net/core/default_qdisc)

    print_kv "默认网卡:" "${iface:-未知}  (内网 IP: ${local_ip:-未知})"
    if [[ -n "$cc" || -n "$qdisc" ]]; then
        print_kv "TCP 算法:" "${cc:-未知} / 队列: ${qdisc:-未知}"
    fi

    if [[ "$check_public_ip" == "1" ]]; then
        ipv4_pub=$(http_get "https://api-ipv4.ip.sb/ip" 2 || http_get "https://ipv4.icanhazip.com" 2 || true)
        ipv4_pub=${ipv4_pub//$'\n'/}
        ipv4_pub=${ipv4_pub//$'\r'/}
        print_kv "公网 IPv4:" "${ipv4_pub:-获取失败或无公网 IPv4}"

        ipv6_pub=$(http_get "https://api-ipv6.ip.sb/ip" 2 || http_get "https://ipv6.icanhazip.com" 2 || true)
        ipv6_pub=${ipv6_pub//$'\n'/}
        ipv6_pub=${ipv6_pub//$'\r'/}
        print_kv "公网 IPv6:" "${ipv6_pub:-无 / 未连接}"
    else
        print_kv "公网 IP:" "已跳过 (--no-ip)"
    fi

    if [[ -n "$iface" && -r /proc/net/dev ]]; then
        local rx tx
        read -r rx tx < <(awk -v dev="${iface}:" '$1==dev {print $2, $10}' /proc/net/dev)
        if [[ -n "${rx:-}" && -n "${tx:-}" ]]; then
            print_kv "累计流量:" "入站 $(human_bytes "$rx") / 出站 $(human_bytes "$tx")"
        fi
    fi
}

_sysinfo_services() {
    local ssh_port="" fw_status="未检测" docker_ver="" web_found=() sshd_cmd=""

    sshd_cmd="$(_ssh_bin)"
    if [[ -n "$sshd_cmd" ]]; then
        ssh_port=$("$sshd_cmd" -T 2>/dev/null | awk '$1=="port"{printf "%s ", $2}')
    fi
    if [[ -z "$ssh_port" && -r /etc/ssh/sshd_config ]]; then
        ssh_port=$(awk '/^[[:space:]]*Port[[:space:]]+/{printf "%s ", $2}' /etc/ssh/sshd_config)
    fi
    ssh_port=${ssh_port% }
    print_kv "SSH 端口:" "${ssh_port:-默认 22 / 未读取到}"

    print_kv "防火墙:" "$(_net_fw_status_line)"

    if has_cmd docker; then
        docker_ver=$(docker --version 2>/dev/null | sed 's/, build.*//')
        print_kv "Docker:" "${docker_ver:-已安装}"
    else
        print_kv "Docker:" "未安装"
    fi

    has_cmd nginx && web_found+=("nginx")
    has_cmd caddy && web_found+=("caddy")
    has_cmd apache2 && web_found+=("apache2")
    has_cmd httpd && web_found+=("httpd")
    if (( ${#web_found[@]} > 0 )); then
        print_kv "Web 服务:" "${web_found[*]}"
    else
        print_kv "Web 服务:" "未检测到"
    fi

    if [[ -s "$SNELL_CONF" ]]; then
        local snell_p="" snell_st="未运行"
        snell_p=$(sed -n 's/^listen = [^,]*:\([0-9]*\).*/\1/p' "$SNELL_CONF" 2>/dev/null | head -n1)
        if _snell_running; then
            snell_st="${C_GREEN}运行中${C_RESET}"
        else
            snell_st="${C_YELLOW}未运行${C_RESET}"
        fi
        print_kv "Snell v6:" "${snell_st}${snell_p:+ (TCP ${snell_p})}"
    fi

    if has_cmd docker && docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "$VW_CONTAINER"; then
        local vw_st="${C_YELLOW}未运行${C_RESET}" vw_dom=""
        if _vw_is_running; then
            vw_st="${C_GREEN}运行中${C_RESET}"
        fi
        vw_dom="$(_vw_get_env DOMAIN 2>/dev/null || true)"
        print_kv "Vaultwarden:" "${vw_st}${vw_dom:+ (${vw_dom})}"
    fi
}

show_system_info() {
    local check_public_ip=1
    if [[ "${MYBOX_NO_PUBLIC_IP:-0}" == "1" ]]; then
        check_public_ip=0
    fi
    while (( $# > 0 )); do
        case "$1" in
            --no-ip) check_public_ip=0 ;;
            --ip)    check_public_ip=1 ;;
            *)       log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done

    detect_os

    local hostname_val kernel_val arch_val load_val
    hostname_val=$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || echo "未知")
    kernel_val=$(uname -r 2>/dev/null || echo "未知")
    arch_val=$(uname -m 2>/dev/null || echo "未知")
    if [[ -r /proc/loadavg ]]; then
        load_val=$(awk '{printf "%s, %s, %s", $1, $2, $3}' /proc/loadavg)
    else
        load_val="未知"
    fi

    printf '\n%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
    printf '  %b系统信息总览%b  (%s)\n' "${C_BOLD}${C_CYAN}" "$C_RESET" "$hostname_val"
    printf '%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"

    print_section "基础信息"
    print_kv "主机名:" "$hostname_val"
    print_kv "操作系统:" "$OS_NAME"
    print_kv "包管理器:" "$PKG_MGR"
    print_kv "内核版本:" "$kernel_val"
    print_kv "CPU 架构:" "$arch_val"
    print_kv "虚拟化:" "$(_sysinfo_virt)"
    print_kv "运行时间:" "$(_sysinfo_uptime)"
    print_kv "系统时间:" "$(date '+%Y-%m-%d %H:%M:%S') ($(_sysinfo_timezone))"

    print_section "CPU 与负载"
    print_kv "CPU 型号:" "$(_sysinfo_cpu_model)"
    print_kv "核心数:" "$(_sysinfo_cpu_cores) 核"
    print_kv "当前使用率:" "$(_sysinfo_cpu_usage)"
    print_kv "系统负载:" "$load_val (1m, 5m, 15m)"

    print_section "内存与交换"
    _sysinfo_mem

    print_section "磁盘空间"
    _sysinfo_disks

    print_section "网络状态"
    _sysinfo_network "$check_public_ip"

    print_section "常用服务"
    _sysinfo_services
    printf '\n'
}

# ============================================================================
# 2. 系统更新 & 3. 系统清理（参照 kejilion.sh，去掉危险的 pkill -9 / rm -rf）
# ============================================================================

_maint_dry_run=0

_run_step() {
    if (( _maint_dry_run )); then
        printf '  %b[DRY-RUN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"
        return 0
    fi
    log_info "执行: $*"
    "$@"
}

_require_root_or_dry() {
    if (( _maint_dry_run )); then
        return 0
    fi
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
}

_apt_safe_prepare() {
    local lock
    if (( ! _maint_dry_run )) && has_cmd fuser; then
        for lock in /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/cache/apt/archives/lock; do
            if [[ -e "$lock" ]] && fuser "$lock" >/dev/null 2>&1; then
                log_err "检测到 ${lock} 正被其他 apt/dpkg 进程占用，请等待其结束后重试。"
                return 1
            fi
        done
    fi
    if (( _maint_dry_run )); then
        _run_step env DEBIAN_FRONTEND=noninteractive dpkg --configure -a
    elif has_cmd dpkg && [[ -n "$(dpkg --audit 2>/dev/null || true)" ]]; then
        log_warn "检测到未完成的 dpkg 配置，正在尝试修复..."
        DEBIAN_FRONTEND=noninteractive dpkg --configure -a || return 1
    fi
}

_vacuum_journal() {
    if ! has_cmd journalctl; then
        return 0
    fi
    _run_step journalctl --rotate || true
    _run_step journalctl --vacuum-time=1d || true
    _run_step journalctl --vacuum-size=500M || true
}

_clean_old_logs() {
    if (( _maint_dry_run )); then
        printf '  %b[DRY-RUN]%b find /var/log -type f ( -name "*.gz" -o -name "*.old" -o -name "*.[0-9]" ) -delete\n' "$C_YELLOW" "$C_RESET"
        return 0
    fi
    if [[ -d /var/log ]]; then
        log_info "清理 /var/log 下的旧轮转日志 (*.gz / *.old / *.[0-9])..."
        find /var/log -type f \( -name '*.gz' -o -name '*.old' -o -name '*.[0-9]' \) -delete 2>/dev/null || true
    fi
}

_root_used_kib() {
    has_cmd df || return 1
    df -Pk / 2>/dev/null | awk 'NR==2 {print $3}'
}

sys_update() {
    _maint_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _maint_dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done

    _require_root_or_dry || return 1

    print_section "系统更新"
    if has_cmd dnf; then
        _run_step dnf -y update
    elif has_cmd yum; then
        _run_step yum -y update
    elif has_cmd apt-get; then
        _apt_safe_prepare || return 1
        if has_cmd apt; then
            _run_step env DEBIAN_FRONTEND=noninteractive apt update -y
            _run_step env DEBIAN_FRONTEND=noninteractive apt full-upgrade -y
        else
            _run_step env DEBIAN_FRONTEND=noninteractive apt-get update -y
            _run_step env DEBIAN_FRONTEND=noninteractive apt-get dist-upgrade -y
        fi
    elif has_cmd apk; then
        _run_step apk update
        _run_step apk upgrade
        if (( ! _maint_dry_run )) && [[ ! -d "/lib/modules/$(uname -r)" ]]; then
            log_warn "检测到内核包已更新（当前运行内核 $(uname -r) 的模块目录已被新内核替换），请尽快执行 reboot 重启后再启用 BBR / ZRAM / nftables 等内核模块功能。"
        fi
    elif has_cmd pacman; then
        _run_step pacman -Syu --noconfirm
    elif has_cmd zypper; then
        _run_step zypper refresh
        _run_step zypper update -y
    elif has_cmd opkg; then
        _run_step opkg update
    else
        log_err "未检测到支持的包管理器 (dnf/yum/apt/apk/pacman/zypper/opkg)！"
        return 1
    fi

    if (( _maint_dry_run )); then
        log_ok "演练完成（未执行实际更新）。"
    else
        log_ok "系统更新完成！"
    fi
}

sys_clean() {
    _maint_dry_run=0
    local rebuild_db=0 before_kib="" after_kib="" freed_kib=0 orphans=""

    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _maint_dry_run=1 ;;
            --rebuild-db) rebuild_db=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done

    _require_root_or_dry || return 1

    print_section "系统清理"
    if (( ! _maint_dry_run )); then
        before_kib=$(_root_used_kib || true)
    fi

    if has_cmd dnf; then
        (( rebuild_db )) && _run_step rpm --rebuilddb
        _run_step dnf autoremove -y
        _run_step dnf clean all
        _run_step dnf makecache
        _vacuum_journal
    elif has_cmd yum; then
        (( rebuild_db )) && _run_step rpm --rebuilddb
        _run_step yum autoremove -y
        _run_step yum clean all
        _run_step yum makecache
        _vacuum_journal
    elif has_cmd apt-get; then
        _apt_safe_prepare || return 1
        if has_cmd apt; then
            _run_step env DEBIAN_FRONTEND=noninteractive apt autoremove --purge -y
            _run_step env DEBIAN_FRONTEND=noninteractive apt clean -y
            _run_step env DEBIAN_FRONTEND=noninteractive apt autoclean -y
        else
            _run_step env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y
            _run_step env DEBIAN_FRONTEND=noninteractive apt-get clean -y
            _run_step env DEBIAN_FRONTEND=noninteractive apt-get autoclean -y
        fi
        _vacuum_journal
    elif has_cmd apk; then
        _run_step apk cache clean
        if (( _maint_dry_run )); then
            printf '  %b[DRY-RUN]%b find /var/cache/apk -mindepth 1 -delete\n' "$C_YELLOW" "$C_RESET"
        elif [[ -d /var/cache/apk ]]; then
            find /var/cache/apk -mindepth 1 -delete 2>/dev/null || true
        fi
        _clean_old_logs
    elif has_cmd pacman; then
        if (( _maint_dry_run )); then
            printf '  %b[DRY-RUN]%b pacman -Rns --noconfirm $(pacman -Qdtq) (若有孤儿包)\n' "$C_YELLOW" "$C_RESET"
        else
            orphans=$(pacman -Qdtq 2>/dev/null || true)
            if [[ -n "$orphans" ]]; then
                # shellcheck disable=SC2086
                _run_step pacman -Rns --noconfirm $orphans
            else
                log_info "未发现可清理的孤儿包。"
            fi
        fi
        _run_step pacman -Scc --noconfirm
        _vacuum_journal
    elif has_cmd zypper; then
        _run_step zypper clean --all
        _run_step zypper refresh
        _vacuum_journal
    elif has_cmd opkg; then
        _clean_old_logs
    elif has_cmd pkg; then
        _run_step pkg autoremove -y
        _run_step pkg clean -y
        _clean_old_logs
    else
        log_err "未检测到支持的包管理器 (dnf/yum/apt/apk/pacman/zypper/opkg/pkg)！"
        return 1
    fi

    if (( _maint_dry_run )); then
        log_ok "演练完成（未执行实际清理）。"
        return 0
    fi

    after_kib=$(_root_used_kib || true)
    if [[ "$before_kib" =~ ^[0-9]+$ && "$after_kib" =~ ^[0-9]+$ ]]; then
        freed_kib=$(( before_kib - after_kib ))
        if (( freed_kib > 0 )); then
            log_ok "系统清理完成！根分区释放空间: $(human_bytes $(( freed_kib * 1024 )))"
        else
            log_ok "系统清理完成！（根分区占用无明显变化）"
        fi
    else
        log_ok "系统清理完成！"
    fi
}

# ============================================================================
# 系统管理扩展（修改登录密码 / SSH 端口 / 主机名 / 系统时区）
# ============================================================================

_sys_trim() {
    local v="$1"
    v="${v//$'\r'/}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    printf '%s' "$v"
}

# 修改登录密码（默认 root，可选开启密码登录但不删除 sshd_config.d/*）
sys_change_passwd() {
    local target_user="${1:-}" dry_run=0 enable_pw=""
    shift || true
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
    if [[ "$target_user" == "--dry-run" || "$target_user" == "-n" ]]; then
        dry_run=1
        target_user=""
    fi

    if (( ! dry_run )) && ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi

    print_section "修改登录密码"
    if [[ -z "$target_user" ]]; then
        if (( dry_run )); then
            target_user="root"
        else
            read -r -p "请输入要修改密码的用户名（直接回车默认 root）: " target_user || return 0
            target_user=$(_sys_trim "$target_user")
            target_user="${target_user:-root}"
        fi
    fi

    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b passwd %s\n' "$C_YELLOW" "$C_RESET" "$target_user"
        log_ok "演练完成（未修改密码）。"
        return 0
    fi

    if ! id "$target_user" >/dev/null 2>&1; then
        log_err "用户 ${target_user} 不存在。"
        return 1
    fi

    if ! has_cmd passwd; then
        log_err "未找到 passwd 命令。"
        return 1
    fi

    passwd "$target_user" || { log_err "修改密码未完成。"; return 1; }
    log_ok "用户 ${target_user} 密码已更新！"

    if [[ -f /etc/ssh/sshd_config && -t 0 ]]; then
        read -r -p "是否同时允许 SSH 密码登录（保留密钥登录，不删 sshd_config.d）？(y/N): " enable_pw || return 0
        if [[ "$enable_pw" =~ ^[yY]$ ]]; then
            _enable_ssh_password_config "$target_user" || return 1
        fi
    fi
}

# 安全开启 SSH 密码登录（处理 sshd_config 及 sshd_config.d/*.conf 覆盖项，绝不 rm -rf）
_enable_ssh_password_config() {
    local target_user="${1:-root}" config="/etc/ssh/sshd_config" dropin_dir="/etc/ssh/sshd_config.d"
    local f changed_files=() bak="" mode="service"

    if [[ ! -f "$config" || -L "$config" ]]; then
        log_err "未找到常规 SSH 配置文件: ${config}"
        return 1
    fi

    # 1. 备份并修改主配置 /etc/ssh/sshd_config
    cp -p "$config" "${config}.mybox.bak" || { log_err "备份 ${config} 失败。"; return 1; }
    changed_files+=("$config")

    if [[ "$target_user" == "root" ]]; then
        if grep -Eq '^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]]' "$config"; then
            sed -i -E 's/^[[:space:]]*#?[[:space:]]*PermitRootLogin[[:space:]].*/PermitRootLogin yes/' "$config"
        else
            printf '\nPermitRootLogin yes\n' >> "$config"
        fi
    fi
    if grep -Eq '^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]' "$config"; then
        sed -i -E 's/^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$config"
    else
        printf '\nPasswordAuthentication yes\n' >> "$config"
    fi

    # 2. 处理 /etc/ssh/sshd_config.d/*.conf 中的云厂商覆盖项（first-match-wins，不删文件）
    if [[ -d "$dropin_dir" ]]; then
        for f in "$dropin_dir"/*.conf; do
            [[ -f "$f" && ! -L "$f" ]] || continue
            local need_edit=0
            if grep -Eq '^[[:space:]]*PasswordAuthentication[[:space:]]+(no|NO)' "$f"; then
                need_edit=1
            fi
            if [[ "$target_user" == "root" ]] && grep -Eq '^[[:space:]]*PermitRootLogin[[:space:]]+(no|prohibit-password|without-password|forced-commands-only)' "$f"; then
                need_edit=1
            fi
            if (( need_edit )); then
                cp -p "$f" "${f}.mybox.bak" || continue
                changed_files+=("$f")
                log_info "检测到覆盖配置，正在调整: ${f}"
                sed -i -E 's/^[[:space:]]*PasswordAuthentication[[:space:]]+(no|NO)[[:space:]]*$/PasswordAuthentication yes/' "$f"
                if [[ "$target_user" == "root" ]]; then
                    sed -i -E 's/^[[:space:]]*PermitRootLogin[[:space:]]+(no|prohibit-password|without-password|forced-commands-only)[[:space:]]*$/PermitRootLogin yes/' "$f"
                fi
            fi
        done
    fi

    # 3. 校验配置，失败则按备份全部回滚
    local sshd_cmd=""
    sshd_cmd="$(_ssh_bin)"
    if [[ -n "$sshd_cmd" ]] && ! "$sshd_cmd" -t; then
        log_err "sshd 配置校验失败，正在自动回滚..."
        for f in "${changed_files[@]}"; do
            [[ -f "${f}.mybox.bak" ]] && mv -f "${f}.mybox.bak" "$f" 2>/dev/null || true
        done
        return 1
    fi

    # 4. 兼容 Ubuntu ssh.socket 模式重启
    if has_cmd systemctl && systemctl is-active --quiet ssh.socket 2>/dev/null; then
        mode="socket"
    fi
    if ! _ssh_restart_service "$mode"; then
        log_warn "SSH 服务重载失败，请手动检查 systemctl status ssh / sshd。"
        return 1
    fi

    # 5. 通过 sshd -T 验证最终生效值
    if [[ -n "$sshd_cmd" ]]; then
        local eff_root="" eff_pw=""
        eff_root=$("$sshd_cmd" -T 2>/dev/null | awk '$1=="permitrootlogin"{print $2; exit}')
        eff_pw=$("$sshd_cmd" -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2; exit}')
        if [[ "$eff_pw" == "yes" && ( "$target_user" != "root" || "$eff_root" == "yes" ) ]]; then
            log_ok "已生效: PermitRootLogin=${eff_root:-?}  PasswordAuthentication=${eff_pw:-?}（原密钥登录已保留）"
        else
            log_warn "服务已重启，但当前生效值为: PermitRootLogin=${eff_root:-?}  PasswordAuthentication=${eff_pw:-?}"
            log_info "可能存在 Match 条件或其它 Include 文件覆盖，请检查: sshd -T | grep -E 'permitrootlogin|passwordauthentication'"
        fi
    else
        log_ok "已修改配置并重启 SSH 服务（原密钥登录已保留）。"
    fi
}

# 开启 root 密码登录（菜单 5，支持 --dry-run）
sys_enable_root_passwd() {
    local dry_run=0 root_state="" set_pw="" eff_root="" eff_pw=""
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done

    if (( ! dry_run )) && ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi

    print_section "开启 root 密码登录"
    local sshd_cmd=""
    sshd_cmd="$(_ssh_bin)"
    if [[ -n "$sshd_cmd" ]]; then
        eff_root=$("$sshd_cmd" -T 2>/dev/null | awk '$1=="permitrootlogin"{print $2; exit}')
        eff_pw=$("$sshd_cmd" -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2; exit}')
        print_kv "当前 Root 登录:" "${eff_root:-未知}"
        print_kv "当前密码登录:" "${eff_pw:-未知}"
    fi
    if has_cmd passwd; then
        root_state=$(passwd -S root 2>/dev/null | awk '{print $2}')
        case "$root_state" in
            P|PS) print_kv "Root 密码状态:" "$(printf '%b已设置%b' "$C_GREEN" "$C_RESET")" ;;
            L|LK) print_kv "Root 密码状态:" "$(printf '%b已锁定 (未设置/禁用)%b' "$C_RED" "$C_RESET")" ;;
            NP)   print_kv "Root 密码状态:" "$(printf '%b空密码%b' "$C_RED" "$C_RESET")" ;;
        esac
    fi
    print_line "-" 52

    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b 如 root 密码未设置/已锁定，将提示执行 passwd root\n' "$C_YELLOW" "$C_RESET"
        printf '  %b[DRY-RUN]%b 备份并设置 /etc/ssh/sshd_config: PermitRootLogin yes, PasswordAuthentication yes\n' "$C_YELLOW" "$C_RESET"
        printf '  %b[DRY-RUN]%b 扫描 /etc/ssh/sshd_config.d/*.conf 仅替换冲突的 PasswordAuthentication/PermitRootLogin 行（不删文件）\n' "$C_YELLOW" "$C_RESET"
        printf '  %b[DRY-RUN]%b sshd -t 校验 -> 重启 SSH -> sshd -T 复核最终生效值\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未修改系统配置）。"
        return 0
    fi

    # 若 root 密码已锁定/为空，必须先设密码否则开启后也登不进
    if [[ "$root_state" == "L" || "$root_state" == "LK" || "$root_state" == "NP" ]]; then
        log_warn "检测到 root 密码当前为锁定或空状态，必须先设置 root 密码！"
        passwd root || { log_err "未设置 root 密码，已取消。"; return 1; }
    elif [[ -t 0 ]]; then
        read -r -p "是否同时修改/重置 root 密码？(y/N): " set_pw || return 0
        if [[ "$set_pw" =~ ^[yY]$ ]]; then
            passwd root || { log_err "修改 root 密码未完成。"; return 1; }
        fi
    fi

    _enable_ssh_password_config root || return 1
    log_warn "安全提示：请务必使用强密码，建议保留当前会话并新开终端验证 root 密码可登录。"
}

_ssh_current_ports() {
    local ports="" sshd_cmd=""
    sshd_cmd="$(_ssh_bin)"
    if [[ -n "$sshd_cmd" ]]; then
        ports=$("$sshd_cmd" -T 2>/dev/null | awk '$1=="port"{printf "%s ", $2}')
    fi
    if [[ -z "$ports" && -r /etc/ssh/sshd_config ]]; then
        ports=$(awk '/^[[:space:]]*Port[[:space:]]+/{printf "%s ", $2}' /etc/ssh/sshd_config)
    fi
    ports="${ports% }"
    printf '%s' "${ports:-22}"
}

_ssh_restart_service() {
    local mode="${1:-service}"
    if [[ "$mode" == "socket" ]]; then
        systemctl daemon-reload && systemctl restart ssh.socket ssh.service
    elif [[ -f /etc/alpine-release ]] && has_cmd rc-service; then
        rc-service sshd restart
    elif has_cmd apk; then
        service sshd restart
    elif has_cmd systemctl && systemctl cat ssh.service >/dev/null 2>&1; then
        systemctl restart ssh.service
    elif has_cmd systemctl; then
        systemctl restart sshd.service
    else
        service ssh restart || service sshd restart
    fi
}

_ssh_port_listening() {
    local port="$1"
    if has_cmd ss; then
        ss -H -ltn "sport = :${port}" 2>/dev/null | grep -q .
    elif has_cmd netstat; then
        netstat -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]${port}$"
    else
        return 1
    fi
}

_ssh_allow_firewall_port() {
    local port="$1"
    if has_cmd ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
        ufw allow "${port}/tcp" >/dev/null 2>&1 && log_ok "已在 ufw 放行 TCP ${port}"
    elif has_cmd firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null 2>&1 && firewall-cmd --reload >/dev/null 2>&1 && log_ok "已在 firewalld 放行 TCP ${port}"
    elif _fw_nft_active && [[ -f "$FW_STATE_FILE" ]] && declare -F _fw_ensure_ssh_port_allowed >/dev/null 2>&1; then
        _fw_ensure_ssh_port_allowed "$port"
    fi
}

# 修改 SSH 连接端口（参考 kejilion.sh 的 sshd -t 校验 + 监听检查 + 失败自动回滚，兼容 ssh.socket）
sys_change_ssh_port() {
    local new_port="${1:-}" dry_run=0 config="/etc/ssh/sshd_config" mode="service"
    local socket_override="/etc/systemd/system/ssh.socket.d/override.conf" had_socket_override=0
    shift || true
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
    if [[ "$new_port" == "--dry-run" || "$new_port" == "-n" ]]; then
        dry_run=1
        new_port=""
    fi

    if (( ! dry_run )) && ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi

    print_section "修改 SSH 连接端口"
    print_kv "当前 SSH 端口:" "$(_ssh_current_ports)"
    print_line "-" 52

    if [[ -z "$new_port" ]]; then
        if (( dry_run )); then
            new_port="55555"
        else
            log_warn "修改前请务必先在云厂商安全组/防火墙放行新端口！"
            read -r -p "请输入新的 SSH 端口 (1-65535，直接回车或 0 取消): " new_port || return 0
            new_port=$(_sys_trim "$new_port")
            [[ -z "$new_port" || "$new_port" == "0" ]] && { log_info "已取消操作。"; return 0; }
        fi
    fi

    if [[ ! "$new_port" =~ ^[0-9]{1,5}$ ]] || (( 10#$new_port < 1 || 10#$new_port > 65535 )); then
        log_err "无效端口号: ${new_port}（范围 1-65535）"
        return 1
    fi
    new_port=$((10#$new_port))

    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b 备份 %s -> %s.bak\n' "$C_YELLOW" "$C_RESET" "$config" "$config"
        printf '  %b[DRY-RUN]%b 写入 Port %s 并清理旧 Port 行（若启用 ssh.socket 则同步更新 override.conf）\n' "$C_YELLOW" "$C_RESET" "$new_port"
        printf '  %b[DRY-RUN]%b sshd -t 校验配置、放行防火墙、重启 SSH 服务并检测 %s 监听\n' "$C_YELLOW" "$C_RESET" "$new_port"
        log_ok "演练完成（未修改 SSH 配置）。"
        return 0
    fi

    if [[ ! -f "$config" || -L "$config" ]]; then
        log_err "未找到常规 SSH 配置文件: ${config}"
        return 1
    fi

    if has_cmd ss; then
        local listeners=""
        listeners=$(ss -H -ltnp "sport = :${new_port}" 2>/dev/null || true)
        if [[ -n "$listeners" ]] && ! grep -Fq '"sshd"' <<< "$listeners" && ! grep -Fq '"systemd"' <<< "$listeners"; then
            log_err "TCP 端口 ${new_port} 已被其他进程占用，已取消修改。"
            return 1
        fi
    fi

    if has_cmd systemctl && systemctl is-active --quiet ssh.socket 2>/dev/null; then
        mode="socket"
        [[ -d /run/sshd ]] || mkdir -p -m 0755 /run/sshd || return 1
        if [[ -f "$socket_override" ]]; then
            cp -p "$socket_override" "${socket_override}.bak" && had_socket_override=1
        fi
    fi

    local sshd_cmd=""
    sshd_cmd="$(_ssh_bin)"
    if [[ -n "$sshd_cmd" ]] && ! "$sshd_cmd" -t; then
        log_err "当前 sshd 配置本身存在错误，请先修复后再改端口。"
        return 1
    fi

    cp -p "$config" "${config}.bak" || { log_err "备份 ${config} 失败。"; return 1; }
    if ! sed -i -e "1i Port ${new_port}" -e '/^[[:space:]]*[Pp][Oo][Rr][Tt][[:space:]=]/d' "$config" \
        || ! grep -Fxq "Port ${new_port}" "$config" \
        || { [[ -n "$sshd_cmd" ]] && ! "$sshd_cmd" -t; }; then
        log_err "新配置写入或 sshd -t 校验失败，正在恢复原配置..."
        cp -p "${config}.bak" "$config" 2>/dev/null || true
        return 1
    fi

    if [[ "$mode" == "socket" ]]; then
        mkdir -p /etc/systemd/system/ssh.socket.d
        cat <<EOF > "$socket_override"
[Socket]
ListenStream=
ListenStream=${new_port}
EOF
    fi

    _ssh_allow_firewall_port "$new_port"

    local attempt
    if _ssh_restart_service "$mode"; then
        for attempt in 1 2 3 4 5 6 7 8 9 10; do
            if _ssh_port_listening "$new_port"; then
                [[ -f "${socket_override}.bak" ]] && rm -f "${socket_override}.bak"
                log_ok "SSH 端口已修改为: ${new_port}（监听正常）"
                log_warn "请保留当前 SSH 会话，先新开一个终端确认端口 ${new_port} 能登录再退出！"
                return 0
            fi
            sleep 0.2
        done
    fi

    log_err "新端口 ${new_port} 未进入监听状态，正在自动恢复原配置..."
    cp -p "${config}.bak" "$config" 2>/dev/null || true
    if [[ "$mode" == "socket" ]]; then
        if (( had_socket_override )) && [[ -f "${socket_override}.bak" ]]; then
            mv -f "${socket_override}.bak" "$socket_override"
        else
            rm -f "$socket_override"
        fi
    fi
    _ssh_restart_service "$mode" || \
        log_err "自动恢复失败！请保持当前会话并检查 ${config}.bak 和 SSH 服务状态。"
    return 1
}

# 修改主机名
sys_change_hostname() {
    local new_hostname="${1:-}" dry_run=0 current_hostname=""
    shift || true
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
    if [[ "$new_hostname" == "--dry-run" || "$new_hostname" == "-n" ]]; then
        dry_run=1
        new_hostname=""
    fi

    if (( ! dry_run )) && ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi

    current_hostname=$(uname -n 2>/dev/null || hostname 2>/dev/null || echo "未知")
    print_section "修改主机名"
    print_kv "当前主机名:" "$current_hostname"
    print_line "-" 52

    if [[ -z "$new_hostname" ]]; then
        if (( dry_run )); then
            new_hostname="my-vps"
        else
            read -r -p "请输入新的主机名（直接回车或 0 取消）: " new_hostname || return 0
            new_hostname=$(_sys_trim "$new_hostname")
            [[ -z "$new_hostname" || "$new_hostname" == "0" ]] && { log_info "已取消操作。"; return 0; }
        fi
    fi

    if [[ ! "$new_hostname" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$ ]]; then
        log_err "无效主机名: ${new_hostname}（仅允许字母、数字、连字符和点，且不能以连字符开头或结尾）"
        return 1
    fi

    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b 设置主机名为 %s (hostnamectl / /etc/hostname)\n' "$C_YELLOW" "$C_RESET" "$new_hostname"
        printf '  %b[DRY-RUN]%b 更新 /etc/hosts 中 127.0.0.1 与 ::1 条目\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未修改主机名）。"
        return 0
    fi

    if [[ -f /etc/alpine-release ]] || ! has_cmd hostnamectl; then
        printf '%s\n' "$new_hostname" > /etc/hostname
        has_cmd hostname && hostname "$new_hostname" || true
    else
        hostnamectl set-hostname "$new_hostname" || { log_err "hostnamectl 设置失败。"; return 1; }
    fi

    if [[ -f /etc/hosts ]]; then
        if grep -Eq '^127\.0\.0\.1[[:space:]]' /etc/hosts; then
            sed -i -E "s|^127\.0\.0\.1[[:space:]].*|127.0.0.1       ${new_hostname} localhost localhost.localdomain|" /etc/hosts
        else
            printf '127.0.0.1       %s localhost localhost.localdomain\n' "$new_hostname" >> /etc/hosts
        fi
        if grep -Eq '^::1[[:space:]]' /etc/hosts; then
            sed -i -E "s|^::1[[:space:]].*|::1             ${new_hostname} localhost localhost.localdomain ipv6-localhost ipv6-loopback|" /etc/hosts
        else
            printf '::1             %s localhost localhost.localdomain ipv6-localhost ipv6-loopback\n' "$new_hostname" >> /etc/hosts
        fi
    fi

    log_ok "主机名已修改为: ${new_hostname}（重连 SSH 后提示符生效）"
}

# 修改系统时区
_sys_apply_timezone() {
    local tz="$1" dry_run="${2:-0}"
    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b 设置系统时区为 %s\n' "$C_YELLOW" "$C_RESET" "$tz"
        log_ok "演练完成（未修改系统时区）。"
        return 0
    fi
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
    if [[ ! -f "/usr/share/zoneinfo/${tz}" ]]; then
        if has_cmd timedatectl && timedatectl list-timezones 2>/dev/null | grep -Fxq "$tz"; then
            :
        elif [[ -f /etc/alpine-release ]] && has_cmd apk; then
            apk add --no-cache tzdata >/dev/null 2>&1 || true
        fi
    fi
    if [[ -f /etc/alpine-release ]] || ! has_cmd timedatectl; then
        if [[ ! -f "/usr/share/zoneinfo/${tz}" ]]; then
            log_err "未找到时区文件: /usr/share/zoneinfo/${tz}（可先安装 tzdata）"
            return 1
        fi
        ln -sf "/usr/share/zoneinfo/${tz}" /etc/localtime
        printf '%s\n' "$tz" > /etc/timezone
        has_cmd hwclock && hwclock --systohc >/dev/null 2>&1 || true
    else
        timedatectl set-timezone "$tz" || { log_err "设置时区失败: ${tz}"; return 1; }
    fi
    log_ok "时区已切换为: ${tz}  (当前时间: $(date '+%Y-%m-%d %H:%M:%S'))"
}

sys_change_timezone() {
    local tz_arg="${1:-}" dry_run=0
    shift || true
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
    if [[ "$tz_arg" == "--dry-run" || "$tz_arg" == "-n" ]]; then
        dry_run=1
        tz_arg=""
    fi

    if [[ -n "$tz_arg" ]]; then
        _sys_apply_timezone "$tz_arg" "$dry_run"
        return $?
    fi

    if (( dry_run )); then
        _sys_apply_timezone "Asia/Shanghai" 1
        return 0
    fi

    local sub="" cur_tz=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        cur_tz=$(_sysinfo_timezone)
        print_section "修改系统时区"
        print_kv "当前时区:" "$cur_tz"
        print_kv "当前时间:" "$(date '+%Y-%m-%d %H:%M:%S')"
        print_line "-" 52
        printf '  %b亚洲%b\n' "$C_GRAY" "$C_RESET"
        printf '  1.  Asia/Shanghai   (中国上海)    2.  Asia/Hong_Kong (中国香港)\n'
        printf '  3.  Asia/Tokyo      (日本东京)    4.  Asia/Seoul     (韩国首尔)\n'
        printf '  5.  Asia/Singapore  (新加坡)      6.  Asia/Bangkok   (泰国曼谷)\n'
        printf '  %b欧洲%b\n' "$C_GRAY" "$C_RESET"
        printf '  11. Europe/London   (英国伦敦)    12. Europe/Berlin  (德国柏林)\n'
        printf '  13. Europe/Paris    (法国巴黎)    14. Europe/Moscow  (莫斯科)\n'
        printf '  %b美洲与标准时间%b\n' "$C_GRAY" "$C_RESET"
        printf '  21. America/Los_Angeles (美西)    22. America/New_York (美东)\n'
        printf '  31. UTC (世界协调时间)            99. 手动输入时区名称\n'
        print_line "-" 52
        printf '  0.  返回系统管理\n'
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1)  _sys_apply_timezone "Asia/Shanghai"; press_enter ;;
            2)  _sys_apply_timezone "Asia/Hong_Kong"; press_enter ;;
            3)  _sys_apply_timezone "Asia/Tokyo"; press_enter ;;
            4)  _sys_apply_timezone "Asia/Seoul"; press_enter ;;
            5)  _sys_apply_timezone "Asia/Singapore"; press_enter ;;
            6)  _sys_apply_timezone "Asia/Bangkok"; press_enter ;;
            11) _sys_apply_timezone "Europe/London"; press_enter ;;
            12) _sys_apply_timezone "Europe/Berlin"; press_enter ;;
            13) _sys_apply_timezone "Europe/Paris"; press_enter ;;
            14) _sys_apply_timezone "Europe/Moscow"; press_enter ;;
            21) _sys_apply_timezone "America/Los_Angeles"; press_enter ;;
            22) _sys_apply_timezone "America/New_York"; press_enter ;;
            31) _sys_apply_timezone "UTC"; press_enter ;;
            99)
                local custom_tz=""
                read -r -p "请输入时区（如 Asia/Taipei）: " custom_tz || continue
                custom_tz=$(_sys_trim "$custom_tz")
                [[ -n "$custom_tz" ]] && _sys_apply_timezone "$custom_tz"
                press_enter
                ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 开启 / 调整 / 关闭 ZRAM 交换空间（兼容原 vps-init.sh zram-swap.service）
sys_zram_configure() {
    local zram_size="${1:-}" dry_run=0
    shift || true
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
    if [[ "$zram_size" == "--dry-run" || "$zram_size" == "-n" ]]; then
        dry_run=1
        zram_size=""
    fi

    if (( ! dry_run )) && ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi

    if [[ "$zram_size" == "status" ]]; then
        print_section "ZRAM 交换空间状态"
        if has_cmd zramctl && [[ -n "$(zramctl --noheadings 2>/dev/null || true)" ]]; then
            zramctl
        else
            log_info "当前未启用 ZRAM 设备。"
        fi
        return 0
    fi

    if [[ "$zram_size" == "off" || "$zram_size" == "disable" || "$zram_size" == "0" ]]; then
        print_section "关闭并移除 ZRAM 交换空间"
        if (( dry_run )); then
            if has_cmd systemctl; then
                printf '  %b[DRY-RUN]%b 停止/禁用 zram-swap.service，swapoff 并 reset /dev/zram*\n' "$C_YELLOW" "$C_RESET"
            elif has_cmd rc-service; then
                printf '  %b[DRY-RUN]%b 停止/移除 OpenRC zram-swap 服务，swapoff 并 reset /dev/zram*\n' "$C_YELLOW" "$C_RESET"
            else
                printf '  %b[DRY-RUN]%b swapoff 并 reset /dev/zram*\n' "$C_YELLOW" "$C_RESET"
            fi
            log_ok "演练完成（未修改 ZRAM）。"
            return 0
        fi
        if has_cmd systemctl; then
            systemctl stop zram-swap.service 2>/dev/null || true
            systemctl disable zram-swap.service 2>/dev/null || true
            rm -f /etc/systemd/system/zram-swap.service
            systemctl daemon-reload
        elif has_cmd rc-service; then
            rc-service zram-swap stop 2>/dev/null || true
            rc-update del zram-swap boot 2>/dev/null || true
            rc-update del zram-swap default 2>/dev/null || true
            rm -f /etc/init.d/zram-swap
        fi
        local d
        for d in /dev/zram*; do
            if [[ -b "$d" ]]; then
                swapoff "$d" 2>/dev/null || true
                has_cmd zramctl && zramctl --reset "$d" 2>/dev/null || true
            fi
        done
        log_ok "ZRAM 交换空间已关闭并移除。"
        return 0
    fi

    print_section "开启 / 调整 ZRAM 交换空间"
    if has_cmd zramctl; then
        local cur_zram=""
        cur_zram=$(zramctl --noheadings --output NAME,ALGORITHM,DISKSIZE 2>/dev/null | awk 'NR==1{print $1" ("$2", "$3")"}')
        print_kv "当前 ZRAM:" "${cur_zram:-未启用}"
    fi
    print_line "-" 52

    if [[ -z "$zram_size" ]]; then
        if (( dry_run )); then
            zram_size="1G"
        else
            read -r -p "输入 ZRAM 大小（如 1G / 2G / 512M，输入 off 关闭，直接回车默认 1G）: " zram_size || return 0
            zram_size=$(_sys_trim "$zram_size")
            zram_size="${zram_size:-1G}"
            if [[ "$zram_size" == "off" || "$zram_size" == "disable" || "$zram_size" == "0" ]]; then
                sys_zram_configure off
                return $?
            fi
        fi
    fi

    if [[ ! "$zram_size" =~ ^[0-9]+[KkMmGgTt]?$ ]]; then
        log_err "无效的 ZRAM 大小格式: ${zram_size}（示例: 512M、1G、2G）"
        return 1
    fi

    if (( dry_run )); then
        if [[ -f /etc/alpine-release ]] && ! has_cmd zramctl; then
            printf '  %b[DRY-RUN]%b apk add --no-cache util-linux-misc\n' "$C_YELLOW" "$C_RESET"
        fi
        printf '  %b[DRY-RUN]%b modprobe zram && zramctl --find --size %s --algorithm zstd/lz4\n' "$C_YELLOW" "$C_RESET" "$zram_size"
        if has_cmd systemctl; then
            printf '  %b[DRY-RUN]%b 写入 /etc/systemd/system/zram-swap.service 并 systemctl enable --now\n' "$C_YELLOW" "$C_RESET"
        elif has_cmd rc-service && [[ -f /etc/alpine-release ]]; then
            printf '  %b[DRY-RUN]%b 写入 /etc/init.d/zram-swap 并 rc-update add zram-swap boot && rc-service zram-swap start\n' "$C_YELLOW" "$C_RESET"
        fi
        log_ok "演练完成（未修改 ZRAM）。"
        return 0
    fi

    if _is_container; then
        log_warn "检测到容器/LXC 环境 ($(_sysinfo_virt))，若宿主机未开放 zram 内核模块可能无法启用。"
    fi

    if ! has_cmd zramctl; then
        if [[ -f /etc/alpine-release ]] && has_cmd apk; then
            log_info "正在安装 Alpine ZRAM 工具包: util-linux-misc"
            if ! apk add --no-cache util-linux-misc >/dev/null 2>&1; then
                log_err "安装 util-linux-misc 失败，请手动执行: apk add util-linux-misc"
                return 1
            fi
        fi
    fi
    if ! has_cmd zramctl; then
        log_err "未找到 zramctl 命令（通常由 util-linux / util-linux-misc 提供）。"
        return 1
    fi
    if ! modprobe zram 2>/dev/null; then
        if [[ -f /etc/alpine-release && ! -d "/lib/modules/$(uname -r)" ]]; then
            log_err "加载 zram 内核模块失败：内核刚升级且尚未重启（缺少 /lib/modules/$(uname -r)），请先重启后再试。"
        else
            log_err "加载 zram 内核模块失败（容器或精简内核可能不支持 ZRAM）。"
        fi
        return 1
    fi

    log_info "正在配置 ZRAM 交换空间 (${zram_size})..."
    has_cmd systemctl && systemctl stop zram-swap.service 2>/dev/null || true
    has_cmd rc-service && rc-service zram-swap stop 2>/dev/null || true
    local d
    for d in /dev/zram*; do
        if [[ -b "$d" ]]; then
            swapoff "$d" 2>/dev/null || true
            zramctl --reset "$d" 2>/dev/null || true
        fi
    done

    if has_cmd systemctl; then
        cat <<EOF > /etc/systemd/system/zram-swap.service
[Unit]
Description=Configure ${zram_size} ZRAM swap device
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'modprobe zram && dev=\$(zramctl --find --size ${zram_size} --algorithm zstd 2>/dev/null || zramctl --find --size ${zram_size} --algorithm lz4) && mkswap "\$dev" && swapon -p 100 "\$dev"'
ExecStop=/bin/sh -c 'for d in /dev/zram*; do [ -b "\$d" ] && swapoff "\$d" 2>/dev/null || true; [ -b "\$d" ] && zramctl --reset "\$d" 2>/dev/null || true; done'

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl disable zram-swap.service 2>/dev/null || true
        if ! systemctl enable --now zram-swap.service; then
            log_err "启动 zram-swap.service 失败，请检查 journalctl -u zram-swap.service。"
            return 1
        fi
        log_ok "ZRAM (${zram_size}) 已启用并设为开机自启。"
    elif has_cmd rc-service && [[ -f /etc/alpine-release ]]; then
        cat <<EOF > /etc/init.d/zram-swap
#!/sbin/openrc-run
description="Configure ${zram_size} ZRAM swap device"

depend() {
    need localmount
    before swap
}

start() {
    ebegin "Starting ZRAM swap (${zram_size})"
    modprobe zram || return 1
    local d dev=""
    for d in /dev/zram*; do
        [ -b "\$d" ] && swapoff "\$d" 2>/dev/null || true
        [ -b "\$d" ] && zramctl --reset "\$d" 2>/dev/null || true
    done
    dev=\$(zramctl --find --size "${zram_size}" --algorithm zstd 2>/dev/null || zramctl --find --size "${zram_size}" --algorithm lz4) || return 1
    mkswap "\$dev" >/dev/null && swapon -p 100 "\$dev"
    eend \$?
}

stop() {
    ebegin "Stopping ZRAM swap"
    local d
    for d in /dev/zram*; do
        [ -b "\$d" ] && swapoff "\$d" 2>/dev/null || true
        [ -b "\$d" ] && zramctl --reset "\$d" 2>/dev/null || true
    done
    eend 0
}
EOF
        chmod +x /etc/init.d/zram-swap
        rc-update add zram-swap boot >/dev/null 2>&1 || true
        if ! rc-service zram-swap start; then
            log_err "启动 OpenRC zram-swap 服务失败。"
            return 1
        fi
        log_ok "ZRAM (${zram_size}) 已启用并设为 OpenRC 开机自启。"
    else
        local dev=""
        dev=$(zramctl --find --size "${zram_size}" --algorithm zstd 2>/dev/null || zramctl --find --size "${zram_size}" --algorithm lz4) || {
            log_err "创建 ZRAM 设备失败。"
            return 1
        }
        mkswap "$dev" && swapon -p 100 "$dev" || { log_err "激活 ZRAM Swap 失败。"; return 1; }
        log_ok "ZRAM (${zram_size}) 已启用（非 systemd/OpenRC 环境，未配置开机自启）。"
    fi
    zramctl || true
}

# 1. 系统管理主菜单
sys_menu() {
    local sub=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        printf '\n%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        printf '  %b系统管理%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
        printf '%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        printf '  %b1.%b  系统信息查询\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  系统更新\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  系统清理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b4.%b  修改登录密码\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  开启 root 密码登录\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  修改 SSH 连接端口\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b  修改主机名\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  修改系统时区\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b  开启 / 调整 ZRAM 交换空间\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回主菜单\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")

        case "$sub" in
            1) show_system_info; press_enter ;;
            2) sys_update; press_enter ;;
            3) sys_clean; press_enter ;;
            4) sys_change_passwd; press_enter ;;
            5) sys_enable_root_passwd; press_enter ;;
            6) sys_change_ssh_port; press_enter ;;
            7) sys_change_hostname; press_enter ;;
            8) sys_change_timezone ;;
            9) sys_zram_configure; press_enter ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# ============================================================================
# 2. 网络管理（内核更新、BBR+FQ 开关卸载、删除指定内核、IPv6 开关、DNS 优化）
# ============================================================================

_net_bbr_conf="/etc/sysctl.d/99-mybox-bbr.conf"
_net_bbr_mod_conf="/etc/modules-load.d/mybox-bbr.conf"
_net_ipv6_conf="/etc/sysctl.d/99-mybox-ipv6.conf"
_net_dry_run=0

_net_run() {
    if (( _net_dry_run )); then
        printf '  %b[DRY-RUN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"
        return 0
    fi
    log_info "执行: $*"
    "$@"
}

_net_require_root() {
    if (( _net_dry_run )); then
        return 0
    fi
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
}

_net_parse_dry_flag() {
    _net_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _net_dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
}

_net_apply_sysctl() {
    local conf="${1:-}"
    if (( _net_dry_run )); then
        [[ -n "$conf" ]] && _net_run sysctl -p "$conf" || _net_run sysctl --system
        return 0
    fi
    if [[ -n "$conf" ]]; then
        sysctl -p "$conf" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1
    else
        sysctl --system >/dev/null 2>&1 || sysctl -p >/dev/null 2>&1
    fi
}

_net_reboot_prompt() {
    local ans=""
    if (( _net_dry_run )) || [[ ! -t 0 ]]; then
        return 0
    fi
    read -r -p "是否现在重启服务器使更改生效？(y/N): " ans || return 0
    if [[ "$ans" =~ ^[yY]$ ]]; then
        log_warn "正在重启服务器..."
        reboot
    else
        log_info "已跳过重启，请稍后手动执行 reboot 生效。"
    fi
}

_net_update_boot() {
    log_info "正在更新系统引导..."
    if has_cmd bootctl && bootctl is-installed >/dev/null 2>&1; then
        _net_run bootctl update || true
        log_info "检测到 systemd-boot，引导条目已由包管理器钩子处理。"
    elif has_cmd grubby; then
        local latest=""
        latest=$(grubby --info=ALL 2>/dev/null | awk -F= '/^kernel/{gsub(/"/,"",$2); print $2}' | sort -V | tail -n 1)
        if [[ -n "$latest" ]]; then
            _net_run grubby --set-default="$latest" || true
            log_ok "默认启动内核已设为: ${latest##*/}"
        fi
    elif has_cmd update-grub; then
        _net_run update-grub || true
    elif has_cmd grub2-mkconfig; then
        if [[ -f /boot/efi/EFI/redhat/grub.cfg ]]; then
            _net_run grub2-mkconfig -o /boot/efi/EFI/redhat/grub.cfg || true
        elif [[ -f /boot/efi/EFI/centos/grub.cfg ]]; then
            _net_run grub2-mkconfig -o /boot/efi/EFI/centos/grub.cfg || true
        elif [[ -f /boot/grub2/grub.cfg ]]; then
            _net_run grub2-mkconfig -o /boot/grub2/grub.cfg || true
        fi
    fi
}

_net_bbr_status_line() {
    local cc="" qdisc="" avail=""
    [[ -r /proc/sys/net/ipv4/tcp_congestion_control ]] && cc=$(< /proc/sys/net/ipv4/tcp_congestion_control)
    [[ -r /proc/sys/net/core/default_qdisc ]] && qdisc=$(< /proc/sys/net/core/default_qdisc)
    [[ -r /proc/sys/net/ipv4/tcp_available_congestion_control ]] && avail=$(< /proc/sys/net/ipv4/tcp_available_congestion_control)

    if [[ "$cc" == "bbr" && "$qdisc" == "fq" ]]; then
        printf '%b已开启 (BBR + FQ)%b' "$C_GREEN" "$C_RESET"
    elif [[ "$cc" == "bbr" ]]; then
        printf '%b已开启 BBR%b (队列: %s)' "$C_GREEN" "$C_RESET" "${qdisc:-未知}"
    elif [[ " ${avail} " == *" bbr "* ]]; then
        printf '%b未开启%b (内核支持 BBR，可直接开启)' "$C_YELLOW" "$C_RESET"
    else
        printf '%b未开启%b (当前内核未加载/不支持 BBR)' "$C_RED" "$C_RESET"
    fi
}

_is_container() {
    local v=""
    v=$(_sysinfo_virt)
    case "$v" in
        *lxc*|*LXC*|*incus*|*Incus*|*openvz*|*OpenVZ*|*docker*|*podman*|*container*) return 0 ;;
    esac
    [[ -d /dev/.incus-systemd-credentials || -e /dev/.incus-mounts || -d /proc/vz ]] && return 0
    return 1
}

_net_ipv6_status_line() {
    local dis_all="" has_v6="" ip6=""
    [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && dis_all=$(< /proc/sys/net/ipv6/conf/all/disable_ipv6)
    if has_cmd ip; then
        has_v6=$(ip -6 addr show scope global 2>/dev/null | awk '/inet6/{print $2; exit}')
    fi
    if [[ "$dis_all" == "1" ]]; then
        printf '%b已关闭%b (disable_ipv6=1)' "$C_RED" "$C_RESET"
    elif [[ "$dis_all" == "0" ]]; then
        if [[ -n "$has_v6" ]]; then
            ip6="${has_v6%/*}"
            if [[ "$ip6" == fc* || "$ip6" == fd* ]]; then
                printf '%b已开启%b (内网/ULA: %s)' "$C_GREEN" "$C_RESET" "$ip6"
            else
                printf '%b已开启%b (%s)' "$C_GREEN" "$C_RESET" "$ip6"
            fi
        else
            printf '%b已开启%b (当前无公网 IPv6 地址)' "$C_GREEN" "$C_RESET"
        fi
    else
        printf '未知'
    fi
}

_net_show_status() {
    detect_os
    local arch_val kernel_val cc="" qdisc="" dns_val=""
    arch_val=$(uname -m 2>/dev/null || echo "未知")
    kernel_val=$(uname -r 2>/dev/null || echo "未知")
    [[ -r /proc/sys/net/ipv4/tcp_congestion_control ]] && cc=$(< /proc/sys/net/ipv4/tcp_congestion_control)
    [[ -r /proc/sys/net/core/default_qdisc ]] && qdisc=$(< /proc/sys/net/core/default_qdisc)
    if [[ -r /etc/resolv.conf ]]; then
        dns_val=$(awk '/^[[:space:]]*nameserver[[:space:]]+/{printf "%s ", $2}' /etc/resolv.conf)
        dns_val="${dns_val% }"
    fi

    printf '\n%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
    printf '  %b网络管理%b  (内核 / BBR / IPv6 / DNS)\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
    print_kv "系统版本:" "$OS_NAME"
    print_kv "系统架构:" "$arch_val"
    print_kv "当前内核:" "$kernel_val"
    print_kv "BBR 状态:" "$(_net_bbr_status_line)"
    print_kv "TCP 算法:" "拥塞控制 ${cc:-未知} / 队列 ${qdisc:-未知}"
    print_kv "IPv6 状态:" "$(_net_ipv6_status_line)"
    print_kv "当前 DNS:" "${dns_val:-未配置}"
    print_kv "防火墙:" "$(_net_fw_status_line)"
    print_line "-" 52
}

_fw_ufw_active() {
    has_cmd ufw && ufw status 2>/dev/null | head -n1 | grep -q '^Status: active'
}

_fw_firewalld_active() {
    has_cmd firewall-cmd && firewall-cmd --state >/dev/null 2>&1
}

_fw_nft_active() {
    has_cmd nft || return 1
    if has_cmd systemctl && systemctl is-active --quiet nftables 2>/dev/null; then
        return 0
    elif has_cmd rc-service && rc-service nftables status >/dev/null 2>&1; then
        return 0
    fi
    # 兼容直接通过 nft -f 加载的规则集（忽略空表/无规则）
    local tables=""
    tables=$(nft list tables 2>/dev/null || true)
    [[ -n "$tables" ]]
}

_fw_iptables_has_rules() {
    has_cmd iptables || return 1
    local pol="" cnt=0
    pol=$(iptables -S INPUT 2>/dev/null | awk '$1=="-P" && $2=="INPUT"{print $3; exit}')
    cnt=$(iptables -S INPUT 2>/dev/null | grep -cE '^-A ' || true)
    [[ ( -n "$pol" && "$pol" != "ACCEPT" ) ]] || (( cnt > 0 ))
}

_net_fw_status_line() {
    # 第一轮：优先报告“实际运行中”的防火墙，避免未启用的 ufw 遮蔽运行中的 nftables/firewalld
    local active=()
    _fw_ufw_active       && active+=("ufw (已开启)")
    _fw_firewalld_active && active+=("firewalld (已开启)")
    if _fw_nft_active; then
        if [[ -f "$FW_STATE_FILE" ]]; then
            local drop_pkts=""
            drop_pkts=$(nft list chain inet filter input 2>/dev/null | awk '/counter packets .* drop/{s=$3} END{print s}')
            if [[ -n "$drop_pkts" ]]; then
                active+=("nftables (隐身模式 · 已拦截 ${drop_pkts} 包)")
            else
                active+=("nftables (隐身模式)")
            fi
        else
            active+=("nftables (已开启)")
        fi
    fi
    if (( ${#active[@]} == 0 )) && _fw_iptables_has_rules; then
        local rules_cnt=0
        rules_cnt=$(iptables -S INPUT 2>/dev/null | grep -cE '^-A ' || true)
        active+=("iptables (已加载 ${rules_cnt} 条 INPUT 规则)")
    fi

    if (( ${#active[@]} > 0 )); then
        local joined="${active[0]}" i
        for (( i=1; i<${#active[@]}; i++ )); do
            joined="${joined} + ${active[$i]}"
        done
        printf '%b%s%b' "$C_GREEN" "$joined" "$C_RESET"
        return 0
    fi

    # 第二轮：无活跃防火墙时，提示已安装的未启用工具
    if has_cmd ufw; then
        printf '%bufw (已关闭)%b' "$C_YELLOW" "$C_RESET"
    elif has_cmd firewall-cmd; then
        printf '%bfirewalld (已关闭)%b' "$C_YELLOW" "$C_RESET"
    elif has_cmd nft; then
        printf '%bnftables (已关闭)%b' "$C_YELLOW" "$C_RESET"
    elif has_cmd iptables; then
        printf 'iptables (无自定义规则)'
    else
        printf '未检测'
    fi
}

_net_check_boot_space() {
    has_cmd df || return 0
    local avail_mb=0 target="/boot"
    [[ -d /boot ]] || target="/"
    avail_mb=$(df -Pm "$target" 2>/dev/null | awk 'NR==2 {print $4}')
    if [[ "$avail_mb" =~ ^[0-9]+$ ]] && (( avail_mb < 150 )); then
        log_warn "${target} 可用空间仅 ${avail_mb} MiB（建议至少 150 MiB），升级内核可能失败！"
        if [[ -t 0 ]]; then
            local ans=""
            read -r -p "仍要继续吗？(y/N): " ans || return 1
            [[ "$ans" =~ ^[yY]$ ]] || return 1
        fi
    fi
}

# 4.1 更新内核
net_update_kernel() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1
    detect_os

    local arch_val kernel_val choice="" pkg_suffix="" os_major="" codename=""
    arch_val=$(uname -m 2>/dev/null || echo "")
    kernel_val=$(uname -r 2>/dev/null || echo "")

    print_section "更新内核"
    if _is_container; then
        log_warn "检测到当前为容器/LXC 环境 ($(_sysinfo_virt))，内核由宿主机共享管理，不支持在容器内更新内核。"
        return 0
    fi
    printf '  %b1.%b  安装/更新官方稳定内核\n' "$C_CYAN" "$C_RESET"
    printf '  %b2.%b  安装/更新官方最新内核（Backports / HWE / ELRepo）\n' "$C_CYAN" "$C_RESET"
    printf '  %b0.%b  返回\n' "$C_CYAN" "$C_RESET"
    print_line "-" 52
    if (( _net_dry_run )); then
        choice="1"
    else
        printf '请选择更新方式: '
        read -r choice || return 0
        choice="${choice//$'\r'/}"
    fi

    [[ "$choice" == "0" || -z "$choice" ]] && return 0
    if [[ "$choice" != "1" && "$choice" != "2" ]]; then
        log_warn "无效选项: $choice"
        return 1
    fi

    if (( ! _net_dry_run )); then
        _net_check_boot_space || { log_info "已取消内核更新。"; return 0; }
        local confirm=""
        read -r -p "更新内核前建议备份重要数据，确定继续？(y/N): " confirm || return 0
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            log_info "已取消内核更新。"
            return 0
        fi
    fi

    if has_cmd apt-get; then
        _net_run apt-get update
        local os_like=""
        if [[ -r /etc/os-release ]]; then
            os_like=$(awk -F= '/^ID_LIKE=/{gsub(/"/,"",$2); print $2}' /etc/os-release)
            codename=$(awk -F= '/^VERSION_CODENAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release)
        fi

        if [[ "$OS_ID" == "ubuntu" || "$OS_ID" == "pop" || "$os_like" == *"ubuntu"* ]]; then
            if [[ "$choice" == "2" && -n "$OS_VERSION" ]] && apt-cache show "linux-generic-hwe-${OS_VERSION}" >/dev/null 2>&1; then
                _net_run apt-get install --install-recommends -y "linux-generic-hwe-${OS_VERSION}"
            else
                _net_run apt-get install -y linux-image-generic linux-headers-generic
            fi
        else
            case "$arch_val" in
                x86_64)  pkg_suffix="amd64" ;;
                aarch64) pkg_suffix="arm64" ;;
                *) log_err "暂不支持架构: ${arch_val}"; return 1 ;;
            esac
            local img_pkg="linux-image-${pkg_suffix}" hdr_pkg="linux-headers-${pkg_suffix}"
            if [[ "$kernel_val" == *cloud* ]]; then
                img_pkg="linux-image-cloud-${pkg_suffix}"
                hdr_pkg="linux-headers-cloud-${pkg_suffix}"
                log_info "检测到当前为 cloud 内核，优先匹配 ${img_pkg}"
            fi
            if [[ "$choice" == "2" && "$OS_ID" == "debian" && -n "$codename" ]]; then
                local bp_suite="${codename}-backports"
                local bp_file="/etc/apt/sources.list.d/mybox-backports.list"
                if ! grep -rqh "${bp_suite}" /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
                    if (( _net_dry_run )); then
                        printf '  %b[DRY-RUN]%b 写入 %s (%s)\n' "$C_YELLOW" "$C_RESET" "$bp_file" "$bp_suite"
                    else
                        printf 'deb http://deb.debian.org/debian %s main\n' "$bp_suite" > "$bp_file"
                        log_info "已添加 Backports 源: ${bp_file}"
                    fi
                    _net_run apt-get update
                fi
                _net_run apt-get install -t "$bp_suite" -y "$img_pkg" "$hdr_pkg"
            else
                _net_run apt-get install -y "$img_pkg" "$hdr_pkg"
            fi
        fi
    elif has_cmd dnf || has_cmd yum; then
        local pm="yum"
        has_cmd dnf && pm="dnf"
        if [[ "$arch_val" != "x86_64" ]]; then
            log_err "当前暂仅支持 x86_64 架构的 RHEL/CentOS 系列内核更新。"
            return 1
        fi
        os_major="${OS_VERSION%%.*}"
        if [[ "$choice" == "2" ]]; then
            case "$os_major" in
                7|8|9|10)
                    _net_run rpm --import https://www.elrepo.org/RPM-GPG-KEY-elrepo.org
                    _net_run "$pm" install -y "https://www.elrepo.org/elrepo-release-${os_major}.el${os_major}.elrepo.noarch.rpm"
                    _net_run "$pm" --enablerepo=elrepo-kernel install -y kernel-ml kernel-ml-headers
                    ;;
                *)
                    log_err "ELRepo 暂不支持系统主版本: ${os_major:-未知}"
                    return 1
                    ;;
            esac
        else
            if [[ "$os_major" == "7" ]]; then
                _net_run "$pm" install -y kernel kernel-headers
            else
                _net_run "$pm" install -y kernel kernel-core kernel-headers
            fi
        fi
    elif has_cmd apk; then
        if [[ "$kernel_val" == *virt* ]]; then
            _net_run apk update
            _net_run apk add --upgrade linux-virt
        else
            _net_run apk update
            _net_run apk add --upgrade linux-lts
        fi
    else
        log_err "未检测到支持的包管理器。"
        return 1
    fi

    _net_update_boot
    if (( _net_dry_run )); then
        log_ok "演练完成（未执行实际内核更新）。"
    else
        log_ok "内核更新完成，重启后生效！"
        _net_reboot_prompt
    fi
}

# 4.2 开启 BBR + FQ
net_bbr_enable() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "开启 BBR + FQ"
    local avail=""
    [[ -r /proc/sys/net/ipv4/tcp_available_congestion_control ]] && avail=$(< /proc/sys/net/ipv4/tcp_available_congestion_control)

    if (( ! _net_dry_run )); then
        modprobe tcp_bbr >/dev/null 2>&1 || true
        modprobe sch_fq >/dev/null 2>&1 || true
        [[ -r /proc/sys/net/ipv4/tcp_available_congestion_control ]] && avail=$(< /proc/sys/net/ipv4/tcp_available_congestion_control)
        if [[ " ${avail} " != *" bbr "* ]]; then
            log_warn "当前内核可用算法为 [${avail:-未知}]，未包含 bbr，请先在菜单 1 更新内核。"
            return 1
        fi
    fi

    if (( _net_dry_run )); then
        printf '  %b[DRY-RUN]%b modprobe tcp_bbr && modprobe sch_fq\n' "$C_YELLOW" "$C_RESET"
        printf '  %b[DRY-RUN]%b 清理旧配置中的 default_qdisc / tcp_congestion_control\n' "$C_YELLOW" "$C_RESET"
        printf '  %b[DRY-RUN]%b 写入 %s: net.core.default_qdisc=fq, net.ipv4.tcp_congestion_control=bbr\n' "$C_YELLOW" "$C_RESET" "$_net_bbr_conf"
        printf '  %b[DRY-RUN]%b 写入 %s: sch_fq\n' "$C_YELLOW" "$C_RESET" "$_net_bbr_mod_conf"
        _net_apply_sysctl "$_net_bbr_conf"
        log_ok "演练完成（未修改系统配置）。"
        return 0
    fi

    local f
    for f in /etc/sysctl.conf /etc/sysctl.d/99-sysctl.conf /etc/sysctl.d/99-kejilion-bbr.conf /etc/sysctl.d/99-bbr.conf; do
        [[ -f "$f" ]] && sed -i '/net\.core\.default_qdisc/d; /net\.ipv4\.tcp_congestion_control/d' "$f" 2>/dev/null || true
    done
    rm -f /etc/sysctl.d/99-bbr.conf /etc/modules-load.d/bbr.conf

    mkdir -p /etc/sysctl.d /etc/modules-load.d
    cat > "$_net_bbr_conf" <<'EOF'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
    cat > "$_net_bbr_mod_conf" <<'EOF'
tcp_bbr
sch_fq
EOF

    _net_apply_sysctl "$_net_bbr_conf" || true

    local cur_cc="" cur_q=""
    [[ -r /proc/sys/net/ipv4/tcp_congestion_control ]] && cur_cc=$(< /proc/sys/net/ipv4/tcp_congestion_control)
    [[ -r /proc/sys/net/core/default_qdisc ]] && cur_q=$(< /proc/sys/net/core/default_qdisc)
    if [[ "$cur_cc" == "bbr" && "$cur_q" == "fq" ]]; then
        log_ok "已开启并生效: BBR + FQ (${_net_bbr_conf})"
    else
        log_warn "配置已写入，但当前运行时算法为 [${cur_cc:-未知} + ${cur_q:-未知}]，可尝试重启生效。"
    fi
}

# 4.3 卸载 BBR + FQ（仅清理 BBR/qdisc 行，不动其他 sysctl 调优参数）
net_bbr_disable() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "卸载 BBR + FQ"
    if (( _net_dry_run )); then
        printf '  %b[DRY-RUN]%b rm -f %s %s /etc/sysctl.d/99-kejilion-bbr.conf\n' "$C_YELLOW" "$C_RESET" "$_net_bbr_conf" "$_net_bbr_mod_conf"
        printf '  %b[DRY-RUN]%b 清理 /etc/sysctl.conf / /etc/sysctl.d/99-sysctl.conf 中 default_qdisc 和 tcp_congestion_control 行\n' "$C_YELLOW" "$C_RESET"
        printf '  %b[DRY-RUN]%b sysctl -w net.core.default_qdisc=pfifo_fast net.ipv4.tcp_congestion_control=cubic\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未修改系统配置）。"
        return 0
    fi

    rm -f "$_net_bbr_conf" "$_net_bbr_mod_conf" /etc/sysctl.d/99-kejilion-bbr.conf /etc/sysctl.d/99-bbr.conf /etc/modules-load.d/bbr.conf /etc/modules-load.d/tcpx-qdisc.conf
    local f
    for f in /etc/sysctl.conf /etc/sysctl.d/99-sysctl.conf; do
        [[ -f "$f" ]] && sed -i '/net\.core\.default_qdisc/d; /net\.ipv4\.tcp_congestion_control/d' "$f" 2>/dev/null || true
    done

    sysctl -w net.core.default_qdisc=pfifo_fast >/dev/null 2>&1 || true
    sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1 || true
    _net_apply_sysctl || true

    local cur_cc="" cur_q=""
    [[ -r /proc/sys/net/ipv4/tcp_congestion_control ]] && cur_cc=$(< /proc/sys/net/ipv4/tcp_congestion_control)
    [[ -r /proc/sys/net/core/default_qdisc ]] && cur_q=$(< /proc/sys/net/core/default_qdisc)
    log_ok "已卸载 BBR + FQ 配置！当前算法: ${cur_cc:-未知} / 队列: ${cur_q:-未知}"
    log_info "注：仅移除了 BBR 与队列设置，未改动其他系统调优参数。如未完全回退可重启生效。"
}

# 4.4 删除指定内核（多选 + 防删光保护）
net_delete_kernel() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "删除指定内核"
    if _is_container; then
        log_warn "检测到当前为容器/LXC 环境 ($(_sysinfo_virt))，内核由宿主机共享管理，无需/不支持在容器内删除内核。"
        return 0
    fi
    local current_kernel="" pkg_type="" kernel_list=()
    current_kernel=$(uname -r 2>/dev/null || echo "")

    if has_cmd dpkg-query; then
        pkg_type="deb"
        mapfile -t kernel_list < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null | awk '$1=="ii" {print $2}' | grep -E '^(linux-(image|headers|modules)|pve-kernel|proxmox-kernel|proxmox-headers|raspberrypi-kernel)' | sort -V)
    elif has_cmd rpm; then
        pkg_type="rpm"
        mapfile -t kernel_list < <(rpm -qa 2>/dev/null | grep -E '^kernel(-ml|-lt|-uek|-rt|-plus)?(-image|-core|-modules|-devel|-headers)?-[0-9]' | sort -V)
    elif has_cmd apk; then
        log_info "Alpine Linux (apk) 仅维护单一内核包（如 linux-virt / linux-lts），升级时自动替换旧内核，无需手动删除。"
        return 0
    else
        log_err "当前系统包管理器暂不支持交互式删除内核。"
        return 1
    fi

    if (( ${#kernel_list[@]} == 0 )); then
        log_warn "未检测到可管理的内核包。"
        return 0
    fi

    print_kv "当前运行内核:" "${current_kernel:-未知}"
    print_line "-" 52
    local i pkg
    for i in "${!kernel_list[@]}"; do
        pkg="${kernel_list[$i]}"
        if [[ -n "$current_kernel" && "$pkg" == *"$current_kernel"* ]]; then
            printf '  %b[%d] %s  [*当前运行中*]%b\n' "$C_GREEN" "$i" "$pkg" "$C_RESET"
        else
            printf '  [%d] %s\n' "$i" "$pkg"
        fi
    done
    print_line "-" 52

    if (( _net_dry_run )); then
        log_ok "演练模式：仅列出已安装内核，不执行删除。"
        return 0
    fi

    local del_choices=""
    read -r -p "输入要删除的编号（多选用空格分隔，直接回车取消）: " del_choices || return 0
    del_choices="${del_choices//$'\r'/}"
    if [[ -z "$del_choices" ]]; then
        log_info "已取消操作。"
        return 0
    fi

    local pkgs_to_del=() is_del_current=0 idx selected_pkg
    for idx in $del_choices; do
        if [[ "$idx" =~ ^[0-9]+$ ]] && (( idx >= 0 && idx < ${#kernel_list[@]} )); then
            selected_pkg="${kernel_list[$idx]}"
            pkgs_to_del+=("$selected_pkg")
            [[ -n "$current_kernel" && "$selected_pkg" == *"$current_kernel"* ]] && is_del_current=1
        else
            log_warn "无效编号已忽略: ${idx}"
        fi
    done

    if (( ${#pkgs_to_del[@]} == 0 )); then
        log_info "未选择有效的内核包。"
        return 0
    fi

    # 安全屏障：确保至少保留一个可引导内核镜像包，防止重启变砖
    local remaining_images=0 joined=" ${pkgs_to_del[*]} "
    for pkg in "${kernel_list[@]}"; do
        if [[ "$pkg_type" == "deb" ]]; then
            [[ "$pkg" != linux-image-* && "$pkg" != pve-kernel-* && "$pkg" != proxmox-kernel-* ]] && continue
            [[ "$pkg" == linux-image-amd64 || "$pkg" == linux-image-arm64 || "$pkg" == linux-image-cloud-amd64 || "$pkg" == linux-image-cloud-arm64 || "$pkg" == linux-image-generic ]] && continue
        else
            [[ ! "$pkg" =~ ^kernel(-ml|-lt|-uek|-rt|-plus)?-[0-9] ]] && continue
        fi
        [[ "$joined" != *" $pkg "* ]] && remaining_images=$((remaining_images + 1))
    done

    if (( remaining_images == 0 )); then
        log_err "操作已阻止！删除所选包后将没有任何可引导内核镜像，重启会导致无法启动！"
        return 1
    fi

    printf '\n即将彻底卸载以下内核包：\n'
    printf '  %b%s%b\n\n' "$C_RED" "${pkgs_to_del[*]}" "$C_RESET"

    if (( is_del_current )); then
        log_err "高危警告：所选列表包含【当前正在运行的内核】！"
        local confirm_danger=""
        read -r -p "如确定要继续，请输入大写 YES 确认: " confirm_danger || return 0
        if [[ "$confirm_danger" != "YES" ]]; then
            log_info "已取消操作。"
            return 0
        fi
    else
        local confirm=""
        read -r -p "确认卸载？(y/N): " confirm || return 0
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            log_info "已取消操作。"
            return 0
        fi
    fi

    if [[ "$pkg_type" == "deb" ]]; then
        apt-get purge -y "${pkgs_to_del[@]}"
        apt-get autoremove -y >/dev/null 2>&1 || true
    else
        rpm -e --nodeps "${pkgs_to_del[@]}"
    fi

    _net_update_boot
    log_ok "指定内核卸载完毕，引导已更新！"
}

# 4.5 / 4.6 开启与关闭 IPv6（兼容 Debian/Ubuntu/RHEL 与 Alpine/OpenRC，检测 LXC 只读 /proc/sys，并自动联动 Snell）
net_ipv6_enable() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "开启 IPv6"
    if (( _net_dry_run )); then
        printf '  %b[DRY-RUN]%b 清理旧配置 disable_ipv6 及残留 99-snell-ipv4.conf，写入 %s (=0)\n' "$C_YELLOW" "$C_RESET" "$_net_ipv6_conf"
        _net_apply_sysctl "$_net_ipv6_conf"
        log_ok "演练完成（未修改系统配置）。"
        return 0
    fi

    local f
    for f in /etc/sysctl.conf /etc/sysctl.d/99-sysctl.conf; do
        [[ -f "$f" ]] && sed -i '/net\.ipv6\.conf\.all\.disable_ipv6/d; /net\.ipv6\.conf\.default\.disable_ipv6/d; /net\.ipv6\.conf\.lo\.disable_ipv6/d' "$f" 2>/dev/null || true
    done
    # 清理旧版 snell.sh 在 Alpine 遗留的同名段 sysctl 文件，避免重启后覆盖 99-mybox-ipv6.conf
    if [[ -f "$SNELL_V6_SYSCTL_FILE" ]]; then
        rm -f "$SNELL_V6_SYSCTL_FILE"
        log_info "已清理旧版遗留配置: ${SNELL_V6_SYSCTL_FILE}"
    fi
    mkdir -p /etc/sysctl.d
    cat > "$_net_ipv6_conf" <<'EOF'
net.ipv6.conf.all.disable_ipv6 = 0
net.ipv6.conf.default.disable_ipv6 = 0
net.ipv6.conf.lo.disable_ipv6 = 0
EOF
    if [[ -f /etc/alpine-release ]] && has_cmd rc-update; then
        rc-update add sysctl boot >/dev/null 2>&1 || true
    fi
    _net_apply_sysctl "$_net_ipv6_conf" || true

    local dis_all=""
    [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && dis_all=$(< /proc/sys/net/ipv6/conf/all/disable_ipv6)
    if [[ "$dis_all" == "0" ]]; then
        # 关闭 IPv6 时内核会清空静态 IPv6 地址与默认路由；若 Alpine /etc/network/interfaces 有静态 inet6 配置，无中断恢复地址与默认路由
        if [[ -f /etc/alpine-release && -r /etc/network/interfaces ]] && has_cmd ip \
            && [[ -z "$(ip -6 addr show scope global 2>/dev/null)" ]]; then
            local _v6_line="" _v6_dev="" _v6_addr="" _v6_gw=""
            while IFS= read -r _v6_line; do
                if [[ "$_v6_line" =~ ^[[:space:]]*iface[[:space:]]+([^[:space:]]+)[[:space:]]+inet6[[:space:]]+static ]]; then
                    _v6_dev="${BASH_REMATCH[1]}"
                    _v6_addr=""
                    _v6_gw=""
                elif [[ "$_v6_line" =~ ^[[:space:]]*(iface|auto|allow-) ]]; then
                    _v6_dev=""
                elif [[ -n "$_v6_dev" ]]; then
                    if [[ "$_v6_line" =~ ^[[:space:]]+address[[:space:]]+([^[:space:]]+) ]]; then
                        _v6_addr="${BASH_REMATCH[1]}"
                        ip -6 addr replace "$_v6_addr" dev "$_v6_dev" 2>/dev/null || true
                    elif [[ "$_v6_line" =~ ^[[:space:]]+gateway[[:space:]]+([^[:space:]]+) ]]; then
                        _v6_gw="${BASH_REMATCH[1]}"
                        ip -6 route replace default via "$_v6_gw" dev "$_v6_dev" metric 1 onlink 2>/dev/null \
                            || ip -6 route replace default via "$_v6_gw" dev "$_v6_dev" 2>/dev/null || true
                    fi
                fi
            done < /etc/network/interfaces
        fi
        log_ok "IPv6 已开启！当前状态: $(_net_ipv6_status_line)"
    else
        log_warn "sysctl 写入未生效（当前状态: $(_net_ipv6_status_line)）。"
        if _is_container; then
            log_warn "检测到容器（如 LXC）环境，/proc/sys 通常为只读，无法在容器内开关系统 IPv6，请在宿主机配置。"
        fi
    fi
}

net_ipv6_disable() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "关闭 IPv6"
    if (( _net_dry_run )); then
        printf '  %b[DRY-RUN]%b 清理旧配置 disable_ipv6 并写入 %s (all/default=1, lo=0)\n' "$C_YELLOW" "$C_RESET" "$_net_ipv6_conf"
        _net_apply_sysctl "$_net_ipv6_conf"
        log_ok "演练完成（未修改系统配置）。"
        return 0
    fi

    local f
    for f in /etc/sysctl.conf /etc/sysctl.d/99-sysctl.conf; do
        [[ -f "$f" ]] && sed -i '/net\.ipv6\.conf\.all\.disable_ipv6/d; /net\.ipv6\.conf\.default\.disable_ipv6/d; /net\.ipv6\.conf\.lo\.disable_ipv6/d' "$f" 2>/dev/null || true
    done
    rm -f "$SNELL_V6_SYSCTL_FILE" 2>/dev/null || true
    mkdir -p /etc/sysctl.d
    cat > "$_net_ipv6_conf" <<'EOF'
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 0
EOF
    if [[ -f /etc/alpine-release ]] && has_cmd rc-update; then
        rc-update add sysctl boot >/dev/null 2>&1 || true
    fi
    _net_apply_sysctl "$_net_ipv6_conf" || true

    local dis_all=""
    [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && dis_all=$(< /proc/sys/net/ipv6/conf/all/disable_ipv6)
    if [[ "$dis_all" == "1" ]]; then
        log_ok "IPv6 已关闭！当前状态: $(_net_ipv6_status_line)"
    else
        log_warn "sysctl 写入失败：无法关闭系统内核 IPv6（当前状态: $(_net_ipv6_status_line)）。"
        if _is_container; then
            log_warn "LXC 容器通常将 /proc/sys 挂载为只读，无法在容器内关闭系统 IPv6，需在宿主机关闭。"
        fi
    fi

    # 自动联动已安装的 Snell：避免关闭 IPv6 后 [::] 绑定失败，同时在 LXC 只读环境下确保节点仍走纯 IPv4
    if [[ -s "$SNELL_CONF" ]] && _snell_load_state; then
        if [[ "$SNELL_NETMODE" != "ipv4-only" ]] || grep -q '\[::\]:' "$SNELL_CONF" 2>/dev/null; then
            SNELL_NETMODE="ipv4-only"
            _snell_write_conf
            _snell_svc restart || true
            log_info "已自动联动将 Snell 节点切换为仅 IPv4 监听与出口（0.0.0.0:${SNELL_PORT}）。"
        fi
    fi
}

# 4.7 优化 DNS（参照 kejilion.sh 的 auto_optimize_dns + set_dns_ui）
_dns_write_resolv() {
    local v4_1="$1" v4_2="$2" v6_1="$3" v6_2="$4"
    local has_v4="" has_v6="" tmp="" bak="/etc/resolv.conf.mybox.bak"

    has_v4=$(http_get "https://api-ipv4.ip.sb/ip" 2 || true)
    has_v6=$(http_get "https://api-ipv6.ip.sb/ip" 2 || true)
    if [[ -z "$has_v4" && -z "$has_v6" ]]; then
        # 离线/超时兜底：检查本地全局 IPv6，默认写 IPv4 DNS
        has_v4="fallback"
        if has_cmd ip && [[ -n "$(ip -6 addr show scope global 2>/dev/null | awk '/inet6/{print $2; exit}')" ]]; then
            has_v6="fallback"
        fi
    fi

    local lines=()
    [[ -n "$has_v4" ]] && lines+=("nameserver ${v4_1}" "nameserver ${v4_2}")
    [[ -n "$has_v6" ]] && lines+=("nameserver ${v6_1}" "nameserver ${v6_2}")
    if (( ${#lines[@]} == 0 )); then
        lines=("nameserver ${v4_1}" "nameserver ${v4_2}")
    fi

    if (( _net_dry_run )); then
        printf '  %b[DRY-RUN]%b 将写入 /etc/resolv.conf:\n' "$C_YELLOW" "$C_RESET"
        local l
        for l in "${lines[@]}"; do printf '    %s\n' "$l"; done
        has_cmd chattr && printf '  %b[DRY-RUN]%b chattr +i /etc/resolv.conf\n' "$C_YELLOW" "$C_RESET"
        return 0
    fi

    if [[ -f /etc/resolv.conf && ! -f "$bak" ]]; then
        cp -f /etc/resolv.conf "$bak" 2>/dev/null && log_info "已备份原配置至 ${bak}"
    fi

    tmp=$(mktemp /tmp/resolv.conf.XXXXXX) || { log_err "创建临时文件失败。"; return 1; }
    printf '%s\n' "${lines[@]}" > "$tmp"

    has_cmd chattr && chattr -i /etc/resolv.conf 2>/dev/null || true
    # 若 /etc/resolv.conf 是软链接（如 systemd-resolved），先移除软链接以免覆盖目标桩文件
    if [[ -L /etc/resolv.conf ]]; then
        rm -f /etc/resolv.conf
    fi
    cat "$tmp" > /etc/resolv.conf || { rm -f "$tmp"; log_err "写入 /etc/resolv.conf 失败。"; return 1; }
    rm -f "$tmp"

    if has_cmd chattr; then
        chattr +i /etc/resolv.conf 2>/dev/null || log_warn "未能锁定 /etc/resolv.conf (chattr +i)"
    else
        log_warn "未安装 chattr (e2fsprogs)，重启或 DHCP 续租后 DNS 可能被覆盖。"
    fi

    log_ok "DNS 优化完成！当前 /etc/resolv.conf:"
    sed 's/^/  /' /etc/resolv.conf
}

net_dns_apply() {
    local mode="${1:-google}"
    shift || true
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    case "$mode" in
        google|g)
            log_info "应用 Google DNS..."
            _dns_write_resolv "8.8.8.8" "8.8.4.4" "2001:4860:4860::8888" "2001:4860:4860::8844"
            ;;
        cloudflare|cf)
            log_info "应用 Cloudflare DNS..."
            _dns_write_resolv "1.1.1.1" "1.1.1.2" "2606:4700:4700::1111" "2606:4700:4700::1112"
            ;;
        cisco|opendns)
            log_info "应用 Cisco (OpenDNS)..."
            _dns_write_resolv "208.67.222.222" "208.67.220.220" "2620:119:35::35" "2620:119:53::53"
            ;;
        unlock)
            if (( _net_dry_run )); then
                printf '  %b[DRY-RUN]%b chattr -i /etc/resolv.conf\n' "$C_YELLOW" "$C_RESET"
            elif has_cmd chattr; then
                chattr -i /etc/resolv.conf 2>/dev/null || true
                log_ok "已解除 /etc/resolv.conf 锁定。"
            else
                log_warn "未安装 chattr。"
            fi
            ;;
        *)
            log_err "未知 DNS 模式: ${mode}（支持 google / cloudflare / cisco / unlock）"
            return 1
            ;;
    esac
}

net_dns_menu() {
    local sub=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        print_section "优化 DNS 地址"
        printf '  %b当前 /etc/resolv.conf：%b\n' "$C_GRAY" "$C_RESET"
        if [[ -r /etc/resolv.conf ]]; then
            sed 's/^/    /' /etc/resolv.conf
        else
            printf '    (无法读取)\n'
        fi
        print_line "-" 52
        printf '  %b1.%b  Google DNS（8.8.8.8 / 8.8.4.4）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  Cloudflare DNS（1.1.1.1 / 1.1.1.2）\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  Cisco DNS（208.67.222.222 / 208.67.220.220）\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  手动编辑 /etc/resolv.conf\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  解锁 /etc/resolv.conf（chattr -i）\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回网络管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub="${sub//$'\r'/}"
        sub="${sub#"${sub%%[![:space:]]*}"}"
        sub="${sub%"${sub##*[![:space:]]}"}"

        case "$sub" in
            1) net_dns_apply google; press_enter ;;
            2) net_dns_apply cloudflare; press_enter ;;
            3) net_dns_apply cisco; press_enter ;;
            4)
                if ! is_root; then
                    log_err "该功能需要 root 权限运行。"
                else
                    local editor=""
                    has_cmd nano && editor="nano"
                    [[ -z "$editor" ]] && has_cmd vi && editor="vi"
                    if [[ -z "$editor" ]]; then
                        log_err "未找到 nano 或 vi 编辑器。"
                    else
                        has_cmd chattr && chattr -i /etc/resolv.conf 2>/dev/null || true
                        "$editor" /etc/resolv.conf
                        has_cmd chattr && chattr +i /etc/resolv.conf 2>/dev/null || true
                        log_ok "已保存并重新锁定 /etc/resolv.conf"
                    fi
                fi
                press_enter
                ;;
            5) net_dns_apply unlock; press_enter ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 4.8 / 4.9 打开与关闭防火墙
net_fw_enable() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "打开防火墙"
    local ssh_ports port
    ssh_ports=$(_ssh_current_ports)

    # 若已有活跃防火墙，避免再叠加开启第二个防火墙（如 ufw 覆盖 nftables）
    if _fw_ufw_active || _fw_firewalld_active || _fw_nft_active; then
        log_ok "防火墙已在运行: $(_net_fw_status_line)"
        log_info "无需重复开启。"
        return 0
    fi

    if has_cmd ufw; then
        for port in $ssh_ports; do
            if (( _net_dry_run )); then
                _net_run ufw allow "${port}/tcp"
            else
                ufw allow "${port}/tcp" >/dev/null 2>&1 || true
                log_info "已提前放行当前 SSH 端口: ${port}/tcp"
            fi
        done
        _net_run ufw --force enable
        (( ! _net_dry_run )) && log_ok "ufw 防火墙已开启！当前状态: $(_net_fw_status_line)"
    elif has_cmd firewall-cmd; then
        _net_run systemctl enable --now firewalld
        for port in $ssh_ports; do
            if (( _net_dry_run )); then
                _net_run firewall-cmd --permanent --add-port="${port}/tcp"
            else
                firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null 2>&1 || true
                log_info "已提前放行当前 SSH 端口: ${port}/tcp"
            fi
        done
        _net_run firewall-cmd --reload
        (( ! _net_dry_run )) && log_ok "firewalld 防火墙已开启！当前状态: $(_net_fw_status_line)"
    elif has_cmd nft; then
        if has_cmd systemctl; then
            log_warn "检测到 nftables（开启前请确认 /etc/nftables.conf 已放行 SSH 端口 ${ssh_ports}）。"
            _net_run systemctl enable --now nftables
        elif has_cmd rc-service && [[ -f /etc/init.d/nftables ]]; then
            # Alpine OpenRC 的 /etc/nftables.nft 默认 policy drop 且不放行 SSH，直接启动会锁死 SSH！
            if [[ -f "$FW_STATE_FILE" && -f /etc/nftables.conf ]]; then
                if (( ! _net_dry_run )); then
                    _fw_openrc_sync_nft_conf || true
                else
                    printf '  %b[DRY-RUN]%b 同步 /etc/conf.d/nftables rules_file="/etc/nftables.conf"\n' "$C_YELLOW" "$C_RESET"
                fi
                _net_run rc-update add nftables default
                _net_run rc-service nftables start
            else
                local openrc_rf="/etc/nftables.nft"
                if [[ -r /etc/conf.d/nftables ]]; then
                    local cfg_rf=""
                    cfg_rf="$(sed -n 's/^[[:space:]]*rules_file="\([^"]*\)".*/\1/p' /etc/conf.d/nftables | tail -n1)"
                    [[ -n "$cfg_rf" ]] && openrc_rf="$cfg_rf"
                fi
                local safe_ssh=0
                if [[ -r "$openrc_rf" ]]; then
                    if ! grep -Eq 'hook[[:space:]]+input.*policy[[:space:]]+drop' "$openrc_rf"; then
                        safe_ssh=1
                    else
                        for port in $ssh_ports; do
                            if grep -Eq "dport[[:space:]]+(\{[^}]*\b${port}\b|${port}\b)" "$openrc_rf" \
                                || grep -Eq '@whitelist_v[46].*accept' "$openrc_rf"; then
                                safe_ssh=1
                                break
                            fi
                        done
                    fi
                fi
                if (( ! safe_ssh )); then
                    log_err "已阻止启动 OpenRC nftables：规则文件 ${openrc_rf} 为默认 DROP 且未检测到 SSH 端口 (${ssh_ports}) 放行规则，直接启动会锁死 SSH！"
                    log_info "请先使用「4. 防火墙与隐身加固 (mb fw)」生成含当前 SSH 白名单的规则后再启用。"
                    return 1
                fi
                _net_run rc-update add nftables default
                _net_run rc-service nftables start
            fi
        elif [[ -f /etc/nftables.conf ]]; then
            _net_run nft -f /etc/nftables.conf
        elif [[ -f /etc/nftables.nft ]]; then
            _net_run nft -f /etc/nftables.nft
        else
            log_err "未找到 nftables 服务管理器或规则文件 (/etc/nftables.conf / /etc/nftables.nft)。"
            return 1
        fi
        (( ! _net_dry_run )) && log_ok "nftables 服务已开启！当前状态: $(_net_fw_status_line)"
    else
        log_warn "未检测到 ufw / firewalld / nftables。"
        if has_cmd apk; then
            log_info "如需安装 nftables（Alpine）: apk add nftables"
        else
            log_info "如需安装 ufw（Debian/Ubuntu）: apt-get install -y ufw"
        fi
        return 1
    fi

    if (( _net_dry_run )); then
        log_ok "演练完成（未修改防火墙）。"
    fi
}

net_fw_disable() {
    _net_parse_dry_flag "$@"
    _net_require_root || return 1

    print_section "关闭防火墙"
    local closed_any=0
    if _fw_ufw_active; then
        _net_run ufw disable
        closed_any=1
    fi
    if _fw_firewalld_active; then
        _net_run systemctl disable --now firewalld
        closed_any=1
    fi
    if _fw_nft_active; then
        if has_cmd systemctl; then
            _net_run systemctl disable --now nftables
            _net_run nft flush ruleset || true
        elif has_cmd rc-service; then
            _net_run rc-service nftables stop || true
            _net_run rc-update del nftables default || true
            _net_run nft flush ruleset
        else
            _net_run nft flush ruleset
        fi
        closed_any=1
    fi

    if (( closed_any )); then
        if (( _net_dry_run )); then
            log_ok "演练完成（未修改防火墙）。"
        else
            log_ok "防火墙已关闭！当前状态: $(_net_fw_status_line)"
        fi
        return 0
    fi

    if has_cmd iptables && _fw_iptables_has_rules; then
        if (( _net_dry_run )); then
            printf '  %b[DRY-RUN]%b iptables -P INPUT ACCEPT; iptables -P FORWARD ACCEPT; iptables -P OUTPUT ACCEPT; iptables -F\n' "$C_YELLOW" "$C_RESET"
            log_ok "演练完成（未修改防火墙）。"
            return 0
        fi
        if [[ -t 0 ]]; then
            local ans=""
            log_warn "仅检测到 iptables 规则，将清空 filter 表规则并设默认 ACCEPT（不清空 nat/Docker 规则）。"
            read -r -p "确定继续？(y/N): " ans || return 0
            [[ "$ans" =~ ^[yY]$ ]] || { log_info "已取消操作。"; return 0; }
        fi
        iptables -P INPUT ACCEPT
        iptables -P FORWARD ACCEPT
        iptables -P OUTPUT ACCEPT
        iptables -F
        if has_cmd ip6tables; then
            ip6tables -P INPUT ACCEPT 2>/dev/null || true
            ip6tables -P FORWARD ACCEPT 2>/dev/null || true
            ip6tables -P OUTPUT ACCEPT 2>/dev/null || true
            ip6tables -F 2>/dev/null || true
        fi
        log_ok "iptables 规则已放行清空！当前状态: $(_net_fw_status_line)"
    else
        log_info "当前没有正在运行的防火墙（状态: $(_net_fw_status_line)）。"
        return 0
    fi
}

# 2. 网络管理主菜单
net_menu() {
    local sub=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        _net_show_status
        printf '  %b1.%b  更新内核\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  开启 BBR + FQ\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  卸载 BBR + FQ\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  删除指定内核\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  开启 IPv6\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  关闭 IPv6\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b  优化 DNS\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  打开防火墙\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b  关闭防火墙\n' "$C_CYAN" "$C_RESET"
        printf '  %b10.%b 隐身防火墙与白名单管理 (nftables)\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回主菜单\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub="${sub//$'\r'/}"
        sub="${sub#"${sub%%[![:space:]]*}"}"
        sub="${sub%"${sub##*[![:space:]]}"}"

        case "$sub" in
            1) net_update_kernel; press_enter ;;
            2) net_bbr_enable; press_enter ;;
            3) net_bbr_disable; press_enter ;;
            4) net_delete_kernel; press_enter ;;
            5) net_ipv6_enable; press_enter ;;
            6) net_ipv6_disable; press_enter ;;
            7) net_dns_menu ;;
            8) net_fw_enable; press_enter ;;
            9) net_fw_disable; press_enter ;;
            10) fw_menu ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# ============================================================================
# 3. 网站管理 & Docker 管理（参照 kejilion.sh lib/docker.sh，去掉遥测与硬编码第三方源风险）
# ============================================================================

_docker_dry_run=0

_docker_run() {
    if (( _docker_dry_run )); then
        printf '  %b[DRY-RUN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"
        return 0
    fi
    log_info "执行: $*"
    "$@"
}

_docker_parse_dry() {
    _docker_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _docker_dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
}

_docker_require_root() {
    if (( _docker_dry_run )); then
        return 0
    fi
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
}

_docker_require_installed() {
    if ! has_cmd docker; then
        log_warn "尚未安装 Docker，请先选择「1. 安装/更新 Docker 环境」。"
        return 1
    fi
}

_pkg_install_one() {
    local pkg="$1"
    if has_cmd apt-get; then
        DEBIAN_FRONTEND=noninteractive apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg"
    elif has_cmd dnf; then
        dnf install -y "$pkg"
    elif has_cmd yum; then
        yum install -y "$pkg"
    elif has_cmd apk; then
        apk add --no-cache "$pkg"
    elif has_cmd pacman; then
        pacman -S --noconfirm "$pkg"
    elif has_cmd zypper; then
        zypper install -y "$pkg"
    else
        return 1
    fi
}

_docker_service_cmd() {
    local action="$1"
    if has_cmd systemctl; then
        case "$action" in
            enable)  systemctl enable --now docker ;;
            restart) systemctl restart docker ;;
            start)   systemctl start docker ;;
            stop)    systemctl stop docker ;;
        esac
    elif has_cmd rc-service; then
        case "$action" in
            enable)  rc-update add docker default && rc-service docker start ;;
            restart) rc-service docker restart ;;
            start)   rc-service docker start ;;
            stop)    rc-service docker stop ;;
        esac
    else
        service docker "$action"
    fi
}

_docker_status_summary() {
    if ! has_cmd docker; then
        printf '  %b环境状态:%b %b未安装 Docker%b\n' "$C_GRAY" "$C_RESET" "$C_YELLOW" "$C_RESET"
        return 0
    fi
    local c_cnt=0 i_cnt=0 n_cnt=0 v_cnt=0
    c_cnt=$(docker ps -a -q 2>/dev/null | wc -l | tr -d ' ')
    i_cnt=$(docker images -q 2>/dev/null | wc -l | tr -d ' ')
    n_cnt=$(docker network ls -q 2>/dev/null | wc -l | tr -d ' ')
    v_cnt=$(docker volume ls -q 2>/dev/null | wc -l | tr -d ' ')
    printf '  %b已安装 Docker%b  容器: %b%s%b  镜像: %b%s%b  网络: %b%s%b  卷: %b%s%b\n' \
        "$C_GREEN" "$C_RESET" "$C_GREEN" "$c_cnt" "$C_RESET" "$C_GREEN" "$i_cnt" "$C_RESET" \
        "$C_GREEN" "$n_cnt" "$C_RESET" "$C_GREEN" "$v_cnt" "$C_RESET"
}

_docker_print_container_networks() {
    local ids="" cid info cname netinfo line nname ipaddr
    ids=$(docker ps -q 2>/dev/null || true)
    if [[ -z "$ids" ]]; then
        log_info "当前没有运行中的容器。"
        return 0
    fi
    printf '  %b容器名称                 网络名称                 IP 地址%b\n' "$C_GRAY" "$C_RESET"
    print_line "-" 60
    for cid in $ids; do
        info=$(docker inspect --format '{{.Name}}{{range $net, $cfg := .NetworkSettings.Networks}} {{$net}} {{$cfg.IPAddress}}{{end}}' "$cid" 2>/dev/null || true)
        [[ -z "$info" ]] && continue
        cname="${info%% *}"
        cname="${cname#/}"
        netinfo="${info#* }"
        set -- $netinfo
        while (( $# >= 2 )); do
            nname="$1"; ipaddr="$2"
            shift 2
            printf '  %-24s %-24s %s\n' "$cname" "$nname" "${ipaddr:-无}"
        done
    done
}

# 3.1.1 安装/更新 Docker 环境
docker_install() {
    _docker_parse_dry "$@"
    _docker_require_root || return 1

    print_section "安装/更新 Docker 环境"
    if has_cmd apk; then
        _docker_run apk update
        _docker_run apk add docker docker-cli-compose
        if (( _docker_dry_run )); then
            _docker_run rc-update add docker default
            _docker_run rc-service docker start
        else
            _docker_service_cmd enable || log_warn "启动 Docker 服务失败（若在 LXC 内需宿主机开启 nesting）。"
        fi
    else
        local country=""
        if (( _docker_dry_run )); then
            _docker_run curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
            _docker_run sh /tmp/get-docker.sh
            _docker_run systemctl enable --now docker
            log_ok "演练完成（未执行实际安装）。"
            return 0
        fi
        country=$(http_get "https://ipinfo.io/country" 3 | tr -d '[:space:]' || true)
        local tmp_sh=""
        tmp_sh=$(mktemp /tmp/get-docker.XXXXXX.sh) || { log_err "创建临时文件失败。"; return 1; }
        if [[ "$country" == "CN" ]]; then
            log_info "检测到国内网络 (CN)，使用官方脚本 + Aliyun 镜像安装..."
            download_file "https://get.docker.com" "$tmp_sh" && sh "$tmp_sh" --mirror Aliyun || {
                rm -f "$tmp_sh"; log_err "Docker 安装失败。"; return 1;
            }
        else
            log_info "正在使用官方安装脚本安装 Docker..."
            download_file "https://get.docker.com" "$tmp_sh" && sh "$tmp_sh" || {
                rm -f "$tmp_sh"; log_err "Docker 安装失败。"; return 1;
            }
        fi
        rm -f "$tmp_sh"
        _docker_service_cmd enable || log_warn "启动 Docker 服务失败，请检查 systemd/OpenRC 状态。"
    fi

    if (( _docker_dry_run )); then
        log_ok "演练完成（未执行实际安装）。"
    else
        log_ok "Docker 环境处理完成！"
        has_cmd docker && docker --version || true
    fi
}

# 3.1.2 查看 Docker 全局状态
docker_global_status() {
    _docker_require_installed || return 1
    print_section "Docker 全局状态"
    docker -v || true
    docker compose version 2>/dev/null || docker-compose --version 2>/dev/null || true
    printf '\n'
    _docker_status_summary
    printf '\n%b▸ 镜像列表%b\n' "$C_CYAN" "$C_RESET"
    docker image ls || true
    printf '\n%b▸ 容器列表%b\n' "$C_CYAN" "$C_RESET"
    docker ps -a --format 'table {{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}' || true
    printf '\n%b▸ 数据卷列表%b\n' "$C_CYAN" "$C_RESET"
    docker volume ls || true
    printf '\n%b▸ 网络列表%b\n' "$C_CYAN" "$C_RESET"
    docker network ls || true
}

# 3.1.3 Docker 容器管理
docker_containers_menu() {
    _docker_require_installed || { press_enter; return 1; }
    local sub="" target="" all_ids="" run_cmd="" ans=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        print_section "Docker 容器管理"
        docker ps -a --format 'table {{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}' 2>/dev/null || true
        print_line "-" 52
        printf '  %b1.%b  创建新容器（输入 docker run ...）\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b2.%b  启动指定容器         %b6.%b  启动所有容器\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  停止指定容器         %b7.%b  停止所有容器\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  删除指定容器         %b8.%b  删除所有容器\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  重启指定容器         %b9.%b  重启所有容器\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b11.%b 进入指定容器         %b12.%b 查看容器日志\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b13.%b 查看容器网络         %b14.%b 查看容器占用\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回 Docker 管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1)
                read -r -p "请输入完整的 docker run 命令: " run_cmd || continue
                run_cmd=$(_sys_trim "$run_cmd")
                if [[ -z "$run_cmd" ]]; then
                    continue
                elif [[ "$run_cmd" != docker\ run* ]]; then
                    log_warn "为安全起见，仅允许以 'docker run ' 开头的命令。"
                else
                    bash -c "$run_cmd" || log_err "创建容器失败。"
                fi
                press_enter
                ;;
            2)
                read -r -p "请输入容器名/ID（多个用空格分隔）: " target || continue
                # shellcheck disable=SC2086
                [[ -n "$target" ]] && docker start $target
                press_enter
                ;;
            3)
                read -r -p "请输入容器名/ID（多个用空格分隔）: " target || continue
                # shellcheck disable=SC2086
                [[ -n "$target" ]] && docker stop $target
                press_enter
                ;;
            4)
                read -r -p "请输入要删除的容器名/ID（多个用空格分隔）: " target || continue
                # shellcheck disable=SC2086
                [[ -n "$target" ]] && docker rm -f $target
                press_enter
                ;;
            5)
                read -r -p "请输入容器名/ID（多个用空格分隔）: " target || continue
                # shellcheck disable=SC2086
                [[ -n "$target" ]] && docker restart $target
                press_enter
                ;;
            6)
                all_ids=$(docker ps -a -q 2>/dev/null || true)
                # shellcheck disable=SC2086
                [[ -n "$all_ids" ]] && docker start $all_ids || log_info "当前没有容器。"
                press_enter
                ;;
            7)
                all_ids=$(docker ps -q 2>/dev/null || true)
                # shellcheck disable=SC2086
                [[ -n "$all_ids" ]] && docker stop $all_ids || log_info "当前没有运行中的容器。"
                press_enter
                ;;
            8)
                all_ids=$(docker ps -a -q 2>/dev/null || true)
                if [[ -z "$all_ids" ]]; then
                    log_info "当前没有容器。"
                else
                    read -r -p "确定强制删除所有容器？(y/N): " ans || continue
                    # shellcheck disable=SC2086
                    [[ "$ans" =~ ^[yY]$ ]] && docker rm -f $all_ids || log_info "已取消。"
                fi
                press_enter
                ;;
            9)
                all_ids=$(docker ps -q 2>/dev/null || true)
                # shellcheck disable=SC2086
                [[ -n "$all_ids" ]] && docker restart $all_ids || log_info "当前没有运行中的容器。"
                press_enter
                ;;
            11)
                read -r -p "请输入容器名/ID: " target || continue
                if [[ -n "$target" ]]; then
                    docker exec -it "$target" /bin/bash 2>/dev/null || docker exec -it "$target" /bin/sh
                fi
                press_enter
                ;;
            12)
                read -r -p "请输入容器名/ID: " target || continue
                [[ -n "$target" ]] && docker logs --tail 200 "$target"
                press_enter
                ;;
            13)
                _docker_print_container_networks
                press_enter
                ;;
            14)
                docker stats --no-stream
                press_enter
                ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 3.1.4 Docker 镜像管理
docker_images_menu() {
    _docker_require_installed || { press_enter; return 1; }
    local sub="" names="" name="" all_ids="" ans=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        print_section "Docker 镜像管理"
        docker image ls 2>/dev/null || true
        print_line "-" 52
        printf '  %b1.%b  拉取指定镜像         %b3.%b  删除指定镜像\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  更新指定镜像         %b4.%b  删除所有镜像\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回 Docker 管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1|2)
                read -r -p "请输入镜像名（多个用空格分隔）: " names || continue
                for name in $names; do
                    log_info "正在拉取/更新镜像: ${name}"
                    docker pull "$name"
                done
                press_enter
                ;;
            3)
                read -r -p "请输入镜像名/ID（多个用空格分隔）: " names || continue
                for name in $names; do
                    docker rmi -f "$name"
                done
                press_enter
                ;;
            4)
                all_ids=$(docker images -q 2>/dev/null || true)
                if [[ -z "$all_ids" ]]; then
                    log_info "当前没有镜像。"
                else
                    read -r -p "确定强制删除所有镜像？(y/N): " ans || continue
                    # shellcheck disable=SC2086
                    [[ "$ans" =~ ^[yY]$ ]] && docker rmi -f $all_ids || log_info "已取消。"
                fi
                press_enter
                ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 3.1.5 Docker 网络管理
docker_networks_menu() {
    _docker_require_installed || { press_enter; return 1; }
    local sub="" netname="" cnames="" cname=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        print_section "Docker 网络管理"
        docker network ls 2>/dev/null || true
        printf '\n'
        _docker_print_container_networks
        print_line "-" 52
        printf '  %b1.%b  创建网络             %b3.%b  容器退出网络\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  容器加入网络         %b4.%b  删除网络\n' "$C_CYAN" "$C_RESET" "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回 Docker 管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1)
                read -r -p "请输入新网络名: " netname || continue
                netname=$(_sys_trim "$netname")
                [[ -n "$netname" ]] && docker network create "$netname"
                press_enter
                ;;
            2)
                read -r -p "请输入网络名: " netname || continue
                read -r -p "请输入容器名（多个用空格分隔）: " cnames || continue
                for cname in $cnames; do
                    docker network connect "$netname" "$cname"
                done
                press_enter
                ;;
            3)
                read -r -p "请输入网络名: " netname || continue
                read -r -p "请输入容器名（多个用空格分隔）: " cnames || continue
                for cname in $cnames; do
                    docker network disconnect "$netname" "$cname"
                done
                press_enter
                ;;
            4)
                read -r -p "请输入要删除的网络名: " netname || continue
                netname=$(_sys_trim "$netname")
                [[ -n "$netname" ]] && docker network rm "$netname"
                press_enter
                ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 3.1.6 Docker 数据卷管理
docker_volumes_menu() {
    _docker_require_installed || { press_enter; return 1; }
    local sub="" vnames="" vname="" ans=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        print_section "Docker 数据卷管理"
        docker volume ls 2>/dev/null || true
        print_line "-" 52
        printf '  %b1.%b  创建新卷\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  删除指定卷\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  清理所有未使用卷\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回 Docker 管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1)
                read -r -p "请输入新卷名: " vname || continue
                vname=$(_sys_trim "$vname")
                [[ -n "$vname" ]] && docker volume create "$vname"
                press_enter
                ;;
            2)
                read -r -p "请输入要删除的卷名（多个用空格分隔）: " vnames || continue
                for vname in $vnames; do
                    docker volume rm "$vname"
                done
                press_enter
                ;;
            3)
                read -r -p "确定清理所有未被容器使用的数据卷？(y/N): " ans || continue
                [[ "$ans" =~ ^[yY]$ ]] && docker volume prune -f || log_info "已取消。"
                press_enter
                ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 3.1.7 清理无用 Docker 资源
docker_prune() {
    _docker_parse_dry "$@"
    _docker_require_root || return 1
    if (( ! _docker_dry_run )); then
        _docker_require_installed || return 1
    fi
    print_section "清理无用 Docker 资源"
    log_warn "将清理所有停止的容器、未使用的镜像/网络/数据卷！"
    if (( _docker_dry_run )); then
        _docker_run docker system prune -af --volumes
        log_ok "演练完成（未执行实际清理）。"
        return 0
    fi
    if [[ -t 0 ]]; then
        local ans=""
        read -r -p "确定继续清理？(y/N): " ans || return 0
        [[ "$ans" =~ ^[yY]$ ]] || { log_info "已取消。"; return 0; }
    fi
    docker system prune -af --volumes
    log_ok "Docker 无用资源清理完成！"
}

# 3.1.9 / 3.1.10 开启 / 关闭 Docker IPv6
docker_ipv6_toggle() {
    local mode="${1:-on}"
    shift || true
    _docker_parse_dry "$@"
    _docker_require_root || return 1

    local cfg="/etc/docker/daemon.json" updated=""
    print_section "Docker IPv6 配置 (${mode})"
    if (( _docker_dry_run )); then
        if [[ "$mode" == "on" ]]; then
            printf '  %b[DRY-RUN]%b 更新 %s: ipv6=true, fixed-cidr-v6=2001:db8:1::/64\n' "$C_YELLOW" "$C_RESET" "$cfg"
        else
            printf '  %b[DRY-RUN]%b 更新 %s: ipv6=false 并移除 fixed-cidr-v6\n' "$C_YELLOW" "$C_RESET" "$cfg"
        fi
        printf '  %b[DRY-RUN]%b 重启 Docker 服务\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未修改配置）。"
        return 0
    fi

    _docker_require_installed || return 1
    if ! has_cmd jq; then
        log_info "正在安装 jq..."
        _pkg_install_one jq || { log_err "jq 安装失败，请手动安装 jq 后重试。"; return 1; }
    fi

    mkdir -p /etc/docker
    if [[ "$mode" == "on" ]]; then
        if [[ ! -f "$cfg" ]]; then
            printf '{\n  "ipv6": true,\n  "fixed-cidr-v6": "2001:db8:1::/64"\n}\n' > "$cfg"
        else
            updated=$(jq '. + {"ipv6": true, "fixed-cidr-v6": "2001:db8:1::/64"}' "$cfg") || { log_err "解析 ${cfg} 失败。"; return 1; }
            printf '%s\n' "$updated" > "$cfg"
        fi
        _docker_service_cmd restart
        log_ok "Docker IPv6 已开启。"
    else
        if [[ ! -f "$cfg" ]]; then
            log_info "${cfg} 不存在，默认未开启 Docker IPv6。"
            return 0
        fi
        updated=$(jq 'del(.["fixed-cidr-v6"]) | .ipv6 = false' "$cfg") || { log_err "解析 ${cfg} 失败。"; return 1; }
        printf '%s\n' "$updated" > "$cfg"
        _docker_service_cmd restart
        log_ok "Docker IPv6 已关闭。"
    fi
}

# 3.1.11 卸载 Docker 环境
docker_uninstall() {
    _docker_parse_dry "$@"
    _docker_require_root || return 1

    print_section "卸载 Docker 环境"
    log_warn "高危操作：将停止并删除所有容器、镜像、未用网络/数据卷并卸载 Docker！"
    if (( _docker_dry_run )); then
        printf '  %b[DRY-RUN]%b 删除所有容器/镜像并卸载 docker-ce / docker / containerd.io\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未执行卸载）。"
        return 0
    fi
    if [[ -t 0 ]]; then
        local ans=""
        read -r -p "确定彻底卸载 Docker？请输入大写 YES 确认: " ans || return 0
        [[ "$ans" == "YES" ]] || { log_info "已取消卸载。"; return 0; }
    fi
    if has_cmd docker; then
        local ids=""
        ids=$(docker ps -a -q 2>/dev/null || true)
        # shellcheck disable=SC2086
        [[ -n "$ids" ]] && docker rm -f $ids || true
        ids=$(docker images -q 2>/dev/null || true)
        # shellcheck disable=SC2086
        [[ -n "$ids" ]] && docker rmi -f $ids || true
        docker network prune -f >/dev/null 2>&1 || true
        docker volume prune -f >/dev/null 2>&1 || true
    fi
    if has_cmd apt-get; then
        DEBIAN_FRONTEND=noninteractive apt-get purge -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker.io docker-compose 2>/dev/null || true
        DEBIAN_FRONTEND=noninteractive apt-get autoremove -y >/dev/null 2>&1 || true
    elif has_cmd dnf; then
        dnf remove -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker docker-compose 2>/dev/null || true
    elif has_cmd yum; then
        yum remove -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker docker-compose 2>/dev/null || true
    elif has_cmd apk; then
        apk del docker docker-cli-compose docker-compose 2>/dev/null || true
    elif has_cmd pacman; then
        pacman -Rns --noconfirm docker docker-compose 2>/dev/null || true
    fi
    rm -f /etc/docker/daemon.json
    hash -r
    log_ok "Docker 环境已卸载。"
}

# 3.1 Docker 管理主菜单
docker_menu() {
    local sub=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        printf '\n%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        printf '  %bDocker 管理%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
        printf '%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        _docker_status_summary
        print_line "-" 52
        printf '  %b1.%b  安装/更新 Docker 环境\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  查看 Docker 全局状态\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b3.%b  Docker 容器管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  Docker 镜像管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  Docker 网络管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  Docker 数据卷管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b7.%b  清理无用资源（system prune）\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  编辑 /etc/docker/daemon.json\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b  开启 Docker IPv6 访问\n' "$C_CYAN" "$C_RESET"
        printf '  %b10.%b 关闭 Docker IPv6 访问\n' "$C_CYAN" "$C_RESET"
        printf '  %b11.%b 卸载 Docker 环境\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回网站管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1)  docker_install; press_enter ;;
            2)  docker_global_status; press_enter ;;
            3)  docker_containers_menu ;;
            4)  docker_images_menu ;;
            5)  docker_networks_menu ;;
            6)  docker_volumes_menu ;;
            7)  docker_prune; press_enter ;;
            8)
                if ! is_root; then
                    log_err "该功能需要 root 权限运行。"
                else
                    local editor=""
                    has_cmd nano && editor="nano"
                    [[ -z "$editor" ]] && has_cmd vi && editor="vi"
                    if [[ -z "$editor" ]]; then
                        log_info "正在安装 nano..."
                        _pkg_install_one nano && editor="nano"
                    fi
                    if [[ -n "$editor" ]]; then
                        mkdir -p /etc/docker
                        "$editor" /etc/docker/daemon.json
                        has_cmd docker && _docker_service_cmd restart || true
                        log_ok "配置已保存。"
                    else
                        log_err "未找到可用编辑器。"
                    fi
                fi
                press_enter
                ;;
            9)  docker_ipv6_toggle on; press_enter ;;
            10) docker_ipv6_toggle off; press_enter ;;
            11) docker_uninstall; press_enter ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# ============================================================================
# 3.2 反向代理（Caddy 轻量路线 · 参照 kejilion.sh LDNMP 23 反向代理-IP+端口）
# 说明：仅面向 KVM 独立服务器设计（依赖 systemd 与 80/443），不考虑 LXC 容器兼容。
# ============================================================================

_caddy_main_conf="/etc/caddy/Caddyfile"
_caddy_conf_dir="/etc/caddy/conf.d"
_caddy_certs_dir="/etc/caddy/certs"
_proxy_dry_run=0

_proxy_run() {
    if (( _proxy_dry_run )); then
        printf '  %b[DRY-RUN]%b %s\n' "$C_YELLOW" "$C_RESET" "$*"
        return 0
    fi
    log_info "执行: $*"
    "$@"
}

_proxy_parse_dry() {
    _proxy_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _proxy_dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done
}

_proxy_require_root() {
    if (( _proxy_dry_run )); then
        return 0
    fi
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
}

_proxy_warn_if_container() {
    if _is_container; then
        log_warn "注意：本反代模块标注为 [仅 KVM]，当前检测到容器/LXC 环境 ($(_sysinfo_virt))，不保证兼容！"
    fi
}

_proxy_valid_domain() {
    local d="$1"
    [[ "$d" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]
}

_proxy_ensure_main_conf() {
    if (( _proxy_dry_run )); then
        printf '  %b[DRY-RUN]%b 确保 %s 包含: import %s/*.caddy\n' "$C_YELLOW" "$C_RESET" "$_caddy_main_conf" "$_caddy_conf_dir"
        return 0
    fi
    mkdir -p "$_caddy_conf_dir"
    if [[ ! -f "$_caddy_main_conf" ]]; then
        cat > "$_caddy_main_conf" <<EOF
# mybox 管理的 Caddy 主配置（每站点独立文件位于 conf.d/）
import ${_caddy_conf_dir}/*.caddy
EOF
    elif ! grep -Fq "import ${_caddy_conf_dir}/*.caddy" "$_caddy_main_conf"; then
        printf '\nimport %s/*.caddy\n' "$_caddy_conf_dir" >> "$_caddy_main_conf"
    fi
}

_proxy_allow_web_ports() {
    if (( _proxy_dry_run )); then
        printf '  %b[DRY-RUN]%b 若防火墙已开启，自动放行 80/tcp, 443/tcp, 443/udp\n' "$C_YELLOW" "$C_RESET"
        return 0
    fi
    if has_cmd ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
        ufw allow 80/tcp >/dev/null 2>&1 || true
        ufw allow 443/tcp >/dev/null 2>&1 || true
        ufw allow 443/udp >/dev/null 2>&1 || true
        log_info "已在 ufw 放行 80/tcp, 443/tcp, 443/udp"
    elif has_cmd firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --permanent --add-service=http >/dev/null 2>&1 || true
        firewall-cmd --permanent --add-service=https >/dev/null 2>&1 || true
        firewall-cmd --permanent --add-port=443/udp >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
        log_info "已在 firewalld 放行 HTTP/HTTPS (80, 443/tcp+udp)"
    fi
}

_proxy_site_count() {
    local cnt=0 f
    if [[ -d "$_caddy_conf_dir" ]]; then
        for f in "$_caddy_conf_dir"/*.caddy; do
            [[ -f "$f" ]] && cnt=$((cnt + 1))
        done
    fi
    printf '%s' "$cnt"
}

_proxy_status_summary() {
    local ver="" svc="" cnt=0
    cnt=$(_proxy_site_count)
    if ! has_cmd caddy; then
        print_kv "Caddy 状态:" "$(printf '%b未安装%b' "$C_YELLOW" "$C_RESET")"
        print_kv "适用环境:" "仅 KVM（不考虑 LXC）"
        return 0
    fi
    ver=$(caddy version 2>/dev/null | awk '{print $1; exit}')
    if has_cmd systemctl; then
        if systemctl is-active --quiet caddy 2>/dev/null; then
            svc="$(printf '%b运行中%b' "$C_GREEN" "$C_RESET")"
        else
            svc="$(printf '%b已停止%b' "$C_RED" "$C_RESET")"
        fi
    else
        svc="已安装"
    fi
    print_kv "Caddy 状态:" "${svc} (${ver:-未知})"
    print_kv "反代站点:" "${cnt} 个（配置目录: ${_caddy_conf_dir}）"
    print_kv "适用环境:" "仅 KVM（不考虑 LXC）"
}

_proxy_check_web_ports() {
    has_cmd ss || return 0
    local p listeners=""
    for p in 80 443; do
        listeners=$(ss -H -ltnp "sport = :${p}" 2>/dev/null || true)
        if [[ -n "$listeners" ]] && ! grep -Fq '"caddy"' <<< "$listeners"; then
            log_warn "检测到 TCP 端口 ${p} 已被其他进程占用："
            printf '    %s\n' "$listeners"
            log_warn "请先停止占用 80/443 的服务（如 Nginx/Apache），否则 Caddy 无法启动或签发证书。"
            return 1
        fi
    done
    return 0
}

# 安装/更新 Caddy（官方包，自动带 systemd unit）
proxy_install_caddy() {
    _proxy_parse_dry "$@"
    _proxy_require_root || return 1
    _proxy_warn_if_container

    print_section "安装/更新 Caddy [仅 KVM]"
    if (( ! _proxy_dry_run )) && ! _proxy_check_web_ports; then
        return 1
    fi

    if has_cmd apt-get; then
        _proxy_run env DEBIAN_FRONTEND=noninteractive apt-get update -y
        _proxy_run env DEBIAN_FRONTEND=noninteractive apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl gnupg
        if (( _proxy_dry_run )); then
            printf '  %b[DRY-RUN]%b 添加 Caddy 官方 Cloudsmith APT 源并执行 apt-get install -y caddy\n' "$C_YELLOW" "$C_RESET"
        else
            curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg || {
                log_err "导入 Caddy GPG 密钥失败。"; return 1;
            }
            curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list || {
                log_err "写入 Caddy APT 源失败。"; return 1;
            }
            DEBIAN_FRONTEND=noninteractive apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y caddy || {
                log_err "Caddy 安装失败。"; return 1;
            }
        fi
    elif has_cmd dnf; then
        _proxy_run dnf install -y 'dnf-command(copr)'
        _proxy_run dnf copr enable -y @caddy/caddy
        _proxy_run dnf install -y caddy
    elif has_cmd yum; then
        _proxy_run yum install -y yum-plugin-copr
        _proxy_run yum copr enable -y @caddy/caddy
        _proxy_run yum install -y caddy
    elif has_cmd pacman; then
        _proxy_run pacman -S --noconfirm caddy
    else
        log_err "暂不支持当前系统的自动安装（支持 Debian/Ubuntu/RHEL/Fedora/Arch）。"
        return 1
    fi

    _proxy_ensure_main_conf
    _proxy_allow_web_ports
    if has_cmd systemctl; then
        _proxy_run systemctl enable --now caddy
    fi

    if (( _proxy_dry_run )); then
        log_ok "演练完成（未执行实际安装）。"
    else
        log_ok "Caddy 安装并启动完成！($(caddy version 2>/dev/null | awk '{print $1; exit}'))"
    fi
}

_proxy_find_cert() {
    local domain="$1" f
    for f in \
        "/var/lib/caddy/.local/share/caddy/certificates/"*"/${domain}/${domain}.crt" \
        "/root/.local/share/caddy/certificates/"*"/${domain}/${domain}.crt"
    do
        if [[ -f "$f" ]]; then
            printf '%s' "$f"
            return 0
        fi
    done
    return 1
}

_proxy_format_cert_file() {
    local crt="$1" tag="${2:-}" muted="${3:-0}" end_raw="" issuer_raw="" issuer="" end_ts=0 now_ts=0 days=0 exp_date="" color=""
    if [[ ! -f "$crt" ]]; then
        printf '%b%s证书文件不存在 (%s)%b' "$C_RED" "$tag" "$crt" "$C_RESET"
        return 0
    fi
    if ! has_cmd openssl; then
        color="$C_GREEN"; (( muted )) && color="$C_GRAY"
        printf '%b%s已配置 (缺少 openssl 无法读取到期日)%b' "$color" "$tag" "$C_RESET"
        return 0
    fi
    end_raw=$(openssl x509 -enddate -noout -in "$crt" 2>/dev/null | sed 's/^notAfter=//')
    issuer_raw=$(openssl x509 -issuer -noout -in "$crt" 2>/dev/null | sed 's/^issuer=//')
    case "$issuer_raw" in
        *Let\'s\ Encrypt*|*letsencrypt*|*"O = Let's Encrypt"*) issuer="Let's Encrypt" ;;
        *CloudFlare*|*Cloudflare*)                             issuer="Cloudflare" ;;
        *ZeroSSL*)                                             issuer="ZeroSSL" ;;
        *Google*)                                              issuer="Google Trust" ;;
        *)                                                     issuer="" ;;
    esac
    if [[ -n "$end_raw" ]] && end_ts=$(date -d "$end_raw" +%s 2>/dev/null); then
        now_ts=$(date +%s)
        days=$(( (end_ts - now_ts) / 86400 ))
        exp_date=$(date -d "@$end_ts" +%Y-%m-%d 2>/dev/null || printf '%s' "$end_raw")
        if (( days < 0 )); then
            printf '%b%s已过期 (%s)%b' "$C_RED" "$tag" "$exp_date" "$C_RESET"
        elif (( muted )); then
            printf '%b%s剩 %d 天 (%s%s)%b' "$C_GRAY" "$tag" "$days" "$exp_date" "${issuer:+, $issuer}" "$C_RESET"
        elif (( days <= 14 )); then
            printf '%b%s剩 %d 天 (%s 到期%s)%b' "$C_YELLOW" "$tag" "$days" "$exp_date" "${issuer:+, $issuer}" "$C_RESET"
        else
            printf '%b%s剩 %d 天 (%s%s)%b' "$C_GREEN" "$tag" "$days" "$exp_date" "${issuer:+, $issuer}" "$C_RESET"
        fi
    else
        color="$C_GREEN"; (( muted )) && color="$C_GRAY"
        printf '%b%s已签发%b%s' "$color" "$tag" "$C_RESET" "${end_raw:+ ($end_raw)}"
    fi
}

_proxy_cert_info() {
    local domain="$1" conf="$2" crt="" custom_crt=""
    if grep -Eq "^[[:space:]]*http://" "$conf"; then
        printf '%bHTTP (无证书)%b' "$C_GRAY" "$C_RESET"
        return 0
    fi
    custom_crt=$(awk '/^[[:space:]]*tls[[:space:]]+\//{print $2; exit}' "$conf")
    if [[ -n "$custom_crt" ]]; then
        _proxy_format_cert_file "$custom_crt" "自定义 · " 0
        return 0
    fi
    if ! crt=$(_proxy_find_cert "$domain"); then
        printf '%b未找到证书 / 签发中%b' "$C_YELLOW" "$C_RESET"
        return 0
    fi
    _proxy_format_cert_file "$crt" "自动 · " 0
}

_proxy_standby_cert_lines() {
    local domain="$1" conf="$2" custom_crt="" saved_crt="${_caddy_certs_dir}/${domain}.crt" saved_key="${_caddy_certs_dir}/${domain}.key" acme_crt="" is_http=0
    grep -Eq "^[[:space:]]*http://" "$conf" && is_http=1
    custom_crt=$(awk '/^[[:space:]]*tls[[:space:]]+\//{print $2; exit}' "$conf")
    if [[ -n "$custom_crt" ]]; then
        # 当前使用自定义/CF 证书：检查是否存在 Caddy 保留的自动证书
        if acme_crt=$(_proxy_find_cert "$domain"); then
            printf '      %b[○ 未使用]%b %s\n' "$C_GRAY" "$C_RESET" "$(_proxy_format_cert_file "$acme_crt" "自动 · " 1)"
        fi
    else
        # 当前使用自动 HTTPS 或纯 HTTP：检查是否存在已保存的自定义/CF 证书
        if (( is_http )) && acme_crt=$(_proxy_find_cert "$domain"); then
            printf '      %b[○ 未使用]%b %s\n' "$C_GRAY" "$C_RESET" "$(_proxy_format_cert_file "$acme_crt" "自动 · " 1)"
        fi
        if [[ -s "$saved_crt" && -s "$saved_key" ]]; then
            printf '      %b[○ 未使用]%b %s\n' "$C_GRAY" "$C_RESET" "$(_proxy_format_cert_file "$saved_crt" "自定义 · " 1)"
        fi
    fi
}

_proxy_read_pem_paste() {
    local dest="$1" label="$2" line="" saw_end=0
    : > "$dest"
    printf '请粘贴 %s 内容（粘贴到 -----END ...----- 行后自动结束，或单独输入 END）:\n' "$label"
    while IFS= read -r line; do
        line="${line//$'\r'/}"
        [[ "$line" == "END" ]] && break
        printf '%s\n' "$line" >> "$dest"
        if [[ "$line" == *"-----END "* ]]; then
            saw_end=1
            break
        fi
    done
    if [[ ! -s "$dest" ]]; then
        log_err "未读取到 ${label} 内容。"
        return 1
    fi
    if (( ! saw_end )) && ! grep -q -- '-----END ' "$dest"; then
        log_warn "未检测到 '-----END' 结束标记，仍将尝试校验。"
    fi
}

_proxy_validate_and_install_cert() {
    local domain="$1" src_crt="$2" src_key="$3"
    local dst_crt="${_caddy_certs_dir}/${domain}.crt"
    local dst_key="${_caddy_certs_dir}/${domain}.key"

    if [[ ! -s "$src_crt" ]]; then
        log_err "证书文件不存在或为空: ${src_crt}"
        return 1
    fi
    if [[ ! -s "$src_key" ]]; then
        log_err "私钥文件不存在或为空: ${src_key}"
        return 1
    fi

    if has_cmd openssl; then
        if ! openssl x509 -in "$src_crt" -noout >/dev/null 2>&1; then
            log_err "证书格式无效（非合法 X.509 PEM 证书）。"
            return 1
        fi
        if ! openssl pkey -in "$src_key" -noout >/dev/null 2>&1; then
            log_err "私钥格式无效（非合法 PEM 私钥）。"
            return 1
        fi
        local cert_pub="" key_pub=""
        cert_pub=$(openssl x509 -in "$src_crt" -pubkey -noout 2>/dev/null || true)
        key_pub=$(openssl pkey -in "$src_key" -pubout 2>/dev/null || true)
        if [[ -n "$cert_pub" && -n "$key_pub" && "$cert_pub" != "$key_pub" ]]; then
            log_err "证书与私钥不匹配！请确认粘贴/选择的是同一对证书和私钥。"
            return 1
        fi
    fi

    mkdir -p "$_caddy_certs_dir"
    cp -f "$src_crt" "$dst_crt" && chmod 644 "$dst_crt" || { log_err "写入证书失败: ${dst_crt}"; return 1; }
    cp -f "$src_key" "$dst_key" && chmod 600 "$dst_key" || { log_err "写入私钥失败: ${dst_key}"; return 1; }
    if id caddy >/dev/null 2>&1; then
        chown caddy:caddy "$dst_crt" "$dst_key" 2>/dev/null || true
    fi
    return 0
}

# 交互获取自定义证书（粘贴或指定路径），安装到 /etc/caddy/certs/<domain>.{crt,key}
_proxy_collect_custom_cert() {
    local domain="$1" opt="" tmp_crt="" tmp_key="" in_crt="" in_key=""
    printf '  %b1.%b  直接粘贴证书和私钥内容（SSH 推荐）\n' "$C_CYAN" "$C_RESET"
    printf '  %b2.%b  使用服务器上已有的证书文件路径\n' "$C_CYAN" "$C_RESET"
    printf '请选择导入方式 (1/2): '
    read -r opt || return 1
    opt=$(_sys_trim "$opt")

    case "$opt" in
        1)
            tmp_crt=$(mktemp /tmp/mybox-crt.XXXXXX) || return 1
            tmp_key=$(mktemp /tmp/mybox-key.XXXXXX) || { rm -f "$tmp_crt"; return 1; }
            chmod 600 "$tmp_key"
            if ! _proxy_read_pem_paste "$tmp_crt" "证书 (Certificate/PEM)" \
                || ! _proxy_read_pem_paste "$tmp_key" "私钥 (Private Key)" \
                || ! _proxy_validate_and_install_cert "$domain" "$tmp_crt" "$tmp_key"; then
                rm -f "$tmp_crt" "$tmp_key"
                return 1
            fi
            rm -f "$tmp_crt" "$tmp_key"
            ;;
        2)
            read -r -p "请输入证书文件路径 (如 /root/cf.pem): " in_crt || return 1
            read -r -p "请输入私钥文件路径 (如 /root/cf.key): " in_key || return 1
            in_crt=$(_sys_trim "$in_crt")
            in_key=$(_sys_trim "$in_key")
            _proxy_validate_and_install_cert "$domain" "$in_crt" "$in_key" || return 1
            ;;
        *)
            log_warn "无效选择，已取消。"
            return 1
            ;;
    esac
    return 0
}

_proxy_render_sites() {
    local f domain target count=0 cert_str=""
    _PROXY_SITES=()
    if [[ ! -d "$_caddy_conf_dir" ]]; then
        printf '  %b当前没有已配置的反代站点%b\n' "$C_GRAY" "$C_RESET"
        return 0
    fi
    for f in "$_caddy_conf_dir"/*.caddy; do
        [[ -f "$f" ]] || continue
        count=$((count + 1))
        domain="${f##*/}"
        domain="${domain%.caddy}"
        _PROXY_SITES+=("$domain")
        target=$(awk '/^[[:space:]]*reverse_proxy[[:space:]]+/{print $2; exit}' "$f")
        cert_str=$(_proxy_cert_info "$domain" "$f")
        printf '  %b[%d]%b %b%s%b  ->  %s\n' "$C_CYAN" "$count" "$C_RESET" "$C_BOLD" "$domain" "$C_RESET" "${target:-自定义}"
        printf '      %b[● 生效中]%b %s\n' "$C_GREEN" "$C_RESET" "$cert_str"
        _proxy_standby_cert_lines "$domain" "$f"
    done
    if (( count == 0 )); then
        printf '  %b当前没有已配置的反代站点%b\n' "$C_GRAY" "$C_RESET"
    fi
}

# 按编号选择域名（兼容直接输入域名；allow_all=1 时支持输入 all）
_proxy_pick_domain() {
    local prompt="$1" allow_all="${2:-0}" input=""
    PROXY_PICKED_DOMAIN=""
    _proxy_render_sites
    if (( ${#_PROXY_SITES[@]} == 0 )); then
        return 1
    fi
    printf '\n'
    read -r -p "$prompt" input || return 1
    input=$(_sys_trim "$input")
    if [[ -z "$input" || "$input" == "0" ]]; then
        log_info "已取消。"
        return 1
    fi
    if (( allow_all )) && [[ "$input" == "all" ]]; then
        PROXY_PICKED_DOMAIN="all"
        return 0
    fi
    if [[ "$input" =~ ^[0-9]+$ ]]; then
        local idx=$((10#$input - 1))
        if (( idx >= 0 && idx < ${#_PROXY_SITES[@]} )); then
            PROXY_PICKED_DOMAIN="${_PROXY_SITES[$idx]}"
            return 0
        fi
        log_warn "无效编号: ${input}（范围 1-${#_PROXY_SITES[@]}）"
        return 1
    fi
    PROXY_PICKED_DOMAIN="$input"
    return 0
}

# 查看反代站点列表
proxy_list() {
    print_section "反代站点与证书信息（Caddy）[仅 KVM]"
    _proxy_render_sites
}

# 校验并重载 Caddy
proxy_reload() {
    _proxy_parse_dry "$@"
    _proxy_require_root || return 1

    print_section "校验并重载 Caddy"
    if (( _proxy_dry_run )); then
        _proxy_run caddy validate --config "$_caddy_main_conf"
        _proxy_run systemctl reload caddy
        log_ok "演练完成（未重载服务）。"
        return 0
    fi
    if ! has_cmd caddy; then
        log_err "尚未安装 Caddy。"
        return 1
    fi
    if ! caddy validate --config "$_caddy_main_conf"; then
        log_err "Caddyfile 配置校验失败，未重载服务！"
        return 1
    fi
    if has_cmd systemctl; then
        systemctl reload caddy || systemctl restart caddy || {
            log_err "重载 Caddy 失败，请检查: systemctl status caddy"
            return 1
        }
    fi
    log_ok "Caddy 配置校验通过并已重载！"
}

# 添加反向代理（域名 -> IP:端口，参照 kejilion LDNMP 23，可选自动 HTTPS / CF 自定义证书 / HTTP）
proxy_add() {
    local domain="" backend_ip="" backend_port="" http_only=0 custom_cert_path="" custom_key_path="" tls_mode="auto"
    _proxy_dry_run=0
    local pos=()
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _proxy_dry_run=1 ;;
            --http)       http_only=1; tls_mode="http" ;;
            --cert)       shift; custom_cert_path="${1:-}"; tls_mode="custom" ;;
            --key)        shift; custom_key_path="${1:-}"; tls_mode="custom" ;;
            *)            pos+=("$1") ;;
        esac
        shift
    done
    if (( ${#pos[@]} == 1 )); then
        domain="${pos[0]}"
    elif (( ${#pos[@]} == 2 )); then
        domain="${pos[0]}"; backend_ip="127.0.0.1"; backend_port="${pos[1]}"
    elif (( ${#pos[@]} >= 3 )); then
        domain="${pos[0]}"; backend_ip="${pos[1]}"; backend_port="${pos[2]}"
    fi

    _proxy_require_root || return 1
    _proxy_warn_if_container
    print_section "添加反向代理（域名 -> IP:端口）[仅 KVM]"

    if (( ! _proxy_dry_run )) && ! has_cmd caddy; then
        log_warn "尚未安装 Caddy，请先执行「1. 安装/更新 Caddy 环境」。"
        return 1
    fi

    if [[ -z "$domain" ]]; then
        if (( _proxy_dry_run )); then
            domain="example.com"
        else
            read -r -p "请输入要绑定的域名（如 app.example.com）: " domain || return 0
            domain=$(_sys_trim "$domain")
            [[ -z "$domain" ]] && { log_info "已取消。"; return 0; }
        fi
    fi
    if ! _proxy_valid_domain "$domain"; then
        log_err "无效域名: ${domain}"
        return 1
    fi

    if [[ -z "$backend_ip" ]]; then
        if (( _proxy_dry_run )); then
            backend_ip="127.0.0.1"
        else
            read -r -p "请输入反代目标 IP（回车默认 127.0.0.1）: " backend_ip || return 0
            backend_ip=$(_sys_trim "$backend_ip")
            backend_ip="${backend_ip:-127.0.0.1}"
        fi
    fi

    if [[ -z "$backend_port" ]]; then
        if (( _proxy_dry_run )); then
            backend_port="8080"
        else
            read -r -p "请输入反代目标端口 (1-65535): " backend_port || return 0
            backend_port=$(_sys_trim "$backend_port")
        fi
    fi
    if [[ ! "$backend_port" =~ ^[0-9]{1,5}$ ]] || (( 10#$backend_port < 1 || 10#$backend_port > 65535 )); then
        log_err "无效端口号: ${backend_port}（范围 1-65535）"
        return 1
    fi
    backend_port=$((10#$backend_port))

    # IPv6 地址加方括号
    local upstream="${backend_ip}:${backend_port}"
    if [[ "$backend_ip" == *:* && "$backend_ip" != \[*\] ]]; then
        upstream="[${backend_ip}]:${backend_port}"
    fi

    if (( ! _proxy_dry_run )) && [[ "$tls_mode" == "auto" ]] && [[ -t 0 ]] && (( ${#pos[@]} == 0 )); then
        local tls_choice=""
        printf '\n请选择 TLS/证书方式:\n'
        printf '  %b1.%b  自动申请 HTTPS 证书（Let\x27s Encrypt / ZeroSSL，默认）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  使用自定义证书（如 Cloudflare 源站证书 PEM）\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  纯 HTTP（不使用证书）\n' "$C_CYAN" "$C_RESET"
        printf '请选择 (回车默认 1): '
        read -r tls_choice || return 0
        tls_choice=$(_sys_trim "$tls_choice")
        case "${tls_choice:-1}" in
            1) tls_mode="auto" ;;
            2) tls_mode="custom" ;;
            3) tls_mode="http"; http_only=1 ;;
            *) log_warn "无效选择，已取消。"; return 1 ;;
        esac
    fi

    local site_addr="$domain" tls_line=""
    (( http_only )) && site_addr="http://${domain}"
    local site_file="${_caddy_conf_dir}/${domain}.caddy"

    if [[ "$tls_mode" == "custom" ]]; then
        tls_line="    tls ${_caddy_certs_dir}/${domain}.crt ${_caddy_certs_dir}/${domain}.key"
    fi

    if (( _proxy_dry_run )); then
        _proxy_ensure_main_conf
        printf '  %b[DRY-RUN]%b 写入站点配置 %s:\n' "$C_YELLOW" "$C_RESET" "$site_file"
        printf '    %s {\n' "$site_addr"
        [[ -n "$tls_line" ]] && printf '    %s\n' "$tls_line"
        printf '        encode zstd gzip\n'
        printf '        reverse_proxy %s\n' "$upstream"
        printf '    }\n'
        _proxy_allow_web_ports
        _proxy_run caddy validate --config "$_caddy_main_conf"
        _proxy_run systemctl reload caddy
        log_ok "演练完成（未创建站点配置）。"
        return 0
    fi

    if [[ "$tls_mode" == "custom" ]]; then
        if [[ -n "$custom_cert_path" || -n "$custom_key_path" ]]; then
            _proxy_validate_and_install_cert "$domain" "$custom_cert_path" "$custom_key_path" || return 1
        else
            _proxy_collect_custom_cert "$domain" || return 1
        fi
    fi

    _proxy_ensure_main_conf
    local had_old=0
    if [[ -f "$site_file" ]]; then
        cp -p "$site_file" "${site_file}.bak" && had_old=1
    fi
    {
        printf '%s {\n' "$site_addr"
        [[ -n "$tls_line" ]] && printf '%s\n' "$tls_line"
        printf '    encode zstd gzip\n'
        printf '    reverse_proxy %s\n' "$upstream"
        printf '}\n'
    } > "$site_file"

    if ! caddy validate --config "$_caddy_main_conf"; then
        log_err "配置校验失败，已自动回滚！"
        if (( had_old )); then
            mv -f "${site_file}.bak" "$site_file"
        else
            rm -f "$site_file"
        fi
        return 1
    fi
    rm -f "${site_file}.bak"

    _proxy_allow_web_ports
    if has_cmd systemctl; then
        systemctl reload caddy || systemctl restart caddy || {
            log_err "Caddy 重载失败，请检查: systemctl status caddy"
            return 1
        }
    fi
    log_ok "反向代理已生效: ${site_addr}  ->  ${upstream}"
    if [[ "$tls_mode" == "custom" ]]; then
        log_info "提示：若使用的是 Cloudflare 源站证书，请开启 CF 小黄云 (CDN 代理) 并将 SSL/TLS 设为 Full (strict)。"
    elif (( ! http_only )); then
        log_info "请确保域名 ${domain} 的 DNS A/AAAA 记录已解析到本机公网 IP，Caddy 会自动签发并续期 HTTPS 证书。"
    fi
}

# 删除指定反代站点
proxy_delete() {
    local domain=""
    _proxy_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _proxy_dry_run=1 ;;
            *) domain="$1" ;;
        esac
        shift
    done

    _proxy_require_root || return 1
    print_section "删除反代站点"

    if [[ -z "$domain" ]]; then
        if (( _proxy_dry_run )); then
            domain="example.com"
        else
            _proxy_pick_domain "请输入编号或域名删除（回车或 0 取消）: " 0 || return 0
            domain="$PROXY_PICKED_DOMAIN"
        fi
    fi

    if ! _proxy_valid_domain "$domain"; then
        log_err "无效域名: ${domain}"
        return 1
    fi

    local site_file="${_caddy_conf_dir}/${domain}.caddy"
    if (( _proxy_dry_run )); then
        printf '  %b[DRY-RUN]%b rm -f %s\n' "$C_YELLOW" "$C_RESET" "$site_file"
        _proxy_run systemctl reload caddy
        log_ok "演练完成（未删除站点）。"
        return 0
    fi

    if [[ ! -f "$site_file" ]]; then
        log_warn "未找到站点配置: ${site_file}"
        return 1
    fi

    rm -f "$site_file"
    if has_cmd caddy && caddy validate --config "$_caddy_main_conf" >/dev/null 2>&1; then
        has_cmd systemctl && (systemctl reload caddy || systemctl restart caddy) || true
    fi
    log_ok "已删除反代站点: ${domain}"
}

# 手动强制续期证书（Caddy 无 renew 子命令；通过备份旧证书目录 + 重启触发重签，失败自动回滚）
proxy_renew_cert() {
    local target=""
    _proxy_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _proxy_dry_run=1 ;;
            *) target="$1" ;;
        esac
        shift
    done

    _proxy_require_root || return 1
    _proxy_warn_if_container
    print_section "手动续期证书（Caddy）[仅 KVM]"

    if (( ! _proxy_dry_run )) && ! has_cmd caddy; then
        log_warn "尚未安装 Caddy。"
        return 1
    fi

    if [[ -z "$target" ]]; then
        if (( _proxy_dry_run )); then
            target="all"
        else
            log_info "说明：Caddy 本身会在到期前约 30 天自动续期；Let's Encrypt 限频为 7 天内同域名最多 5 张。"
            _proxy_pick_domain "请输入编号、域名或 all 续期（回车或 0 取消）: " 1 || return 0
            target="$PROXY_PICKED_DOMAIN"
        fi
    fi

    local domains=() f d
    if [[ "$target" == "all" ]]; then
        if [[ -d "$_caddy_conf_dir" ]]; then
            for f in "$_caddy_conf_dir"/*.caddy; do
                [[ -f "$f" ]] || continue
                grep -Eq "^[[:space:]]*http://" "$f" && continue
                grep -Eq "^[[:space:]]*tls[[:space:]]+\/" "$f" && continue
                d="${f##*/}"
                domains+=("${d%.caddy}")
            done
        fi
        if (( ${#domains[@]} == 0 )); then
            log_warn "未发现需要自动续期 HTTPS 证书的反代站点。"
            return 0
        fi
    else
        if ! _proxy_valid_domain "$target"; then
            log_err "无效域名: ${target}"
            return 1
        fi
        if (( ! _proxy_dry_run )); then
            if [[ ! -f "${_caddy_conf_dir}/${target}.caddy" ]]; then
                log_warn "未找到站点配置: ${_caddy_conf_dir}/${target}.caddy"
                return 1
            fi
            if grep -Eq "^[[:space:]]*http://" "${_caddy_conf_dir}/${target}.caddy"; then
                log_warn "站点 ${target} 为纯 HTTP 配置，无需证书。"
                return 0
            fi
            if grep -Eq "^[[:space:]]*tls[[:space:]]+\/" "${_caddy_conf_dir}/${target}.caddy"; then
                log_info "站点 ${target} 使用自定义证书（如 Cloudflare 源站证书），无需 ACME 续期。如需更换请使用「8. 切换证书模式」。"
                return 0
            fi
        fi
        domains=("$target")
    fi

    if (( _proxy_dry_run )); then
        for d in "${domains[@]}"; do
            printf '  %b[DRY-RUN]%b 备份并移走 %s 的旧证书目录（失败自动恢复）\n' "$C_YELLOW" "$C_RESET" "$d"
        done
        _proxy_run systemctl restart caddy
        printf '  %b[DRY-RUN]%b 等待最多 30 秒验证新证书是否签发成功\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未修改证书或重启服务）。"
        return 0
    fi

    if [[ -t 0 ]]; then
        local ans=""
        log_warn "即将强制重新申请证书: ${domains[*]}"
        read -r -p "确定继续？(y/N): " ans || return 0
        [[ "$ans" =~ ^[yY]$ ]] || { log_info "已取消。"; return 0; }
    fi

    local bak_root="" crt_path="" cert_dir="" idx=0 saved_srcs=() saved_baks=()
    bak_root=$(mktemp -d /tmp/mybox-cert-bak.XXXXXX) || { log_err "创建临时备份目录失败。"; return 1; }

    for d in "${domains[@]}"; do
        while IFS= read -r crt_path; do
            [[ -f "$crt_path" ]] || continue
            cert_dir="${crt_path%/*}"
            idx=$((idx + 1))
            cp -a "$cert_dir" "${bak_root}/bak_${idx}" || {
                log_err "备份证书目录失败: ${cert_dir}"
                rm -rf "$bak_root"
                return 1
            }
            saved_srcs+=("$cert_dir")
            saved_baks+=("${bak_root}/bak_${idx}")
            rm -rf "$cert_dir"
        done < <(find /var/lib/caddy/.local/share/caddy/certificates /root/.local/share/caddy/certificates -type f -name "${d}.crt" 2>/dev/null || true)
    done

    log_info "已移走旧证书（保留备份），正在重启 Caddy 触发重新签发..."
    if has_cmd systemctl; then
        systemctl restart caddy || true
    fi

    local all_ok=1 attempt=0
    for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        sleep 2
        all_ok=1
        for d in "${domains[@]}"; do
            if ! _proxy_find_cert "$d" >/dev/null 2>&1; then
                all_ok=0
                break
            fi
        done
        if (( all_ok )); then
            break
        fi
    done

    if (( all_ok )); then
        rm -rf "$bak_root"
        log_ok "证书续期成功！"
        for d in "${domains[@]}"; do
            printf '  • %s: %s\n' "$d" "$(_proxy_cert_info "$d" "${_caddy_conf_dir}/${d}.caddy")"
        done
        return 0
    fi

    log_err "30 秒内未检测到全部新证书签出，正在自动恢复旧证书备份..."
    local i
    for i in "${!saved_srcs[@]}"; do
        rm -rf "${saved_srcs[$i]}"
        mv -f "${saved_baks[$i]}" "${saved_srcs[$i]}" || true
    done
    rm -rf "$bak_root"
    has_cmd systemctl && systemctl restart caddy || true
    log_warn "已恢复原证书并重启 Caddy。请检查签发失败日志: journalctl -u caddy -n 30 --no-pager"
    return 1
}

# 切换现有站点的证书模式（自动 HTTPS <-> 自定义 CF/PEM 证书）
proxy_switch_cert() {
    local domain="" mode="" src_crt="" src_key=""
    _proxy_dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) _proxy_dry_run=1 ;;
            --auto)       mode="auto" ;;
            --cert)       shift; src_crt="${1:-}"; mode="custom" ;;
            --key)        shift; src_key="${1:-}"; mode="custom" ;;
            *)            domain="$1" ;;
        esac
        shift
    done

    _proxy_require_root || return 1
    print_section "切换证书模式（自动 HTTPS / 自定义 CF 证书）"

    if (( ! _proxy_dry_run )) && ! has_cmd caddy; then
        log_warn "尚未安装 Caddy。"
        return 1
    fi

    if [[ -z "$domain" ]]; then
        if (( _proxy_dry_run )); then
            domain="example.com"
        else
            _proxy_pick_domain "请输入编号或域名切换证书（回车或 0 取消）: " 0 || return 0
            domain="$PROXY_PICKED_DOMAIN"
        fi
    fi

    if ! _proxy_valid_domain "$domain"; then
        log_err "无效域名: ${domain}"
        return 1
    fi

    local site_file="${_caddy_conf_dir}/${domain}.caddy"
    if (( ! _proxy_dry_run )) && [[ ! -f "$site_file" ]]; then
        log_warn "未找到站点配置: ${site_file}"
        return 1
    fi

    if [[ -z "$mode" ]]; then
        if (( _proxy_dry_run )); then
            mode="custom"
        else
            printf '\n请选择目标证书模式:\n'
            printf '  %b1.%b  切换到自定义证书（Cloudflare 源站证书 / 任意 PEM）\n' "$C_CYAN" "$C_RESET"
            printf '  %b2.%b  切回自动申请 HTTPS 证书（Let\x27s Encrypt / ZeroSSL）\n' "$C_CYAN" "$C_RESET"
            printf '  %b0.%b  取消\n' "$C_CYAN" "$C_RESET"
            local ans=""
            printf '请选择: '
            read -r ans || return 0
            ans=$(_sys_trim "$ans")
            case "$ans" in
                1) mode="custom" ;;
                2) mode="auto" ;;
                0|"") log_info "已取消。"; return 0 ;;
                *) log_warn "无效选择。"; return 1 ;;
            esac
        fi
    fi

    if (( _proxy_dry_run )); then
        if [[ "$mode" == "custom" ]]; then
            printf '  %b[DRY-RUN]%b 安装证书到 %s/%s.{crt,key}\n' "$C_YELLOW" "$C_RESET" "$_caddy_certs_dir" "$domain"
            printf '  %b[DRY-RUN]%b 在 %s 中写入 tls %s/%s.crt %s/%s.key\n' "$C_YELLOW" "$C_RESET" "$site_file" "$_caddy_certs_dir" "$domain" "$_caddy_certs_dir" "$domain"
        else
            printf '  %b[DRY-RUN]%b 移除 %s 中的自定义 tls 行与 http:// 前缀，恢复自动 HTTPS\n' "$C_YELLOW" "$C_RESET" "$site_file"
        fi
        _proxy_run caddy validate --config "$_caddy_main_conf"
        _proxy_run systemctl reload caddy
        log_ok "演练完成（未修改站点证书模式）。"
        return 0
    fi

    cp -p "$site_file" "${site_file}.bak" || { log_err "备份站点配置失败。"; return 1; }
    local dom_re="${domain//./\\.}"
    if [[ "$mode" == "custom" ]]; then
        local saved_crt="${_caddy_certs_dir}/${domain}.crt"
        local saved_key="${_caddy_certs_dir}/${domain}.key"
        if [[ -n "$src_crt" || -n "$src_key" ]]; then
            _proxy_validate_and_install_cert "$domain" "$src_crt" "$src_key" || { rm -f "${site_file}.bak"; return 1; }
        elif [[ -s "$saved_crt" && -s "$saved_key" ]]; then
            local reuse_ans="Y" saved_exp=""
            has_cmd openssl && saved_exp=$(openssl x509 -enddate -noout -in "$saved_crt" 2>/dev/null | sed 's/^notAfter=//')
            log_info "检测到已保存的自定义证书: ${saved_crt}${saved_exp:+ (到期: ${saved_exp})}"
            if [[ -t 0 ]]; then
                read -r -p "是否直接复用现有证书？(Y/n，选 n 重新导入): " reuse_ans || { rm -f "${site_file}.bak"; return 0; }
            fi
            if [[ "$reuse_ans" =~ ^[nN]$ ]]; then
                _proxy_collect_custom_cert "$domain" || { rm -f "${site_file}.bak"; return 1; }
            else
                log_ok "已直接复用现有证书（无需重新导入）。"
            fi
        else
            _proxy_collect_custom_cert "$domain" || { rm -f "${site_file}.bak"; return 1; }
        fi
        sed -i -E "s|^[[:space:]]*http://(${dom_re})|\1|; /^[[:space:]]*tls[[:space:]]+\//d" "$site_file"
        awk -v tls_line="    tls ${saved_crt} ${saved_key}" '
            !done && /\{[[:space:]]*$/ { print; print tls_line; done=1; next }
            { print }
        ' "$site_file" > "${site_file}.new" && mv -f "${site_file}.new" "$site_file"
    else
        sed -i -E "s|^[[:space:]]*http://(${dom_re})|\1|; /^[[:space:]]*tls[[:space:]]+\//d" "$site_file"
    fi

    if ! caddy validate --config "$_caddy_main_conf"; then
        log_err "配置校验失败，已自动回滚！"
        mv -f "${site_file}.bak" "$site_file"
        return 1
    fi
    rm -f "${site_file}.bak"

    has_cmd systemctl && (systemctl reload caddy || systemctl restart caddy) || true
    if [[ "$mode" == "custom" ]]; then
        log_ok "站点 ${domain} 已切换为自定义证书！"
        log_info "提示：若使用的是 Cloudflare 源站证书，请开启 CF 小黄云 (CDN 代理) 并将 SSL/TLS 设为 Full (strict)。"
    else
        log_ok "站点 ${domain} 已切回自动申请 HTTPS 证书！"
    fi
}

# 卸载 Caddy
proxy_uninstall() {
    _proxy_parse_dry "$@"
    _proxy_require_root || return 1

    print_section "卸载 Caddy"
    if (( _proxy_dry_run )); then
        _proxy_run systemctl disable --now caddy
        printf '  %b[DRY-RUN]%b 卸载 caddy 软件包（可选删除 /etc/caddy）\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未执行卸载）。"
        return 0
    fi

    local ans="" keep_cfg=""
    if [[ -t 0 ]]; then
        read -r -p "确认卸载 Caddy？(y/N): " ans || return 0
        [[ "$ans" =~ ^[yY]$ ]] || { log_info "已取消。"; return 0; }
        read -r -p "是否保留反代配置文件 /etc/caddy？(Y/n): " keep_cfg || return 0
    fi

    has_cmd systemctl && systemctl disable --now caddy >/dev/null 2>&1 || true
    if has_cmd apt-get; then
        DEBIAN_FRONTEND=noninteractive apt-get purge -y caddy 2>/dev/null || true
        rm -f /etc/apt/sources.list.d/caddy-stable.list /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    elif has_cmd dnf; then
        dnf remove -y caddy 2>/dev/null || true
    elif has_cmd yum; then
        yum remove -y caddy 2>/dev/null || true
    elif has_cmd pacman; then
        pacman -Rns --noconfirm caddy 2>/dev/null || true
    fi
    if [[ "$keep_cfg" =~ ^[nN]$ ]]; then
        rm -rf /etc/caddy
        log_info "已删除 /etc/caddy。"
    else
        log_info "已保留 /etc/caddy。"
    fi
    hash -r
    log_ok "Caddy 已卸载。"
}

# 3.2 反向代理管理主菜单
proxy_menu() {
    local sub="" domain=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        printf '\n%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        printf '  %b反向代理（Caddy）%b  %b[仅 KVM]%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET" "$C_YELLOW" "$C_RESET"
        printf '%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        _proxy_status_summary
        print_line "-" 52
        printf '  %b使用中的反代站点与证书:%b\n' "$C_GRAY" "$C_RESET"
        _proxy_render_sites
        print_line "-" 52
        _proxy_warn_if_container
        printf '  %b1.%b  安装/更新 Caddy 环境\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  添加反向代理（域名 -> IP:端口）\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  查看反代站点列表\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  编辑指定站点配置\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  删除指定反代站点\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  校验配置并重载 Caddy\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b  手动续期证书（强制重签）\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  切换证书模式（自动 / CF 自定义证书）\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b  卸载 Caddy\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回网站管理\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1) proxy_install_caddy; press_enter ;;
            2) proxy_add; press_enter ;;
            3) proxy_list; press_enter ;;
            4)
                if ! is_root; then
                    log_err "该功能需要 root 权限运行。"
                else
                    if _proxy_pick_domain "请输入编号或域名编辑（回车或 0 取消）: " 0; then
                        domain="$PROXY_PICKED_DOMAIN"
                    else
                        domain=""
                    fi
                    if [[ -n "$domain" && -f "${_caddy_conf_dir}/${domain}.caddy" ]]; then
                        local editor=""
                        has_cmd nano && editor="nano"
                        [[ -z "$editor" ]] && has_cmd vi && editor="vi"
                        if [[ -z "$editor" ]]; then
                            log_info "正在安装 nano..."
                            _pkg_install_one nano && editor="nano"
                        fi
                        if [[ -n "$editor" ]]; then
                            "$editor" "${_caddy_conf_dir}/${domain}.caddy"
                            proxy_reload
                        fi
                    elif [[ -n "$domain" ]]; then
                        log_warn "未找到站点配置: ${_caddy_conf_dir}/${domain}.caddy"
                    fi
                fi
                press_enter
                ;;
            5) proxy_delete; press_enter ;;
            6) proxy_reload; press_enter ;;
            7) proxy_renew_cert; press_enter ;;
            8) proxy_switch_cert; press_enter ;;
            9) proxy_uninstall; press_enter ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# 3. 网站管理主菜单
web_menu() {
    local sub=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        printf '\n%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        printf '  %b网站管理%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
        printf '%b════════════════════════════════════════════════════%b\n' "$C_CYAN" "$C_RESET"
        printf '  %b1.%b  Docker 管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  反向代理（Caddy）%b[仅 KVM]%b\n' "$C_CYAN" "$C_RESET" "$C_YELLOW" "$C_RESET"
        print_line "-" 52
        printf '  %b0.%b  返回主菜单\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        read -r sub || return 0
        sub=$(_sys_trim "$sub")
        case "$sub" in
            1) docker_menu ;;
            2) proxy_menu ;;
            0|q|Q) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${sub}"; sleep 1 ;;
        esac
    done
}

# ============================================================================
# 4. 防火墙与隐身加固（完整整合 vps-stealth-init / vps-init.sh）
# 说明：100% 兼容原 /etc/vps-stealth-init.conf、/etc/vps-stealth-notes.tsv、
#       /etc/vps-stealth-ports.tsv 与 /etc/nftables.conf，支持旧版无缝迁移。
# ============================================================================

FW_ALLOW_IPS=""
FW_ALLOW_ASNS=""
FW_ASN_PORTS="all"
FW_AUTO_ADD_CURRENT_IP=1
FW_CLEAN_LEGACY_IPTABLES=1
FW_CONFIRM_ROLLBACK_SEC=0
FW_DRY_RUN=0

_fw_tty_read() {
    local __var="$1"
    local __prompt="$2"
    local __val=""
    if [[ -t 0 ]]; then
        read -r -p "${__prompt}" __val || return 1
    elif (: </dev/tty) 2>/dev/null; then
        read -r -p "${__prompt}" __val </dev/tty || return 1
    else
        read -r -p "${__prompt}" __val || return 1
    fi
    __val="${__val//$'\r'/}"
    printf -v "${__var}" '%s' "${__val}"
}

_fw_ensure_packages() {
    local pkgs=("$@")
    local missing=() p
    for p in "${pkgs[@]}"; do
        case "$p" in
            nftables)
                if has_cmd dpkg; then
                    dpkg -s nftables >/dev/null 2>&1 || missing+=("nftables")
                else
                    has_cmd nft || missing+=("nftables")
                fi
                ;;
            python3)
                has_cmd python3 || missing+=("python3")
                ;;
            curl)
                has_cmd curl || missing+=("curl")
                ;;
            *)
                if has_cmd dpkg; then
                    dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p")
                else
                    has_cmd "$p" || missing+=("$p")
                fi
                ;;
        esac
    done

    if (( ${#missing[@]} > 0 )); then
        log_info "正在安装依赖包: ${missing[*]}"
        if has_cmd apt-get; then
            DEBIAN_FRONTEND=noninteractive apt-get update -qq || return 1
            DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" || return 1
        elif has_cmd dnf; then
            dnf install -y "${missing[@]}" || return 1
        elif has_cmd yum; then
            yum install -y "${missing[@]}" || return 1
        elif has_cmd apk; then
            apk add --no-cache "${missing[@]}" || return 1
        elif has_cmd pacman; then
            pacman -Sy --noconfirm "${missing[@]}" || return 1
        elif has_cmd zypper; then
            zypper install -y "${missing[@]}" || return 1
        else
            log_err "未找到支持的包管理器，请手动安装: ${missing[*]}"
            return 1
        fi
    fi
    return 0
}

_fw_openrc_sync_nft_conf() {
    [[ -f /etc/init.d/nftables ]] || return 1
    mkdir -p /etc/conf.d
    if [[ -f /etc/conf.d/nftables ]]; then
        if grep -Eq '^[[:space:]]*#?[[:space:]]*rules_file=' /etc/conf.d/nftables; then
            sed -i -E 's|^[[:space:]]*#?[[:space:]]*rules_file=.*|rules_file="/etc/nftables.conf"|' /etc/conf.d/nftables
        else
            printf '\nrules_file="/etc/nftables.conf"\n' >> /etc/conf.d/nftables
        fi
    else
        printf 'rules_file="/etc/nftables.conf"\n' > /etc/conf.d/nftables
    fi
}

_fw_nft_enabled_text() {
    if has_cmd systemctl; then
        systemctl is-enabled nftables 2>/dev/null || echo no
    elif has_cmd rc-update; then
        if rc-update show default boot 2>/dev/null | grep -qw nftables; then
            echo enabled
        else
            echo disabled
        fi
    else
        echo 未知
    fi
}

_fw_current_ssh_ip() {
    if [[ -n "${SSH_CLIENT:-}" ]]; then
        awk '{print $1}' <<<"${SSH_CLIENT}"
        return 0
    fi
    if [[ -n "${SSH_CONNECTION:-}" ]]; then
        awk '{print $1}' <<<"${SSH_CONNECTION}"
        return 0
    fi
    # Alpine doas / su 可能清空 SSH_CLIENT，向上遍历祖先进程 /proc/<pid>/environ 兜底提取真实来源 IP
    local p="$$" ppid="" env_val="" depth=0
    while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 && depth < 12 )); do
        if [[ -r "/proc/${p}/environ" ]]; then
            env_val=$(tr '\0' '\n' < "/proc/${p}/environ" 2>/dev/null | awk -F= '$1=="SSH_CLIENT" || $1=="SSH_CONNECTION" {print $2; exit}')
            if [[ -n "$env_val" ]]; then
                awk '{print $1}' <<<"${env_val}"
                return 0
            fi
        fi
        ppid=$(awk '{print $4}' "/proc/${p}/stat" 2>/dev/null || true)
        [[ -n "$ppid" && "$ppid" != "$p" ]] || break
        p="$ppid"
        depth=$((depth + 1))
    done
}

_fw_normalize_csv() {
    printf '%s\n' "${1:-}" | sed 's/，/,/g; s/[[:space:]]\+/,/g; s/,\+/,/g; s/^,//; s/,$//' | awk -F',' '{
        out=""
        for (i=1; i<=NF; i++) {
            if ($i != "" && !seen[$i]++) {
                out = (out ? out "," : "") $i
            }
        }
        print out
    }'
}

_fw_get_ip_note() {
    local target="$1"
    [[ -f "${FW_NOTES_FILE}" ]] || return 0
    awk -F'\t' -v ip="${target}" '$1 == ip { note=substr($0, length($1)+2) } END { if (note != "") print note }' "${FW_NOTES_FILE}"
}

_fw_set_ip_note() {
    local target="$1"
    local raw_note="$2"
    local clean_note tmp_notes
    clean_note="$(printf '%s' "${raw_note}" | tr '\r\n\t' '   ' | sed 's/^ *//; s/ *$//')"
    tmp_notes="$(mktemp /tmp/vps-notes.XXXXXX)" || return 1
    if [[ -f "${FW_NOTES_FILE}" ]]; then
        awk -F'\t' -v ip="${target}" '$1 != ip { print }' "${FW_NOTES_FILE}" > "${tmp_notes}"
    fi
    if [[ -n "${clean_note}" ]]; then
        printf '%s\t%s\n' "${target}" "${clean_note}" >> "${tmp_notes}"
    fi
    mv -f "${tmp_notes}" "${FW_NOTES_FILE}" && chmod 600 "${FW_NOTES_FILE}"
}

_fw_del_ip_note() {
    _fw_set_ip_note "$1" ""
}

_fw_validate_port_spec() {
    local spec
    spec="$(_fw_normalize_csv "$1" | tr '[:upper:]' '[:lower:]')"
    [[ -z "${spec}" || "${spec}" == "all" || "${spec}" == "*" ]] && return 0
    local toks=() tok p
    IFS=',' read -ra toks <<<"${spec}"
    for tok in "${toks[@]}"; do
        p="${tok}"
        if [[ "${tok}" == tcp:* || "${tok}" == udp:* ]]; then
            p="${tok#*:}"
        fi
        if ! [[ "${p}" =~ ^[0-9]+$ ]] || (( 10#$p < 1 || 10#$p > 65535 )); then
            return 1
        fi
    done
    return 0
}

_fw_port_spec_allows_tcp() {
    local spec="$1"
    local port="$2"
    spec="$(_fw_normalize_csv "${spec}" | tr '[:upper:]' '[:lower:]')"
    [[ -z "${spec}" || "${spec}" == "all" || "${spec}" == "*" ]] && return 0
    local toks=() tok
    IFS=',' read -ra toks <<<"${spec}"
    for tok in "${toks[@]}"; do
        if [[ "${tok}" == "${port}" || "${tok}" == "tcp:${port}" ]]; then
            return 0
        fi
    done
    return 1
}

_fw_get_ip_ports() {
    local target="$1"
    if [[ ! -f "${FW_PORTS_FILE}" ]]; then
        echo "all"
        return 0
    fi
    local val
    val="$(awk -F'\t' -v ip="${target}" '$1 == ip { v=$2 } END { if (v != "") print v }' "${FW_PORTS_FILE}")"
    echo "${val:-all}"
}

_fw_set_ip_ports() {
    local target="$1"
    local raw_spec="$2"
    local clean_spec tmp_ports
    clean_spec="$(_fw_normalize_csv "${raw_spec}" | tr '[:upper:]' '[:lower:]')"
    [[ -z "${clean_spec}" || "${clean_spec}" == "*" ]] && clean_spec="all"
    tmp_ports="$(mktemp /tmp/vps-ports.XXXXXX)" || return 1
    if [[ -f "${FW_PORTS_FILE}" ]]; then
        awk -F'\t' -v ip="${target}" '$1 != ip { print }' "${FW_PORTS_FILE}" > "${tmp_ports}"
    fi
    if [[ "${clean_spec}" != "all" ]]; then
        printf '%s\t%s\n' "${target}" "${clean_spec}" >> "${tmp_ports}"
    fi
    mv -f "${tmp_ports}" "${FW_PORTS_FILE}" && chmod 600 "${FW_PORTS_FILE}"
}

_fw_del_ip_ports() {
    _fw_set_ip_ports "$1" "all"
}

_fw_merge_port_spec() {
    # Usage: _fw_merge_port_spec "<current_spec>" "<expr>"
    # expr supports: +41253,udp:443 (append) | -35222 (remove) | 35222,41253 (overwrite) | all
    CUR_SPEC_ENV="$1" EXPR_ENV="$2" python3 - <<'PYEOF'
import os, sys

cur_raw = (os.environ.get("CUR_SPEC_ENV") or "all").strip().lower()
expr_raw = (os.environ.get("EXPR_ENV") or "").strip().lower()
expr_raw = expr_raw.replace("，", ",")

mode = "set"
if expr_raw.startswith("+"):
    mode = "add"
    expr_raw = expr_raw[1:].strip()
elif expr_raw.startswith("-"):
    mode = "del"
    expr_raw = expr_raw[1:].strip()

def parse_ports(s):
    s = (s or "").strip().lower()
    if s in ("", "all", "*"):
        return None
    tcp, udp = set(), set()
    for tok in [t.strip() for t in s.replace(" ", ",").split(",") if t.strip()]:
        if tok.startswith("tcp:"):
            p = int(tok[4:])
            if not (1 <= p <= 65535):
                raise ValueError(tok)
            tcp.add(p)
        elif tok.startswith("udp:"):
            p = int(tok[4:])
            if not (1 <= p <= 65535):
                raise ValueError(tok)
            udp.add(p)
        else:
            p = int(tok)
            if not (1 <= p <= 65535):
                raise ValueError(tok)
            tcp.add(p)
    return (tcp, udp)

def fmt_ports(pair):
    if pair is None:
        return "all"
    tcp, udp = pair
    parts = [str(p) for p in sorted(tcp)] + [f"udp:{p}" for p in sorted(udp)]
    return ",".join(parts)

try:
    cur = parse_ports(cur_raw)
    delta = parse_ports(expr_raw)
except Exception:
    sys.exit(2)

if mode == "set":
    print(fmt_ports(delta))
elif mode == "add":
    if cur is None or delta is None:
        print("all")
    else:
        print(fmt_ports((cur[0] | delta[0], cur[1] | delta[1])))
elif mode == "del":
    if cur is None:
        sys.exit(3)
    if delta is None:
        sys.exit(4)
    res = (cur[0] - delta[0], cur[1] - delta[1])
    if not res[0] and not res[1]:
        sys.exit(4)
    print(fmt_ports(res))
PYEOF
}

_fw_resolve_ip_selection() {
    local raw="$1"
    shift
    local arr=("$@")
    local count=${#arr[@]}
    local norm
    norm="$(_fw_normalize_csv "${raw}")"
    [[ -z "${norm}" ]] && return 0

    local norm_lower
    norm_lower="$(printf '%s' "${norm}" | tr '[:upper:]' '[:lower:]')"
    if [[ "${norm_lower}" == "all" || "${norm_lower}" == "*" ]]; then
        printf '%s\n' "${arr[@]}"
        return 0
    fi

    local toks=() picked=()
    IFS=',' read -ra toks <<<"${norm}"
    local tok i a b found item tmp
    for tok in "${toks[@]}"; do
        if [[ "${tok}" =~ ^([0-9]+)-([0-9]+)$ ]]; then
            a="${BASH_REMATCH[1]}"
            b="${BASH_REMATCH[2]}"
            if (( a > b )); then
                tmp="${a}"; a="${b}"; b="${tmp}"
            fi
            for (( i = a; i <= b; i++ )); do
                if (( i >= 1 && i <= count )); then
                    picked+=("${arr[$((i - 1))]}")
                fi
            done
        elif [[ "${tok}" =~ ^[0-9]+$ ]]; then
            if (( tok >= 1 && tok <= count )); then
                picked+=("${arr[$((tok - 1))]}")
            else
                log_warn "编号超出范围: ${tok}（已忽略）"
            fi
        else
            found=0
            for item in "${arr[@]}"; do
                if [[ "${item}" == "${tok}" ]]; then
                    picked+=("${item}")
                    found=1
                    break
                fi
            done
            if [[ "${found}" -eq 0 ]]; then
                log_warn "未在列表中找到: ${tok}（已忽略）"
            fi
        fi
    done

    if (( ${#picked[@]} > 0 )); then
        printf '%s\n' "${picked[@]}" | awk '!seen[$0]++'
    fi
}

_fw_print_whitelist_table() {
    local title="${1:-固定白名单}"
    if [[ -z "${FW_ALLOW_IPS}" ]]; then
        printf '  %s: %b(未设置)%b\n' "${title}" "$C_GRAY" "$C_RESET"
        return 0
    fi
    local ip_arr=() cur_ip idx=1 item note pspec ptag tag
    IFS=',' read -ra ip_arr <<<"${FW_ALLOW_IPS}"
    cur_ip="$(_fw_current_ssh_ip)"
    printf '  %s (共 %b%d%b 条):\n' "${title}" "$C_BOLD" "${#ip_arr[@]}" "$C_RESET"
    for item in "${ip_arr[@]}"; do
        note="$(_fw_get_ip_note "${item}")"
        pspec="$(_fw_get_ip_ports "${item}")"
        if [[ "${pspec}" == "all" ]]; then
            ptag="${C_GRAY}[全端口]${C_RESET}"
        else
            ptag="${C_YELLOW}[端口: ${pspec}]${C_RESET}"
        fi
        tag=""
        [[ -n "${cur_ip}" && "${item}" == "${cur_ip}" ]] && tag=" ${C_GREEN}[当前SSH]${C_RESET}"
        printf '    %b%2d.%b %-20s' "$C_GREEN" "$idx" "$C_RESET" "$item"
        if [[ -n "${note}" ]]; then
            printf ' %b%b  %b# %s%b\n' "$ptag" "$tag" "$C_CYAN" "$note" "$C_RESET"
        else
            printf ' %b%b\n' "$ptag" "$tag"
        fi
        idx=$((idx + 1))
    done
}

_fw_load_saved_state() {
    FW_ALLOW_IPS=""
    FW_ALLOW_ASNS=""
    FW_ASN_PORTS="all"

    if [[ -f "${FW_STATE_FILE}" ]]; then
        local ALLOW_IPS="" ALLOW_ASNS="" ASN_PORTS="all" UPDATE_URL=""
        # shellcheck disable=SC1090
        source "${FW_STATE_FILE}" 2>/dev/null || true
        FW_ALLOW_IPS="${ALLOW_IPS:-}"
        FW_ALLOW_ASNS="${ALLOW_ASNS:-}"
        FW_ASN_PORTS="${ASN_PORTS:-all}"
        return 0
    fi

    # 兜底：若尚无状态文件但已有 /etc/nftables.conf，自动回读现有规则中的白名单与 ASN
    if [[ -f /etc/nftables.conf ]] && has_cmd python3; then
        local parsed=""
        parsed="$(python3 - <<'PYEOF' 2>/dev/null || true
import re, shlex
try:
    txt = open("/etc/nftables.conf", "r", encoding="utf-8").read()
except Exception:
    raise SystemExit(0)

ips = []
for sname in re.findall(r"set\s+((?:whitelist|wl_p\d+)_v[46])\s*\{([^}]*elements\s*=\s*\{[^}]*\})", txt, re.S):
    em = re.search(r"elements\s*=\s*\{([^}]*)\}", sname[1], re.S)
    if em:
        for x in em.group(1).split(","):
            x = x.strip()
            if x and x not in ips:
                ips.append(x)

asns = sorted(set(re.findall(r"set\s+asn_(\d+)_v[46]\b", txt)))
asns = [f"AS{a}" for a in asns]

ports_parts = []
for pm in re.finditer(r"@asn_\d+_v4\s+(tcp|udp)\s+dport\s+(\{[^}]+\}|\d+)", txt):
    proto = pm.group(1)
    pstr = pm.group(2).strip("{} ").replace(" ", "")
    for p in pstr.split(","):
        if not p:
            continue
        tok = p if proto == "tcp" else f"udp:{p}"
        if tok not in ports_parts:
            ports_parts.append(tok)
ports = ",".join(ports_parts) if ports_parts else "all"

print(f"FW_ALLOW_IPS={shlex.quote(','.join(ips))}")
print(f"FW_ALLOW_ASNS={shlex.quote(','.join(asns))}")
print(f"FW_ASN_PORTS={shlex.quote(ports)}")
PYEOF
)"
        if [[ -n "${parsed}" ]]; then
            eval "${parsed}"
        fi
    fi
}

_fw_save_state() {
    cat <<EOF > "${FW_STATE_FILE}"
# Saved by mybox (compatible with vps-stealth-init)
ALLOW_IPS="${FW_ALLOW_IPS}"
ALLOW_ASNS="${FW_ALLOW_ASNS}"
ASN_PORTS="${FW_ASN_PORTS}"
UPDATE_URL="${SCRIPT_URL}"
EOF
    chmod 600 "${FW_STATE_FILE}"
}

_fw_clean_legacy_iptables() {
    if has_cmd crontab; then
        if crontab -l >/tmp/vps_init_cron.old 2>/dev/null; then
            grep -vE '^@reboot\s+(iptables-restore|ip6tables-restore)\s+<\s+/etc/iptables/rules\.v[46]\s*$' /tmp/vps_init_cron.old > /tmp/vps_init_cron.new || true
            if [[ -s /tmp/vps_init_cron.new ]]; then
                crontab /tmp/vps_init_cron.new 2>/dev/null || true
            else
                crontab -r 2>/dev/null || true
            fi
            rm -f /tmp/vps_init_cron.old /tmp/vps_init_cron.new
        fi
    fi
    rm -f /etc/iptables/rules.v4 /etc/iptables/rules.v6
    rmdir /etc/iptables 2>/dev/null || true
}

_fw_ensure_ssh_port_allowed() {
    local port="$1"
    local cur_ip=""
    cur_ip="$(_fw_current_ssh_ip)"
    [[ -n "${cur_ip}" ]] || return 0
    _fw_load_saved_state
    [[ -n "${FW_ALLOW_IPS}" ]] || return 0
    if [[ ",${FW_ALLOW_IPS}," == *",${cur_ip},"* ]]; then
        local cur_p="" merged_p=""
        cur_p="$(_fw_get_ip_ports "${cur_ip}")"
        if ! _fw_port_spec_allows_tcp "${cur_p}" "${port}"; then
            merged_p="$(_fw_merge_port_spec "${cur_p}" "+${port}" 2>/dev/null || true)"
            if [[ -n "${merged_p}" ]]; then
                _fw_set_ip_ports "${cur_ip}" "${merged_p}"
                FW_CONFIRM_ROLLBACK_SEC=0
                if _fw_build_and_apply_nftables; then
                    log_ok "已在隐身防火墙为当前 SSH 来源 IP (${cur_ip}) 自动放行 TCP ${port}"
                fi
            fi
        fi
    fi
}

_fw_build_and_apply_nftables() {
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
    _fw_ensure_packages nftables python3 curl || return 1

    local cur_ip combined_ips
    cur_ip="$(_fw_current_ssh_ip)"
    combined_ips="$(_fw_normalize_csv "${FW_ALLOW_IPS}")"
    if [[ "${FW_AUTO_ADD_CURRENT_IP}" -eq 1 && -n "${cur_ip}" ]]; then
        if [[ ",${combined_ips}," != *",${cur_ip},"* ]]; then
            log_warn "自动将当前 SSH 来源 IP (${cur_ip}) 加入白名单以防锁死。"
            combined_ips="$(_fw_normalize_csv "${combined_ips:+${combined_ips},}${cur_ip}")"
        fi
    fi

    if [[ -z "${combined_ips}" ]]; then
        log_err "白名单 IP 不能为空，已拒绝应用默认 DROP 防火墙！"
        return 1
    fi

    FW_ALLOW_IPS="${combined_ips}"
    log_info "正在生成 /etc/nftables.conf（固定 IP: ${FW_ALLOW_IPS}；ASN: ${FW_ALLOW_ASNS:-无}；ASN 端口: ${FW_ASN_PORTS}）..."

    if ! ALLOW_IPS_ENV="${FW_ALLOW_IPS}" \
        ALLOW_ASNS_ENV="${FW_ALLOW_ASNS}" \
        ASN_PORTS_ENV="${FW_ASN_PORTS}" \
        PORTS_FILE_ENV="${FW_PORTS_FILE}" \
        python3 - <<'PYEOF'
import datetime
import ipaddress
import json
import os
import re
import urllib.request

allow_ips_raw = [x.strip() for x in os.environ["ALLOW_IPS_ENV"].split(",") if x.strip()]
allow_asns_raw = [x.strip().upper() for x in os.environ["ALLOW_ASNS_ENV"].split(",") if x.strip()]
asn_ports_raw = os.environ["ASN_PORTS_ENV"].strip().lower()
ports_file = os.environ.get("PORTS_FILE_ENV", "")

ip_ports_map = {}
if ports_file and os.path.isfile(ports_file):
    with open(ports_file, "r", encoding="utf-8") as pf:
        for line in pf:
            line = line.rstrip("\r\n")
            if "\t" in line:
                k, v = line.split("\t", 1)
                ip_ports_map[k.strip()] = v.strip().lower()

def canonical_port_spec(spec):
    spec = (spec or "").strip().lower()
    if spec in ("", "all", "*"):
        return "all"
    tcp_p, udp_p = set(), set()
    for tok in [t.strip() for t in spec.split(",") if t.strip()]:
        if tok.startswith("tcp:"):
            tcp_p.add(int(tok[4:]))
        elif tok.startswith("udp:"):
            udp_p.add(int(tok[4:]))
        else:
            tcp_p.add(int(tok))
    parts = [f"tcp:{p}" for p in sorted(tcp_p)] + [f"udp:{p}" for p in sorted(udp_p)]
    return ",".join(parts) if parts else "all"

wl_all_v4, wl_all_v6 = [], []
wl_scoped = {}
for item in allow_ips_raw:
    net = ipaddress.ip_network(item, strict=False)
    spec = canonical_port_spec(ip_ports_map.get(item, "all"))
    if spec == "all":
        if net.version == 4:
            wl_all_v4.append(net)
        else:
            wl_all_v6.append(net)
    else:
        wl_scoped.setdefault((net.version, spec), []).append(net)

wl_v4 = [str(n) if n.prefixlen < 32 else str(n.network_address) for n in ipaddress.collapse_addresses(wl_all_v4)]
wl_v6 = [str(n) if n.prefixlen < 128 else str(n.network_address) for n in ipaddress.collapse_addresses(wl_all_v6)]

def fetch_asn_prefixes(asn):
    if not re.match(r"^AS[0-9]+$", asn):
        if re.match(r"^[0-9]+$", asn):
            asn = "AS" + asn
        else:
            raise ValueError(f"无效的 ASN 格式: {asn}")
    url = f"https://stat.ripe.net/data/announced-prefixes/data.json?resource={asn}"
    req = urllib.request.Request(url, headers={"User-Agent": "mybox-stealth-fw/1.0"})
    with urllib.request.urlopen(req, timeout=25) as resp:
        payload = json.loads(resp.read().decode("utf-8"))
    prefixes = [p["prefix"] for p in payload.get("data", {}).get("prefixes", []) if "prefix" in p]
    v4_nets, v6_nets = [], []
    for p in prefixes:
        net = ipaddress.ip_network(p, strict=False)
        if net.version == 4:
            v4_nets.append(net)
        else:
            v6_nets.append(net)
    v4_col = list(ipaddress.collapse_addresses(v4_nets))
    v6_col = list(ipaddress.collapse_addresses(v6_nets))
    v4_total = sum(n.num_addresses for n in v4_col)
    print(f"[INFO] {asn}: {len(v4_nets)} -> {len(v4_col)} 段 IPv4 ({v4_total} IPs); {len(v6_nets)} -> {len(v6_col)} 段 IPv6")
    return asn, [str(n) for n in v4_col], [str(n) for n in v6_col], v4_total

def build_port_matchers(spec):
    if spec in ("", "all", "*"):
        return [""]
    tcp_ports, udp_ports = [], []
    for tok in [t.strip() for t in spec.split(",") if t.strip()]:
        if tok.startswith("tcp:"):
            tcp_ports.append(int(tok[4:]))
        elif tok.startswith("udp:"):
            udp_ports.append(int(tok[4:]))
        else:
            tcp_ports.append(int(tok))
    matchers = []
    if tcp_ports:
        p = str(tcp_ports[0]) if len(tcp_ports) == 1 else "{ " + ", ".join(map(str, sorted(set(tcp_ports)))) + " }"
        matchers.append(f"tcp dport {p} ")
    if udp_ports:
        p = str(udp_ports[0]) if len(udp_ports) == 1 else "{ " + ", ".join(map(str, sorted(set(udp_ports)))) + " }"
        matchers.append(f"udp dport {p} ")
    return matchers

def fmt_set(name, addr_type, elems, comment=""):
    lines = []
    if comment:
        lines.append(f"    # {comment}")
    lines.append(f"    set {name} {{")
    lines.append(f"        type {addr_type}")
    lines.append("        flags interval")
    lines.append("        auto-merge")
    lines.append("        elements = {")
    for e in elems:
        lines.append(f"            {e},")
    lines.append("        }")
    lines.append("    }")
    return "\n".join(lines)

today = datetime.date.today().isoformat()
sets_blocks = []
input_rules = []

if wl_v4:
    sets_blocks.append(fmt_set("whitelist_v4", "ipv4_addr", wl_v4, "Fixed IPv4 whitelist (all ports + Ping)"))
    input_rules.append("        ip saddr @whitelist_v4 counter accept")
if wl_v6:
    sets_blocks.append(fmt_set("whitelist_v6", "ipv6_addr", wl_v6, "Fixed IPv6 whitelist (all ports + Ping)"))
    input_rules.append("        ip6 saddr @whitelist_v6 counter accept")

scoped_idx = 1
for (ver, spec), nets in sorted(wl_scoped.items()):
    col = [str(n) if n.prefixlen < (32 if ver == 4 else 128) else str(n.network_address) for n in ipaddress.collapse_addresses(nets)]
    sname = f"wl_p{scoped_idx}_v{ver}"
    atype = "ipv4_addr" if ver == 4 else "ipv6_addr"
    proto_kw = "ip" if ver == 4 else "ip6"
    sets_blocks.append(fmt_set(sname, atype, col, f"Fixed IPv{ver} whitelist (ports: {spec})"))
    for pm in build_port_matchers(spec):
        input_rules.append(f"        {proto_kw} saddr @{sname} {pm}counter accept")
    scoped_idx += 1

port_matchers = build_port_matchers(asn_ports_raw)
for raw_asn in allow_asns_raw:
    asn, v4_list, v6_list, v4_total = fetch_asn_prefixes(raw_asn)
    num = asn[2:]
    if v4_list:
        sets_blocks.append(fmt_set(f"asn_{num}_v4", "ipv4_addr", v4_list, f"{asn} IPv4 ({v4_total} IPs, RIPEstat {today})"))
        for pm in port_matchers:
            input_rules.append(f"        ip saddr @asn_{num}_v4 {pm}counter accept")
    if v6_list:
        sets_blocks.append(fmt_set(f"asn_{num}_v6", "ipv6_addr", v6_list, f"{asn} IPv6 (RIPEstat {today})"))
        for pm in port_matchers:
            input_rules.append(f"        ip6 saddr @asn_{num}_v6 {pm}counter accept")

sets_section = "\n\n".join(sets_blocks)
rules_section = "\n".join(input_rules)

conf = f"""#!/usr/sbin/nft -f
# Generated by mybox (vps-stealth-init) on {today}

flush ruleset

table inet filter {{
{sets_section}

    chain input {{
        type filter hook input priority filter; policy drop;

        # 1. Local loopback
        iifname "lo" accept

        # 2. Established and related traffic (active SSH, outbound WARP/DNS/APT/agents)
        ct state established,related accept

        # 3. Silently drop invalid packets (FIN/NULL/Xmas/spoofed scan probes)
        ct state invalid drop

        # 4. Whitelisted IPs & ASNs
{rules_section}

        # 5. Essential stateless PMTUD & IPv6 NDP (no echo-request/Ping from non-whitelist)
        ip protocol icmp icmp type {{ destination-unreachable, time-exceeded, parameter-problem }} accept
        meta l4proto icmpv6 icmpv6 type {{ destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert }} accept

        # 6. Silently drop everything else with counter
        counter drop
    }}

    chain forward {{
        type filter hook forward priority filter; policy drop;
    }}

    chain output {{
        type filter hook output priority filter; policy accept;
    }}
}}
"""

with open("/etc/.nftables.conf.new", "w", encoding="utf-8") as f:
    f.write(conf)
PYEOF
    then
        log_err "生成 nftables 规则失败（请检查 IP/CIDR/ASN 格式或网络连接）。"
        rm -f /etc/.nftables.conf.new
        return 1
    fi

    if ! nft -c -f /etc/.nftables.conf.new; then
        log_err "候选 nftables 规则语法校验未通过，未修改现有防火墙！"
        rm -f /etc/.nftables.conf.new
        return 1
    fi
    log_ok "候选 nftables 规则语法校验通过。"

    if [[ "${FW_DRY_RUN}" -eq 1 ]]; then
        log_warn "--dry-run 模式：已保留 /etc/.nftables.conf.new，未实际应用。"
        return 0
    fi

    if [[ -f /etc/nftables.conf ]]; then
        cp -a /etc/nftables.conf /tmp/nftables.conf.bak.vps-init
    fi

    local rb_flag="" rb_pid=""
    if (( FW_CONFIRM_ROLLBACK_SEC > 0 )); then
        if has_cmd systemd-run; then
            log_info "已挂起 ${FW_CONFIRM_ROLLBACK_SEC} 秒防锁死自动回滚定时器..."
            systemctl stop vps-init-nft-rollback.timer 2>/dev/null || true
            systemctl reset-failed vps-init-nft-rollback.service 2>/dev/null || true
            if [[ -f /tmp/nftables.conf.bak.vps-init ]]; then
                systemd-run --unit=vps-init-nft-rollback --on-active="${FW_CONFIRM_ROLLBACK_SEC}s" \
                    /bin/sh -c 'cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf && /usr/sbin/nft -f /etc/nftables.conf' >/dev/null 2>&1 || true
            else
                systemd-run --unit=vps-init-nft-rollback --on-active="${FW_CONFIRM_ROLLBACK_SEC}s" \
                    /usr/sbin/nft flush ruleset >/dev/null 2>&1 || true
            fi
        else
            log_info "已挂起 ${FW_CONFIRM_ROLLBACK_SEC} 秒防锁死自动回滚定时器（后台模式）..."
            rb_flag="/tmp/vps-init-nft-rollback.$$.armed"
            : > "$rb_flag"
            (
                sleep "${FW_CONFIRM_ROLLBACK_SEC}"
                if [[ -f "$rb_flag" ]]; then
                    rm -f "$rb_flag"
                    if [[ -f /tmp/nftables.conf.bak.vps-init ]]; then
                        cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf
                        nft -f /etc/nftables.conf 2>/dev/null || true
                    else
                        nft flush ruleset 2>/dev/null || true
                    fi
                fi
            ) </dev/null >/dev/null 2>&1 &
            rb_pid=$!
        fi
    fi

    mv -f /etc/.nftables.conf.new /etc/nftables.conf || return 1
    chmod 755 /etc/nftables.conf

    if has_cmd systemctl; then
        systemctl enable nftables >/dev/null 2>&1 || true
        if systemctl is-active --quiet nftables; then
            systemctl reload nftables || systemctl restart nftables || {
                log_err "重载 nftables 失败，正在尝试回滚..."
                [[ -f /tmp/nftables.conf.bak.vps-init ]] && cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf && nft -f /etc/nftables.conf 2>/dev/null || true
                return 1
            }
        else
            systemctl start nftables || {
                log_err "启动 nftables 失败，正在尝试回滚..."
                [[ -f /tmp/nftables.conf.bak.vps-init ]] && cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf && nft -f /etc/nftables.conf 2>/dev/null || true
                return 1
            }
        fi
    elif has_cmd rc-service && [[ -f /etc/init.d/nftables ]]; then
        _fw_openrc_sync_nft_conf || true
        rc-update add nftables default >/dev/null 2>&1 || true
        if rc-service nftables status >/dev/null 2>&1; then
            rc-service nftables reload || rc-service nftables restart || {
                log_err "重载 OpenRC nftables 失败，正在尝试回滚..."
                [[ -f /tmp/nftables.conf.bak.vps-init ]] && cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf && nft -f /etc/nftables.conf 2>/dev/null || true
                return 1
            }
        else
            rc-service nftables start || {
                log_err "启动 OpenRC nftables 失败，正在尝试回滚..."
                [[ -f /tmp/nftables.conf.bak.vps-init ]] && cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf && nft -f /etc/nftables.conf 2>/dev/null || true
                return 1
            }
        fi
    else
        nft -f /etc/nftables.conf || {
            log_err "应用 /etc/nftables.conf 失败，正在尝试回滚..."
            [[ -f /tmp/nftables.conf.bak.vps-init ]] && cp -a /tmp/nftables.conf.bak.vps-init /etc/nftables.conf && nft -f /etc/nftables.conf 2>/dev/null || true
            return 1
        }
    fi

    _fw_save_state
    if has_cmd systemctl || { has_cmd rc-service && [[ -f /etc/init.d/nftables ]]; }; then
        log_ok "nftables 规则已生效并设为开机自启。"
    else
        log_ok "nftables 规则已生效（未检测到 systemd/OpenRC 服务，未配置开机自启）。"
    fi

    if (( FW_CONFIRM_ROLLBACK_SEC > 0 )); then
        log_warn "请立刻测试新建 SSH 连接！在 ${FW_CONFIRM_ROLLBACK_SEC} 秒内按 [回车] 确认保留，否则自动回滚..."
        local _ok=""
        if read -r -t "${FW_CONFIRM_ROLLBACK_SEC}" _ok </dev/tty; then
            if has_cmd systemd-run; then
                systemctl stop vps-init-nft-rollback.timer 2>/dev/null || true
                systemctl reset-failed vps-init-nft-rollback.service 2>/dev/null || true
            elif [[ -n "$rb_flag" ]]; then
                rm -f "$rb_flag"
                [[ -n "$rb_pid" ]] && kill "$rb_pid" 2>/dev/null || true
            fi
            rm -f /tmp/nftables.conf.bak.vps-init
            log_ok "已确认保留规则，自动回滚定时器已取消。"
        else
            log_err "超时未确认，定时器将自动回滚原规则。"
            return 1
        fi
    else
        rm -f /tmp/nftables.conf.bak.vps-init
    fi

    if [[ "${FW_CLEAN_LEGACY_IPTABLES}" -eq 1 ]]; then
        _fw_clean_legacy_iptables
    fi
    return 0
}

fw_verify_summary() {
    printf '\n%b==================== 系统状态验收 ====================%b\n' "$C_BOLD" "$C_RESET"
    if has_cmd systemctl; then
        printf '%b• 异常服务 (systemctl --failed):%b\n' "$C_CYAN" "$C_RESET"
        systemctl --failed --no-pager || true
    fi
    printf '%b• BBR / FQ:%b\n' "$C_CYAN" "$C_RESET"
    sysctl net.core.default_qdisc net.ipv4.tcp_congestion_control 2>/dev/null || true
    printf '%b• ZRAM / 内存:%b\n' "$C_CYAN" "$C_RESET"
    if has_cmd zramctl && [[ -n "$(zramctl --noheadings 2>/dev/null || true)" ]]; then
        zramctl
    else
        printf '  (未启用 ZRAM)\n'
    fi
    has_cmd free && free -h || true
    printf '%b• 监听端口:%b\n' "$C_CYAN" "$C_RESET"
    if has_cmd ss; then
        ss -tulnp || true
    elif has_cmd netstat; then
        netstat -tulnp || true
    else
        printf '  (未找到 ss / netstat 命令)\n'
    fi
    if has_cmd nft; then
        printf '%b• nftables 活动表:%b\n' "$C_CYAN" "$C_RESET"
        nft list tables 2>/dev/null || true
        printf '%b• nftables input 链与计数:%b\n' "$C_CYAN" "$C_RESET"
        nft list chain inet filter input 2>/dev/null || printf '  (未配置 inet filter)\n'
    else
        printf '%b• nftables 未安装%b\n' "$C_YELLOW" "$C_RESET"
    fi
    printf '%b======================================================%b\n' "$C_BOLD" "$C_RESET"
}

# 检测是否存在旧版独立 vps-init.sh
_fw_is_legacy_vps_init() {
    if [[ -f "$FW_LEGACY_BIN" && ! -L "$FW_LEGACY_BIN" ]]; then
        grep -q 'vps-stealth-init' "$FW_LEGACY_BIN" 2>/dev/null && return 0
    fi
    if [[ -L "$FW_SHORTCUT_BIN" ]]; then
        local target=""
        target="$(readlink -f "$FW_SHORTCUT_BIN" 2>/dev/null || true)"
        if [[ -n "$target" && "$target" != "$(readlink -f "$INSTALL_BIN" 2>/dev/null || echo "$INSTALL_BIN")" ]]; then
            grep -q 'vps-stealth-init' "$target" 2>/dev/null && return 0
        fi
    fi
    return 1
}

# 同步 fw / vps-init 快捷命令并无缝迁移旧版 vps-init.sh
_sync_fw_shortcuts() {
    [[ -x "$INSTALL_BIN" ]] || return 0
    local migrated=0 inst_real=""
    inst_real="$(readlink -f "$INSTALL_BIN" 2>/dev/null || echo "$INSTALL_BIN")"

    # 1. 检测并无缝迁移旧版独立 /usr/local/bin/vps-init
    if [[ -f "$FW_LEGACY_BIN" && ! -L "$FW_LEGACY_BIN" ]] && grep -q 'vps-stealth-init' "$FW_LEGACY_BIN" 2>/dev/null; then
        if is_root; then
            cp -p "$FW_LEGACY_BIN" /etc/vps-stealth-init.legacy.bak 2>/dev/null || true
        fi
        ln -sf "$INSTALL_BIN" "$FW_LEGACY_BIN" 2>/dev/null && migrated=1
    elif [[ -L "$FW_LEGACY_BIN" ]]; then
        local leg_real=""
        leg_real="$(readlink -f "$FW_LEGACY_BIN" 2>/dev/null || true)"
        if [[ "$leg_real" != "$inst_real" ]]; then
            ln -sf "$INSTALL_BIN" "$FW_LEGACY_BIN" 2>/dev/null && migrated=1
        fi
    fi

    # 2. 创建或更新 fw -> mb（不覆盖非本工具的未知二进制）
    if [[ ! -e "$FW_SHORTCUT_BIN" && ! -L "$FW_SHORTCUT_BIN" ]]; then
        ln -sf "$INSTALL_BIN" "$FW_SHORTCUT_BIN" 2>/dev/null || true
    elif [[ -L "$FW_SHORTCUT_BIN" ]]; then
        local fw_target=""
        fw_target="$(readlink "$FW_SHORTCUT_BIN" 2>/dev/null || true)"
        if [[ "$fw_target" == *vps-init* || "$fw_target" == *mybox* || "$fw_target" == "$INSTALL_BIN" || ! -e "$FW_SHORTCUT_BIN" ]]; then
            if [[ "$fw_target" != "$INSTALL_BIN" ]]; then
                ln -sf "$INSTALL_BIN" "$FW_SHORTCUT_BIN" 2>/dev/null && migrated=1
            fi
        fi
    elif [[ -f "$FW_SHORTCUT_BIN" ]] && grep -q 'vps-stealth-init' "$FW_SHORTCUT_BIN" 2>/dev/null; then
        ln -sf "$INSTALL_BIN" "$FW_SHORTCUT_BIN" 2>/dev/null && migrated=1
    fi

    # 3. 同步状态文件中的 UPDATE_URL（保留原有 ALLOW_IPS / ALLOW_ASNS / ASN_PORTS 不动）
    if (( migrated )) && [[ -f "$FW_STATE_FILE" ]] && grep -q 'a1195992737/Firewall' "$FW_STATE_FILE" 2>/dev/null; then
        _fw_load_saved_state
        _fw_save_state 2>/dev/null || true
    fi

    if (( migrated )); then
        log_ok "已自动将旧版 vps-init / fw 无缝迁移至 ${TOOL_NAME} (${INSTALL_BIN})！"
        log_info "原有白名单配置 (${FW_STATE_FILE} / ${FW_PORTS_FILE} / ${FW_NOTES_FILE}) 与 nftables 规则均已完整保留。"
    fi
}

fw_migrate_legacy() {
    if ! is_root; then
        log_err "迁移快捷命令需要 root 权限运行。"
        return 1
    fi
    print_section "无缝迁移旧版 vps-init.sh 到 mybox"
    if [[ ! -x "$INSTALL_BIN" ]]; then
        install_shortcut || return 1
    fi
    _fw_load_saved_state
    local had_legacy=0
    _fw_is_legacy_vps_init && had_legacy=1
    _sync_fw_shortcuts

    # 确保 vps-init 与 fw 均指向 mb
    ln -sf "$INSTALL_BIN" "$FW_SHORTCUT_BIN"
    if [[ -f "$FW_LEGACY_BIN" && ! -L "$FW_LEGACY_BIN" ]]; then
        if grep -q 'vps-stealth-init' "$FW_LEGACY_BIN" 2>/dev/null; then
            cp -p "$FW_LEGACY_BIN" /etc/vps-stealth-init.legacy.bak 2>/dev/null || true
            ln -sf "$INSTALL_BIN" "$FW_LEGACY_BIN"
        fi
    elif [[ ! -e "$FW_LEGACY_BIN" || -L "$FW_LEGACY_BIN" ]]; then
        ln -sf "$INSTALL_BIN" "$FW_LEGACY_BIN"
    fi

    if [[ -f "$FW_STATE_FILE" ]] && grep -q 'a1195992737/Firewall' "$FW_STATE_FILE" 2>/dev/null; then
        _fw_save_state
    fi

    if (( had_legacy )); then
        log_ok "迁移完成！原脚本已备份至 /etc/vps-stealth-init.legacy.bak。"
    else
        log_ok "快捷命令已就绪: mb / fw / vps-init -> ${INSTALL_BIN}"
    fi
    _fw_print_whitelist_table "已继承固定白名单"
    printf '  已继承 ASN: %s (端口: %s)\n' "${FW_ALLOW_ASNS:-无}" "${FW_ASN_PORTS}"
}

_fw_show_dashboard() {
    _fw_load_saved_state
    local os_name ssh_port bbr_cc qdisc zram_info nft_state drop_cnt dirty_tables cur_ip host_ip
    os_name="$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release 2>/dev/null || uname -s)"
    ssh_port="$(_ssh_current_ports)"
    bbr_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo '?')"
    qdisc="$(sysctl -n net.core.default_qdisc 2>/dev/null || echo '?')"
    zram_info="$(zramctl --noheadings --output NAME,ALGORITHM,DISKSIZE 2>/dev/null | awk 'NR==1{print $1" ("$2", "$3")"}')"
    [[ -z "${zram_info}" ]] && zram_info="未启用"
    cur_ip="$(_fw_current_ssh_ip)"
    [[ -z "${cur_ip}" ]] && cur_ip="本地控制台"
    host_ip="$(ip -4 -o addr show scope global 2>/dev/null | awk 'NR==1{split($4,a,"/"); print a[1]}')"

    if _fw_nft_active; then
        local en_state="未知"
        en_state="$(_fw_nft_enabled_text)"
        nft_state="${C_GREEN}运行中 (开机自启: ${en_state})${C_RESET}"
        drop_cnt="$(nft list chain inet filter input 2>/dev/null | awk '/counter packets .* drop/{s=$3" 包 / "$5" 字节"} END{print (s?s:"0")}')"
        dirty_tables="$(nft list tables 2>/dev/null | grep -v '^table inet filter$' | tr '\n' ' ' || true)"
    else
        nft_state="${C_RED}未启用${C_RESET}"
        drop_cnt="-"
        dirty_tables=""
    fi

    printf '%b╔══════════════════════════════════════════════════════════╗%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '%b║         防火墙与隐身加固管理面板 (mybox v%s)          ║%b\n' "${C_BOLD}${C_CYAN}" "${TOOL_VERSION}" "$C_RESET"
    printf '%b╚══════════════════════════════════════════════════════════╝%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '  系统环境  : %s\n' "${os_name}"
    printf '  本机 IP   : %s    当前 SSH 来源: %b%s%b\n' "${host_ip:-未知}" "$C_GREEN" "${cur_ip}" "$C_RESET"
    printf '  SSH 端口  : %b%s%b    拥塞控制: %b%s + %s%b\n' "$C_BOLD" "${ssh_port}" "$C_RESET" "$C_BOLD" "${bbr_cc}" "${qdisc}" "$C_RESET"
    printf '  ZRAM Swap : %b%s%b\n' "$C_BOLD" "${zram_info}" "$C_RESET"
    printf '  防火墙    : %b    已静默拦截: %b%s%b\n' "${nft_state}" "$C_YELLOW" "${drop_cnt}" "$C_RESET"
    printf '  ASN 白名单: %b  %b(端口: %s)%b\n' "${FW_ALLOW_ASNS:-${C_GRAY}(未设置)${C_RESET}}" "$C_GRAY" "${FW_ASN_PORTS}" "$C_RESET"
    printf '  快捷命令  : %bmb%b / %bfw%b / %bvps-init%b\n' "$C_GREEN" "$C_RESET" "$C_GREEN" "$C_RESET" "$C_GREEN" "$C_RESET"
    _fw_print_whitelist_table "固定白名单"
    if _fw_is_legacy_vps_init; then
        printf '  %b⚠ 检测到旧版独立 vps-init.sh，建议选 12 -> 5 一键无缝迁移至 mybox%b\n' "$C_YELLOW" "$C_RESET"
    fi
    if [[ -n "${dirty_tables}" ]]; then
        printf '  %b⚠ 检测到外部脚本残留表: %s(建议选 9 一键清理)%b\n' "$C_YELLOW" "${dirty_tables}" "$C_RESET"
    fi
}

fw_quick_init() {
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
    _fw_load_saved_state
    local cur_ip def_ips in_ips="" in_asns="" in_ports="" in_ssh="" in_zram="" in_bbr="" in_rb="" go=""
    cur_ip="$(_fw_current_ssh_ip)"
    def_ips="${FW_ALLOW_IPS:-${cur_ip}}"

    printf '\n%b>>> 一键全新 VPS 初始化（直接回车使用括号内默认值）%b\n\n' "$C_BOLD" "$C_RESET"

    _fw_tty_read in_ssh  "1) SSH 目标端口 [默认 55555，输入 skip 跳过]: " || return 0
    in_ssh="${in_ssh:-55555}"

    _fw_tty_read in_zram "2) ZRAM 大小 [默认 1G，输入 skip 跳过]: " || return 0
    in_zram="${in_zram:-1G}"

    _fw_tty_read in_bbr  "3) 是否开启 BBR + FQ? [Y/n]: " || return 0
    in_bbr="${in_bbr:-Y}"

    _fw_tty_read in_ips  "4) 固定白名单 IP（逗号分隔，全端口放行）[默认 ${def_ips:-必填}]: " || return 0
    in_ips="${in_ips:-${def_ips}}"

    _fw_tty_read in_asns "5) 附加 ASN 白名单（如 AS134972,AS41378，留空不加）[默认 ${FW_ALLOW_ASNS:-无}]: " || return 0
    in_asns="${in_asns:-${FW_ALLOW_ASNS}}"

    in_ports="${FW_ASN_PORTS}"
    if [[ -n "${in_asns}" ]]; then
        _fw_tty_read in_ports "6) 上述 ASN 放行端口（如 35222 或 all）[默认 ${FW_ASN_PORTS:-all}]: " || return 0
        in_ports="${in_ports:-${FW_ASN_PORTS:-all}}"
    fi

    _fw_tty_read in_rb   "7) 是否开启 90 秒防火墙防锁死确认回滚? [y/N]: " || return 0

    printf '\n%b即将执行：SSH=%s | ZRAM=%s | BBR=%s | 固定IP=%s | ASN=%s(%s)%b\n' \
        "$C_YELLOW" "${in_ssh}" "${in_zram}" "${in_bbr}" "${in_ips}" "${in_asns:-无}" "${in_ports}" "$C_RESET"
    _fw_tty_read go "确认开始执行? [Y/n]: " || return 0
    [[ "${go:-Y}" =~ ^[Nn]$ ]] && { log_warn "已取消。"; return 0; }

    if [[ "${in_bbr}" =~ ^[Yy]$ ]]; then
        net_bbr_enable || log_warn "BBR 配置未完全生效，继续执行后续步骤..."
    fi
    if [[ "${in_zram}" != "skip" && "${in_zram}" != "0" ]]; then
        sys_zram_configure "${in_zram}" || log_warn "ZRAM 配置失败，继续执行后续步骤..."
    fi
    if [[ "${in_ssh}" != "skip" ]]; then
        sys_change_ssh_port "${in_ssh}" || log_warn "SSH 端口修改未完成，继续配置防火墙..."
    fi

    FW_ALLOW_IPS="${in_ips}"
    FW_ALLOW_ASNS="${in_asns}"
    FW_ASN_PORTS="${in_ports}"
    FW_CONFIRM_ROLLBACK_SEC=0
    FW_DRY_RUN=0
    [[ "${in_rb}" =~ ^[Yy]$ ]] && FW_CONFIRM_ROLLBACK_SEC=90

    if _fw_build_and_apply_nftables; then
        fw_verify_summary
    fi
}

fw_reset_menu() {
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
    printf '\n%b>>> 防火墙开关 / 还原配置 / 迁移%b\n' "${C_BOLD}${C_YELLOW}" "$C_RESET"
    printf '  1. 关闭并清空 nftables 防火墙（放行所有端口，保留白名单配置、ZRAM、BBR 和 SSH 端口）\n'
    printf '  2. 彻底还原防火墙 + ZRAM + BBR 配置并删除白名单状态文件（SSH 端口保持不变以防断连）\n'
    printf '  3. 重新启用 nftables 防火墙（从 /etc/nftables.conf 启动）\n'
    printf '  4. 卸载 mybox 全部快捷命令（删除 mb / fw / vps-init，保留防火墙与系统配置）\n'
    printf '  5. 无缝迁移 / 修复旧版 vps-init / fw 快捷命令到 mybox\n'
    printf '  0. 返回\n\n'

    local ch="" confirm=""
    _fw_tty_read ch "请选择 [0-5]: " || return 0
    case "${ch}" in
        0|"") return 0 ;;
        3)
            if [[ -f /etc/nftables.conf ]]; then
                nft -c -f /etc/nftables.conf || return 1
                if has_cmd systemctl; then
                    systemctl enable --now nftables && systemctl reload nftables 2>/dev/null || true
                elif has_cmd rc-service && [[ -f /etc/init.d/nftables ]]; then
                    _fw_openrc_sync_nft_conf || true
                    rc-update add nftables default >/dev/null 2>&1 || true
                    if rc-service nftables status >/dev/null 2>&1; then
                        rc-service nftables reload || rc-service nftables restart || return 1
                    else
                        rc-service nftables start || return 1
                    fi
                else
                    nft -f /etc/nftables.conf
                fi
                log_ok "nftables 防火墙已重新启用。"
            else
                log_err "未找到 /etc/nftables.conf，请先在菜单中配置白名单。"
            fi
            return 0
            ;;
        4)
            _fw_tty_read confirm "确认卸载 mybox 快捷命令 (mb / fw / vps-init)? [y/N]: " || return 0
            [[ "${confirm}" =~ ^[Yy]$ ]] && uninstall_shortcut || log_warn "已取消。"
            return 0
            ;;
        5)
            fw_migrate_legacy
            return 0
            ;;
        1|2) ;;
        *) log_warn "无效选项。"; return 0 ;;
    esac

    _fw_tty_read confirm "确认执行选项 ${ch}? [y/N]: " || return 0
    if [[ ! "${confirm}" =~ ^[Yy]$ ]]; then
        log_warn "已取消操作。"
        return 0
    fi

    log_info "正在停止并禁用 nftables，清空防火墙规则..."
    has_cmd systemctl && { systemctl stop nftables 2>/dev/null || true; systemctl disable nftables 2>/dev/null || true; }
    has_cmd rc-service && { rc-service nftables stop 2>/dev/null || true; rc-update del nftables default 2>/dev/null || true; }
    has_cmd nft && nft flush ruleset 2>/dev/null || true
    cat <<'EOF' > /etc/nftables.conf
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter;
    }
    chain forward {
        type filter hook forward priority filter;
    }
    chain output {
        type filter hook output priority filter;
    }
}
EOF
    log_ok "nftables 已关闭并还原为空白默认配置。"

    if [[ "${ch}" -eq 2 ]]; then
        sys_zram_configure off || true
        net_bbr_disable || true
        rm -f "${FW_STATE_FILE}" "${FW_NOTES_FILE}" "${FW_PORTS_FILE}" /tmp/nftables.conf.bak.vps-init
        log_ok "防火墙、ZRAM、BBR 与白名单状态文件已彻底还原（SSH 端口保持不变）。"
    fi
}

fw_menu() {
    local standalone="${1:-}"
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        _fw_show_dashboard
        print_line "-" 60
        printf '  %b1.%b  一键全新 VPS 初始化（改 SSH 端口 + ZRAM + BBR/FQ + 隐身防火墙）\n' "$C_GREEN" "$C_RESET"
        printf '  %b2.%b  追加固定白名单 IP（保留原有，可指定放行端口与备注）\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  删除固定白名单 IP（支持单个或批量，如 4,5,6 / 4-6）\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  修改白名单 IP 的放行端口（支持批量与 +追加/-移除/覆盖/all）\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  修改 / 添加白名单 IP 备注（支持单个或批量，如 4,5 / 4-6 / all）\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  覆盖重设全部固定白名单 IP（自动保留现有 ASN 与当前 SSH）\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b  设置 / 刷新 ASN 白名单（从 RIPEstat 拉取最新 BGP 前缀）\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  清空 ASN 白名单（仅保留固定 IP）\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b  一键清理第三方脚本脏表并重载防火墙（如 sing-box 残留）\n' "$C_CYAN" "$C_RESET"
        printf '  %b10.%b 查看当前完整 nftables 规则与计数\n' "$C_CYAN" "$C_RESET"
        printf '  %b11.%b 系统全量状态验收（服务 / BBR / ZRAM / 端口 / nftables）\n' "$C_CYAN" "$C_RESET"
        printf '  %b12.%b 防火墙开关 / 还原配置 / 旧版迁移\n' "$C_YELLOW" "$C_RESET"
        print_line "-" 60
        if [[ "$standalone" == "standalone" ]]; then
            printf '  %bm.%b  进入 mybox 完整主菜单（系统 / 网络 / Docker / 反代 / 更新）\n' "$C_CYAN" "$C_RESET"
            printf '  %b0.%b  退出\n' "$C_RED" "$C_RESET"
        else
            printf '  %b0.%b  返回主菜单\n' "$C_CYAN" "$C_RESET"
        fi
        print_line "-" 60

        local ch=""
        _fw_tty_read ch "请输入操作编号 [0-12]: " || return 0
        ch=$(_sys_trim "$ch")

        case "${ch}" in
            1)
                fw_quick_init
                press_enter
                ;;
            2)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                local add_ips="" add_ports="" add_note=""
                _fw_tty_read add_ips "输入要追加的 IP / CIDR（多个用逗号或空格分隔）: " || continue
                add_ips="$(_fw_normalize_csv "${add_ips}")"
                [[ -z "${add_ips}" ]] && { log_warn "未输入内容，已取消。"; continue; }
                _fw_tty_read add_ports "输入允许访问的端口（如 35222 / 23666,35222 / tcp:35222,udp:443）[默认 all 全端口]: " || continue
                add_ports="$(_fw_normalize_csv "${add_ports:-all}" | tr '[:upper:]' '[:lower:]')"
                if ! _fw_validate_port_spec "${add_ports}"; then
                    log_err "端口格式无效: ${add_ports}（示例: all、35222、23666,35222、tcp:35222,udp:443）"
                    press_enter
                    continue
                fi
                _fw_tty_read add_note "输入备注（直接回车跳过，多个 IP 将共用该备注）: " || continue
                local new_arr=() cur_ip cur_ssh_port nip
                cur_ip="$(_fw_current_ssh_ip)"
                cur_ssh_port="$(_ssh_current_ports | awk '{print $1}')"
                IFS=',' read -ra new_arr <<<"${add_ips}"
                local abort_add=0
                for nip in "${new_arr[@]}"; do
                    if [[ -n "${cur_ip}" && "${nip}" == "${cur_ip}" ]]; then
                        if ! _fw_port_spec_allows_tcp "${add_ports}" "${cur_ssh_port}"; then
                            log_err "拒绝操作：${nip} 是你当前 SSH 来源 IP，端口范围 (${add_ports}) 未包含当前 SSH 端口 ${cur_ssh_port}！"
                            abort_add=1
                            break
                        fi
                    fi
                done
                if (( abort_add )); then press_enter; continue; fi
                local ports_bak="" notes_bak=""
                [[ -f "${FW_PORTS_FILE}" ]] && { ports_bak="$(mktemp /tmp/vps-ports-bak.XXXXXX)"; cp -p "${FW_PORTS_FILE}" "${ports_bak}"; }
                [[ -f "${FW_NOTES_FILE}" ]] && { notes_bak="$(mktemp /tmp/vps-notes-bak.XXXXXX)"; cp -p "${FW_NOTES_FILE}" "${notes_bak}"; }
                for nip in "${new_arr[@]}"; do
                    if [[ ",${FW_ALLOW_IPS}," == *",${nip},"* ]]; then
                        local existing_p merged_p
                        existing_p="$(_fw_get_ip_ports "${nip}")"
                        merged_p="$(_fw_merge_port_spec "${existing_p}" "+${add_ports}" 2>/dev/null || echo "${add_ports}")"
                        _fw_set_ip_ports "${nip}" "${merged_p}"
                    else
                        _fw_set_ip_ports "${nip}" "${add_ports}"
                    fi
                    [[ -n "${add_note}" ]] && _fw_set_ip_note "${nip}" "${add_note}"
                done
                FW_ALLOW_IPS="$(_fw_normalize_csv "${FW_ALLOW_IPS:+${FW_ALLOW_IPS},}${add_ips}")"
                FW_CONFIRM_ROLLBACK_SEC=0
                FW_DRY_RUN=0
                if ! _fw_build_and_apply_nftables; then
                    [[ -n "${ports_bak}" && -f "${ports_bak}" ]] && mv -f "${ports_bak}" "${FW_PORTS_FILE}" || true
                    [[ -n "${notes_bak}" && -f "${notes_bak}" ]] && mv -f "${notes_bak}" "${FW_NOTES_FILE}" || true
                else
                    rm -f "${ports_bak:-}" "${notes_bak:-}" 2>/dev/null || true
                fi
                press_enter
                ;;
            3)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                if [[ -z "${FW_ALLOW_IPS}" ]]; then
                    log_warn "当前没有固定白名单 IP。"
                    press_enter
                    continue
                fi
                local ip_arr=() targets=() del_in=""
                IFS=',' read -ra ip_arr <<<"${FW_ALLOW_IPS}"
                _fw_tty_read del_in "输入要删除的编号或 IP（支持批量如 4,5,6 或 4-6，回车取消）: " || continue
                [[ -z "${del_in}" ]] && { log_warn "已取消。"; continue; }
                mapfile -t targets < <(_fw_resolve_ip_selection "${del_in}" "${ip_arr[@]}")
                if (( ${#targets[@]} == 0 )); then
                    log_warn "未匹配到任何有效条目。"
                    press_enter
                    continue
                fi
                local cur_ip to_delete=() t
                cur_ip="$(_fw_current_ssh_ip)"
                for t in "${targets[@]}"; do
                    if [[ -n "${cur_ip}" && "${t}" == "${cur_ip}" ]]; then
                        log_warn "已自动跳过当前 SSH 来源 IP (${cur_ip})，防止断连锁死！"
                    else
                        to_delete+=("${t}")
                    fi
                done
                if (( ${#to_delete[@]} == 0 )); then
                    log_warn "没有可删除的条目。"
                    press_enter
                    continue
                fi
                local kept=() item is_del
                for item in "${ip_arr[@]}"; do
                    is_del=0
                    for t in "${to_delete[@]}"; do
                        [[ "${item}" == "${t}" ]] && { is_del=1; break; }
                    done
                    (( is_del == 0 )) && kept+=("${item}")
                done
                if (( ${#kept[@]} == 0 )); then
                    log_warn "至少需要保留 1 个白名单 IP，已取消删除。"
                    press_enter
                    continue
                fi
                FW_ALLOW_IPS="$(IFS=','; echo "${kept[*]}")"
                FW_CONFIRM_ROLLBACK_SEC=0
                FW_DRY_RUN=0
                if _fw_build_and_apply_nftables; then
                    for t in "${to_delete[@]}"; do
                        _fw_del_ip_note "${t}"
                        _fw_del_ip_ports "${t}"
                    done
                    log_ok "已删除 ${#to_delete[@]} 条白名单 IP: ${to_delete[*]}"
                fi
                press_enter
                ;;
            4)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                if [[ -z "${FW_ALLOW_IPS}" ]]; then
                    log_warn "当前没有固定白名单 IP。"
                    press_enter
                    continue
                fi
                local ip_arr=() targets=() sel="" new_ports=""
                IFS=',' read -ra ip_arr <<<"${FW_ALLOW_IPS}"
                _fw_tty_read sel "输入要改端口的编号或 IP（支持批量如 4,5,6 / 4-6 / all，回车取消）: " || continue
                [[ -z "${sel}" ]] && { log_warn "已取消。"; continue; }
                mapfile -t targets < <(_fw_resolve_ip_selection "${sel}" "${ip_arr[@]}")
                if (( ${#targets[@]} == 0 )); then
                    log_warn "未匹配到任何有效条目。"
                    press_enter
                    continue
                fi
                printf '  已选中 %b%d%b 条: %b%s%b\n' "$C_BOLD" "${#targets[@]}" "$C_RESET" "$C_CYAN" "${targets[*]}" "$C_RESET"
                printf '  %b格式: +41253 追加保留原端口 | -35222 移除端口 | 35222,41253 覆盖 | all 全端口%b\n' "$C_GRAY" "$C_RESET"
                _fw_tty_read new_ports "输入端口操作（回车取消）: " || continue
                [[ -z "${new_ports}" ]] && { log_warn "已取消。"; continue; }
                local prefix="" raw_check="${new_ports}"
                if [[ "${new_ports}" == +* || "${new_ports}" == -* ]]; then
                    prefix="${new_ports:0:1}"
                    raw_check="${new_ports:1}"
                fi
                raw_check="$(_fw_normalize_csv "${raw_check}" | tr '[:upper:]' '[:lower:]')"
                if [[ -z "${raw_check}" ]] || ! _fw_validate_port_spec "${raw_check}"; then
                    log_err "端口格式无效: ${new_ports}"
                    press_enter
                    continue
                fi
                local expr="${prefix}${raw_check}"
                local cur_ip cur_ssh_port applied=() t cur_p merged_p mrc ports_bak=""
                cur_ip="$(_fw_current_ssh_ip)"
                cur_ssh_port="$(_ssh_current_ports | awk '{print $1}')"
                [[ -f "${FW_PORTS_FILE}" ]] && { ports_bak="$(mktemp /tmp/vps-ports-bak.XXXXXX)"; cp -p "${FW_PORTS_FILE}" "${ports_bak}"; }
                for t in "${targets[@]}"; do
                    cur_p="$(_fw_get_ip_ports "${t}")"
                    mrc=0
                    merged_p="$(_fw_merge_port_spec "${cur_p}" "${expr}")" || mrc=$?
                    if [[ "${mrc}" -eq 3 ]]; then
                        log_warn "已跳过 ${t}：当前为 [全端口]，不支持直接 -移除单个端口（请直接输入要保留的端口列表）。"
                        continue
                    elif [[ "${mrc}" -eq 4 ]]; then
                        log_warn "已跳过 ${t}：移除后剩余端口为空（如需删除该 IP 请选 3）。"
                        continue
                    elif [[ "${mrc}" -ne 0 ]]; then
                        log_err "端口解析失败: ${new_ports}"
                        continue
                    fi
                    if [[ -n "${cur_ip}" && "${t}" == "${cur_ip}" ]] && ! _fw_port_spec_allows_tcp "${merged_p}" "${cur_ssh_port}"; then
                        log_warn "已自动跳过当前 SSH 来源 IP (${t})：变更后端口 (${merged_p}) 未包含当前 SSH 端口 ${cur_ssh_port}！"
                        continue
                    fi
                    _fw_set_ip_ports "${t}" "${merged_p}"
                    applied+=("${t}(${merged_p})")
                done
                if (( ${#applied[@]} == 0 )); then
                    rm -f "${ports_bak:-}" 2>/dev/null || true
                    log_warn "未修改任何条目。"
                    press_enter
                    continue
                fi
                FW_CONFIRM_ROLLBACK_SEC=0
                FW_DRY_RUN=0
                if _fw_build_and_apply_nftables; then
                    rm -f "${ports_bak:-}" 2>/dev/null || true
                    log_ok "已批量更新 ${#applied[@]} 条 IP 端口: ${applied[*]}"
                elif [[ -n "${ports_bak}" && -f "${ports_bak}" ]]; then
                    mv -f "${ports_bak}" "${FW_PORTS_FILE}"
                fi
                press_enter
                ;;
            5)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                if [[ -z "${FW_ALLOW_IPS}" ]]; then
                    log_warn "当前没有固定白名单 IP。"
                    press_enter
                    continue
                fi
                local ip_arr=() targets=() sel="" new_note="" t
                IFS=',' read -ra ip_arr <<<"${FW_ALLOW_IPS}"
                _fw_tty_read sel "输入要备注的编号或 IP（支持批量如 4,5 / 4-6 / all，回车取消）: " || continue
                [[ -z "${sel}" ]] && { log_warn "已取消。"; continue; }
                mapfile -t targets < <(_fw_resolve_ip_selection "${sel}" "${ip_arr[@]}")
                if (( ${#targets[@]} == 0 )); then
                    log_warn "未匹配到任何有效条目。"
                    press_enter
                    continue
                fi
                printf '  已选中 %b%d%b 条: %b%s%b\n' "$C_BOLD" "${#targets[@]}" "$C_RESET" "$C_CYAN" "${targets[*]}" "$C_RESET"
                _fw_tty_read new_note "输入统一新备注（输入 - 或直接回车将清空这些条目的备注）: " || continue
                if [[ "${new_note}" == "-" || -z "${new_note}" ]]; then
                    for t in "${targets[@]}"; do
                        _fw_del_ip_note "${t}"
                    done
                    log_ok "已清空 ${#targets[@]} 条 IP 的备注。"
                else
                    for t in "${targets[@]}"; do
                        _fw_set_ip_note "${t}" "${new_note}"
                    done
                    log_ok "已批量更新 ${#targets[@]} 条 IP 备注为: ${new_note}"
                fi
                press_enter
                ;;
            6)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                local cur_ip def_ips new_ips=""
                cur_ip="$(_fw_current_ssh_ip)"
                def_ips="${FW_ALLOW_IPS:-${cur_ip}}"
                _fw_tty_read new_ips "输入完整的新固定白名单 IP（覆盖原有，逗号分隔）[当前: ${def_ips}]: " || continue
                new_ips="$(_fw_normalize_csv "${new_ips}")"
                [[ -z "${new_ips}" ]] && { log_warn "未修改。"; continue; }
                FW_ALLOW_IPS="${new_ips}"
                FW_CONFIRM_ROLLBACK_SEC=0
                FW_DRY_RUN=0
                _fw_build_and_apply_nftables
                press_enter
                ;;
            7)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                local new_asns="" new_ports=""
                _fw_tty_read new_asns "输入 ASN 列表（逗号分隔，如 AS134972,AS41378）[当前: ${FW_ALLOW_ASNS:-无}]: " || continue
                new_asns="$(_fw_normalize_csv "${new_asns:-${FW_ALLOW_ASNS}}")"
                [[ -z "${new_asns}" ]] && { log_warn "ASN 为空，已取消。"; continue; }
                printf '  %b格式: +41253 追加保留原端口 | -35222 移除端口 | 35222,41253 覆盖 | all 全端口%b\n' "$C_GRAY" "$C_RESET"
                _fw_tty_read new_ports "输入这些 ASN 允许访问的端口 [当前: ${FW_ASN_PORTS}]: " || continue
                new_ports="${new_ports:-${FW_ASN_PORTS}}"
                local asn_pfx="" asn_chk="${new_ports}"
                if [[ "${new_ports}" == +* || "${new_ports}" == -* ]]; then
                    asn_pfx="${new_ports:0:1}"
                    asn_chk="${new_ports:1}"
                fi
                asn_chk="$(_fw_normalize_csv "${asn_chk}" | tr '[:upper:]' '[:lower:]')"
                if [[ -z "${asn_chk}" ]] || ! _fw_validate_port_spec "${asn_chk}"; then
                    log_err "端口格式无效: ${new_ports}"
                    press_enter
                    continue
                fi
                local merged_asn_p="" mrc=0
                merged_asn_p="$(_fw_merge_port_spec "${FW_ASN_PORTS}" "${asn_pfx}${asn_chk}")" || mrc=$?
                if [[ "${mrc}" -ne 0 ]]; then
                    log_err "端口变更无效（请检查当前是否为 all 或移除后为空）。"
                    press_enter
                    continue
                fi
                FW_ALLOW_ASNS="${new_asns}"
                FW_ASN_PORTS="${merged_asn_p}"
                FW_CONFIRM_ROLLBACK_SEC=0
                FW_DRY_RUN=0
                _fw_build_and_apply_nftables
                press_enter
                ;;
            8)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                FW_ALLOW_ASNS=""
                FW_ASN_PORTS="all"
                FW_CONFIRM_ROLLBACK_SEC=0
                FW_DRY_RUN=0
                _fw_build_and_apply_nftables
                press_enter
                ;;
            9)
                if ! is_root; then log_err "需要 root 权限运行。"; press_enter; continue; fi
                if [[ -f /etc/nftables.conf ]]; then
                    if nft -c -f /etc/nftables.conf; then
                        if has_cmd systemctl; then
                            systemctl reload nftables || systemctl restart nftables || true
                        elif has_cmd rc-service && [[ -f /etc/init.d/nftables ]]; then
                            _fw_openrc_sync_nft_conf || true
                            if rc-service nftables status >/dev/null 2>&1; then
                                rc-service nftables reload || rc-service nftables restart || true
                            else
                                rc-service nftables start || true
                            fi
                        else
                            nft -f /etc/nftables.conf
                        fi
                        _fw_clean_legacy_iptables
                        log_ok "已重载 /etc/nftables.conf 并清除外部脏表。"
                        nft list tables
                    else
                        log_err "/etc/nftables.conf 语法校验失败。"
                    fi
                else
                    log_err "未找到 /etc/nftables.conf，请先设置白名单。"
                fi
                press_enter
                ;;
            10)
                if has_cmd nft; then
                    nft list tables 2>/dev/null || true
                    printf '\n'
                    nft list ruleset 2>/dev/null || log_err "读取 nftables 规则失败（可能需要 root 权限）。"
                else
                    log_err "nftables 未安装。"
                fi
                press_enter
                ;;
            11)
                fw_verify_summary
                press_enter
                ;;
            12)
                fw_reset_menu
                press_enter
                ;;
            m|M)
                if [[ "$standalone" == "standalone" ]]; then
                    main_menu
                    return 0
                fi
                ;;
            0|q|Q)
                return 0
                ;;
            "")
                continue
                ;;
            *)
                log_warn "无效选项: ${ch}"
                sleep 1
                ;;
        esac
    done
}

fw_cli_usage() {
    cat <<EOF
隐身防火墙与一键初始化（兼容原 vps-init.sh / fw 命令）

交互式面板:
  fw                       直接进入防火墙与隐身加固面板
  mb fw                    同上（也可在 mb 主菜单选 4）

常用子命令:
  mb fw status             查看防火墙与白名单状态面板
  mb fw init               一键全新 VPS 初始化向导
  mb fw verify             系统全量状态验收
  mb fw rules              查看当前完整 nftables 规则与计数
  mb fw clean-dirty        重载 /etc/nftables.conf 并清理外部脚本脏表
  mb fw migrate            将旧版 vps-init / fw 无缝迁移到 mybox
  mb fw reset              防火墙开关与还原配置菜单

兼容原 vps-init.sh 无交互命令行参数:
  --allow-ip LIST          固定白名单 IP/CIDR（逗号分隔）
  --allow-asn LIST         ASN 白名单（逗号分隔，如 AS134972,AS41378）
  --asn-ports SPEC         ASN 放行端口（如 35222 / 23666,35222 / all）
  --no-auto-current-ip     不自动附带当前 SSH 来源 IP
  --only-firewall          仅配置/重载防火墙（跳过 BBR/ZRAM/SSH）
  --keep-legacy-iptables   不清理旧 iptables 规则文件与 cron
  --ssh-port PORT          修改 SSH 端口
  --zram SIZE / --no-zram  设置 ZRAM 大小（默认 1G）或跳过
  --bbr / --no-bbr         开启或跳过 BBR + FQ
  --confirm-rollback SEC   防火墙变更后等待 SEC 秒确认，超时自动回滚
  --dry-run                仅生成并校验 nftables 语法，不实际应用
  -h, --help               显示本帮助
EOF
}

fw_cli_legacy() {
    local _arg
    for _arg in "$@"; do
        case "$_arg" in
            -h|--help) fw_cli_usage; return 0 ;;
        esac
    done
    if ! is_root; then
        log_err "请使用 root 权限运行。"
        return 1
    fi
    local cli_ssh_port="" cli_zram_size="1G" cli_enable_zram=1 cli_enable_bbr=1 cli_only_fw=0
    FW_ALLOW_IPS=""
    FW_ALLOW_ASNS=""
    FW_ASN_PORTS="all"
    FW_AUTO_ADD_CURRENT_IP=1
    FW_CLEAN_LEGACY_IPTABLES=1
    FW_CONFIRM_ROLLBACK_SEC=0
    FW_DRY_RUN=0

    while (( $# > 0 )); do
        case "$1" in
            --allow-ip)             FW_ALLOW_IPS="${2:-}"; shift 2 ;;
            --allow-asn)            FW_ALLOW_ASNS="${2:-}"; shift 2 ;;
            --asn-ports)            FW_ASN_PORTS="${2:-all}"; shift 2 ;;
            --no-auto-current-ip)   FW_AUTO_ADD_CURRENT_IP=0; shift ;;
            --only-firewall)        cli_only_fw=1; shift ;;
            --keep-legacy-iptables) FW_CLEAN_LEGACY_IPTABLES=0; shift ;;
            --confirm-rollback)     FW_CONFIRM_ROLLBACK_SEC="${2:-60}"; shift 2 ;;
            --ssh-port)             cli_ssh_port="${2:-}"; shift 2 ;;
            --zram)                 cli_zram_size="${2:-1G}"; cli_enable_zram=1; shift 2 ;;
            --no-zram)              cli_enable_zram=0; shift ;;
            --bbr)                  cli_enable_bbr=1; shift ;;
            --no-bbr)               cli_enable_bbr=0; shift ;;
            --dry-run)              FW_DRY_RUN=1; shift ;;
            -h|--help)              fw_cli_usage; return 0 ;;
            *)                      log_err "未知参数: $1"; fw_cli_usage; return 1 ;;
        esac
    done

    if (( cli_only_fw == 0 )); then
        if (( cli_enable_bbr == 1 )); then
            if (( FW_DRY_RUN == 1 )); then net_bbr_enable --dry-run; else net_bbr_enable; fi
        fi
        if (( cli_enable_zram == 1 )); then
            if (( FW_DRY_RUN == 1 )); then sys_zram_configure "${cli_zram_size}" --dry-run; else sys_zram_configure "${cli_zram_size}"; fi
        fi
        if [[ -n "${cli_ssh_port}" ]]; then
            if (( FW_DRY_RUN == 1 )); then sys_change_ssh_port "${cli_ssh_port}" --dry-run; else sys_change_ssh_port "${cli_ssh_port}"; fi
        fi
    fi

    _fw_build_and_apply_nftables || return 1
    if (( FW_DRY_RUN == 0 )); then
        fw_verify_summary
    fi
    log_ok "全部完成！"
}

# ============================================================================
# 5. Snell v6 代理节点（完整整合 snell-v6 / snell.sh）
# 说明：100% 兼容原 /etc/snell/snell-server.conf、/etc/snell/.node、
#       systemd / OpenRC 服务及系统级 IPv4 优先标记文件，支持旧版无缝迁移。
# ============================================================================

SNELL_INIT=""
SNELL_NETMODE="dual"
SNELL_PORT=""
SNELL_PSK=""
SNELL_MODE="default"
SNELL_NAME=""
SNELL_PUB_V4=""
SNELL_PUB_V6=""
SNELL_SERVER_ADDR=""
SNELL_CONFLICT_PID=""
SNELL_CONFLICT_PROC=""
SNELL_CONFLICT_SVC=""
SNELL_CONFLICT_CMD=""

_snell_strip_ctrl() {
    printf '%s' "$1" | tr -d '\r\n'
}

_snell_json_escape() {
    printf '%s' "$1" | awk '
        BEGIN { ORS="" }
        {
            if (NR > 1) printf "\\n"
            s = $0
            gsub(/\\/, "\\\\", s)
            gsub(/"/, "\\\"", s)
            gsub(/\t/, "\\t", s)
            gsub(/\r/, "\\r", s)
            gsub(/\b/, "\\b", s)
            gsub(/\f/, "\\f", s)
            printf "%s", s
        }'
}

_snell_yaml_quote() {
    printf '%s' "$1" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g'
}

_snell_url_encode() {
    printf '%s' "$1" | LC_ALL=C od -An -tx1 -v | awk '
        BEGIN { ORS="" }
        function hex2dec(s,    n, j, c, idx) {
            n = 0
            for (j = 1; j <= length(s); j++) {
                c = substr(s, j, 1)
                idx = index("0123456789ABCDEF", c) - 1
                n = n * 16 + idx
            }
            return n
        }
        {
            for (i = 1; i <= NF; i++) {
                h = toupper($i)
                b = hex2dec(h)
                if ((b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 46 || b == 95 || b == 126) {
                    printf "%c", b
                } else {
                    printf "%%%s", h
                }
            }
        }'
}

_snell_b64_urlsafe() {
    has_cmd base64 || return 1
    base64 | tr -d '\r\n' | tr '+/' '-_' | tr -d '='
}

_snell_detect_init() {
    if [[ -f /etc/alpine-release ]]; then
        SNELL_INIT="openrc"
    elif has_cmd systemctl; then
        SNELL_INIT="systemd"
    else
        SNELL_INIT=""
        return 1
    fi
    return 0
}

_snell_env_check() {
    if ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi
    if ! _snell_detect_init; then
        log_err "仅支持 Alpine (OpenRC) 或 systemd (Debian/Ubuntu/RHEL 等)。"
        return 1
    fi
    return 0
}

_snell_arch() {
    case "$(uname -m)" in
        x86_64|amd64)  printf 'amd64' ;;
        aarch64|arm64) printf 'aarch64' ;;
        i386|i686)     printf 'i386' ;;
        *)
            log_err "Snell v6 不提供该架构的服务端：$(uname -m)"
            return 1
            ;;
    esac
}

_snell_get_file() {
    local url="$1" dst="$2"
    if has_cmd curl; then
        curl -fsSL --max-time 120 -o "$dst" "$url" 2>/dev/null
    elif has_cmd wget; then
        wget -q -T 60 -O "$dst" "$url" 2>/dev/null
    else
        return 1
    fi
}

_snell_get_text() {
    local url="$1"
    if has_cmd curl; then
        curl -fsSL --max-time 5 "$url" 2>/dev/null
    elif has_cmd wget; then
        wget -q -T 5 -O - "$url" 2>/dev/null
    else
        return 1
    fi
}

_snell_ensure_deps() {
    if ! has_cmd unzip; then
        log_info "正在安装依赖: unzip"
        if has_cmd apk; then
            apk add --no-cache unzip >/dev/null 2>&1 || true
        elif has_cmd apt-get; then
            apt-get update >/dev/null 2>&1 || true
            DEBIAN_FRONTEND=noninteractive apt-get install -y unzip >/dev/null 2>&1 || true
        elif has_cmd dnf; then
            dnf install -y unzip >/dev/null 2>&1 || true
        elif has_cmd yum; then
            yum install -y unzip >/dev/null 2>&1 || true
        fi
        if ! has_cmd unzip; then
            log_err "unzip 安装失败，请手动安装后重试。"
            return 1
        fi
    fi

    if [[ "$SNELL_INIT" == "openrc" ]]; then
        local apk_need=()
        apk info -e gcompat >/dev/null 2>&1 || apk_need+=("gcompat")
        apk info -e libstdc++ >/dev/null 2>&1 || apk_need+=("libstdc++")
        if (( ${#apk_need[@]} > 0 )); then
            log_info "安装 Alpine 运行库: ${apk_need[*]}"
            if ! apk add --no-cache "${apk_need[@]}" >/dev/null 2>&1; then
                log_err "安装 Alpine 运行库失败: ${apk_need[*]}"
                return 1
            fi
        fi
    fi
    return 0
}

_snell_fetch_core_to() {
    local ver="$1" dst="$2" a="" url="" tmpdir="" out="" rc=0
    a="$(_snell_arch)" || return 1
    url="https://dl.nssurge.com/snell/snell-server-v${ver}-linux-${a}.zip"
    tmpdir="$(mktemp -d)" || { log_err "创建临时目录失败 (mktemp)。"; return 1; }

    log_info "正在下载 Snell 内核: ${url}"
    if ! _snell_get_file "$url" "${tmpdir}/s.zip"; then
        rm -rf "$tmpdir"
        log_err "下载失败（请检查版本号 v${ver} 或网络连接）。"
        return 1
    fi
    if [[ ! -s "${tmpdir}/s.zip" ]]; then
        rm -rf "$tmpdir"
        log_err "下载文件为空。"
        return 1
    fi
    if ! unzip -tq "${tmpdir}/s.zip" >/dev/null 2>&1; then
        rm -rf "$tmpdir"
        log_err "压缩包完整性校验失败。"
        return 1
    fi
    if ! unzip -oq "${tmpdir}/s.zip" -d "$tmpdir"; then
        rm -rf "$tmpdir"
        log_err "解压失败。"
        return 1
    fi
    if [[ ! -s "${tmpdir}/snell-server" ]]; then
        rm -rf "$tmpdir"
        log_err "压缩包内未找到 snell-server 二进制。"
        return 1
    fi
    chmod 755 "${tmpdir}/snell-server"

    # 烟雾测试：提前暴露缺 gcompat / 架构不匹配 / 无法执行问题
    out=$("${tmpdir}/snell-server" --help 2>&1) || rc=$?
    if [[ "$rc" -eq 126 || "$rc" -eq 127 ]] || \
       printf '%s' "$out" | grep -Eqi 'not found|cannot execute|Exec format error|Error loading shared library|GLIBC_'; then
        rm -rf "$tmpdir"
        log_err "snell-server 无法在当前环境运行（${out}）"
        return 1
    fi

    if ! mv -f "${tmpdir}/snell-server" "$dst"; then
        rm -rf "$tmpdir"
        log_err "写入内核文件失败: ${dst}"
        return 1
    fi
    chmod 755 "$dst"
    rm -rf "$tmpdir"
    return 0
}

_snell_rand_hex() {
    od -An -tx1 -N"$1" /dev/urandom | tr -d ' \n'
}

_snell_valid_port() {
    case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
    (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

_snell_valid_psk() {
    case "${1:-}" in ''|*[!A-Za-z0-9._~-]*) return 1 ;; esac
    (( ${#1} >= 16 ))
}

_snell_valid_mode() {
    case "${1:-}" in default|unshaped|unsafe-raw) return 0 ;; *) return 1 ;; esac
}

_snell_valid_pos_int() {
    case "${1:-}" in ''|0|*[!0-9]*) return 1 ;; esac
    return 0
}

_snell_valid_ipv4() {
    case "${1:-}" in ''|*[!0-9.]*) return 1 ;; esac
    printf '%s\n' "$1" | awk -F. '
        NF != 4 { exit 1 }
        {
            for (i = 1; i <= 4; i++) {
                if ($i == "" || $i + 0 < 0 || $i + 0 > 255) exit 1
                if (length($i) > 1 && substr($i, 1, 1) == "0") exit 1
            }
        }'
}

_snell_valid_ipv6() {
    case "${1:-}" in ''|*:*:*) ;; *) return 1 ;; esac
    case "$1" in *[!0-9A-Fa-f:]*) return 1 ;; esac
    return 0
}

_snell_ip_for_uri() {
    case "$1" in
        \[*\]) printf '%s' "$1" ;;
        *:*)   printf '[%s]' "$1" ;;
        *)     printf '%s' "$1" ;;
    esac
}

_snell_port_in_use() {
    local tp="$1"
    if has_cmd ss; then
        ss -lntu 2>/dev/null | awk -v p="$tp" '
            NR > 1 && NF >= 5 {
                addr = $5
                sub(/.*:/, "", addr)
                if (addr == p) { found = 1; exit }
            }
            END { exit !found }'
    elif has_cmd netstat; then
        netstat -lntu 2>/dev/null | awk -v p="$tp" '
            NR > 2 && NF >= 4 {
                addr = $4
                sub(/.*:/, "", addr)
                if (addr == p) { found = 1; exit }
            }
            END { exit !found }'
    else
        return 1
    fi
}

_snell_ask() {
    local prompt="$1" def="$2" varname="$3" validator="${4:-}"
    if [[ "${SB_NONINTERACTIVE:-0}" == "1" ]]; then
        printf -v "$varname" '%s' "$def"
        return 0
    fi
    local i=0 ans=""
    while true; do
        if ! _fw_tty_read ans "${prompt} [${def}]: "; then
            ans=""
        fi
        [[ -z "$ans" ]] && ans="$def"
        if [[ -z "$validator" ]] || "$validator" "$ans"; then
            printf -v "$varname" '%s' "$ans"
            return 0
        fi
        i=$((i + 1))
        log_warn "输入无效，请重试"
        if (( i >= 5 )); then
            log_err "输入错误次数过多"
            return 1
        fi
    done
}

_snell_detect_ip() {
    SNELL_PUB_V4=""
    SNELL_PUB_V6=""
    SNELL_SERVER_ADDR=""
    local cand="" url=""
    if [[ -n "${SB_HOST:-}" ]]; then
        SNELL_SERVER_ADDR="$(_snell_strip_ctrl "$SB_HOST")"
        SNELL_SERVER_ADDR="$(printf '%s' "$SNELL_SERVER_ADDR" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    fi
    for url in https://api.ipify.org https://ipv4.icanhazip.com https://ifconfig.me; do
        cand="$(_snell_get_text "$url" | tr -d ' \t\r\n' || true)"
        if _snell_valid_ipv4 "$cand"; then
            SNELL_PUB_V4="$cand"
            break
        fi
    done
    if [[ "${SNELL_NETMODE:-dual}" != "ipv4-only" ]]; then
        for url in https://api64.ipify.org https://ipv6.icanhazip.com; do
            cand="$(_snell_get_text "$url" | tr -d ' \t\r\n' || true)"
            if _snell_valid_ipv6 "$cand"; then
                SNELL_PUB_V6="$cand"
                break
            fi
        done
    fi
    if [[ -z "$SNELL_SERVER_ADDR" ]]; then
        if [[ -n "$SNELL_PUB_V4" ]]; then
            SNELL_SERVER_ADDR="$SNELL_PUB_V4"
        elif [[ -n "$SNELL_PUB_V6" ]]; then
            SNELL_SERVER_ADDR="$SNELL_PUB_V6"
        else
            SNELL_SERVER_ADDR="<服务器IP>"
        fi
    fi
}

_snell_load_conf() {
    [[ -s "$SNELL_CONF" ]] || return 1
    SNELL_PORT="$(sed -n 's/^listen = [^,]*:\([0-9]*\).*/\1/p' "$SNELL_CONF" | head -n1)"
    SNELL_PSK="$(sed -n 's/^psk = //p' "$SNELL_CONF" | head -n1)"
    SNELL_MODE="$(sed -n 's/^mode = //p' "$SNELL_CONF" | head -n1)"
    _snell_valid_mode "$SNELL_MODE" || SNELL_MODE="default"
    local pref=""
    pref="$(sed -n 's/^dns-ip-preference = //p' "$SNELL_CONF" | head -n1)"
    case "$pref" in
        prefer-ipv4|ipv4-only) SNELL_NETMODE="$pref" ;;
        *)                     SNELL_NETMODE="dual" ;;
    esac
    return 0
}

# 安全解析 /etc/snell/.node，不直接 source 执行文件内容（与原 snell.sh 100% 兼容）
_snell_load_node() {
    SNELL_NAME=""
    local nmode="" nport="" line="" val=""
    if [[ -s "$SNELL_NODE" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line//$'\r'/}"
            case "$line" in
                NAME=\'*\')
                    val="${line#NAME=\'}"
                    val="${val%\'}"
                    SNELL_NAME="$(printf '%s' "$val" | sed "s/'\\\\''/'/g")"
                    ;;
                NETMODE=\'*\')
                    val="${line#NETMODE=\'}"
                    nmode="${val%\'}"
                    ;;
                PORT=\'*\')
                    val="${line#PORT=\'}"
                    nport="${val%\'}"
                    ;;
            esac
        done < "$SNELL_NODE"
    fi
    case "$nmode" in
        dual|prefer-ipv4|ipv4-only) SNELL_NETMODE="$nmode" ;;
    esac
    [[ -z "$SNELL_PORT" && -n "$nport" ]] && SNELL_PORT="$nport"
    [[ -z "$SNELL_NAME" ]] && SNELL_NAME="Snell-$(hostname 2>/dev/null || echo node)"
    [[ -s "$SNELL_NODE" ]]
}

_snell_load_state() {
    _snell_load_conf || return 1
    _snell_load_node || true
    return 0
}

_snell_netmode_label() {
    case "${1:-dual}" in
        prefer-ipv4) printf 'IPv4 优先（双栈监听，出口优先 IPv4）' ;;
        ipv4-only)   printf '仅 IPv4（关闭 IPv6 监听与出口）' ;;
        *)           printf '双栈自动（默认）' ;;
    esac
}

_snell_netmode_listen() {
    local m="$1" p="$2"
    if [[ "$m" == "ipv4-only" ]]; then
        printf '0.0.0.0:%s' "$p"
    elif [[ -r /proc/net/if_inet6 ]] && grep -q . /proc/net/if_inet6 2>/dev/null; then
        printf '0.0.0.0:%s,[::]:%s' "$p" "$p"
    else
        printf '0.0.0.0:%s' "$p"
    fi
}

_snell_netmode_pref() {
    case "${1:-dual}" in
        prefer-ipv4) printf 'prefer-ipv4' ;;
        ipv4-only)   printf 'ipv4-only' ;;
        *)           printf 'default' ;;
    esac
}

_snell_write_conf() {
    local l="" p="" safe_name=""
    l="$(_snell_netmode_listen "$SNELL_NETMODE" "$SNELL_PORT")"
    p="$(_snell_netmode_pref "$SNELL_NETMODE")"
    safe_name="$(printf '%s' "$SNELL_NAME" | tr -d '\r\n' | sed "s/'/'\\\\''/g")"
    mkdir -p "$SNELL_DIR"
    chmod 700 "$SNELL_DIR"
    cat > "$SNELL_CONF" <<EOF
[snell-server]
listen = ${l}
psk = ${SNELL_PSK}
mode = ${SNELL_MODE}
dns-ip-preference = ${p}
EOF
    chmod 600 "$SNELL_CONF"
    {
        printf "NAME='%s'\n" "$safe_name"
        printf "NETMODE='%s'\n" "$SNELL_NETMODE"
        printf "PORT='%s'\n" "$SNELL_PORT"
    } > "$SNELL_NODE"
    chmod 600 "$SNELL_NODE"
}

_snell_write_service() {
    if [[ "$SNELL_INIT" == "openrc" ]]; then
        [[ -f "$SNELL_LOG" ]] || { touch "$SNELL_LOG" && chmod 600 "$SNELL_LOG"; }
        cat > /etc/init.d/snell <<EOF
#!/sbin/openrc-run
description="snell v6"
command="${SNELL_BIN}"
command_args="-c ${SNELL_CONF}"
command_background="yes"
pidfile="/run/snell.pid"
output_log="${SNELL_LOG}"
error_log="${SNELL_LOG}"
rc_ulimit="-n 65535"
depend() { need net; }
EOF
        chmod +x /etc/init.d/snell
        rc-update add snell default >/dev/null 2>&1 || true
    else
        cat > /etc/systemd/system/snell.service <<EOF
[Unit]
Description=snell v6
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=${SNELL_BIN} -c ${SNELL_CONF}
Restart=always
RestartSec=5
LimitNOFILE=65535
NoNewPrivileges=yes
PrivateTmp=yes
ProtectHome=yes
UMask=0077

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable snell >/dev/null 2>&1 || true
    fi
}

_snell_svc() {
    [[ -n "$SNELL_INIT" ]] || _snell_detect_init || return 1
    if [[ "$SNELL_INIT" == "openrc" ]]; then
        rc-service snell "$1" >/dev/null 2>&1
    else
        systemctl "$1" snell >/dev/null 2>&1
    fi
}

_snell_running() {
    [[ -n "$SNELL_INIT" ]] || _snell_detect_init || return 1
    if [[ "$SNELL_INIT" == "openrc" ]]; then
        rc-service snell status >/dev/null 2>&1
    else
        systemctl is-active --quiet snell 2>/dev/null
    fi
}

# ---------- 系统级 IPv4 优先（100% 兼容 snell.sh 标记与恢复机制） ----------
_snell_libc_is_musl() {
    [[ -f /etc/alpine-release ]] && return 0
    has_cmd ldd && ldd --version 2>&1 | grep -qi musl && return 0
    return 1
}

_snell_ipv6_is_off() {
    [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] || return 1
    [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null)" == "1" ]]
}

_snell_gai_rule_active() {
    [[ -f "$SNELL_GAI_CONF" ]] || return 1
    grep -Eq '^[[:space:]]*precedence[[:space:]]+::ffff:0:0/96[[:space:]]+100[[:space:]]*$' "$SNELL_GAI_CONF" 2>/dev/null
}

_snell_write_v6_mark() {
    printf 'prev_netmode=%s\nsysctl=%s\n' "$1" "$2" > "$SNELL_V6_MARK"
}

_snell_force_ipv4only() {
    _snell_load_state || return 0
    SNELL_NETMODE="ipv4-only"
    _snell_write_conf
    _snell_svc restart || true
}

_snell_v6_off_apply() {
    mkdir -p "$SNELL_DIR" || return 1
    local prev="" ok=1 k=""
    if [[ -e "$SNELL_V6_MARK" ]]; then
        prev="$(sed -n 's/^prev_netmode=//p' "$SNELL_V6_MARK" 2>/dev/null | head -n1)"
    fi
    if [[ -z "$prev" ]]; then
        if [[ -s "$SNELL_NODE" ]]; then
            _snell_load_node || true
            prev="${SNELL_NETMODE:-dual}"
        else
            prev="dual"
        fi
    fi
    # 联动：Snell 先切仅 IPv4，保证即使系统 IPv6 关不掉，节点也走 IPv4
    _snell_force_ipv4only
    for k in net.ipv6.conf.all.disable_ipv6 net.ipv6.conf.default.disable_ipv6; do
        sysctl -w "${k}=1" >/dev/null 2>&1 || ok=0
    done
    _snell_write_v6_mark "$prev" "$ok"
    if (( ok == 1 )); then
        mkdir -p "${SNELL_V6_SYSCTL_FILE%/*}" || true
        cat > "$SNELL_V6_SYSCTL_FILE" <<EOF
# Managed by snell.sh / mybox - musl ignores gai.conf; IPv4 preference via disabling IPv6
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
EOF
        log_ok "已通过 sysctl 关闭系统 IPv6（$(_snell_ipv6_is_off && echo 已生效 || echo 待重启生效)）"
        log_info "持久化配置：${SNELL_V6_SYSCTL_FILE}"
    else
        log_warn "sysctl 写入失败：LXC 容器通常将 /proc/sys 挂为只读，无法在容器内关闭系统 IPv6。"
        log_info "Snell 已切为仅 IPv4，节点连接不受影响。"
        log_info "curl ip.sb 仍返回 IPv6 由宿主网络栈决定，容器内有解需在宿主机关闭 IPv6。"
    fi
    return 0
}

_snell_v6_off_restore() {
    if [[ ! -e "$SNELL_V6_MARK" ]]; then
        log_info "系统 IPv6 设置未由本脚本修改。"
        return 0
    fi
    local prev="" sc="" k=""
    prev="$(sed -n 's/^prev_netmode=//p' "$SNELL_V6_MARK" 2>/dev/null | head -n1)"
    sc="$(sed -n 's/^sysctl=//p' "$SNELL_V6_MARK" 2>/dev/null | tail -n1)"
    case "$prev" in dual|prefer-ipv4|ipv4-only) ;; *) prev="dual" ;; esac
    if [[ "$sc" == "1" ]]; then
        rm -f "$SNELL_V6_SYSCTL_FILE"
        for k in net.ipv6.conf.all.disable_ipv6 net.ipv6.conf.default.disable_ipv6; do
            sysctl -w "${k}=0" >/dev/null 2>&1 || true
        done
        log_ok "已恢复系统 IPv6。"
    fi
    if _snell_load_state; then
        SNELL_NETMODE="$prev"
        _snell_write_conf
        _snell_svc restart || true
        log_ok "已恢复 Snell 网络模式：$(_snell_netmode_label "$SNELL_NETMODE")"
    fi
    rm -f "$SNELL_V6_MARK"
}

_snell_gai_apply() {
    if _snell_libc_is_musl; then
        _snell_v6_off_apply
        return $?
    fi
    mkdir -p "$SNELL_DIR" || return 1
    if [[ ! -e "$SNELL_GAI_MARK" ]]; then
        if [[ -f "$SNELL_GAI_CONF" ]]; then
            cp -p "$SNELL_GAI_CONF" "$SNELL_GAI_BAK" || return 1
            printf 'existed\n' > "$SNELL_GAI_MARK"
        else
            rm -f "$SNELL_GAI_BAK"
            printf 'created\n' > "$SNELL_GAI_MARK"
        fi
    fi
    if grep -Eq '^[[:space:]]*#[[:space:]]*precedence[[:space:]]+::ffff:0:0/96' "$SNELL_GAI_CONF" 2>/dev/null; then
        sed -i -E 's/^[[:space:]]*#[[:space:]]*(precedence[[:space:]]+::ffff:0:0\/96)/\1/' "$SNELL_GAI_CONF"
    elif ! _snell_gai_rule_active; then
        printf '\n# snell.sh: prefer IPv4 over IPv6\nprecedence ::ffff:0:0/96  100\n' >> "$SNELL_GAI_CONF"
    fi
    if _snell_gai_rule_active; then
        log_ok "系统级 IPv4 优先已启用（${SNELL_GAI_CONF}）"
        return 0
    else
        log_warn "写入后校验失败，请手动检查 ${SNELL_GAI_CONF}"
        return 1
    fi
}

_snell_gai_restore() {
    if _snell_libc_is_musl; then
        _snell_v6_off_restore
        return $?
    fi
    if [[ ! -e "$SNELL_GAI_MARK" ]]; then
        log_info "系统 IPv4 优先未由本脚本启用。"
        return 0
    fi
    if grep -q '^existed$' "$SNELL_GAI_MARK" 2>/dev/null && [[ -f "$SNELL_GAI_BAK" ]]; then
        cp -p "$SNELL_GAI_BAK" "$SNELL_GAI_CONF" || return 1
        log_ok "已恢复原始 ${SNELL_GAI_CONF}"
    else
        rm -f "$SNELL_GAI_CONF"
        log_ok "已移除 IPv4 优先规则（删除本脚本创建的 ${SNELL_GAI_CONF}）"
    fi
    rm -f "$SNELL_GAI_MARK" "$SNELL_GAI_BAK"
}

_snell_gai_status_text() {
    if _snell_libc_is_musl; then
        if _snell_ipv6_is_off; then
            printf '已启用（sysctl 关闭 IPv6）'
        elif [[ -e "$SNELL_V6_MARK" ]]; then
            printf 'Snell 已切仅 IPv4；系统 IPv6 关不掉（容器只读）'
        else
            printf '未启用（musl 无 gai.conf，可 sysctl 关闭 IPv6）'
        fi
    elif _snell_gai_rule_active; then
        printf '已启用（gai.conf IPv4 优先）'
    else
        printf '未启用（系统默认）'
    fi
}

# ---------- 旧版 snell.sh 检测与无缝迁移 ----------
_snell_file_is_legacy() {
    local f="$1"
    [[ -f "$f" && ! -L "$f" ]] || return 1
    grep -Eq 'snell-lite|a1195992737/snell-v6|snell-server\.conf' "$f" 2>/dev/null
}

_snell_is_legacy_cmd() {
    local inst_real=""
    inst_real="$(readlink -f "$INSTALL_BIN" 2>/dev/null || echo "$INSTALL_BIN")"
    local f
    for f in "$SNELL_SHORTCUT_BIN" "$SNELL_ALT_BIN"; do
        if _snell_file_is_legacy "$f"; then
            return 0
        fi
        if [[ -L "$f" ]]; then
            local target=""
            target="$(readlink -f "$f" 2>/dev/null || true)"
            if [[ -n "$target" && "$target" != "$inst_real" ]] && _snell_file_is_legacy "$target"; then
                return 0
            fi
        fi
    done
    return 1
}

# 同步 snell 快捷命令并无缝迁移旧版独立 snell.sh（绝不中断运行中的 snell 服务）
_sync_snell_shortcuts() {
    [[ -x "$INSTALL_BIN" ]] || return 0
    local migrated=0 backed_up=0 inst_real=""
    inst_real="$(readlink -f "$INSTALL_BIN" 2>/dev/null || echo "$INSTALL_BIN")"

    # 1. 处理 /usr/local/bin/snell（及非 root 自定义前缀下的 snell）
    if _snell_file_is_legacy "$SNELL_SHORTCUT_BIN"; then
        if is_root; then
            cp -p "$SNELL_SHORTCUT_BIN" "$SNELL_LEGACY_BAK" 2>/dev/null && backed_up=1 || true
        fi
        ln -sf "$INSTALL_BIN" "$SNELL_SHORTCUT_BIN" 2>/dev/null && migrated=1
    elif [[ ! -e "$SNELL_SHORTCUT_BIN" && ! -L "$SNELL_SHORTCUT_BIN" ]]; then
        ln -sf "$INSTALL_BIN" "$SNELL_SHORTCUT_BIN" 2>/dev/null || true
    elif [[ -L "$SNELL_SHORTCUT_BIN" ]]; then
        local sn_target="" sn_real=""
        sn_target="$(readlink "$SNELL_SHORTCUT_BIN" 2>/dev/null || true)"
        sn_real="$(readlink -f "$SNELL_SHORTCUT_BIN" 2>/dev/null || true)"
        if [[ "$sn_real" != "$inst_real" ]] && \
           { [[ "$sn_target" == *snell* || "$sn_target" == *mybox* || ! -e "$SNELL_SHORTCUT_BIN" ]] || _snell_file_is_legacy "$sn_real"; }; then
            ln -sf "$INSTALL_BIN" "$SNELL_SHORTCUT_BIN" 2>/dev/null && migrated=1
        fi
    fi

    # 2. 若旧版 snell.sh 同时安装了 /usr/bin/snell 副本，也同步切换为软链
    if [[ "$SNELL_ALT_BIN" != "$SNELL_SHORTCUT_BIN" ]]; then
        if _snell_file_is_legacy "$SNELL_ALT_BIN"; then
            if is_root && (( ! backed_up )) && [[ ! -f "$SNELL_LEGACY_BAK" ]]; then
                cp -p "$SNELL_ALT_BIN" "$SNELL_LEGACY_BAK" 2>/dev/null || true
            fi
            ln -sf "$INSTALL_BIN" "$SNELL_ALT_BIN" 2>/dev/null && migrated=1
        elif [[ -L "$SNELL_ALT_BIN" ]]; then
            local alt_real=""
            alt_real="$(readlink -f "$SNELL_ALT_BIN" 2>/dev/null || true)"
            if [[ "$alt_real" != "$inst_real" ]] && { [[ ! -e "$SNELL_ALT_BIN" ]] || _snell_file_is_legacy "$alt_real"; }; then
                ln -sf "$INSTALL_BIN" "$SNELL_ALT_BIN" 2>/dev/null && migrated=1
            fi
        fi
    fi

    if (( migrated )); then
        log_ok "已自动将旧版 snell.sh 无缝迁移至 ${TOOL_NAME} (${INSTALL_BIN})！"
        if [[ -s "$SNELL_CONF" ]]; then
            log_info "原有节点配置 (${SNELL_CONF} / ${SNELL_NODE}) 与运行中的 snell 服务均已完整保留。"
        fi
    fi
}

snell_migrate_legacy() {
    if ! is_root; then
        log_err "迁移快捷命令需要 root 权限运行。"
        return 1
    fi
    print_section "无缝迁移旧版 snell.sh 到 mybox"
    if [[ ! -x "$INSTALL_BIN" ]]; then
        install_shortcut || return 1
    fi
    local had_legacy=0
    _snell_is_legacy_cmd && had_legacy=1
    _sync_snell_shortcuts

    # 确保 snell 指向 mb（不覆盖非本脚本的第三方二进制）
    if [[ ! -e "$SNELL_SHORTCUT_BIN" || -L "$SNELL_SHORTCUT_BIN" ]] || _snell_file_is_legacy "$SNELL_SHORTCUT_BIN"; then
        ln -sf "$INSTALL_BIN" "$SNELL_SHORTCUT_BIN"
    fi

    if (( had_legacy )); then
        log_ok "迁移完成！原脚本已备份至 ${SNELL_LEGACY_BAK}。"
    else
        log_ok "快捷命令已就绪: snell -> ${INSTALL_BIN}"
    fi

    if _snell_load_state; then
        local st="未运行"
        _snell_running && st="${C_GREEN}运行中（全程未中断）${C_RESET}"
        print_kv "服务状态:" "$st"
        print_kv "节点名称:" "$SNELL_NAME"
        print_kv "监听端口:" "TCP ${SNELL_PORT}"
        print_kv "协议模式:" "$SNELL_MODE"
    else
        log_info "当前尚未安装 Snell v6 节点，可运行 snell install 或在面板中安装。"
    fi
}

# ---------- 客户端配置输出与业务操作 ----------
_snell_print_clients() {
    local c_name="$1" c_ip="$2" c_port="$3" c_psk="$4" c_mode="$5"
    local uri_ip="" y_name="" y_psk="" j_name="" j_ip="" j_psk="" u_name="" surge_extra=""
    local sb_json="" v2_json="" v2_b64=""

    uri_ip="$(_snell_ip_for_uri "$c_ip")"
    y_name="$(_snell_yaml_quote "$c_name")"
    y_psk="$(_snell_yaml_quote "$c_psk")"
    j_name="$(_snell_json_escape "$c_name")"
    j_ip="$(_snell_json_escape "$c_ip")"
    j_psk="$(_snell_json_escape "$c_psk")"
    u_name="$(_snell_url_encode "$c_name")"
    [[ "$c_mode" != "default" ]] && surge_extra=", mode=${c_mode}"

    printf '  %bSurge（需支持 Snell v6）%b\n' "$C_BOLD" "$C_RESET"
    printf '  %s = snell, %s, %s, psk=%s, version=6%s\n' "$c_name" "$c_ip" "$c_port" "$c_psk" "$surge_extra"

    printf '\n  %bClash / Mihomo%b\n' "$C_BOLD" "$C_RESET"
    printf '  - {name: "%s", type: snell, server: %s, port: %s, psk: "%s", version: 6, mode: %s, udp: true, reuse: true}\n' \
        "$y_name" "$c_ip" "$c_port" "$y_psk" "$c_mode"

    printf '\n  %bThrone%b\n' "$C_BOLD" "$C_RESET"
    printf '  snell://%s@%s:%s?version=6&mode=%s&reuse=1#%s\n' \
        "$c_psk" "$uri_ip" "$c_port" "$c_mode" "$u_name"

    sb_json="$(printf '{"type":"snell","tag":"%s","server":"%s","server_port":%s,"version":6,"psk":"%s","mode":"%s","reuse":true}' \
        "$j_name" "$j_ip" "$c_port" "$j_psk" "$c_mode")"
    v2_json="$(printf '{"ConfigType":13,"CoreType":24,"ConfigVersion":4,"Remarks":"%s","CustomOutboundObj":%s}' \
        "$j_name" "$sb_json")"

    printf '\n  %bV2rayN%b\n' "$C_BOLD" "$C_RESET"
    if v2_b64="$(printf '%s' "$v2_json" | _snell_b64_urlsafe)"; then
        printf '  v2rayn://snell/%s\n' "$v2_b64"
    else
        log_warn "未找到 base64 命令，跳过 V2rayN 链接生成"
    fi

    printf '\n  %bsing-box（outbound JSON）%b\n' "$C_BOLD" "$C_RESET"
    printf '  %s\n' "$sb_json"
}

snell_show_info() {
    if ! _snell_load_state; then
        log_warn "尚未安装 Snell v6（未找到 ${SNELL_CONF}）。"
        return 0
    fi
    _snell_detect_ip
    local st="未运行"
    _snell_running && st="${C_GREEN}运行中${C_RESET}" || st="${C_RED}未运行${C_RESET}"

    print_line "=" 60
    printf '  %bSnell v6 节点概览%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    print_line "-" 60
    printf '  服务状态 : %b\n' "$st"
    printf '  节点名称 : %s\n' "$SNELL_NAME"
    printf '  监听端口 : %s\n' "$SNELL_PORT"
    printf '  PSK      : %s\n' "$SNELL_PSK"
    printf '  协议模式 : %s\n' "$SNELL_MODE"
    [[ -n "$SNELL_PUB_V4" ]] && printf '  公网 IPv4: %s\n' "$SNELL_PUB_V4"
    [[ -n "$SNELL_PUB_V6" ]] && printf '  公网 IPv6: %s\n' "$SNELL_PUB_V6"
    [[ -n "${SB_HOST:-}" ]] && printf '  指定地址 : %s\n' "$SNELL_SERVER_ADDR"
    print_line "-" 60
    _snell_print_clients "$SNELL_NAME" "$SNELL_SERVER_ADDR" "$SNELL_PORT" "$SNELL_PSK" "$SNELL_MODE"
    print_line "=" 60
    log_info "请确认系统防火墙与云厂商安全组已放行 TCP ${SNELL_PORT}"
    if _fw_nft_active; then
        log_info "检测到隐身防火墙已启用，如需对白名单 IP/ASN 放行端口 ${SNELL_PORT}，可前往 mb fw 配置。"
    fi
}

snell_show_system_ipv4() {
    print_line "=" 60
    printf '  %b系统级 IPv4 优先%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    print_line "-" 60
    printf '  当前状态 : %s\n' "$(_snell_gai_status_text)"
    if _snell_libc_is_musl; then
        printf '  sysctl   : %s\n' "$SNELL_V6_SYSCTL_FILE"
    else
        printf '  配置文件 : %s\n' "$SNELL_GAI_CONF"
    fi
    print_line "-" 60
    if _snell_libc_is_musl; then
        log_info "musl 不读 gai.conf；启用时会把 Snell 切为仅 IPv4，并尝试 sysctl 关闭系统 IPv6。"
        if ! _snell_ipv6_is_off; then
            log_warn "若处于 LXC 容器，/proc/sys 多为只读，系统 IPv6 可能关不掉。"
            log_info "此时 Snell 已仅 IPv4，节点不受影响；curl ip.sb 返回 IPv6 需在宿主机关闭 IPv6。"
        fi
    elif _snell_gai_rule_active; then
        log_info "已生效：系统会优先用 IPv4 连接同时具备 A/AAAA 记录的域名。"
        log_info "验证：curl ip.sb 应返回 IPv4；curl -6 ip.sb 可强制 IPv6 作对照。"
    else
        log_info "当前使用系统默认地址选择（多数 glibc 系统 IPv6 优先）。"
    fi
}

_snell_input_params() {
    local def_port="${SB_PORT:-}" def_psk="${SB_PSK:-}" def_mode="${SB_MODE:-default}" def_name="${SB_NAME:-}"
    _snell_valid_port "$def_port" || def_port=$(( $(od -An -tu2 -N2 /dev/urandom | tr -d ' \n') % 40000 + 20000 ))
    _snell_valid_psk "$def_psk" || def_psk="$(_snell_rand_hex 16)"
    _snell_valid_mode "$def_mode" || def_mode="default"
    case "${SB_NETMODE:-}" in
        dual|prefer-ipv4|ipv4-only) SNELL_NETMODE="$SB_NETMODE" ;;
        *)                          SNELL_NETMODE="dual" ;;
    esac
    [[ -z "$def_name" ]] && def_name="Snell-$(hostname 2>/dev/null || echo node)"

    _snell_ask "Snell 监听端口" "$def_port" SNELL_PORT _snell_valid_port || return 1
    _snell_ask "Snell PSK(16位以上字母数字)" "$def_psk" SNELL_PSK _snell_valid_psk || return 1
    _snell_ask "节点名称" "$def_name" SNELL_NAME "" || return 1
    SNELL_MODE="$def_mode"
    if _snell_find_port_owner "$SNELL_PORT"; then
        log_warn "端口 ${SNELL_PORT} 正被 ${SNELL_CONFLICT_SVC:-$SNELL_CONFLICT_PROC} (PID ${SNELL_CONFLICT_PID}) 占用！"
        if [[ "${SB_NONINTERACTIVE:-0}" != "1" ]]; then
            _snell_release_port_conflict "$SNELL_PORT" || true
        fi
    fi
    return 0
}

_snell_find_port_owner() {
    local tp="$1" line="" pid="" proc="" svc="" cmd=""
    SNELL_CONFLICT_PID=""
    SNELL_CONFLICT_PROC=""
    SNELL_CONFLICT_SVC=""
    SNELL_CONFLICT_CMD=""

    if has_cmd ss; then
        line="$(ss -lntp 2>/dev/null | awk -v p="$tp" '
            NR > 1 && NF >= 4 {
                addr = $4
                sub(/.*:/, "", addr)
                if (addr == p) { print $0; exit }
            }')"
        if [[ -n "$line" ]]; then
            pid="$(printf '%s' "$line" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' | head -n1)"
            proc="$(printf '%s' "$line" | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -n1)"
        fi
    elif has_cmd netstat; then
        line="$(netstat -lntp 2>/dev/null | awk -v p="$tp" '
            NR > 2 && NF >= 7 {
                addr = $4
                sub(/.*:/, "", addr)
                if (addr == p) { print $7; exit }
            }')"
        if [[ "$line" == */* ]]; then
            pid="${line%%/*}"
            proc="${line#*/}"
        fi
    fi

    [[ -n "$pid" ]] || return 1
    if [[ -z "$proc" && -r "/proc/${pid}/comm" ]]; then
        proc="$(tr -d '\r\n' < "/proc/${pid}/comm" 2>/dev/null || true)"
    fi
    if [[ -r "/proc/${pid}/cmdline" ]]; then
        cmd="$(tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null | sed 's/[[:space:]]*$//' || true)"
    fi
    # 忽略 snell-server 自身（兼容 Alpine gcompat 下进程名为 ld-linux-x86-6 的场景）
    if [[ "$proc" == "snell-server" || "$cmd" == *snell-server* ]]; then
        return 1
    fi

    if has_cmd systemctl; then
        if [[ -r "/proc/${pid}/cgroup" ]]; then
            svc="$(sed -n 's|.*/\([^/]*\.service\)$|\1|p' "/proc/${pid}/cgroup" 2>/dev/null | head -n1)"
        fi
        if [[ -z "$svc" ]]; then
            svc="$(systemctl status "$pid" --no-pager 2>/dev/null | awk 'NR==1 && /\.service$/{print $2; exit}')"
        fi
    elif [[ -f /etc/alpine-release ]]; then
        local pf="" pval="" sname=""
        for pf in /run/*.pid /var/run/*.pid; do
            [[ -r "$pf" ]] || continue
            pval="$(tr -d ' \t\r\n' < "$pf" 2>/dev/null || true)"
            if [[ "$pval" == "$pid" ]]; then
                sname="${pf##*/}"
                sname="${sname%.pid}"
                if [[ -x "/etc/init.d/${sname}" ]]; then
                    svc="$sname"
                    break
                fi
            fi
        done
    fi
    [[ "$svc" == "snell" || "$svc" == "snell.service" ]] && return 1

    SNELL_CONFLICT_PID="$pid"
    SNELL_CONFLICT_PROC="${proc:-unknown}"
    SNELL_CONFLICT_SVC="$svc"
    SNELL_CONFLICT_CMD="$cmd"
    return 0
}

_snell_release_port_conflict() {
    local tp="$1" c="" target_label="" i=0
    _snell_find_port_owner "$tp" || return 0

    case "${SNELL_CONFLICT_PROC}:${SNELL_CONFLICT_SVC}" in
        sshd:*|sshd.pam:*|sshd-session*:*|*:ssh.service|*:sshd.service|*:sshd|*:dropbear.service|*:dropbear)
            log_err "安全保护：端口 ${tp} 正被 SSH 服务 (${SNELL_CONFLICT_SVC:-$SNELL_CONFLICT_PROC}) 占用，禁止停用！请为 Snell 更换其他端口。"
            return 1
            ;;
    esac

    target_label="${SNELL_CONFLICT_SVC:-${SNELL_CONFLICT_PROC} (PID ${SNELL_CONFLICT_PID})}"
    print_kv "冲突端口:" "TCP ${tp}"
    [[ -n "$SNELL_CONFLICT_SVC" ]] && print_kv "占用服务:" "$SNELL_CONFLICT_SVC"
    print_kv "占用进程:" "${SNELL_CONFLICT_PROC} (PID ${SNELL_CONFLICT_PID})"
    [[ -n "$SNELL_CONFLICT_CMD" ]] && print_kv "进程命令:" "$SNELL_CONFLICT_CMD"

    if [[ "${SB_NONINTERACTIVE:-0}" != "1" ]]; then
        if [[ -n "$SNELL_CONFLICT_SVC" ]]; then
            _fw_tty_read c "确认停用并禁用开机自启 ${SNELL_CONFLICT_SVC} 以释放端口 ${tp}？[y/N]: " || c=""
        else
            _fw_tty_read c "确认结束进程 ${SNELL_CONFLICT_PROC} (PID ${SNELL_CONFLICT_PID}) 以释放端口 ${tp}？[y/N]: " || c=""
        fi
        case "$c" in
            y|Y|yes|YES) ;;
            *) log_info "已取消停用 ${target_label}。"; return 1 ;;
        esac
    fi

    if [[ -n "$SNELL_CONFLICT_SVC" ]]; then
        if has_cmd systemctl; then
            systemctl disable --now "$SNELL_CONFLICT_SVC" >/dev/null 2>&1 || systemctl stop "$SNELL_CONFLICT_SVC" >/dev/null 2>&1 || true
        elif [[ -f /etc/alpine-release ]]; then
            rc-service "$SNELL_CONFLICT_SVC" stop >/dev/null 2>&1 || true
            rc-update del "$SNELL_CONFLICT_SVC" default >/dev/null 2>&1 || true
        fi
    else
        kill "$SNELL_CONFLICT_PID" 2>/dev/null || true
        sleep 1
        if kill -0 "$SNELL_CONFLICT_PID" 2>/dev/null; then
            kill -9 "$SNELL_CONFLICT_PID" 2>/dev/null || true
        fi
    fi

    for i in 1 2 3 4 5 6; do
        _snell_find_port_owner "$tp" || break
        sleep 0.5
    done
    if _snell_find_port_owner "$tp"; then
        log_err "未能释放端口 TCP ${tp}（仍被 ${SNELL_CONFLICT_SVC:-$SNELL_CONFLICT_PROC} PID ${SNELL_CONFLICT_PID} 占用）。"
        return 1
    fi
    log_ok "已停用 ${target_label} 并释放端口 TCP ${tp}！"
    return 0
}

snell_takeover_port() {
    _snell_env_check || return 1
    local tp="${1:-}"
    if [[ -z "$tp" ]]; then
        if ! _snell_load_state; then
            log_err "尚未安装 Snell v6（未找到 ${SNELL_CONF}）。"
            return 1
        fi
        tp="$SNELL_PORT"
    elif ! _snell_valid_port "$tp"; then
        log_err "无效端口号: ${tp}"
        return 1
    fi

    print_section "释放冲突端口并重启 Snell"
    if _snell_find_port_owner "$tp"; then
        _snell_release_port_conflict "$tp" || return 1
    else
        log_info "端口 TCP ${tp} 当前未被其他服务占用。"
    fi

    if [[ -s "$SNELL_CONF" ]]; then
        _snell_svc restart || true
        sleep 2
        if _snell_running; then
            log_ok "Snell 服务已启动并接管 TCP ${tp}！"
            snell_show_info
            return 0
        else
            if [[ "$SNELL_INIT" == "openrc" ]]; then
                tail -n 15 "$SNELL_LOG" 2>/dev/null || true
            else
                journalctl -u snell -n 15 --no-pager 2>/dev/null || true
            fi
            log_err "Snell 启动失败，请运行 snell log 查看日志。"
            return 1
        fi
    fi
    return 0
}

snell_install() {
    _snell_env_check || return 1
    _snell_ensure_deps || return 1
    _snell_input_params || return 1
    mkdir -p "$SNELL_DIR" && chmod 700 "$SNELL_DIR"
    _snell_fetch_core_to "${SB_VER:-$SNELL_VER_DEF}" "$SNELL_BIN" || return 1
    _snell_write_conf
    _snell_write_service
    _snell_svc stop || true
    sleep 1
    _snell_svc start || true
    sleep 2
    if ! _snell_running; then
        if [[ "$SNELL_INIT" == "openrc" ]]; then
            tail -n 20 "$SNELL_LOG" 2>/dev/null || true
        else
            journalctl -u snell -n 20 --no-pager 2>/dev/null || true
        fi
        log_err "Snell 启动失败；可运行 ${SNELL_BIN} --help 核对 v6 配置项。"
        return 1
    fi
    _sync_snell_shortcuts
    log_ok "Snell v6 安装完成！"
    snell_show_info
}

snell_change_port() {
    _snell_env_check || return 1
    if ! _snell_load_state; then
        log_err "尚未安装 Snell v6。"
        return 1
    fi
    local oldp="$SNELL_PORT" def_p="$SNELL_PORT" def_psk="$SNELL_PSK" def_name="$SNELL_NAME" def_mode="$SNELL_MODE"
    if [[ "${SB_NONINTERACTIVE:-0}" == "1" ]]; then
        _snell_valid_port "${SB_PORT:-}" && def_p="$SB_PORT"
        _snell_valid_psk "${SB_PSK:-}" && def_psk="$SB_PSK"
        [[ -n "${SB_NAME:-}" ]] && def_name="$SB_NAME"
        _snell_valid_mode "${SB_MODE:-}" && def_mode="$SB_MODE"
    fi
    _snell_ask "Snell 监听端口" "$def_p" SNELL_PORT _snell_valid_port || return 1
    _snell_ask "Snell PSK(16位以上字母数字)" "$def_psk" SNELL_PSK _snell_valid_psk || return 1
    _snell_ask "节点名称" "$def_name" SNELL_NAME "" || return 1
    _snell_ask "协议模式 (default/unshaped/unsafe-raw)" "$def_mode" SNELL_MODE _snell_valid_mode || return 1

    if [[ "$SNELL_PORT" != "$oldp" ]] && _snell_find_port_owner "$SNELL_PORT"; then
        log_warn "端口 ${SNELL_PORT} 正被 ${SNELL_CONFLICT_SVC:-$SNELL_CONFLICT_PROC} (PID ${SNELL_CONFLICT_PID}) 占用！"
        if [[ "${SB_NONINTERACTIVE:-0}" != "1" ]]; then
            _snell_release_port_conflict "$SNELL_PORT" || true
        fi
    fi
    _snell_write_conf
    _snell_svc restart || true
    sleep 2
    if _snell_running; then
        log_ok "已应用新配置"
        snell_show_info
    else
        log_err "重启失败，请运行 snell log 查看日志。"
        return 1
    fi
}

snell_network() {
    _snell_env_check || return 1
    if ! _snell_load_state; then
        log_warn "尚未安装 Snell v6。"
        return 0
    fi
    local new_mode="${1:-}" c=""
    if [[ -n "$new_mode" ]]; then
        case "$new_mode" in
            1|dual)        new_mode="dual" ;;
            2|prefer-ipv4) new_mode="prefer-ipv4" ;;
            3|ipv4-only)   new_mode="ipv4-only" ;;
            *) log_err "无效网络模式: ${new_mode}（可选 dual | prefer-ipv4 | ipv4-only）"; return 1 ;;
        esac
    else
        print_section "Snell 网络模式设置"
        printf '  当前模式 : %s\n\n' "$(_snell_netmode_label "$SNELL_NETMODE")"
        printf '  %b1.%b 双栈自动（同时监听 IPv4 + IPv6）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b IPv4 优先（双栈监听，出口优先 IPv4）\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b 仅 IPv4（关闭 IPv6 监听与出口）\n' "$C_CYAN" "$C_RESET"
        printf '  %b0.%b 返回\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52
        _fw_tty_read c "请选择 [0-3]: " || c="0"
        c="$(_sys_trim "$c")"
        case "$c" in
            1) new_mode="dual" ;;
            2) new_mode="prefer-ipv4" ;;
            3) new_mode="ipv4-only" ;;
            0|'') return 0 ;;
            *) log_warn "无效选项"; return 1 ;;
        esac
    fi

    if [[ "$new_mode" == "$SNELL_NETMODE" ]]; then
        log_ok "网络模式未变化：$(_snell_netmode_label "$SNELL_NETMODE")"
        return 0
    fi
    if [[ -e "$SNELL_V6_MARK" && "$new_mode" != "ipv4-only" ]] && _snell_ipv6_is_off; then
        log_warn "当前系统级 IPv6 仍由 snell ipv4-on 关闭，切回双栈前建议先执行 snell ipv4-off"
    fi
    SNELL_NETMODE="$new_mode"
    if [[ -e "$SNELL_V6_MARK" ]]; then
        local sc=""
        sc="$(sed -n 's/^sysctl=//p' "$SNELL_V6_MARK" 2>/dev/null | tail -n1)"
        _snell_write_v6_mark "$SNELL_NETMODE" "${sc:-0}"
    fi
    _snell_write_conf
    _snell_svc restart || true
    sleep 2
    if _snell_running; then
        log_ok "已切换为: $(_snell_netmode_label "$SNELL_NETMODE")"
    else
        log_warn "重启失败，请运行 snell log 查看日志。"
        return 1
    fi
}

snell_system_ipv4() {
    _snell_env_check || return 1
    print_section "系统级 IPv4 优先"
    printf '  当前状态 : %s\n\n' "$(_snell_gai_status_text)"
    if _snell_libc_is_musl; then
        printf '  %b1.%b 启用（Snell 切仅IPv4 + sysctl 关闭 IPv6）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b 恢复原状\n' "$C_CYAN" "$C_RESET"
    else
        printf '  %b1.%b 启用 IPv4 优先（写入 /etc/gai.conf）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b 恢复系统默认\n' "$C_CYAN" "$C_RESET"
    fi
    printf '  %b0.%b 返回\n' "$C_CYAN" "$C_RESET"
    print_line "-" 52
    local c=""
    _fw_tty_read c "请选择 [0-2]: " || c="0"
    c="$(_sys_trim "$c")"
    case "$c" in
        1) _snell_gai_apply ;;
        2) _snell_gai_restore ;;
        0|'') return 0 ;;
        *) log_warn "无效选项"; return 1 ;;
    esac
    snell_show_system_ipv4
}

snell_restart() {
    _snell_env_check || return 1
    if [[ ! -s "$SNELL_CONF" ]]; then
        log_err "尚未安装 Snell v6。"
        return 1
    fi
    _snell_svc restart || true
    sleep 2
    if _snell_running; then
        log_ok "Snell 服务已重启。"
    else
        log_err "重启失败，请运行 snell log 查看日志。"
        return 1
    fi
}

snell_log() {
    _snell_env_check || return 1
    local n="${1:-40}"
    _snell_valid_pos_int "$n" || n=40
    if [[ "$SNELL_INIT" == "openrc" ]]; then
        tail -n "$n" "$SNELL_LOG" 2>/dev/null || log_warn "暂无日志 (${SNELL_LOG})"
    else
        journalctl -u snell -n "$n" --no-pager
    fi
}

snell_update() {
    _snell_env_check || return 1
    if [[ ! -x "$SNELL_BIN" ]]; then
        log_err "尚未安装 Snell v6。"
        return 1
    fi
    local target_ver="${1:-${SB_VER:-$SNELL_VER_DEF}}"
    local new_bin="${SNELL_DIR}/snell-server.new.$$"
    _snell_fetch_core_to "$target_ver" "$new_bin" || return 1
    if ! cp -f "$SNELL_BIN" "${SNELL_BIN}.bak"; then
        rm -f "$new_bin"
        log_err "备份旧内核失败。"
        return 1
    fi
    if ! mv -f "$new_bin" "$SNELL_BIN"; then
        rm -f "$new_bin"
        log_err "替换内核失败。"
        return 1
    fi
    chmod 755 "$SNELL_BIN"
    _snell_svc restart || true
    sleep 2
    if _snell_running; then
        rm -f "${SNELL_BIN}.bak"
        log_ok "Snell 内核已更新至 v${target_ver}。"
    else
        mv -f "${SNELL_BIN}.bak" "$SNELL_BIN"
        _snell_svc restart || true
        log_err "新版本启动失败，已自动回滚至旧内核。"
        return 1
    fi
}

snell_uninstall() {
    _snell_env_check || return 1
    if [[ "${SB_NONINTERACTIVE:-0}" != "1" ]]; then
        local c=""
        _fw_tty_read c "确认卸载 Snell v6 及 /etc/snell 全部配置？[y/N]: " || c=""
        case "$c" in
            y|Y|yes|YES) ;;
            *) log_info "已取消卸载。"; return 0 ;;
        esac
    fi
    # 全程离线卸载，不发起网络请求
    _snell_gai_restore || true
    _snell_svc stop || true
    if [[ "$SNELL_INIT" == "openrc" ]]; then
        rc-update del snell default >/dev/null 2>&1 || true
        rm -f /etc/init.d/snell
    else
        systemctl disable snell >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/snell.service
        systemctl daemon-reload 2>/dev/null || true
    fi
    rm -rf "$SNELL_DIR"
    log_ok "Snell v6 卸载完成（系统 IPv4 优先设置已清理；防火墙未由本模块修改）。"
    log_info "mybox 快捷命令 (mb / snell) 已保留；如需移除快捷命令请执行 mb uninstall。"
}

_snell_show_dashboard() {
    local init_label="未知" installed=0 st_line="${C_GRAY}未安装${C_RESET}"
    if _snell_detect_init; then
        init_label="$SNELL_INIT"
    fi
    if _snell_load_state; then
        installed=1
        if _snell_running; then
            st_line="${C_GREEN}运行中${C_RESET}"
        else
            st_line="${C_RED}未运行${C_RESET}"
        fi
    fi

    printf '%b╔══════════════════════════════════════════════════════════╗%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '%b║         Snell v6 代理节点管理面板 (mybox v%s)         ║%b\n' "${C_BOLD}${C_CYAN}" "${TOOL_VERSION}" "$C_RESET"
    printf '%b╚══════════════════════════════════════════════════════════╝%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '  服务状态  : %b    初始化系统: %s\n' "$st_line" "$init_label"
    if (( installed )); then
        printf '  节点名称  : %b%s%b\n' "$C_BOLD" "$SNELL_NAME" "$C_RESET"
        printf '  监听端口  : %bTCP %s%b    协议模式: %s\n' "$C_BOLD" "$SNELL_PORT" "$C_RESET" "$SNELL_MODE"
    else
        printf '  节点配置  : %b尚未安装（选 2 一键安装 Snell v6）%b\n' "$C_GRAY" "$C_RESET"
    fi
    printf '  快捷命令  : %bmb snell%b / %bsnell%b\n' "$C_GREEN" "$C_RESET" "$C_GREEN" "$C_RESET"
    if (( installed )) && ! _snell_running && _snell_find_port_owner "$SNELL_PORT"; then
        printf '  %b⚠ 端口 TCP %s 正被 %s (PID %s) 占用，选 7 可停用占用服务并接管%b\n' \
            "$C_YELLOW" "$SNELL_PORT" "${SNELL_CONFLICT_SVC:-$SNELL_CONFLICT_PROC}" "$SNELL_CONFLICT_PID" "$C_RESET"
    fi
    if _snell_is_legacy_cmd; then
        printf '  %b⚠ 检测到旧版独立 snell.sh，建议选 9 一键无缝迁移至 mybox%b\n' "$C_YELLOW" "$C_RESET"
    fi
    print_line "-" 60
}

snell_menu() {
    local standalone="${1:-}" ch=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        _snell_show_dashboard
        printf '  %b1.%b  查看节点与客户端配置 (Surge / Clash / Throne / V2rayN / sing-box)\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  安装 / 重装 Snell v6\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  修改端口 / PSK / 名称 / 协议模式\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  重启 Snell 服务\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  查看运行日志\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  更新 Snell 内核（失败自动回滚）\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b  释放冲突端口并重启（停用占用服务，如 sing-box）\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  %b卸载 Snell v6%b\n' "$C_RED" "$C_RESET" "$C_YELLOW" "$C_RESET"
        printf '  %b9.%b  无缝迁移旧版 snell.sh 到 mybox\n' "$C_CYAN" "$C_RESET"
        print_line "-" 60
        if [[ "$standalone" == "standalone" ]]; then
            printf '  %bm.%b  切换到 mybox 完整主菜单\n' "$C_CYAN" "$C_RESET"
            printf '  %b0.%b  退出\n' "$C_CYAN" "$C_RESET"
        else
            printf '  %b0.%b  返回主菜单\n' "$C_CYAN" "$C_RESET"
        fi
        print_line "-" 60

        if ! _fw_tty_read ch "请输入选项编号并回车: "; then
            printf '\n'
            return 0
        fi
        ch="$(_sys_trim "$ch")"

        case "$ch" in
            1) snell_show_info; press_enter ;;
            2) snell_install; press_enter ;;
            3) snell_change_port; press_enter ;;
            4) snell_restart; press_enter ;;
            5) snell_log; press_enter ;;
            6) snell_update; press_enter ;;
            7) snell_takeover_port; press_enter ;;
            8) snell_uninstall; press_enter ;;
            9) snell_migrate_legacy; press_enter ;;
            m|M)
                if [[ "$standalone" == "standalone" ]]; then
                    main_menu
                    return 0
                fi
                ;;
            0|q|Q|exit)
                return 0
                ;;
            "")
                continue
                ;;
            *)
                log_warn "无效选项: ${ch}"
                sleep 1
                ;;
        esac
    done
}

snell_cli_usage() {
    cat <<EOF
Snell v6 代理节点管理（兼容原 snell-v6 / snell.sh 节点配置与命令）

交互式面板:
  snell                    直接进入 Snell v6 管理面板（非交互模式自动安装或显示节点）
  mb snell                 同上（也可在 mb 主菜单选 5）

常用子命令:
  snell install            安装 Snell v6（支持 Alpine OpenRC / Debian / Ubuntu systemd）
  snell info               查看节点概览与全客户端配置 (Surge/Clash/Throne/V2rayN/sing-box)
  snell status             查看 Snell 状态面板
  snell port               修改监听端口 / PSK / 节点名 / 协议模式
  snell restart            重启 Snell 服务
  snell log [n]            查看最近 n 行日志（默认 40）
  snell update [ver]       更新 Snell 内核（默认 v${SNELL_VER_DEF}，失败自动回滚）
  snell takeover [port]    释放冲突端口（停用占用服务如 sing-box）并重启 Snell
  snell migrate            将旧版独立 snell.sh 无缝迁移至 mybox（不中断服务）
  snell uninstall          离线卸载 Snell v6 及 /etc/snell 配置

提示: IPv6 开关统一在「网络管理」(mb net ipv6-on / ipv6-off) 中管理，关闭时自动联动 Snell 仅 IPv4。

兼容原 snell.sh 环境变量（支持非交互部署）:
  SB_PORT=...              监听端口 (1-65535)
  SB_PSK=...               PSK (16 位以上 [A-Za-z0-9._~-])
  SB_NAME=...              节点名称
  SB_HOST=...              自定义节点地址 (IP 或 DDNS 域名)
  SB_MODE=default          协议模式 (default | unshaped | unsafe-raw)
  SB_NETMODE=dual          网络模式 (dual | prefer-ipv4 | ipv4-only)
  SB_VER=${SNELL_VER_DEF}             内核版本
  SB_NONINTERACTIVE=1      非交互模式
EOF
}

_dispatch_snell_cmd() {
    if (( $# == 0 )); then
        snell_menu
        return $?
    fi
    local ssub="$1"
    shift || true
    case "$ssub" in
        menu|面板)          snell_menu ;;
        status|状态)        _snell_show_dashboard ;;
        install|安装)       snell_install ;;
        info|节点|查看)     snell_show_info ;;
        port|改端口)        snell_change_port ;;
        restart|重启)       snell_restart ;;
        log|日志)           snell_log "${1:-40}" ;;
        update|更新内核)    snell_update "${1:-}" ;;
        takeover|接管|释端口) snell_takeover_port "${1:-}" ;;
        network|网络)       snell_network "${1:-}" ;;
        ipv4)               snell_system_ipv4 ;;
        ipv4-on)            _snell_env_check && _snell_gai_apply && snell_show_system_ipv4 ;;
        ipv4-off)           _snell_env_check && _snell_gai_restore && snell_show_system_ipv4 ;;
        migrate|迁移)       snell_migrate_legacy ;;
        uninstall|卸载)     snell_uninstall ;;
        mb|main|主菜单)     main_menu ;;
        self-update)        self_update "$@" ;;
        help|-h|--help)     snell_cli_usage ;;
        *)
            log_err "未知 snell 子命令: ${ssub}"
            snell_cli_usage
            return 1
            ;;
    esac
}

# ============================================================================
# 6. Vaultwarden 密码库状态与自动备份管理
# ============================================================================

_vw_env_file() {
    if [[ -f "$VW_ENV_FILE" ]]; then
        printf '%s' "$VW_ENV_FILE"
    elif [[ -f "${VW_DIR}/.env" ]]; then
        printf '%s' "${VW_DIR}/.env"
    fi
}

_vw_get_env() {
    local key="$1" ef="" val=""
    ef="$(_vw_env_file)"
    [[ -n "$ef" && -r "$ef" ]] || return 1
    val=$(awk -v k="$key" '
        index($0, k "=") == 1 {
            sub(/^[^=]*=/, "")
            sub(/\r$/, "")
            print
            exit
        }' "$ef" 2>/dev/null || true)
    # 去除首尾包裹引号
    if [[ "$val" =~ ^\"(.*)\"$ ]]; then
        val="${BASH_REMATCH[1]}"
    elif [[ "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
    fi
    printf '%s' "$val"
}

_vw_container_exists() {
    has_cmd docker || return 1
    docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "$VW_CONTAINER"
}

_vw_is_installed() {
    _vw_container_exists || [[ -f "$VW_COMPOSE_FILE" ]] || [[ -d "$VW_DATA_DIR" ]]
}

_vw_is_running() {
    has_cmd docker || return 1
    [[ "$(docker inspect -f '{{.State.Running}}' "$VW_CONTAINER" 2>/dev/null || echo false)" == "true" ]]
}

_vw_container_health() {
    has_cmd docker || { printf 'no-docker'; return 0; }
    if ! _vw_container_exists; then
        printf 'missing'
        return 0
    fi
    if ! _vw_is_running; then
        printf 'stopped'
        return 0
    fi
    local h=""
    h="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}running{{end}}' "$VW_CONTAINER" 2>/dev/null || echo running)"
    printf '%s' "$h"
}

_vw_version() {
    _vw_is_running || return 1
    docker exec "$VW_CONTAINER" /vaultwarden --version 2>/dev/null | head -n1 | awk '{print $2}'
}

_vw_local_port() {
    local p=""
    if _vw_is_running; then
        p=$(docker port "$VW_CONTAINER" 80/tcp 2>/dev/null | head -n1 || true)
    fi
    if [[ -z "$p" && -r "$VW_COMPOSE_FILE" ]]; then
        p=$(awk '/:80"?$/{gsub(/["'\'' -]/,""); sub(/:80$/,""); print; exit}' "$VW_COMPOSE_FILE" 2>/dev/null || true)
    fi
    printf '%s' "${p:-未知}"
}

_vw_user_count() {
    local db="${VW_DATA_DIR}/db.sqlite3"
    [[ -r "$db" ]] || { printf '未知'; return 0; }
    if has_cmd sqlite3; then
        sqlite3 -readonly "$db" "SELECT COUNT(*) FROM users;" 2>/dev/null \
            || sqlite3 "$db" "SELECT COUNT(*) FROM users;" 2>/dev/null \
            || printf '未知'
    else
        printf '需 sqlite3'
    fi
}

_vw_db_size() {
    local db="${VW_DATA_DIR}/db.sqlite3"
    [[ -f "$db" ]] || { printf '无'; return 0; }
    local sz=0
    sz=$(stat -c '%s' "$db" 2>/dev/null || wc -c < "$db" 2>/dev/null || echo 0)
    human_bytes "$sz"
}

_vw_data_size() {
    [[ -d "$VW_DATA_DIR" ]] || { printf '无'; return 0; }
    du -sh "$VW_DATA_DIR" 2>/dev/null | awk '{print $1}'
}

_vw_caddy_info() {
    local dom="${1:-}" host="" cf=""
    [[ -n "$dom" ]] || { printf '未配置域名'; return 0; }
    host="${dom#https://}"
    host="${host#http://}"
    host="${host%%/*}"
    cf="/etc/caddy/conf.d/${host}.caddy"
    if [[ ! -f "$cf" ]]; then
        printf '未找到 Caddy 配置 (%s)' "$host"
        return 0
    fi
    if grep -q 'client_auth' "$cf" 2>/dev/null; then
        printf '%b已配置%b (%s · %bAOP mTLS%b)' "$C_GREEN" "$C_RESET" "$host" "$C_GREEN" "$C_RESET"
    else
        printf '%b已配置%b (%s)' "$C_GREEN" "$C_RESET" "$host"
    fi
}

_vw_cron_line() {
    has_cmd crontab || return 1
    crontab -l 2>/dev/null | grep -F "$VW_BACKUP_CRON_TAG" | head -n1 || true
}

_vw_cron_summary() {
    local line="" sched="" keep=""
    line="$(_vw_cron_line || true)"
    if [[ -z "$line" ]]; then
        printf '%b未启用%b' "$C_YELLOW" "$C_RESET"
        return 0
    fi
    sched=$(printf '%s' "$line" | awk '{print $1,$2,$3,$4,$5}')
    keep=$(printf '%s' "$line" | sed -n 's/.*--keep[= ]\([0-9]*\).*/\1/p' | head -n1)
    printf '%b已启用%b (cron: %s · 保留 %s 份)' "$C_GREEN" "$C_RESET" "$sched" "${keep:-$VW_BACKUP_KEEP_DEFAULT}"
}

_vw_backup_summary() {
    if [[ ! -d "$VW_BACKUP_DIR" ]]; then
        printf '暂无备份 (%s)' "$VW_BACKUP_DIR"
        return 0
    fi
    local files=() count=0 latest="" latest_name="" latest_size="" total_sz=""
    mapfile -t files < <(find "$VW_BACKUP_DIR" -maxdepth 1 -type f -name 'vw-backup-*.tar.gz' 2>/dev/null | sort -r)
    count=${#files[@]}
    if (( count == 0 )); then
        printf '暂无备份 (%s)' "$VW_BACKUP_DIR"
        return 0
    fi
    latest="${files[0]}"
    latest_name="${latest##*/}"
    latest_size=$(human_bytes "$(stat -c '%s' "$latest" 2>/dev/null || echo 0)")
    total_sz=$(du -sh "$VW_BACKUP_DIR" 2>/dev/null | awk '{print $1}')
    printf '%b%d 份%b (共 %s)  最新: %s (%s)' "$C_GREEN" "$count" "$C_RESET" "$total_sz" "$latest_name" "$latest_size"
}

_vw_write_backup_script() {
    is_root || { log_err "需要 root 权限写入备份脚本。"; return 1; }
    local script_dir="${VW_BACKUP_SCRIPT%/*}"
    mkdir -p "$script_dir" "$VW_BACKUP_DIR" || return 1
    chmod 700 "$VW_BACKUP_DIR" 2>/dev/null || true

    cat > "$VW_BACKUP_SCRIPT" <<EOF
#!/usr/bin/env bash
# 由 mybox 自动生成的 Vaultwarden 一致性热备份脚本
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

VW_DIR="${VW_DIR}"
VW_DATA_DIR="${VW_DATA_DIR}"
VW_ENV_FILE="${VW_ENV_FILE}"
VW_COMPOSE_FILE="${VW_COMPOSE_FILE}"
VW_CONTAINER="${VW_CONTAINER}"
VW_BACKUP_DIR="${VW_BACKUP_DIR}"
VW_BACKUP_LOG="${VW_BACKUP_LOG}"
VW_OSS_ENV_FILE="${VW_OSS_ENV_FILE}"
VW_OSS_CONFIG_FILE="${VW_OSS_CONFIG_FILE}"
VW_OSS_ENC_PASS_FILE="${VW_OSS_ENC_PASS_FILE}"
KEEP=${VW_BACKUP_KEEP_DEFAULT}

while (( \$# > 0 )); do
    case "\$1" in
        --keep)    KEEP="\${2:-${VW_BACKUP_KEEP_DEFAULT}}"; shift 2 ;;
        --keep=*)  KEEP="\${1#*=}"; shift ;;
        *)         shift ;;
    esac
done
[[ "\$KEEP" =~ ^[0-9]+$ ]] && (( KEEP >= 1 )) || KEEP=${VW_BACKUP_KEEP_DEFAULT}

log() {
    local msg="[\$(date '+%Y-%m-%d %H:%M:%S')] \$*"
    printf '%s\n' "\$msg"
    if [[ -n "\$VW_BACKUP_LOG" ]]; then
        mkdir -p "\$(dirname "\$VW_BACKUP_LOG")" 2>/dev/null || true
        printf '%s\n' "\$msg" >> "\$VW_BACKUP_LOG" 2>/dev/null || true
    fi
}

# 日志超过 1 MiB 时保留最近 300 行
if [[ -f "\$VW_BACKUP_LOG" ]]; then
    lsz=\$(stat -c '%s' "\$VW_BACKUP_LOG" 2>/dev/null || echo 0)
    if (( lsz > 1048576 )); then
        tmp_log="\$(mktemp)"
        tail -n 300 "\$VW_BACKUP_LOG" > "\$tmp_log" && mv -f "\$tmp_log" "\$VW_BACKUP_LOG" || rm -f "\$tmp_log"
    fi
fi

mkdir -p "\$VW_BACKUP_DIR"
chmod 700 "\$VW_BACKUP_DIR"

if [[ ! -d "\$VW_DATA_DIR" ]]; then
    log "ERR: 数据目录不存在: \$VW_DATA_DIR"
    exit 1
fi

STAGE="\$(mktemp -d /tmp/vw-backup.XXXXXX)"
trap 'rm -rf "\$STAGE"' EXIT
mkdir -p "\$STAGE/vw-data" "\$STAGE/config"

# 1. SQLite 热备份（保证事务一致性，不停机）
if [[ -f "\$VW_DATA_DIR/db.sqlite3" ]]; then
    if command -v sqlite3 >/dev/null 2>&1; then
        sqlite3 "\$VW_DATA_DIR/db.sqlite3" ".backup '\$STAGE/vw-data/db.sqlite3'"
        CHECK="\$(sqlite3 "\$STAGE/vw-data/db.sqlite3" "PRAGMA integrity_check;" 2>/dev/null || echo failed)"
        if [[ "\$CHECK" != "ok" ]]; then
            log "ERR: SQLite 备份完整性校验失败: \$CHECK"
            exit 1
        fi
    elif command -v docker >/dev/null 2>&1 && docker exec "\$VW_CONTAINER" /vaultwarden backup >/dev/null 2>&1; then
        LATEST_VW_DB="\$(ls -1t "\$VW_DATA_DIR"/db_*.sqlite3 2>/dev/null | head -n1 || true)"
        if [[ -z "\$LATEST_VW_DB" ]]; then
            log "ERR: vaultwarden backup 未生成备份文件"
            exit 1
        fi
        mv -f "\$LATEST_VW_DB" "\$STAGE/vw-data/db.sqlite3"
    else
        log "ERR: 未找到 sqlite3 且无法调用容器内置 backup"
        exit 1
    fi
fi

# 2. 复制密钥、附件、配置等必要文件（跳过 icon_cache / tmp）
for item in rsa_key.pem rsa_key.pub.pem config.json attachments sends; do
    if [[ -e "\$VW_DATA_DIR/\$item" ]]; then
        cp -a "\$VW_DATA_DIR/\$item" "\$STAGE/vw-data/"
    fi
done

for cfg in "\$VW_ENV_FILE" "\$VW_DIR/.env" "\$VW_COMPOSE_FILE"; do
    if [[ -f "\$cfg" ]]; then
        cp -a "\$cfg" "\$STAGE/config/"
    fi
done

# 3. 打包压缩
TS="\$(date '+%Y%m%d-%H%M%S')"
OUT="\$VW_BACKUP_DIR/vw-backup-\${TS}.tar.gz"
TMP_OUT="\${OUT}.tmp"
tar -czf "\$TMP_OUT" -C "\$STAGE" vw-data config
chmod 600 "\$TMP_OUT"
mv -f "\$TMP_OUT" "\$OUT"
SZ="\$(du -h "\$OUT" 2>/dev/null | awk '{print \$1}')"
log "OK: 备份完成 -> \$OUT (\$SZ)"

# 4. 清理超出保留份数的旧备份
OLD_LIST=\$(find "\$VW_BACKUP_DIR" -maxdepth 1 -type f -name 'vw-backup-*.tar.gz' 2>/dev/null | sort -r | tail -n +\$((KEEP + 1)) || true)
if [[ -n "\$OLD_LIST" ]]; then
    while IFS= read -r f; do
        [[ -n "\$f" ]] && rm -f "\$f" && log "INFO: 已清理旧备份 -> \$(basename "\$f")"
    done <<< "\$OLD_LIST"
fi

# 5. 可选：通过 ossutil 同步到阿里云 OSS（失败仅记录警告，不影响本地备份）
VW_OSS_ENV_FILE="${VW_OSS_ENV_FILE}"
VW_OSS_CONFIG_FILE="${VW_OSS_CONFIG_FILE}"
VW_OSS_ENC_PASS_FILE="${VW_OSS_ENC_PASS_FILE}"
if [[ -f "\$VW_OSS_ENV_FILE" ]]; then
    OSS_ENABLED=""
    OSS_BUCKET=""
    OSS_PREFIX=""
    OSS_ENCRYPT=""
    OSS_CONFIG="\$VW_OSS_CONFIG_FILE"
    # shellcheck disable=SC1090
    source "\$VW_OSS_ENV_FILE"
    if [[ "\$OSS_ENABLED" == "true" && -n "\$OSS_BUCKET" ]]; then
        if ! command -v ossutil >/dev/null 2>&1; then
            log "WARN: OSS 同步已启用但未找到 ossutil，请先安装。"
        elif [[ ! -f "\$OSS_CONFIG" ]]; then
            log "WARN: OSS 配置文件不存在: \$OSS_CONFIG"
        else
            UPLOAD_FILE="\$OUT"
            UPLOAD_NAME="\$(basename "\$OUT")"
            ENC_TMP=""
            if [[ "\$OSS_ENCRYPT" == "true" ]]; then
                if [[ ! -s "\$VW_OSS_ENC_PASS_FILE" ]]; then
                    log "WARN: OSS 已开启加密但缺少密钥文件: \$VW_OSS_ENC_PASS_FILE，已跳过上传。"
                    UPLOAD_FILE=""
                elif ! command -v openssl >/dev/null 2>&1; then
                    log "WARN: OSS 已开启加密但未找到 openssl，已跳过上传。"
                    UPLOAD_FILE=""
                else
                    ENC_TMP="\$STAGE/\${UPLOAD_NAME}.enc"
                    if openssl enc -aes-256-cbc -salt -pbkdf2 -iter 200000 -pass "file:\$VW_OSS_ENC_PASS_FILE" -in "\$OUT" -out "\$ENC_TMP"; then
                        UPLOAD_FILE="\$ENC_TMP"
                        UPLOAD_NAME="\${UPLOAD_NAME}.enc"
                    else
                        log "WARN: OSS 上传前加密失败，已跳过上传。"
                        UPLOAD_FILE=""
                    fi
                fi
            fi
            if [[ -n "\$UPLOAD_FILE" ]]; then
                CLEAN_PREFIX="\${OSS_PREFIX#/}"
                [[ -n "\$CLEAN_PREFIX" && "\$CLEAN_PREFIX" != */ ]] && CLEAN_PREFIX="\${CLEAN_PREFIX}/"
                OSS_DEST="oss://\${OSS_BUCKET}/\${CLEAN_PREFIX}\${UPLOAD_NAME}"
                if ossutil -c "\$OSS_CONFIG" cp -f "\$UPLOAD_FILE" "\$OSS_DEST" >/dev/null 2>&1; then
                    log "OK: OSS 上传成功 -> \$OSS_DEST"
                else
                    log "WARN: OSS 上传失败 -> \$OSS_DEST（本地备份已保留）"
                fi
            fi
        fi
    fi
fi
EOF
    chmod 700 "$VW_BACKUP_SCRIPT"
    log_ok "已生成备份脚本: ${VW_BACKUP_SCRIPT}"
}

_vw_show_dashboard() {
    local detailed="${1:-0}"
    local health="" st_line="" ver="" dom="" signups="" invites="" ip_hdr="" lport=""
    local mem_line="" cpu_line="" alive_code=""

    health="$(_vw_container_health)"
    case "$health" in
        healthy)   st_line="${C_GREEN}运行中 (healthy)${C_RESET}" ;;
        starting)  st_line="${C_YELLOW}运行中 (starting)${C_RESET}" ;;
        unhealthy) st_line="${C_RED}运行中 (unhealthy)${C_RESET}" ;;
        running)   st_line="${C_GREEN}运行中${C_RESET}" ;;
        stopped)   st_line="${C_RED}已停止${C_RESET}" ;;
        missing)   st_line="${C_GRAY}未部署${C_RESET}" ;;
        no-docker) st_line="${C_RED}未安装 Docker${C_RESET}" ;;
        *)         st_line="${C_YELLOW}${health}${C_RESET}" ;;
    esac

    ver="$(_vw_version 2>/dev/null || true)"
    dom="$(_vw_get_env DOMAIN 2>/dev/null || true)"
    signups="$(_vw_get_env SIGNUPS_ALLOWED 2>/dev/null || true)"
    invites="$(_vw_get_env INVITATIONS_ALLOWED 2>/dev/null || true)"
    ip_hdr="$(_vw_get_env IP_HEADER 2>/dev/null || true)"
    lport="$(_vw_local_port)"

    local signup_line="${C_GRAY}未设置${C_RESET}"
    case "$signups" in
        false|FALSE|0) signup_line="${C_GREEN}已关闭${C_RESET}" ;;
        true|TRUE|1)   signup_line="${C_YELLOW}已开启${C_RESET}" ;;
        "")            signup_line="${C_GRAY}默认开启${C_RESET}" ;;
        *)             signup_line="$signups" ;;
    esac

    printf '%b╔══════════════════════════════════════════════════════════╗%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '%b║       Vaultwarden 密码库管理面板 (mybox v%s)         ║%b\n' "${C_BOLD}${C_CYAN}" "${TOOL_VERSION}" "$C_RESET"
    printf '%b╚══════════════════════════════════════════════════════════╝%b\n' "${C_BOLD}${C_CYAN}" "$C_RESET"
    printf '  服务状态  : %b%s\n' "$st_line" "${ver:+    版本: v${ver}}"
    if _vw_is_installed; then
        printf '  访问地址  : %b%s%b\n' "$C_BOLD" "${dom:-未设置 DOMAIN}" "$C_RESET"
        printf '  本地端口  : %s    公开注册: %b    邀请: %s\n' "$lport" "$signup_line" "${invites:-默认}"
        [[ -n "$ip_hdr" ]] && printf '  真实 IP 头: %s\n' "$ip_hdr"
        printf '  反向代理  : %b\n' "$(_vw_caddy_info "$dom")"
        if _vw_is_running; then
            read -r cpu_line mem_line < <(docker stats --no-stream --format '{{.CPUPerc}} {{.MemUsage}}({{.MemPerc}})' "$VW_CONTAINER" 2>/dev/null || echo "- -")
            printf '  资源占用  : 内存 %s    CPU %s\n' "${mem_line:-未知}" "${cpu_line:-未知}"
        fi
        printf '  数据统计  : 用户数 %b%s%b    数据库 %s    数据目录 %s\n' "$C_BOLD" "$(_vw_user_count)" "$C_RESET" "$(_vw_db_size)" "$(_vw_data_size)"
        printf '  自动备份  : %b\n' "$(_vw_cron_summary)"
        printf '  备份概览  : %b\n' "$(_vw_backup_summary)"
        printf '  OSS 同步  : %b\n' "$(_vw_oss_summary)"
    else
        printf '  提示      : 未检测到 %s 或 %s 容器\n' "$VW_DIR" "$VW_CONTAINER"
    fi
    printf '  快捷命令  : %bmb vw%b (主菜单 6)\n' "$C_GREEN" "$C_RESET"

    if [[ "$detailed" == "1" ]] && _vw_is_running; then
        print_line "-" 60
        if has_cmd curl; then
            local hp=""
            hp=$(printf '%s' "$lport" | awk -F: '{print $NF}')
            if [[ "$hp" =~ ^[0-9]+$ ]]; then
                alive_code=$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:${hp}/alive" 2>/dev/null || echo "ERR")
                printf '  本地健康  : http://127.0.0.1:%s/alive -> %s\n' "$hp" "$alive_code"
            fi
            if [[ -n "$dom" ]]; then
                alive_code=$(curl -sS --max-time 8 -o /dev/null -w '%{http_code}' "${dom%/}/alive" 2>/dev/null || echo "ERR")
                printf '  公网健康  : %s/alive -> %s\n' "${dom%/}" "$alive_code"
            fi
        fi
        if has_cmd sqlite3 && [[ -f "${VW_DATA_DIR}/db.sqlite3" ]]; then
            local db_ok=""
            db_ok=$(sqlite3 -readonly "${VW_DATA_DIR}/db.sqlite3" "PRAGMA integrity_check;" 2>/dev/null || echo "检查失败")
            printf '  库完整性  : %s\n' "$db_ok"
        fi
    fi
    print_line "-" 60
}

vw_backup_now() {
    local keep="${1:-}"
    is_root || { log_err "执行备份需要 root 权限。"; return 1; }
    if [[ ! -x "$VW_BACKUP_SCRIPT" ]]; then
        _vw_write_backup_script || return 1
    fi
    if [[ -z "$keep" ]]; then
        local line=""
        line="$(_vw_cron_line || true)"
        keep=$(printf '%s' "$line" | sed -n 's/.*--keep[= ]\([0-9]*\).*/\1/p' | head -n1)
    fi
    keep="${keep:-$VW_BACKUP_KEEP_DEFAULT}"
    print_section "立即备份 Vaultwarden"
    "$VW_BACKUP_SCRIPT" --keep "$keep"
}

_vw_set_cron() {
    local sched="$1" keep="$2"
    has_cmd crontab || { log_err "未找到 crontab 命令，请先安装 cron。"; return 1; }
    [[ "$keep" =~ ^[0-9]+$ ]] && (( keep >= 1 )) || { log_err "保留份数必须是正整数。"; return 1; }
    _vw_write_backup_script || return 1

    local cur="" next=""
    cur=$(crontab -l 2>/dev/null || true)
    next=$(printf '%s\n' "$cur" | grep -vF "$VW_BACKUP_CRON_TAG" || true)
    local job="${sched} ${VW_BACKUP_SCRIPT} --keep ${keep} >/dev/null 2>&1 ${VW_BACKUP_CRON_TAG}"
    if [[ -n "$next" ]]; then
        printf '%s\n%s\n' "$next" "$job" | crontab -
    else
        printf '%s\n' "$job" | crontab -
    fi
    log_ok "已配置自动备份: ${sched}（保留最近 ${keep} 份）"
}

_vw_disable_cron() {
    has_cmd crontab || { log_warn "未找到 crontab 命令。"; return 0; }
    local cur="" next=""
    cur=$(crontab -l 2>/dev/null || true)
    if ! printf '%s\n' "$cur" | grep -qF "$VW_BACKUP_CRON_TAG"; then
        log_info "当前未启用 Vaultwarden 自动备份任务。"
        return 0
    fi
    next=$(printf '%s\n' "$cur" | grep -vF "$VW_BACKUP_CRON_TAG" || true)
    if [[ -n "$next" ]]; then
        printf '%s\n' "$next" | crontab -
    else
        crontab -r 2>/dev/null || true
    fi
    log_ok "已关闭 Vaultwarden 自动备份定时任务（已有备份文件已保留）。"
}

vw_backup_cron_menu() {
    is_root || { log_err "配置定时任务需要 root 权限。"; return 1; }
    print_section "配置 Vaultwarden 自动备份"
    printf '  当前状态: %b\n' "$(_vw_cron_summary)"
    print_line "-" 52
    printf '  %b1.%b  每天 03:30 自动备份（推荐）\n' "$C_CYAN" "$C_RESET"
    printf '  %b2.%b  每 12 小时自动备份（00:30 / 12:30）\n' "$C_CYAN" "$C_RESET"
    printf '  %b3.%b  每周日 04:00 自动备份\n' "$C_CYAN" "$C_RESET"
    printf '  %b4.%b  自定义 cron 表达式\n' "$C_CYAN" "$C_RESET"
    printf '  %b5.%b  关闭自动备份定时任务\n' "$C_YELLOW" "$C_RESET"
    printf '  %b0.%b  返回\n' "$C_CYAN" "$C_RESET"
    print_line "-" 52

    local ch="" sched="" keep=""
    if ! _fw_tty_read ch "请选择备份周期: "; then return 0; fi
    ch="$(_sys_trim "$ch")"
    case "$ch" in
        1) sched="30 3 * * *" ;;
        2) sched="30 */12 * * *" ;;
        3) sched="0 4 * * 0" ;;
        4)
            if ! _fw_tty_read sched "请输入 5 段 cron 表达式（如 0 3 * * *）: "; then return 0; fi
            sched="$(_sys_trim "$sched")"
            if [[ "$(printf '%s' "$sched" | awk '{print NF}')" != "5" ]]; then
                log_err "cron 表达式必须是 5 段格式。"
                return 1
            fi
            ;;
        5) _vw_disable_cron; return 0 ;;
        0|"") return 0 ;;
        *) log_warn "无效选项: $ch"; return 1 ;;
    esac

    if ! _fw_tty_read keep "保留最近多少份备份（默认 ${VW_BACKUP_KEEP_DEFAULT}）: "; then return 0; fi
    keep="$(_sys_trim "$keep")"
    keep="${keep:-$VW_BACKUP_KEEP_DEFAULT}"
    _vw_set_cron "$sched" "$keep"
}

vw_backup_list() {
    print_section "Vaultwarden 备份列表与日志"
    printf '  备份目录: %s\n' "$VW_BACKUP_DIR"
    printf '  定时任务: %b\n' "$(_vw_cron_summary)"
    print_line "-" 60
    if [[ -d "$VW_BACKUP_DIR" ]]; then
        local files=() idx=1 f sz mt
        mapfile -t files < <(find "$VW_BACKUP_DIR" -maxdepth 1 -type f -name 'vw-backup-*.tar.gz' 2>/dev/null | sort -r)
        if (( ${#files[@]} == 0 )); then
            printf '  %b暂无备份文件。%b\n' "$C_GRAY" "$C_RESET"
        else
            for f in "${files[@]}"; do
                sz=$(human_bytes "$(stat -c '%s' "$f" 2>/dev/null || echo 0)")
                mt=$(date -d "@$(stat -c '%Y' "$f" 2>/dev/null || echo 0)" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "-")
                printf '  %2d. %-34s %10s  %s\n' "$idx" "${f##*/}" "$sz" "$mt"
                idx=$((idx + 1))
            done
        fi
    else
        printf '  %b备份目录尚未创建。%b\n' "$C_GRAY" "$C_RESET"
    fi
    if [[ -f "$VW_BACKUP_LOG" ]]; then
        print_line "-" 60
        printf '  %b最近备份日志:%b\n' "$C_CYAN" "$C_RESET"
        tail -n 10 "$VW_BACKUP_LOG" | sed 's/^/  /'
    fi
}

vw_restore_backup() {
    is_root || { log_err "恢复备份需要 root 权限。"; return 1; }
    [[ -d "$VW_BACKUP_DIR" ]] || { log_err "备份目录不存在: $VW_BACKUP_DIR"; return 1; }
    local files=() idx=1 f sz pick="" target="" confirm=""
    mapfile -t files < <(find "$VW_BACKUP_DIR" -maxdepth 1 -type f -name 'vw-backup-*.tar.gz' 2>/dev/null | sort -r)
    if (( ${#files[@]} == 0 )); then
        log_err "未找到可恢复的备份文件。"
        return 1
    fi

    print_section "从备份恢复 Vaultwarden"
    for f in "${files[@]}"; do
        sz=$(human_bytes "$(stat -c '%s' "$f" 2>/dev/null || echo 0)")
        printf '  %2d. %s (%s)\n' "$idx" "${f##*/}" "$sz"
        idx=$((idx + 1))
    done
    printf '   0. 取消\n'
    print_line "-" 52
    if ! _fw_tty_read pick "请输入要恢复的备份编号: "; then return 0; fi
    pick="$(_sys_trim "$pick")"
    [[ "$pick" == "0" || -z "$pick" ]] && return 0
    if ! [[ "$pick" =~ ^[0-9]+$ ]] || (( pick < 1 || pick > ${#files[@]} )); then
        log_err "无效编号: $pick"
        return 1
    fi
    target="${files[$((pick - 1))]}"
    log_warn "恢复将覆盖 ${VW_DATA_DIR} 中现有数据（恢复前会自动先备份一份当前数据）。"
    if ! _fw_tty_read confirm "确认从 ${target##*/} 恢复？输入 YES 确认: "; then return 0; fi
    if [[ "$confirm" != "YES" ]]; then
        log_info "已取消恢复。"
        return 0
    fi

    log_info "先备份当前状态..."
    vw_backup_now || { log_err "恢复前安全备份失败，已中止。"; return 1; }

    local stage=""
    stage="$(mktemp -d /tmp/vw-restore.XXXXXX)"
    tar -xzf "$target" -C "$stage" || { rm -rf "$stage"; log_err "解压备份失败。"; return 1; }
    if [[ ! -d "$stage/vw-data" ]]; then
        rm -rf "$stage"
        log_err "备份包结构无效（缺少 vw-data）。"
        return 1
    fi

    if [[ -f "$VW_COMPOSE_FILE" ]]; then
        (cd "$VW_DIR" && docker compose stop) || true
    else
        docker stop "$VW_CONTAINER" >/dev/null 2>&1 || true
    fi

    rm -f "${VW_DATA_DIR}/db.sqlite3-wal" "${VW_DATA_DIR}/db.sqlite3-shm" 2>/dev/null || true
    cp -af "$stage/vw-data/." "$VW_DATA_DIR/"
    rm -rf "$stage"

    if [[ -f "$VW_COMPOSE_FILE" ]]; then
        (cd "$VW_DIR" && docker compose up -d)
    else
        docker start "$VW_CONTAINER"
    fi
    log_ok "已从 ${target##*/} 恢复并重启 Vaultwarden。"
}

vw_toggle_signups() {
    is_root || { log_err "需要 root 权限。"; return 1; }
    local ef="" cur="" next=""
    ef="$(_vw_env_file)"
    if [[ -z "$ef" ]]; then
        log_err "未找到 Vaultwarden 环境文件 (${VW_ENV_FILE})。"
        return 1
    fi
    cur="$(_vw_get_env SIGNUPS_ALLOWED 2>/dev/null || true)"
    if [[ "$cur" == "true" || "$cur" == "TRUE" || "$cur" == "1" ]]; then
        next="false"
    else
        next="true"
    fi
    if grep -q '^SIGNUPS_ALLOWED=' "$ef"; then
        sed -i "s/^SIGNUPS_ALLOWED=.*/SIGNUPS_ALLOWED=${next}/" "$ef"
    else
        printf '\nSIGNUPS_ALLOWED=%s\n' "$next" >> "$ef"
    fi
    (cd "$VW_DIR" && docker compose up -d --force-recreate)
    log_ok "SIGNUPS_ALLOWED 已切换为: ${next}"
}

vw_restart() {
    is_root || { log_err "需要 root 权限。"; return 1; }
    if [[ -f "$VW_COMPOSE_FILE" ]]; then
        (cd "$VW_DIR" && docker compose restart)
    else
        docker restart "$VW_CONTAINER"
    fi
    log_ok "Vaultwarden 已重启。"
}

vw_logs() {
    local n="${1:-50}"
    docker logs --tail="$n" "$VW_CONTAINER" 2>&1 || log_err "读取容器日志失败。"
}

_vw_oss_get() {
    local key="$1" val=""
    [[ -r "$VW_OSS_ENV_FILE" ]] || return 1
    val=$(awk -v k="$key" '
        index($0, k "=") == 1 {
            sub(/^[^=]*=/, "")
            sub(/\r$/, "")
            print
            exit
        }' "$VW_OSS_ENV_FILE" 2>/dev/null || true)
    if [[ "$val" =~ ^\"(.*)\"$ ]]; then
        val="${BASH_REMATCH[1]}"
    elif [[ "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
    fi
    printf '%s' "$val"
}

_vw_oss_summary() {
    if [[ ! -f "$VW_OSS_ENV_FILE" ]]; then
        printf '%b未配置%b（选 9 配置阿里云 OSS）' "$C_GRAY" "$C_RESET"
        return 0
    fi
    local en="" bk="" pf="" enc=""
    en="$(_vw_oss_get OSS_ENABLED 2>/dev/null || true)"
    bk="$(_vw_oss_get OSS_BUCKET 2>/dev/null || true)"
    pf="$(_vw_oss_get OSS_PREFIX 2>/dev/null || true)"
    enc="$(_vw_oss_get OSS_ENCRYPT 2>/dev/null || true)"
    pf="${pf#/}"
    [[ -n "$pf" && "$pf" != */ ]] && pf="${pf}/"
    local enc_tag=""
    [[ "$enc" == "true" ]] && enc_tag=" · AES-256 加密"
    if [[ "$en" == "true" && -n "$bk" ]]; then
        printf '%b已启用%b (oss://%s/%s%s)' "$C_GREEN" "$C_RESET" "$bk" "$pf" "$enc_tag"
    elif [[ -n "$bk" ]]; then
        printf '%b已暂停%b (oss://%s/%s%s)' "$C_YELLOW" "$C_RESET" "$bk" "$pf" "$enc_tag"
    else
        printf '%b未完成配置%b' "$C_YELLOW" "$C_RESET"
    fi
}

_vw_oss_install_tool() {
    is_root || { log_err "安装 ossutil 需要 root 权限。"; return 1; }
    if ! has_cmd unzip && ! has_cmd 7z; then
        log_info "正在补装 unzip..."
        if has_cmd apt-get; then
            DEBIAN_FRONTEND=noninteractive apt-get update -y >/dev/null 2>&1 || true
            DEBIAN_FRONTEND=noninteractive apt-get install -y unzip >/dev/null
        elif has_cmd apk; then
            apk add --no-cache unzip >/dev/null
        elif has_cmd dnf; then
            dnf install -y unzip >/dev/null
        elif has_cmd yum; then
            yum install -y unzip >/dev/null
        fi
    fi
    log_info "正在通过阿里云官方脚本安装 ossutil..."
    if has_cmd curl; then
        curl -fsSL https://gosspublic.alicdn.com/ossutil/install.sh | bash
    elif has_cmd wget; then
        wget -qO- https://gosspublic.alicdn.com/ossutil/install.sh | bash
    else
        log_err "未找到 curl 或 wget。"
        return 1
    fi
    if has_cmd ossutil; then
        log_ok "ossutil 已就绪: $(ossutil -v 2>/dev/null || command -v ossutil)"
    else
        log_err "ossutil 安装未成功。"
        return 1
    fi
}

_vw_oss_configure() {
    is_root || { log_err "配置 OSS 需要 root 权限。"; return 1; }
    has_cmd ossutil || _vw_oss_install_tool || return 1

    print_section "配置阿里云 OSS 异地备份 (ossutil)"
    log_info "强烈建议使用最小权限 RAM 子账号（仅授权目标 Bucket/目录写入与列举）。"
    log_info "提示: 可在 OSS 控制台配置生命周期规则（如 30/90 天自动过期），无需给删除权限。"
    print_line "-" 56

    local cur_bk="" cur_ep="" cur_pf="" cur_enc=""
    cur_bk="$(_vw_oss_get OSS_BUCKET 2>/dev/null || true)"
    cur_ep="$(_vw_oss_get OSS_ENDPOINT 2>/dev/null || echo 'oss-cn-hongkong.aliyuncs.com')"
    cur_pf="$(_vw_oss_get OSS_PREFIX 2>/dev/null || echo 'vaultwarden/')"
    cur_enc="$(_vw_oss_get OSS_ENCRYPT 2>/dev/null || echo 'true')"

    local bk="" ep="" pf="" ak="" sk="" enc_ans="" enc_val="false" enc_pw="" enc_pw2=""
    if ! _fw_tty_read bk "Bucket 名称${cur_bk:+ (当前: ${cur_bk})}: "; then return 0; fi
    bk="$(_sys_trim "$bk")"; bk="${bk:-$cur_bk}"
    [[ -n "$bk" ]] || { log_err "Bucket 名称不能为空。"; return 1; }

    if ! _fw_tty_read ep "地域 Endpoint (默认: ${cur_ep}): "; then return 0; fi
    ep="$(_sys_trim "$ep")"; ep="${ep:-$cur_ep}"
    ep="${ep#https://}"; ep="${ep#http://}"; ep="${ep%%/*}"
    [[ -n "$ep" ]] || { log_err "Endpoint 不能为空。"; return 1; }

    if ! _fw_tty_read pf "Bucket 内目录前缀 (默认: ${cur_pf}): "; then return 0; fi
    pf="$(_sys_trim "$pf")"; pf="${pf:-$cur_pf}"
    pf="${pf#/}"
    [[ -n "$pf" && "$pf" != */ ]] && pf="${pf}/"

    if ! _fw_tty_read ak "RAM AccessKey ID: "; then return 0; fi
    ak="$(_sys_trim "$ak")"
    [[ -n "$ak" ]] || { log_err "AccessKey ID 不能为空。"; return 1; }

    printf 'RAM AccessKey Secret（输入不回显）: '
    IFS= read -r -s sk < /dev/tty || { printf '\n'; return 0; }
    printf '\n'
    sk="$(_sys_trim "$sk")"
    [[ -n "$sk" ]] || { log_err "AccessKey Secret 不能为空。"; return 1; }

    if ! _fw_tty_read enc_ans "上传前使用 AES-256-PBKDF2 加密备份包？(Y/n): "; then return 0; fi
    enc_ans="$(_sys_trim "$enc_ans")"
    if [[ ! "$enc_ans" =~ ^[nN]$ ]]; then
        enc_val="true"
        printf '设置加密密码（留空则保留现有密钥文件，不回显）: '
        IFS= read -r -s enc_pw < /dev/tty || { printf '\n'; return 0; }
        printf '\n'
        if [[ -n "$enc_pw" ]]; then
            printf '再次确认加密密码: '
            IFS= read -r -s enc_pw2 < /dev/tty || { printf '\n'; return 0; }
            printf '\n'
            if [[ "$enc_pw" != "$enc_pw2" ]]; then
                log_err "两次输入的加密密码不一致，已取消。"
                return 1
            fi
            mkdir -p "$VW_DIR"
            printf '%s' "$enc_pw" > "$VW_OSS_ENC_PASS_FILE"
            chmod 600 "$VW_OSS_ENC_PASS_FILE"
            log_ok "已保存加密密钥至 ${VW_OSS_ENC_PASS_FILE}（权限 600，请另外离线牢记该密码！）。"
        elif [[ ! -s "$VW_OSS_ENC_PASS_FILE" ]]; then
            log_err "未找到已有加密密钥文件，请设置加密密码。"
            return 1
        fi
    fi

    mkdir -p "$VW_DIR"
    cat > "$VW_OSS_CONFIG_FILE" <<EOF
[Credentials]
language=CH
endpoint=${ep}
accessKeyID=${ak}
accessKeySecret=${sk}
EOF
    chmod 600 "$VW_OSS_CONFIG_FILE"

    cat > "$VW_OSS_ENV_FILE" <<EOF
OSS_ENABLED=true
OSS_BUCKET=${bk}
OSS_ENDPOINT=${ep}
OSS_PREFIX=${pf}
OSS_ENCRYPT=${enc_val}
OSS_CONFIG=${VW_OSS_CONFIG_FILE}
EOF
    chmod 600 "$VW_OSS_ENV_FILE"

    _vw_write_backup_script || return 1
    log_ok "阿里云 OSS 同步配置已保存（权限 600）。"
    if [[ "$enc_val" == "true" ]]; then
        log_info "解密命令备忘: openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in 备份.tar.gz.enc -out 备份.tar.gz"
    fi
    vw_oss_test_upload
}

vw_oss_test_upload() {
    is_root || { log_err "需要 root 权限。"; return 1; }
    has_cmd ossutil || { log_err "未安装 ossutil。"; return 1; }
    [[ -f "$VW_OSS_ENV_FILE" && -f "$VW_OSS_CONFIG_FILE" ]] || { log_err "尚未配置阿里云 OSS。"; return 1; }

    local bk="" pf="" enc="" latest="" up_file="" up_name="" tmp_enc="" dest=""
    bk="$(_vw_oss_get OSS_BUCKET 2>/dev/null || true)"
    pf="$(_vw_oss_get OSS_PREFIX 2>/dev/null || true)"
    enc="$(_vw_oss_get OSS_ENCRYPT 2>/dev/null || true)"
    pf="${pf#/}"
    [[ -n "$pf" && "$pf" != */ ]] && pf="${pf}/"

    latest=$(find "$VW_BACKUP_DIR" -maxdepth 1 -type f -name 'vw-backup-*.tar.gz' 2>/dev/null | sort -r | head -n1 || true)
    if [[ -z "$latest" ]]; then
        log_info "本地暂无备份，先执行一次完整备份..."
        vw_backup_now
        return $?
    fi

    up_file="$latest"
    up_name="${latest##*/}"
    if [[ "$enc" == "true" ]]; then
        if [[ ! -s "$VW_OSS_ENC_PASS_FILE" ]]; then
            log_err "缺少加密密钥文件: ${VW_OSS_ENC_PASS_FILE}"
            return 1
        fi
        tmp_enc="$(mktemp /tmp/vw-oss-enc.XXXXXX.enc)"
        trap 'rm -f "$tmp_enc"' RETURN
        openssl enc -aes-256-cbc -salt -pbkdf2 -iter 200000 -pass "file:${VW_OSS_ENC_PASS_FILE}" -in "$latest" -out "$tmp_enc" || {
            log_err "加密失败。"
            return 1
        }
        up_file="$tmp_enc"
        up_name="${up_name}.enc"
    fi

    dest="oss://${bk}/${pf}${up_name}"
    log_info "正在测试上传到 ${dest} ..."
    if ossutil -c "$VW_OSS_CONFIG_FILE" cp -f "$up_file" "$dest"; then
        log_ok "OSS 测试上传成功 -> ${dest}"
    else
        log_err "OSS 上传失败，请检查 Endpoint、Bucket 名称、RAM AK/SK 与权限。"
        return 1
    fi
}

vw_oss_list() {
    has_cmd ossutil || { log_err "未安装 ossutil。"; return 1; }
    [[ -f "$VW_OSS_ENV_FILE" && -f "$VW_OSS_CONFIG_FILE" ]] || { log_err "尚未配置阿里云 OSS。"; return 1; }
    local bk="" pf=""
    bk="$(_vw_oss_get OSS_BUCKET 2>/dev/null || true)"
    pf="$(_vw_oss_get OSS_PREFIX 2>/dev/null || true)"
    pf="${pf#/}"
    [[ -n "$pf" && "$pf" != */ ]] && pf="${pf}/"
    print_section "OSS 远端备份列表 (oss://${bk}/${pf})"
    ossutil -c "$VW_OSS_CONFIG_FILE" ls "oss://${bk}/${pf}" || log_err "列举 OSS 对象失败。"
}

vw_oss_toggle() {
    is_root || { log_err "需要 root 权限。"; return 1; }
    [[ -f "$VW_OSS_ENV_FILE" ]] || { log_err "尚未配置阿里云 OSS，请先选择配置。"; return 1; }
    local cur="" next=""
    cur="$(_vw_oss_get OSS_ENABLED 2>/dev/null || true)"
    if [[ "$cur" == "true" ]]; then next="false"; else next="true"; fi
    if grep -q '^OSS_ENABLED=' "$VW_OSS_ENV_FILE"; then
        sed -i "s/^OSS_ENABLED=.*/OSS_ENABLED=${next}/" "$VW_OSS_ENV_FILE"
    else
        printf '\nOSS_ENABLED=%s\n' "$next" >> "$VW_OSS_ENV_FILE"
    fi
    _vw_write_backup_script >/dev/null || true
    log_ok "OSS 自动同步已切换为: ${next}"
}

vw_oss_menu() {
    local ch=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        print_section "阿里云 OSS 异地备份 (ossutil)"
        printf '  ossutil   : %s\n' "$(has_cmd ossutil && (ossutil -v 2>/dev/null || echo 已安装) || echo 未安装)"
        printf '  同步状态  : %b\n' "$(_vw_oss_summary)"
        printf '  配置文件  : %s\n' "$VW_OSS_ENV_FILE"
        print_line "-" 56
        printf '  %b1.%b  配置 / 修改 OSS 参数（Bucket / Endpoint / RAM AK/SK / 加密）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  测试连接并立即上传最新备份\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  开启 / 暂停 OSS 自动同步\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  查看 OSS 远端备份列表\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  安装 / 更新 ossutil\n' "$C_CYAN" "$C_RESET"
        printf '  %b0.%b  返回\n' "$C_CYAN" "$C_RESET"
        print_line "-" 56
        if ! _fw_tty_read ch "请输入选项编号并回车: "; then return 0; fi
        ch="$(_sys_trim "$ch")"
        case "$ch" in
            1) _vw_oss_configure; press_enter ;;
            2) vw_oss_test_upload; press_enter ;;
            3) vw_oss_toggle; press_enter ;;
            4) vw_oss_list; press_enter ;;
            5) _vw_oss_install_tool; press_enter ;;
            0|q|Q|"") return 0 ;;
            *) log_warn "无效选项: $ch"; sleep 1 ;;
        esac
    done
}

vw_menu() {
    local standalone="${1:-}" ch=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        _vw_show_dashboard 0
        printf '  %b1.%b  查看详细状态（健康检查 / 库完整性 / 反代）\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  立即执行一次备份（SQLite 热备份 + 校验）\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  配置自动备份（周期 / 保留份数 / 开关）\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  查看备份列表与日志\n' "$C_CYAN" "$C_RESET"
        printf '  %b5.%b  从备份恢复\n' "$C_CYAN" "$C_RESET"
        printf '  %b6.%b  切换公开注册开关（SIGNUPS_ALLOWED）\n' "$C_CYAN" "$C_RESET"
        printf '  %b7.%b  重启 Vaultwarden 容器\n' "$C_CYAN" "$C_RESET"
        printf '  %b8.%b  查看运行日志（最近 50 行）\n' "$C_CYAN" "$C_RESET"
        printf '  %b9.%b  阿里云 OSS 异地备份（ossutil / 加密 / 测试）\n' "$C_CYAN" "$C_RESET"
        print_line "-" 60
        if [[ "$standalone" == "standalone" ]]; then
            printf '  %bm.%b  切换到 mybox 完整主菜单\n' "$C_CYAN" "$C_RESET"
            printf '  %b0.%b  退出\n' "$C_CYAN" "$C_RESET"
        else
            printf '  %b0.%b  返回主菜单\n' "$C_CYAN" "$C_RESET"
        fi
        print_line "-" 60

        if ! _fw_tty_read ch "请输入选项编号并回车: "; then
            printf '\n'
            return 0
        fi
        ch="$(_sys_trim "$ch")"
        case "$ch" in
            1) [[ -t 1 ]] && clear 2>/dev/null || true; _vw_show_dashboard 1; press_enter ;;
            2) vw_backup_now; press_enter ;;
            3) vw_backup_cron_menu; press_enter ;;
            4) vw_backup_list; press_enter ;;
            5) vw_restore_backup; press_enter ;;
            6) vw_toggle_signups; press_enter ;;
            7) vw_restart; press_enter ;;
            8) vw_logs 50; press_enter ;;
            9) vw_oss_menu ;;
            m|M)
                if [[ "$standalone" == "standalone" ]]; then
                    main_menu
                    return 0
                fi
                ;;
            0|q|Q|exit) return 0 ;;
            "") continue ;;
            *) log_warn "无效选项: ${ch}"; sleep 1 ;;
        esac
    done
}

vw_cli_usage() {
    cat <<EOF
Vaultwarden 密码库状态与自动备份管理

用法:
  mb vw                         进入 Vaultwarden 管理面板（主菜单 6）
  mb vw status                  查看状态面板（含健康检查与数据库完整性）
  mb vw backup [--keep N]       立即执行一次一致性热备份
  mb vw backups                 查看备份列表与最近日志
  mb vw cron-on [keep] [expr]   启用自动备份（默认保留 ${VW_BACKUP_KEEP_DEFAULT} 份，每天 03:30）
  mb vw cron-off                关闭自动备份定时任务
  mb vw restore                 交互式从备份恢复
  mb vw toggle-signups          切换 SIGNUPS_ALLOWED 开关并重建容器
  mb vw restart                 重启 Vaultwarden 容器
  mb vw log [n]                 查看最近 n 行日志（默认 50）
  mb vw oss                     阿里云 OSS 异地备份管理菜单
  mb vw oss-test                测试上传最新备份到 OSS
  mb vw oss-list                查看 OSS 远端备份列表
EOF
}

_dispatch_vw_cmd() {
    if (( $# == 0 )); then
        vw_menu
        return $?
    fi
    local vsub="$1"
    shift || true
    case "$vsub" in
        menu|面板)         vw_menu ;;
        status|状态)       _vw_show_dashboard 1 ;;
        backup|备份)
            local keep=""
            if [[ "${1:-}" == "--keep" ]]; then
                keep="${2:-}"
            elif [[ "${1:-}" == --keep=* ]]; then
                keep="${1#*=}"
            fi
            vw_backup_now "$keep"
            ;;
        backups|list|列表) vw_backup_list ;;
        cron-on|自动备份)
            local keep="${1:-$VW_BACKUP_KEEP_DEFAULT}"
            local expr="${2:-30 3 * * *}"
            _vw_set_cron "$expr" "$keep"
            ;;
        cron-off|关闭备份) _vw_disable_cron ;;
        restore|恢复)      vw_restore_backup ;;
        toggle-signups)    vw_toggle_signups ;;
        restart|重启)      vw_restart ;;
        log|logs|日志)     vw_logs "${1:-50}" ;;
        oss|OSS)           vw_oss_menu ;;
        oss-test)          vw_oss_test_upload ;;
        oss-list)          vw_oss_list ;;
        help|-h|--help)    vw_cli_usage ;;
        *)
            log_err "未知 vw 子命令: ${vsub}"
            vw_cli_usage
            return 1
            ;;
    esac
}

# ============================================================================
# 快捷命令安装 / 自更新 / 卸载
# ============================================================================

shortcut_status() {
    local tags=() inst_real="" bin_dir="${INSTALL_BIN%/*}" fw_bin="$FW_SHORTCUT_BIN" snell_bin="$SNELL_SHORTCUT_BIN"
    if [[ -x "$INSTALL_BIN" ]]; then
        inst_real="$(readlink -f "$INSTALL_BIN" 2>/dev/null || echo "$INSTALL_BIN")"
        tags+=("$SHORT_CMD")
    elif has_cmd "$SHORT_CMD"; then
        local found_bin=""
        found_bin="$(command -v "$SHORT_CMD" 2>/dev/null || true)"
        inst_real="$(readlink -f "$found_bin" 2>/dev/null || echo "$found_bin")"
        bin_dir="${found_bin%/*}"
        fw_bin="${bin_dir}/fw"
        snell_bin="${bin_dir}/snell"
        tags+=("$SHORT_CMD")
    fi
    if [[ -n "$inst_real" && -L "$fw_bin" ]] && [[ "$(readlink -f "$fw_bin" 2>/dev/null || true)" == "$inst_real" ]]; then
        tags+=("fw")
    fi
    if [[ -n "$inst_real" && -L "$snell_bin" ]] && [[ "$(readlink -f "$snell_bin" 2>/dev/null || true)" == "$inst_real" ]]; then
        tags+=("snell")
    fi
    if (( ${#tags[@]} > 0 )); then
        printf '%b已安装%b (%s)' "$C_GREEN" "$C_RESET" "$(IFS='/'; echo "${tags[*]}")"
    else
        printf '%b未安装%b' "$C_YELLOW" "$C_RESET"
    fi
}

_notify_path_hint() {
    local bin_dir="${INSTALL_BIN%/*}"
    case ":${PATH}:" in
        *":${bin_dir}:"*)
            log_info "现在可以在任意目录输入 ${C_YELLOW}${SHORT_CMD}${C_RESET} 启动主菜单，${C_YELLOW}fw${C_RESET} 进入隐身防火墙，或 ${C_YELLOW}snell${C_RESET} 管理 Snell v6。"
            ;;
        *)
            log_warn "目录 ${bin_dir} 当前不在 PATH 中。"
            log_info "请将该行加入 ~/.bashrc 或 ~/.zshrc 后重载："
            printf '  export PATH="%s:$PATH"\n' "$bin_dir"
            ;;
    esac
}

_resolve_fetch_url() {
    local url="$1" fetch_url="$url" latest_sha=""
    if [[ "$url" == "$DEFAULT_SCRIPT_URL" ]] && has_cmd curl; then
        latest_sha="$(curl -fsSL --connect-timeout 8 --max-time 12 \
            -H "Accept: application/vnd.github+json" \
            "https://api.github.com/repos/${SCRIPT_REPO}/commits/${SCRIPT_BRANCH}" 2>/dev/null \
            | awk -F'"' '/"sha"/{print $4; exit}' || true)"
        if [[ "$latest_sha" =~ ^[0-9a-f]{40}$ ]]; then
            printf 'https://raw.githubusercontent.com/%s/%s/mybox.sh' "$SCRIPT_REPO" "$latest_sha"
            return 0
        fi
    fi
    if [[ "$url" == *raw.githubusercontent.com* ]]; then
        if [[ "$url" == *\?* ]]; then
            fetch_url="${url}&t=$(date +%s)"
        else
            fetch_url="${url}?t=$(date +%s)"
        fi
    fi
    printf '%s' "$fetch_url"
}

_install_from_url() {
    local url="$1" bin_dir="${INSTALL_BIN%/*}" tmp="" fetch_url=""
    mkdir -p "$bin_dir" || {
        log_err "创建安装目录失败，请检查权限: ${bin_dir}"
        return 1
    }
    tmp=$(mktemp "${bin_dir}/.${SHORT_CMD}.XXXXXX") || {
        log_err "创建临时文件失败: ${bin_dir}"
        return 1
    }
    fetch_url="$(_resolve_fetch_url "$url")"
    log_info "正在下载: ${fetch_url}"
    if ! download_file "$fetch_url" "$tmp"; then
        rm -f "$tmp"
        log_err "下载失败，请检查网络或 URL 是否正确。"
        return 1
    fi
    sed -i 's/\r$//' "$tmp" 2>/dev/null || true
    if ! head -n1 "$tmp" | grep -q '^#!.*bash'; then
        rm -f "$tmp"
        log_err "下载内容看起来不是有效的 Bash 脚本（可能返回了 404/HTML 页面）。"
        return 1
    fi
    if ! bash -n "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        log_err "下载的脚本未通过语法检查 (bash -n)，已取消覆盖。"
        return 1
    fi
    chmod 755 "$tmp" && mv -f "$tmp" "$INSTALL_BIN" || {
        rm -f "$tmp"
        log_err "写入失败: ${INSTALL_BIN}"
        return 1
    }
    log_ok "已安装/更新快捷命令: ${INSTALL_BIN}"
    _sync_fw_shortcuts
    _sync_snell_shortcuts
    _notify_path_hint
}

install_shortcut() {
    local custom_url="${1:-$SCRIPT_URL}" src="${BASH_SOURCE[0]:-}" bin_dir="${INSTALL_BIN%/*}"

    # 显式传入 URL 或通过 bash <(curl ...) 运行时，走在线下载安装
    if [[ -n "${1:-}" ]]; then
        _install_from_url "$custom_url"
        return $?
    fi

    if [[ -z "$src" || "$src" == /dev/fd/* || "$src" == /proc/self/fd/* || ! -f "$src" ]]; then
        if [[ -n "$SCRIPT_URL" ]]; then
            _install_from_url "$SCRIPT_URL"
            return $?
        fi
        log_err "当前是通过 bash <(curl ...) 运行，且尚未配置 SCRIPT_URL。"
        log_info "你可以二选一："
        printf '  1. 直接带 URL 安装: mb install <你的GitHub_Raw地址>\n'
        printf '  2. 或编辑 mybox.sh 顶部填入 SCRIPT_URL 后再一键运行\n'
        return 1
    fi

    if [[ "$src" -ef "$INSTALL_BIN" ]]; then
        log_ok "当前已从快捷命令路径运行: ${INSTALL_BIN}"
        _sync_fw_shortcuts
        _sync_snell_shortcuts
        if [[ -n "$SCRIPT_URL" ]]; then
            log_info "如需在线更新，请执行: ${SHORT_CMD} self-update"
        fi
        return 0
    fi

    mkdir -p "$bin_dir" || {
        log_err "创建安装目录失败，请检查权限: ${bin_dir}"
        return 1
    }

    if ! cp -f "$src" "$INSTALL_BIN" || ! chmod 755 "$INSTALL_BIN"; then
        log_err "安装快捷命令失败: ${INSTALL_BIN}"
        return 1
    fi

    log_ok "快捷命令已安装: ${INSTALL_BIN}（单文件，无需 lib 目录）"
    _sync_fw_shortcuts
    _sync_snell_shortcuts
    _notify_path_hint
}

self_update() {
    local url="" force=0 dry_run=0
    while (( $# > 0 )); do
        case "$1" in
            --force|-f)   force=1 ;;
            --dry-run|-n) dry_run=1 ;;
            *)            url="$1" ;;
        esac
        shift
    done
    url="${url:-$SCRIPT_URL}"

    print_section "更新脚本"
    print_kv "当前版本:" "v${TOOL_VERSION}"
    print_kv "更新地址:" "$url"
    print_line "-" 52

    if [[ -z "$url" ]]; then
        log_warn "尚未配置 SCRIPT_URL。"
        log_info "用法: ${SHORT_CMD} self-update <你的GitHub_Raw地址>"
        return 1
    fi

    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b 查询最新 commit SHA 绕过 CDN 缓存 -> 下载校验 -> 原子替换 %s 并同步 fw/vps-init/snell 软链\n' "$C_YELLOW" "$C_RESET" "$INSTALL_BIN"
        log_ok "演练完成（未执行更新）。"
        return 0
    fi

    local bin_dir="${INSTALL_BIN%/*}" tmp="" remote_ver="" fetch_url="" src="${BASH_SOURCE[0]:-}" ans=""
    fetch_url="$(_resolve_fetch_url "$url")"

    tmp=$(mktemp /tmp/mybox-update.XXXXXX) || { log_err "创建临时文件失败。"; return 1; }

    log_info "正在从远端拉取最新版本..."
    if ! download_file "$fetch_url" "$tmp"; then
        rm -f "$tmp"
        log_err "下载失败，请检查网络连接或 GitHub 地址是否可访问。"
        return 1
    fi
    sed -i 's/\r$//' "$tmp" 2>/dev/null || true

    if ! head -n1 "$tmp" | grep -q '^#!.*bash'; then
        rm -f "$tmp"
        log_err "下载内容不是有效的 Bash 脚本（可能返回了 404/HTML 页面）。"
        return 1
    fi

    if ! bash -n "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        log_err "远端脚本未通过语法检查 (bash -n)，已取消更新。"
        return 1
    fi

    remote_ver=$(awk -F'"' '/^TOOL_VERSION="/{print $2; exit}' "$tmp")
    print_kv "远端版本:" "${remote_ver:+v}${remote_ver:-未知}"

    local same_hash=0
    if [[ -f "$INSTALL_BIN" ]] && has_cmd sha256sum; then
        if [[ "$(sha256sum "$INSTALL_BIN" | awk '{print $1}')" == "$(sha256sum "$tmp" | awk '{print $1}')" ]]; then
            same_hash=1
        fi
    fi

    if [[ -n "$remote_ver" && "$remote_ver" == "$TOOL_VERSION" ]] && (( same_hash && ! force )); then
        rm -f "$tmp"
        _sync_fw_shortcuts
        _sync_snell_shortcuts
        log_ok "当前已是最新版本 v${TOOL_VERSION}，无需更新。"
        return 0
    elif [[ -n "$remote_ver" && "$remote_ver" == "$TOOL_VERSION" ]] && (( ! force )); then
        if [[ -t 0 ]]; then
            read -r -p "版本号同为 v${TOOL_VERSION}（文件内容有变更），是否覆盖更新？(Y/n): " ans || { rm -f "$tmp"; return 0; }
            if [[ "$ans" =~ ^[nN]$ ]]; then
                rm -f "$tmp"
                log_info "已保持当前版本。"
                return 0
            fi
        fi
    elif [[ -n "$remote_ver" && "$remote_ver" != "$TOOL_VERSION" ]] && (( ! force )); then
        local highest=""
        highest=$(printf '%s\n%s\n' "$TOOL_VERSION" "$remote_ver" | sort -V | tail -n 1)
        if [[ "$highest" == "$TOOL_VERSION" ]]; then
            log_warn "远端版本 v${remote_ver} 低于当前版本 v${TOOL_VERSION}（可能 GitHub CDN 尚未刷新或尚未推送新版）。"
            if [[ -t 0 ]]; then
                read -r -p "是否仍要强制降级覆盖？(y/N): " ans || { rm -f "$tmp"; return 0; }
                if [[ ! "$ans" =~ ^[yY]$ ]]; then
                    rm -f "$tmp"
                    log_info "已阻止降级，保持当前版本 v${TOOL_VERSION}。"
                    return 0
                fi
            else
                rm -f "$tmp"
                log_info "已阻止自动降级（如需强制覆盖请加 --force）。"
                return 0
            fi
        fi
    fi

    mkdir -p "$bin_dir" || { rm -f "$tmp"; log_err "创建目录失败: ${bin_dir}"; return 1; }
    chmod 755 "$tmp" || { rm -f "$tmp"; return 1; }
    mv -f "$tmp" "$INSTALL_BIN" || { rm -f "$tmp"; log_err "更新写入失败: ${INSTALL_BIN}"; return 1; }

    if [[ -n "$src" && "$src" != /dev/fd/* && "$src" != /proc/self/fd/* && -f "$src" && ! "$src" -ef "$INSTALL_BIN" ]]; then
        cp -f "$INSTALL_BIN" "$src" && chmod 755 "$src" 2>/dev/null && log_info "已同步更新本地脚本: ${src}" || true
    fi

    log_ok "脚本已更新: v${TOOL_VERSION} -> v${remote_ver:-最新} (${INSTALL_BIN})"
    _sync_fw_shortcuts
    _sync_snell_shortcuts
    _notify_path_hint
    return 0
}

uninstall_shortcut() {
    local removed=0 inst_real=""
    inst_real="$(readlink -f "$INSTALL_BIN" 2>/dev/null || echo "$INSTALL_BIN")"
    local link
    for link in "$FW_SHORTCUT_BIN" "$FW_LEGACY_BIN" "$SNELL_SHORTCUT_BIN" "$SNELL_ALT_BIN"; do
        if [[ -L "$link" ]]; then
            local target=""
            target="$(readlink -f "$link" 2>/dev/null || true)"
            if [[ "$target" == "$inst_real" || "$(readlink "$link" 2>/dev/null || true)" == "$INSTALL_BIN" ]]; then
                rm -f "$link" && log_ok "已删除快捷软链: ${link}" && removed=1
            fi
        fi
    done
    if [[ -e "$INSTALL_BIN" || -L "$INSTALL_BIN" ]]; then
        rm -f "$INSTALL_BIN" && log_ok "已删除快捷命令: ${INSTALL_BIN}" && removed=1
    fi
    if (( removed == 0 )); then
        log_info "未发现已安装的快捷命令: ${INSTALL_BIN}"
    fi
}

# ============================================================================
# 帮助与交互主菜单
# ============================================================================

# 99. 强制重启服务器
sys_force_reboot() {
    local dry_run=0 confirm=""
    while (( $# > 0 )); do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) log_warn "忽略未知参数: $1" ;;
        esac
        shift
    done

    if (( ! dry_run )) && ! is_root; then
        log_err "该功能需要 root 权限运行，请使用 sudo 或切换到 root 用户。"
        return 1
    fi

    print_section "强制重启服务器"
    log_warn "强制重启会立即断开所有连接并跳过常规服务优雅停止流程，可能导致未保存数据丢失。"

    if (( dry_run )); then
        printf '  %b[DRY-RUN]%b sync && (reboot -f || systemctl reboot --force || /sbin/reboot -f)\n' "$C_YELLOW" "$C_RESET"
        log_ok "演练完成（未执行重启）。"
        return 0
    fi

    if [[ -t 0 ]]; then
        read -r -p "确认立即强制重启服务器？(y/N): " confirm || return 0
        if [[ ! "$confirm" =~ ^[yY]$ ]]; then
            log_info "已取消重启。"
            return 0
        fi
    fi

    log_warn "正在同步磁盘缓存并强制重启服务器..."
    has_cmd sync && sync || true
    if has_cmd reboot; then
        reboot -f
    elif has_cmd systemctl; then
        systemctl reboot --force
    elif [[ -x /sbin/reboot ]]; then
        /sbin/reboot -f
    elif [[ -w /proc/sysrq-trigger ]]; then
        echo b > /proc/sysrq-trigger
    else
        log_err "未找到可用的强制重启方式。"
        return 1
    fi
}

show_help() {
    cat <<EOF
${TOOL_NAME} v${TOOL_VERSION} - 个人 DIY 服务器管理工具箱（单文件版）

用法:
  ${SHORT_CMD}                        启动交互式菜单
  ${SHORT_CMD} sys                    1. 系统管理（默认进菜单）
  ${SHORT_CMD} info [--no-ip]         系统信息查询（--no-ip 跳过公网 IP 探测）
  ${SHORT_CMD} update [--dry-run]     系统更新（--dry-run 仅预览命令）
  ${SHORT_CMD} clean [--dry-run]      系统清理（--dry-run 仅预览，可选 --rebuild-db）
  ${SHORT_CMD} passwd [user]          修改登录密码（默认 root）
  ${SHORT_CMD} root-pw [--dry-run]    开启 root 密码登录（保留密钥登录）
  ${SHORT_CMD} ssh-port [port]        修改 SSH 连接端口（自动校验与回滚）
  ${SHORT_CMD} hostname [name]        修改主机名
  ${SHORT_CMD} tz [timezone]          修改系统时区
  ${SHORT_CMD} zram [SIZE|off|status] 开启 / 调整 / 关闭 ZRAM 交换空间（默认 1G）
  ${SHORT_CMD} net [子命令]           2. 网络管理（默认进菜单）
     子命令: status | kernel | bbr-on | bbr-off | del-kernel
             ipv6-on | ipv6-off | dns [google|cloudflare|cisco|unlock]
             fw-on | fw-off | fw-stealth
  ${SHORT_CMD} web                    3. 网站管理（默认进菜单）
  ${SHORT_CMD} docker [子命令]        Docker 管理（默认进菜单）
     子命令: install | status | ps | img | net | vol | prune
             ipv6-on | ipv6-off | uninstall
  ${SHORT_CMD} proxy [子命令]         反向代理 Caddy [仅 KVM]（默认进菜单）
     子命令: status | install | add <域名> [IP] <端口> [--http|--cert/--key]
             list | del <域名> | reload | renew [域名|all]
             cert <域名> [--auto|--cert <crt> --key <key>] | uninstall
  ${SHORT_CMD} fw [子命令|旧版参数]   4. 防火墙与隐身加固（也可直接运行 fw / vps-init）
     子命令: menu | status | init | verify | rules | clean-dirty | migrate | reset
     旧参数: --allow-ip / --allow-asn / --asn-ports / --only-firewall / --dry-run 等
  ${SHORT_CMD} snell [子命令]         5. Snell v6 代理节点（也可直接运行 snell）
     子命令: menu | status | install | info | port | restart | log [n]
             update [ver] | takeover [port] | migrate | uninstall
  ${SHORT_CMD} vw [子命令]            6. Vaultwarden 密码库（状态 / 自动备份 / 恢复）
     子命令: menu | status | backup | backups | cron-on [keep] [expr]
             cron-off | restore | toggle-signups | restart | log [n]
  ${SHORT_CMD} install [URL]          安装/更新快捷命令 (${INSTALL_BIN}，并同步 fw/vps-init/snell)
  ${SHORT_CMD} self-update [URL]      88. 从 GitHub 检查并更新脚本自身（支持 --force/--dry-run）
  ${SHORT_CMD} uninstall              卸载快捷命令
  ${SHORT_CMD} reboot [--dry-run]     99. 强制重启服务器
  ${SHORT_CMD} version                显示版本号
  ${SHORT_CMD} help                   显示本帮助

中文别名:
  ${SHORT_CMD} 系统管理               同 sys
  ${SHORT_CMD} 系统信息               同 info
  ${SHORT_CMD} 更新                   同 update
  ${SHORT_CMD} 清理                   同 clean
  ${SHORT_CMD} 改密码                 同 passwd
  ${SHORT_CMD} root密码               同 root-pw
  ${SHORT_CMD} 改端口                 同 ssh-port
  ${SHORT_CMD} 主机名                 同 hostname
  ${SHORT_CMD} 时区                   同 tz
  ${SHORT_CMD} 交换                   同 zram
  ${SHORT_CMD} 网络管理 / bbr         同 net
  ${SHORT_CMD} 网站管理               同 web
  ${SHORT_CMD} 容器                   同 docker
  ${SHORT_CMD} 反代                   同 proxy
  ${SHORT_CMD} 防火墙 / 隐身          同 fw
  ${SHORT_CMD} 节点                   同 snell
  ${SHORT_CMD} 密码库                 同 vw
  ${SHORT_CMD} 强制重启 / 重启        同 reboot
  ${SHORT_CMD} 安装                   同 install
  ${SHORT_CMD} 卸载                   同 uninstall
  ${SHORT_CMD} 版本                   同 version
  ${SHORT_CMD} 帮助                   同 help
EOF
}

show_banner() {
    printf '%b' "$C_CYAN"
    cat <<'EOF'
 __  __       ____
|  \/  |_   _| __ )  _____  __
| |\/| | | | |  _ \ / _ \ \/ /
| |  | | |_| | |_) | (_) >  <
|_|  |_|\__, |____/ \___/_/\_\
        |___/
EOF
    printf '%b' "$C_RESET"
    printf '  %b%s%b v%s   快捷命令: %s\n' "$C_BOLD" "$TOOL_NAME" "$C_RESET" "$TOOL_VERSION" "$(shortcut_status)"
    print_line "-" 52
}

main_menu() {
    local choice=""
    while true; do
        [[ -t 1 ]] && clear 2>/dev/null || true
        show_banner
        printf '  %b1.%b  系统管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b2.%b  网络管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b3.%b  网站管理\n' "$C_CYAN" "$C_RESET"
        printf '  %b4.%b  防火墙与隐身加固 %b(nftables / 白名单 / ASN / 一键初始化)%b\n' "$C_CYAN" "$C_RESET" "$C_GRAY" "$C_RESET"
        printf '  %b5.%b  Snell v6 代理节点 %b(安装 / 节点配置 / 内核更新 / 日志)%b\n' "$C_CYAN" "$C_RESET" "$C_GRAY" "$C_RESET"
        printf '  %b6.%b  Vaultwarden 密码库 %b(状态 / 自动备份 / 恢复 / 注册开关)%b\n' "$C_CYAN" "$C_RESET" "$C_GRAY" "$C_RESET"
        print_line "-" 52
        printf '  %b9.%b  安装/更新快捷命令 (%s / fw / snell)\n' "$C_CYAN" "$C_RESET" "$SHORT_CMD"
        printf '  %b88.%b 更新脚本\n' "$C_CYAN" "$C_RESET"
        printf '  %b99.%b %b强制重启服务器%b\n' "$C_RED" "$C_RESET" "$C_YELLOW" "$C_RESET"
        printf '  %b0.%b  退出脚本\n' "$C_CYAN" "$C_RESET"
        print_line "-" 52

        printf '请输入选项编号并回车: '
        if ! read -r choice; then
            printf '\n'
            exit 0
        fi
        # 兼容 Windows CRLF (\r\n) 及前后多余空格
        choice=$(_sys_trim "$choice")

        case "$choice" in
            1)
                sys_menu
                ;;
            2)
                net_menu
                ;;
            3)
                web_menu
                ;;
            4)
                fw_menu
                ;;
            5)
                snell_menu
                ;;
            6)
                vw_menu
                ;;
            9)
                install_shortcut
                press_enter
                ;;
            88)
                self_update
                press_enter
                if [[ -x "$INSTALL_BIN" && -t 0 ]]; then
                    exec "$INSTALL_BIN"
                fi
                ;;
            99)
                sys_force_reboot
                press_enter
                ;;
            0|q|Q|exit)
                exit 0
                ;;
            "")
                continue
                ;;
            *)
                log_warn "无效选项: ${choice}（请输入 1 / 2 / 3 / 4 / 5 / 6 / 9 / 88 / 99 / 0 后回车）"
                sleep 1
                ;;
        esac
    done
}

_dispatch_fw_cmd() {
    if (( $# == 0 )); then
        fw_menu
        return $?
    fi
    if [[ "$1" == -* ]]; then
        fw_cli_legacy "$@"
        return $?
    fi
    local fsub="$1"
    shift || true
    case "$fsub" in
        menu|面板)          fw_menu ;;
        status|状态)        _fw_show_dashboard ;;
        init|初始化)        fw_quick_init ;;
        verify|验收)        fw_verify_summary ;;
        rules|规则)         nft list tables 2>/dev/null || true; printf '\n'; nft list ruleset 2>/dev/null || log_err "读取 nftables 规则失败。" ;;
        clean-dirty|清脏表)
            if ! is_root; then log_err "需要 root 权限运行。"; return 1; fi
            if [[ -f /etc/nftables.conf ]]; then
                nft -c -f /etc/nftables.conf || return 1
                if has_cmd systemctl; then
                    systemctl reload nftables || systemctl restart nftables
                elif has_cmd rc-service && [[ -f /etc/init.d/nftables ]]; then
                    _fw_openrc_sync_nft_conf || true
                    if rc-service nftables status >/dev/null 2>&1; then
                        rc-service nftables reload || rc-service nftables restart
                    else
                        rc-service nftables start
                    fi
                else
                    nft -f /etc/nftables.conf
                fi
                _fw_clean_legacy_iptables
                log_ok "已重载 /etc/nftables.conf 并清除外部脏表。"
                nft list tables
            else
                log_err "未找到 /etc/nftables.conf。"
                return 1
            fi
            ;;
        migrate|迁移)       fw_migrate_legacy ;;
        reset|还原)         fw_reset_menu ;;
        mb|main|主菜单)     main_menu ;;
        update|self-update) self_update "$@" ;;
        uninstall)          uninstall_shortcut ;;
        help|-h|--help)     fw_cli_usage ;;
        *)
            log_err "未知 fw 子命令: ${fsub}"
            fw_cli_usage
            return 1
            ;;
    esac
}

main() {
    # 兼容通过 fw / vps-init / snell 软链直接启动
    local invoked_as="${0##*/}"
    if [[ "$invoked_as" == "fw" || "$invoked_as" == "vps-init" ]]; then
        if (( $# == 0 )); then
            fw_menu standalone
            return $?
        fi
        _dispatch_fw_cmd "$@"
        return $?
    fi
    if [[ "$invoked_as" == "snell" ]]; then
        if (( $# == 0 )); then
            if [[ "${SB_NONINTERACTIVE:-0}" == "1" ]]; then
                if [[ -s "$SNELL_CONF" ]]; then
                    snell_show_info
                else
                    snell_install
                fi
                return $?
            fi
            snell_menu standalone
            return $?
        fi
        _dispatch_snell_cmd "$@"
        return $?
    fi

    if (( $# == 0 )); then
        main_menu
        return $?
    fi

    local cmd="$1"
    shift
    case "$cmd" in
        sys|系统管理)
            sys_menu
            ;;
        info|sysinfo|系统信息)
            show_system_info "$@"
            ;;
        update|更新)
            sys_update "$@"
            ;;
        clean|清理)
            sys_clean "$@"
            ;;
        passwd|password|改密码)
            sys_change_passwd "$@"
            ;;
        root-pw|rootpw|root密码)
            sys_enable_root_passwd "$@"
            ;;
        ssh-port|sshport|改端口)
            sys_change_ssh_port "$@"
            ;;
        hostname|主机名)
            sys_change_hostname "$@"
            ;;
        tz|time|timezone|时区)
            sys_change_timezone "$@"
            ;;
        zram|交换)
            sys_zram_configure "$@"
            ;;
        net|bbr|网络管理)
            local sub="${1:-menu}"
            shift || true
            case "$sub" in
                menu)              net_menu ;;
                status)            _net_show_status ;;
                kernel)            net_update_kernel "$@" ;;
                bbr-on)            net_bbr_enable "$@" ;;
                bbr-off)           net_bbr_disable "$@" ;;
                del-kernel)        net_delete_kernel "$@" ;;
                ipv6-on)           net_ipv6_enable "$@" ;;
                ipv6-off)          net_ipv6_disable "$@" ;;
                fw-on)             net_fw_enable "$@" ;;
                fw-off)            net_fw_disable "$@" ;;
                fw-stealth|stealth) fw_menu ;;
                dns)
                    if (( $# == 0 )); then
                        net_dns_menu
                    else
                        net_dns_apply "$@"
                    fi
                    ;;
                *)
                    log_err "未知 net 子命令: ${sub}"
                    show_help
                    return 1
                    ;;
            esac
            ;;
        fw|stealth|firewall|防火墙|隐身)
            _dispatch_fw_cmd "$@"
            ;;
        snell|snell-v6|节点)
            _dispatch_snell_cmd "$@"
            ;;
        vw|vaultwarden|密码库)
            _dispatch_vw_cmd "$@"
            ;;
        web|网站管理)
            web_menu
            ;;
        proxy|反代)
            local psub="${1:-menu}"
            shift || true
            case "$psub" in
                menu)              proxy_menu ;;
                status|状态)       _proxy_status_summary ;;
                install|安装)      proxy_install_caddy "$@" ;;
                add|添加)          proxy_add "$@" ;;
                list|ls|列表)      proxy_list ;;
                del|delete|删除)   proxy_delete "$@" ;;
                reload|重载)       proxy_reload "$@" ;;
                renew|续期)        proxy_renew_cert "$@" ;;
                cert|证书)         proxy_switch_cert "$@" ;;
                uninstall|卸载)    proxy_uninstall "$@" ;;
                *)
                    log_err "未知 proxy 子命令: ${psub}"
                    show_help
                    return 1
                    ;;
            esac
            ;;
        docker|容器)
            local dsub="${1:-menu}"
            shift || true
            case "$dsub" in
                menu)              docker_menu ;;
                install|安装)      docker_install "$@" ;;
                status|状态)       docker_global_status ;;
                ps|容器)           docker_containers_menu ;;
                img|image|镜像)    docker_images_menu ;;
                net|网络)          docker_networks_menu ;;
                vol|volume|卷)     docker_volumes_menu ;;
                prune|清理)        docker_prune "$@" ;;
                ipv6-on)           docker_ipv6_toggle on "$@" ;;
                ipv6-off)          docker_ipv6_toggle off "$@" ;;
                uninstall|卸载)    docker_uninstall "$@" ;;
                *)
                    log_err "未知 docker 子命令: ${dsub}"
                    show_help
                    return 1
                    ;;
            esac
            ;;
        install|shortcut|安装)
            install_shortcut "$@"
            ;;
        self-update|upgrade-self|脚本更新)
            self_update "$@"
            ;;
        uninstall|卸载)
            uninstall_shortcut "$@"
            ;;
        reboot|force-reboot|强制重启|重启)
            sys_force_reboot "$@"
            ;;
        version|-v|--version|版本)
            printf '%s v%s\n' "$TOOL_NAME" "$TOOL_VERSION"
            ;;
        help|-h|--help|帮助)
            show_help
            ;;
        *)
            log_err "未知命令: ${cmd}"
            printf '\n'
            show_help
            return 1
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" || "${BASH_SOURCE[0]:-}" == /dev/fd/* || "${BASH_SOURCE[0]:-}" == /proc/self/fd/* ]]; then
    main "$@"
fi
