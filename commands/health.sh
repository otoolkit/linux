#!/usr/bin/env bash
#
# health 子命令：系统健康巡检（只读）。
# 范围：all|disk|inode|mem|load|swap|svc|time|user|reboot|cert|dns|conn|zombie|fd|raid|oom
# 退出码：0=无故障（可有告警），1=存在 FAIL 项。报告打到 stdout，进度到 stderr。

cmd_health() {
  local __scope="" __json="" __drc=0

  cli_opt_init
  cli_opt __json --json -j
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __scope=${SK_OPTS_LEFT[0]:-all}

  # --json 模式：明细行走 stderr，stdout 只留 JSON（机器可读不许被日志污染）
  # 注意：{ } 不是子shell，__drc 的赋值在大括号里也出得来
  if [ -n "$__json" ]; then
    {
      lin_check_begin "系统健康巡检 ($__scope)"
      _lin_health_dispatch "$__scope" || __drc=$?
    } >&2
    if [ "$__drc" -ne 0 ]; then
      return "$__drc"
    fi
    lin_check_summary_json
    if [ "${LIN_CHK_FAIL:-0}" -gt 0 ]; then
      return "$SK_ERR"
    fi
    return 0
  fi

  lin_check_begin "系统健康巡检 ($__scope)"
  _lin_health_dispatch "$__scope" || __drc=$?
  if [ "$__drc" -ne 0 ]; then
    return "$__drc"
  fi
  lin_check_end
}

# _lin_health_dispatch SCOPE —— 按范围跑检查项
_lin_health_dispatch() {
  local __scope=${1:-all}
  case "$__scope" in
    all)
      health_disk || true
      health_inode || true
      health_security || true
      health_mem || true
      health_load || true
      health_swap || true
      health_svc || true
      health_time || true
      health_user || true
      health_reboot || true
      health_cert || true
      health_dns || true
      health_conn || true
      health_zombie || true
      health_fd || true
      health_raid || true
      health_oom || true
      ;;
    disk) health_disk || true ;;
    inode) health_inode || true ;;
    mem) health_mem || true ;;
    load) health_load || true ;;
    swap) health_swap || true ;;
    svc) health_svc || true ;;
    time) health_time || true ;;
    user) health_user || true ;;
    reboot) health_reboot || true ;;
    security) health_security || true ;;
    cert) health_cert || true ;;
    dns) health_dns || true ;;
    conn) health_conn || true ;;
    zombie) health_zombie || true ;;
    fd) health_fd || true ;;
    raid) health_raid || true ;;
    oom) health_oom || true ;;
    *)
      lin_suggest_action "${__scope}" all disk inode mem load swap svc time user reboot security cert dns conn zombie fd raid oom
      return "$SK_USAGE"
      ;;
  esac
  return 0
}

