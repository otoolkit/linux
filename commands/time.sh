#!/usr/bin/env bash
#
# time 子命令：时间同步（NTP）状态与校时。
# 动作：status（默认，只读）| sync（触发同步，写类）
# 平台：Linux 走 timedatectl/chrony/ntpdate；macOS 走 systemsetup（只读为主）。

cmd_time() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-status}
  case "$__action" in
    status) time_status ;;
    sync) time_sync ;;
    *)
      lin_suggest_action "${__action}" status sync
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# time_status —— 时区 / NTP 服务 / 偏差
time_status() {
  printf '%-16s %s\n' "Date" "$(date '+%Y-%m-%d %H:%M:%S %Z')"
  printf '%-16s %s\n' "Timezone" "$(date +%Z 2>/dev/null) (UTC$(date +%z 2>/dev/null))"

  local __mgr=""
  __mgr=$(lin_svc_manager)

  # timedatectl（systemd）
  if os_has_cmd timedatectl; then
    local __line=""
    __line=$(timedatectl 2>/dev/null | awk -F': ' '/Time zone/ {print $2}')
    [ -n "$__line" ] && printf '%-16s %s\n' "TZ(timedatectl)" "$__line"
    __line=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)
    if [ -n "$__line" ]; then
      printf '%-16s %s\n' "NTP synced" "$__line"
    fi
    __line=$(timedatectl show -p NTP --value 2>/dev/null || true)
    [ -n "$__line" ] && printf '%-16s %s\n' "NTP service" "$__line"
  fi

  # chrony
  if os_has_cmd chronyc; then
    local __str=""
    __str=$(chronyc tracking 2>/dev/null | awk -F': ' '/Reference ID|System clock/ {printf "%s=%s ", $1, $2}')
    [ -n "$__str" ] && printf '%-16s %s\n' "chrony" "$__str"
    __str=$(chronyc sources 2>/dev/null | awk 'NR>1 {print $1, $4}' | awk 'NR<=3 {printf "%s ", $0}')
    [ -n "$__str" ] && printf '%-16s %s\n' "sources" "$__str"
  fi

  # ntpd/ntpstat
  if os_has_cmd ntpstat; then
    if ntpstat >/dev/null 2>&1; then
      printf '%-16s %s\n' "ntpd" "synchronized"
    else
      printf '%-16s %s\n' "ntpd" "unsynchronized"
    fi
  fi

  # w32time（少见）
  if os_has_cmd w32tm; then
    w32tm /query /status 2>/dev/null | awk 'NR<=4 {print}'
  fi

  # macOS：systemsetup 只读
  if [ "$(os_name)" = "darwin" ] && os_has_cmd systemsetup; then
    local __using=""
    __using=$(systemsetup -getusingnetworktime 2>/dev/null | awk -F': ' '{print $2}')
    [ -n "$__using" ] && printf '%-16s %s\n' "NetworkTime" "$__using"
  fi

  # 什么同步工具都没有：明确说清楚
  if ! os_has_cmd timedatectl && ! os_has_cmd chronyc && ! os_has_cmd ntpstat \
    && ! os_has_cmd systemsetup; then
    log_warn "未发现时间同步工具（timedatectl/chrony/ntpstat 均不可用）"
  fi
  return 0
}

# time_sync —— 触发一次时间同步（写类动作）
# 优先级：timedatectl set-ntp → chronyc makestep → ntpdate
time_sync() {
  # 改系统时钟：二次确认
  lin_confirm_danger "time sync" || return 1
  if [ "$(os_name)" = "darwin" ]; then
    log_error "macOS 上请用系统设置或 sntp；linuxtoolbox 不改 macOS 时间设置"
    return "$SK_PRECOND"
  fi

  if ! lin_is_root; then
    log_error "time sync 需要 root（sudo linuxtoolbox time sync）"
    return "$SK_PRECOND"
  fi

  # 1. systemd：打开 NTP 客户端并等它同步
  if os_has_cmd timedatectl; then
    log_info "timedatectl set-ntp true"
    run timedatectl set-ntp true
    log_info "等待同步（最多 10s）..."
    local __i=0
    while [ "$__i" -lt 10 ]; do
      if [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = "yes" ]; then
        log_ok "NTP 已同步"
        time_status
        return 0
      fi
      sleep 1
      __i=$((__i + 1))
    done
    log_warn "10s 内未确认同步，当前状态："
    time_status
    return "$SK_ERR"
  fi

  # 2. chronyd 在跑但没有 timedatectl：直接 makestep
  if os_has_cmd chronyc; then
    log_info "chronyc makestep"
    run chronyc makestep
    log_ok "已向 chronyd 请求校时"
    time_status
    return 0
  fi

  # 3. ntpdate 一次性校时（服务器可配 NTP_SERVERS）
  if os_has_cmd ntpdate; then
    local __servers=""
    __servers=$(lin_conf NTP_SERVERS "ntp.aliyun.com")
    # shellcheck disable=SC2086
    log_info "ntpdate $__servers"
    run ntpdate -u ${__servers}
    log_ok "校时完成"
    return 0
  fi

  log_error "无可用的校时工具（timedatectl/chrony/ntpdate 都没有）"
  return "$SK_PRECOND"
}

ltb_cmd time "时间同步（NTP）状态与校时" "time [status|sync]" \
  --group "系统信息" --requires "" --risk medium