# health_disk —— 各挂载点使用率（阈值可配）
health_disk() {
  local __warn="" __mp="" __pct="" __bad=0 __n=0
  __warn=$(lin_conf HEALTH_DISK_THRESHOLD "85")

  while IFS= read -r __mp; do
    [ -z "$__mp" ] && continue
    # 跳过伪文件系统、设备卷与 macOS 模拟器/cryptexd 挂载
    case "$__mp" in
      /proc/* | /sys/* | /dev | /dev/* | /run | /run/* | /snap/* | /boot/efi) continue ;;
      /private/var/run/com.apple.security.cryptexd/*) continue ;;
    esac
    # 非绝对路径的行是 df 表头/解析残片（挂载点带空格时被 awk 切碎），跳过
    case "$__mp" in
      /*) ;;
      *) continue ;;
    esac
    __n=$((__n + 1))
    __pct=$(lin_percent_used "$__mp" || true)
    if ! lin_is_number "$__pct"; then
      lin_check_skip "磁盘 $__mp 无法读取使用率"
      continue
    fi
    if [ "$__pct" -ge "$__warn" ]; then
      __bad=$((__bad + 1))
      lin_check_fail "磁盘将满: $__mp 已用 ${__pct}%（阈值 ${__warn}%）"
    elif [ "$__pct" -ge $((__warn - 10)) ]; then
      lin_check_warn "磁盘偏高: $__mp 已用 ${__pct}%（阈值 ${__warn}%）"
    else
      lin_check_ok "磁盘正常: $__mp 已用 ${__pct}%"
    fi
  done < <(df -P 2>/dev/null | awk 'NR>1 {mp=""; for(i=6;i<=NF;i++) mp=mp (i>6?" ":"") $i; print mp}' | sort -u)

  if [ "$__n" -eq 0 ]; then
    lin_check_skip "磁盘检查: df 无输出"
  fi
  return 0
}

# health_mem —— 内存可用率
health_mem() {
  local __warn="" __pct="" __avail_kb="" __total_kb=""
  __warn=$(lin_conf HEALTH_MEM_THRESHOLD "85")

  if [ -r /proc/meminfo ]; then
    __total_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    __avail_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    if lin_is_number "$__total_kb" && [ "$__total_kb" -gt 0 ] && lin_is_number "$__avail_kb"; then
      __pct=$((100 - 100 * __avail_kb / __total_kb))
      if [ "$__pct" -ge "$__warn" ]; then
        lin_check_fail "内存紧张: 已用 ${__pct}%（阈值 ${__warn}%）"
      elif [ "$__pct" -ge $((__warn - 10)) ]; then
        lin_check_warn "内存偏高: 已用 ${__pct}%（阈值 ${__warn}%）"
      else
        lin_check_ok "内存正常: 已用 ${__pct}%"
      fi
      return 0
    fi
  fi

  # 非 Linux（macOS）：用 vm_stat 粗算
  if os_has_cmd vm_stat; then
    local __pages __total
    __pages=$(vm_stat 2>/dev/null | awk '/Pages active/ {print $3}' | tr -d '.')
    __total=$(sysctl -n hw.memsize 2>/dev/null || printf '0')
    lin_is_number "$__pages" || __pages=0
    if [ "${__total:-0}" -gt 0 ] 2>/dev/null; then
      __pct=$((100 * __pages * 4096 / __total))
      if [ "$__pct" -ge "$__warn" ]; then
        lin_check_warn "内存偏高: 已用约 ${__pct}%（阈值 ${__warn}%，macOS 估算）"
      else
        lin_check_ok "内存正常: 已用约 ${__pct}%（macOS 估算）"
      fi
      return 0
    fi
  fi

  lin_check_skip "内存检查: 无法读取 meminfo"
  return 0
}

# health_load —— 负载 vs 核数（1 分钟负载 > 核数 × 1.5 告警，× 3 fail）
health_load() {
  local __load1="" __cores="" __load_str=""
  lin_load_avg __load_str
  __load1=$(printf '%s' "$__load_str" | awk '{print $1}')
  if [ -r /proc/cpuinfo ]; then
    __cores=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || printf '1')
  else
    __cores=$(sysctl -n hw.ncpu 2>/dev/null || printf '1')
  fi
  if ! lin_is_number "$__cores" || [ "$__cores" -eq 0 ]; then
    __cores=1
  fi

  # 负载可能是小数：乘 100 转整数比较
  local __l100=""
  __l100=$(awk -v v="${__load1:-0}" 'BEGIN {printf "%d", v * 100}')
  if ! lin_is_number "$__l100"; then
    lin_check_skip "负载检查: 无法读取 loadavg"
    return 0
  fi

  local __warn_at=$((__cores * 150)) __fail_at=$((__cores * 300))
  if [ "$__l100" -ge "$__fail_at" ]; then
    lin_check_fail "负载过高: 1m=${__load1}，核数 ${__cores}（fail 线 $((__fail_at / 100))）"
  elif [ "$__l100" -ge "$__warn_at" ]; then
    lin_check_warn "负载偏高: 1m=${__load1}，核数 ${__cores}（warn 线 $((__warn_at / 100))）"
  else
    lin_check_ok "负载正常: 1m=${__load1} / ${__cores} 核"
  fi
  return 0
}

# health_swap —— swap 使用率（没配 swap 就 skip）
health_swap() {
  local __warn="" __total="" __free="" __pct=""
  __warn=$(lin_conf HEALTH_SWAP_THRESHOLD "80")

  if [ -r /proc/meminfo ]; then
    __total=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    __free=$(awk '/^SwapFree:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    if ! lin_is_number "$__total" || [ "$__total" -eq 0 ]; then
      lin_check_skip "swap 检查: 未配置 swap"
      return 0
    fi
    __pct=$((100 - 100 * __free / __total))
    if [ "$__pct" -ge "$__warn" ]; then
      lin_check_fail "swap 使用过高: ${__pct}%（阈值 ${__warn}%）"
    else
      lin_check_ok "swap 正常: ${__pct}%"
    fi
    return 0
  fi

  lin_check_skip "swap 检查: 非 Linux"
  return 0
}

# health_svc —— 服务管理器状态（systemd 看 failed units；launchd 看不出就 skip）
health_svc() {
  local __mgr=""
  __mgr=$(lin_svc_manager)
  case "$__mgr" in
    systemd)
      local __failed="" __n=0
      __failed=$(systemctl --failed --no-legend --no-pager 2>/dev/null | awk '{print $1}')
      while IFS= read -r __n; do
        [ -z "$__n" ] && continue
        lin_check_fail "服务异常: $__n"
      done <<<"$__failed"
      if [ -z "$__failed" ]; then
        lin_check_ok "systemd 无 failed 单元"
      fi
      ;;
    launchd)
      lin_check_skip "服务检查: launchd 无 failed 概念（macOS）"
      ;;
    *)
      lin_check_skip "服务检查: 本机无 systemd"
      ;;
  esac
  return 0
}

# health_time —— 时间偏差（有 chrony/ntpdate 就查，没有就 skip）
health_time() {
  if os_has_cmd chronyc; then
    local __str=""
    __str=$(chronyc tracking 2>/dev/null | awk -F': ' '/System clock/ {print $2}')
    if [ -n "$__str" ]; then
      lin_check_ok "时间同步(chrony): $__str"
      return 0
    fi
  fi
  if os_has_cmd timedatectl; then
    local __sync=""
    __sync=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)
    if [ "$__sync" = "yes" ]; then
      lin_check_ok "时间同步(timedatectl): NTP synchronized"
      return 0
    fi
    if [ "$__sync" = "no" ]; then
      lin_check_warn "时间未同步 NTP"
      return 0
    fi
  fi
  lin_check_skip "时间同步检查: 无 chrony/timedatectl"
  return 0
}

# health_user —— 当前登录用户与 root 状态（只读）
health_user() {
  local __uid
  __uid=$(id -u 2>/dev/null || printf '1000')
  if [ "$__uid" = "0" ]; then
    lin_check_ok "以 root 运行"
  else
    lin_check_ok "以普通用户运行 (uid=$__uid)"
  fi
  local __sudoers=""
  if [ -f /etc/sudoers ] && [ -r /etc/sudoers ]; then
    __sudoers=$(grep -m1 -E '^[^#]*ALL=\(ALL\) ALL' /etc/sudoers 2>/dev/null || true)
    if [ -n "$__sudoers" ]; then
      lin_check_ok "sudoers 可读"
    fi
  fi
  local __nologin=""
  __nologin=$(who 2>/dev/null | wc -l | tr -d ' ')
  lin_check_ok "当前登录会话: ${__nologin:-0}"
  return 0
}

# health_inode —— inode 使用率（小文件爆炸比容量先满）
# 列布局 BSD/GNU 不同，与 commands/disk.sh 的 disk_inode 同一分派逻辑。
health_inode() {
  local __warn=""
  __warn=$(lin_conf HEALTH_DISK_THRESHOLD "85")

  local __line="" __mp="" __pct="" __n=0
  while IFS= read -r __line; do
    [ -z "$__line" ] && continue
    if [ "$(os_name)" = "darwin" ]; then
      __mp=$(printf '%s\n' "$__line" | awk '{mp=""; for(i=9;i<=NF;i++) mp=mp (i>9?" ":"") $i; print mp}')
      __pct=$(printf '%s\n' "$__line" | awk '{gsub(/%/,"",$8); print $8}')
    else
      __mp=$(printf '%s\n' "$__line" | awk '{mp=""; for(i=6;i<=NF;i++) mp=mp (i>6?" ":"") $i; print mp}')
      __pct=$(printf '%s\n' "$__line" | awk '{gsub(/%/,"",$5); print $5}')
    fi
    case "$__mp" in
      /proc/* | /sys/* | /dev | /dev/* | /run | /run/* | /snap/* | /boot/efi) continue ;;
      /private/var/run/com.apple.security.cryptexd/*) continue ;;
      /*) ;;
      *) continue ;;
    esac
    lin_is_number "$__pct" || continue
    __n=$((__n + 1))
    if [ "$__pct" -ge "$__warn" ]; then
      lin_check_fail "inode 将满: $__mp 已用 ${__pct}%（阈值 ${__warn}%）"
    elif [ "$__pct" -ge $((__warn - 10)) ]; then
      lin_check_warn "inode 偏高: $__mp 已用 ${__pct}%"
    else
      lin_check_ok "inode 正常: $__mp 已用 ${__pct}%"
    fi
  done < <(df -Pi 2>/dev/null | awk 'NR>1')

  if [ "$__n" -eq 0 ]; then
    lin_check_skip "inode 检查: df -i 无输出"
  fi
  return 0
}

# health_reboot —— 重启待定标记（装了内核/基础库更新后常见）
health_reboot() {
  local __f=""
  for __f in /var/run/reboot-required /run/reboot-required; do
    if [ -f "$__f" ]; then
      lin_check_warn "重启待定: $__f 存在（内核或基础库更新）"
      return 0
    fi
  done
  # Debian 系还会记录是哪些包要求重启
  if [ -f /var/run/reboot-required.pkgs ]; then
    lin_check_warn "重启待定包: $(tr '\n' ' ' </var/run/reboot-required.pkgs 2>/dev/null)"
    return 0
  fi
  lin_check_ok "无重启待定标记"
  return 0
}

# health_security —— 安全模块状态（SELinux / AppArmor / KySec / lockdown）
# 国产系统（UOS/麒麟）与 RHEL 系常开安全模块，脚本被拦时第一个要看这里。
health_security() {
  local __found=0 __v=""

  # SELinux
  if os_has_cmd getenforce; then
    __found=1
    __v=$(getenforce 2>/dev/null || printf '?')
    case "$__v" in
      Enforcing) lin_check_ok "SELinux: Enforcing" ;;
      Permissive) lin_check_warn "SELinux: Permissive（只记不拦）" ;;
      Disabled) lin_check_ok "SELinux: Disabled" ;;
      *) lin_check_warn "SELinux: 未知状态 ${__v}" ;;
    esac
  fi

  # AppArmor
  if os_has_cmd aa-enabled && aa-enabled >/dev/null 2>&1; then
    __found=1
    lin_check_ok "AppArmor: 已启用"
  elif [ -r /sys/module/apparmor/parameters/enabled ]; then
    __found=1
    case "$(cat /sys/module/apparmor/parameters/enabled 2>/dev/null)" in
      Y*) lin_check_ok "AppArmor: 已启用" ;;
      *) lin_check_ok "AppArmor: 未启用" ;;
    esac
  fi

  # KySec（麒麟安全模块）
  if os_has_cmd kysec_status; then
    __found=1
    __v=$(kysec_status 2>/dev/null | awk 'NR==1 {print $NF}')
    case "$__v" in
      normal | Normal) lin_check_ok "KySec: normal" ;;
      *) lin_check_warn "KySec: ${__v:-unknown}（可能影响脚本执行）" ;;
    esac
  fi

  # 内核 lockdown
  if [ -r /sys/kernel/security/lockdown ]; then
    __found=1
    __v=$(cat /sys/kernel/security/lockdown 2>/dev/null)
    case "$__v" in
      *"[none]"*) lin_check_ok "lockdown: none" ;;
      *"[integrity]"*) lin_check_warn "lockdown: integrity（内核模块加载受限）" ;;
      *"[confidentiality]"*) lin_check_warn "lockdown: confidentiality" ;;
    esac
  fi

  if [ "$__found" -eq 0 ]; then
    lin_check_skip "安全模块检查: 未发现 SELinux/AppArmor/KySec/lockdown"
  fi
  return 0
}

# health_cert —— 服务器证书有效期（目录可配；默认不含 CA bundle 目录）
health_cert() {
  local __dirs="" __warn="" __f="" __n=0
  __dirs=$(lin_conf CERT_DIRS "/etc/ssl/private /etc/pki/tls/certs/private /etc/nginx /etc/letsencrypt/live")
  __warn=$(lin_conf HEALTH_CERT_WARN_DAYS "30")

  if ! os_has_cmd openssl; then
    lin_check_skip "证书检查: 无 openssl"
    return 0
  fi

  local __d=""
  for __d in $__dirs; do
    [ -d "$__d" ] || continue
    # 只看一两层的 .crt/.pem（服务器证书），不扫 CA bundle
    while IFS= read -r __f; do
      [ -f "$__f" ] || continue
      # CA bundle 目录里的证书成千上万，跳过明显的 bundle 文件
      case "$__f" in
        *ca-certificates.crt | *ca-bundle.crt | *cert.pem) continue ;;
      esac
      __n=$((__n + 1))
      if openssl x509 -in "$__f" -noout -checkend "$((__warn * 86400))" >/dev/null 2>&1; then
        lin_check_ok "证书有效(>${__warn}d): $(basename "$__f")"
      elif openssl x509 -in "$__f" -noout -checkend 0 >/dev/null 2>&1; then
        lin_check_warn "证书将过期(<${__warn}d): $__f"
      else
        lin_check_fail "证书已过期: $__f"
      fi
    done < <(find "$__d" -maxdepth 2 \( -name '*.crt' -o -name '*.pem' \) -type f 2>/dev/null | awk 'NR<=50')
  done

  if [ "$__n" -eq 0 ]; then
    lin_check_skip "证书检查: 配置目录里没有证书（CERT_DIRS 可配）"
  fi
  return 0
}

# health_dns —— DNS 配置与解析（HEALTH_DNS_NAME 为空则只查配置）
health_dns() {
  local __name="" __resolv_ok=0
  __name=$(lin_conf HEALTH_DNS_NAME "")

  if [ -r /etc/resolv.conf ]; then
    if grep -E '^nameserver' /etc/resolv.conf >/dev/null 2>&1; then
      __resolv_ok=1
    fi
  fi
  if [ "$__resolv_ok" -eq 1 ]; then
    lin_check_ok "resolv.conf 有 nameserver"
  else
    lin_check_warn "resolv.conf 缺失或无 nameserver"
  fi

  if [ -z "$__name" ]; then
    lin_check_skip "DNS 解析检查: 未配置 HEALTH_DNS_NAME"
    return 0
  fi
  if getent hosts "$__name" >/dev/null 2>&1 \
    || dscacheutil -q host -a name "$__name" >/dev/null 2>&1; then
    lin_check_ok "DNS 可解析: $__name"
  else
    lin_check_fail "DNS 解析失败: $__name"
  fi
  return 0
}

# health_conn —— 关键端口连通性（HEALTH_CHECK_TARGETS="host:port host:port"）
health_conn() {
  local __targets="" __t="" __host="" __port=""
  __targets=$(lin_conf HEALTH_CHECK_TARGETS "")
  if [ -z "$__targets" ]; then
    lin_check_skip "连通性检查: 未配置 HEALTH_CHECK_TARGETS"
    return 0
  fi
  for __t in $__targets; do
    __host=${__t%%:*}
    __port=${__t##*:}
    if ! validate_port "$__port"; then
      lin_check_skip "连通性目标端口无效（应为 host:port）: $__t"
      continue
    fi
    if (exec 3<>"/dev/tcp/${__host}/${__port}") 2>/dev/null; then
      exec 3>&- 2>/dev/null || true
      lin_check_ok "连通: $__t"
    else
      lin_check_fail "不通: $__t"
    fi
  done
  return 0
}

# health_zombie —— 僵尸进程
health_zombie() {
  local __n=0
  if [ -r /proc/stat ]; then
    __n=$(awk '/^procs_zombie/ {print $2}' /proc/stat 2>/dev/null || printf '0')
  else
    __n=$(ps axo stat 2>/dev/null | awk '$1 ~ /^Z/ {n++} END {print n+0}')
  fi
  lin_is_number "$__n" || __n=0
  if [ "$__n" -gt 10 ]; then
    lin_check_fail "僵尸进程过多: $__n"
  elif [ "$__n" -gt 0 ]; then
    lin_check_warn "存在僵尸进程: $__n"
  else
    lin_check_ok "无僵尸进程"
  fi
  return 0
}

# health_fd —— 系统级文件描述符用量（Linux）
health_fd() {
  local __warn="" __used="" __max="" __pct=""
  if [ ! -r /proc/sys/fs/file-nr ]; then
    lin_check_skip "fd 检查: 非 Linux 或无 /proc"
    return 0
  fi
  __warn=$(lin_conf HEALTH_OPENFILES_THRESHOLD "80")
  # file-nr: allocated  unused  max
  read -r __used _ __max </proc/sys/fs/file-nr 2>/dev/null || true
  if ! lin_is_number "$__used" || ! lin_is_number "$__max" || [ "$__max" -eq 0 ]; then
    lin_check_skip "fd 检查: 读不到 file-nr"
    return 0
  fi
  # 部分内核 file-max 是 INT64_MAX（等于无上限），算百分比没有意义
  if [ "$__max" -gt 1000000000000 ]; then
    lin_check_ok "fd 用量: ${__used}（max 无上限）"
    return 0
  fi
  __pct=$((100 * __used / __max))
  if [ "$__pct" -ge "$__warn" ]; then
    lin_check_fail "fd 用量过高: ${__used}/${__max}（${__pct}%，阈值 ${__warn}%）"
  elif [ "$__pct" -ge $((__warn - 20)) ]; then
    lin_check_warn "fd 用量偏高: ${__used}/${__max}（${__pct}%）"
  else
    lin_check_ok "fd 用量正常: ${__used}/${__max}（${__pct}%）"
  fi
  return 0
}

# health_raid —— 软 RAID 状态（/proc/mdstat）
health_raid() {
  if [ ! -r /proc/mdstat ]; then
    lin_check_skip "RAID 检查: 无 /proc/mdstat"
    return 0
  fi
  local __line=""
  __line=$(grep '^md' /proc/mdstat 2>/dev/null | awk 'NR==1')
  if [ -z "$__line" ]; then
    lin_check_ok "无软 RAID 设备"
    return 0
  fi
  # 降级特征：[U_] 或 _U 或 FAILED
  if printf '%s' "$__line" | grep -q '_\|FAILED'; then
    lin_check_fail "RAID 降级: $__line"
  else
    lin_check_ok "RAID 正常: $__line"
  fi
  return 0
}

# health_oom —— 近期 OOM kill（dmesg / journalctl -k）
# 一个源都读不到时必须 SKIP，不能把「没查到」说成「没有」。
health_oom() {
  local __n=0 __sourced=0

  if os_has_cmd journalctl; then
    local __jout=""
    __jout=$(journalctl -k -n 5000 --no-pager 2>/dev/null || true)
    if [ -n "$__jout" ]; then
      __sourced=1
      __n=$(printf '%s\n' "$__jout" | awk 'BEGIN{IGNORECASE=1} /out of memory|oom-kill|killed process/ {n++} END {print n+0}')
    fi
  fi
  if [ "$__sourced" -eq 0 ] && [ -r /var/log/kern.log ]; then
    __sourced=1
    __n=$(awk 'BEGIN{IGNORECASE=1} /out of memory|oom-kill/ {n++} END {print n+0}' /var/log/kern.log 2>/dev/null || printf '0')
  fi
  if [ "$__sourced" -eq 0 ] && [ -r /var/log/messages ]; then
    __sourced=1
    __n=$(awk 'BEGIN{IGNORECASE=1} /out of memory|oom-kill/ {n++} END {print n+0}' /var/log/messages 2>/dev/null || printf '0')
  fi
  if [ "$__sourced" -eq 0 ] && os_has_cmd dmesg; then
    local __dout=""
    __dout=$(dmesg 2>/dev/null || true)
    if [ -n "$__dout" ]; then
      __sourced=1
      __n=$(printf '%s\n' "$__dout" | awk 'BEGIN{IGNORECASE=1} /out of memory|oom-kill/ {n++} END {print n+0}')
    fi
  fi

  if [ "$__sourced" -eq 0 ]; then
    lin_check_skip "OOM 检查: 读不到内核日志（可能需要 root）"
    return 0
  fi
  lin_is_number "$__n" || __n=0
  if [ "$__n" -gt 0 ]; then
    lin_check_warn "检测到 OOM 记录: $__n 条（近期内核日志）"
  else
    lin_check_ok "近期无 OOM 记录"
  fi
  return 0
}

ltb_cmd health "系统健康巡检（只读）" "health [all|disk|inode|mem|load|swap|svc|time|user|reboot|security|cert|dns|conn|zombie|fd|raid|oom] [--json]" \
  --group "健康与排障" --risk low
