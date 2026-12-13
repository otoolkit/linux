#!/usr/bin/env bash
#
# cron 子命令：定时任务查看（只读）。
# 动作：list（默认，全部来源汇总）| user [NAME]（用户 crontab）|
#       timers（systemd timers）
# 不改任何计划任务 —— 增删改直接用 crontab -e / systemctl edit。

cmd_cron() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) cron_list ;;
    user) cron_user "${SK_OPTS_LEFT[1]:-}" ;;
    timers) cron_timers ;;
    *)
      log_error "未知动作: ${__action}（可用: list|user [NAME]|timers）"
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# cron_list —— 系统 crontab + cron.d + 用户 crontab 概览
cron_list() {
  printf '%s\n' "== /etc/crontab =="
  if [ -r /etc/crontab ]; then
    grep -v '^#' /etc/crontab 2>/dev/null | grep -v '^$' || printf '%s\n' "(empty)"
  else
    printf '%s\n' "(not present)"
  fi

  printf '\n%s\n' "== /etc/cron.d =="
  local __f="" __n=0
  if [ -d /etc/cron.d ]; then
    for __f in /etc/cron.d/*; do
      [ -f "$__f" ] || continue
      __n=$((__n + 1))
      printf -- '-- %s\n' "$(basename "$__f")"
      grep -v '^#' "$__f" 2>/dev/null | grep -v '^$' | awk 'NR<=5 {print "   " $0}'
    done
    [ "$__n" -eq 0 ] && printf '%s\n' "(empty)"
  else
    printf '%s\n' "(not present)"
  fi

  printf '\n%s\n' "== user crontabs =="
  if os_has_cmd crontab; then
    local __u=""
    if lin_is_root && [ -d /var/spool/cron/crontabs ]; then
      for __f in /var/spool/cron/crontabs/*; do
        [ -f "$__f" ] || continue
        printf -- '-- %s\n' "$(basename "$__f")"
        grep -v '^#' "$__f" 2>/dev/null | awk 'NR<=5 {print "   " $0}'
      done
    else
      __u=$(crontab -l 2>/dev/null || true)
      if [ -n "$__u" ]; then
        printf '%s\n' "$__u" | awk 'NR<=10 {print "   " $0}'
      else
        printf '%s\n' "(current user: none)"
      fi
    fi
  else
    printf '%s\n' "(no crontab command)"
  fi

  printf '\n%s\n' "== systemd timers =="
  cron_timers
  return 0
}

# cron_user [NAME] —— 单个用户的 crontab
cron_user() {
  local __name=${1:-}
  if ! os_has_cmd crontab; then
    log_error "无 crontab 命令"
    return "$SK_PRECOND"
  fi
  if [ -n "$__name" ]; then
    if ! lin_is_root; then
      log_error "查看他人 crontab 需要 root"
      return "$SK_PRECOND"
    fi
    crontab -u "$__name" -l 2>/dev/null || {
      log_warn "无 crontab: $__name"
      return 0
    }
  else
    crontab -l 2>/dev/null || {
      printf '%s\n' "(no crontab for current user)"
      return 0
    }
  fi
  return 0
}

# cron_timers —— systemd timer 列表（下次触发时间）
cron_timers() {
  if os_has_cmd systemctl && [ "$(lin_svc_manager)" = "systemd" ]; then
    systemctl list-timers --no-pager --no-legend 2>/dev/null \
      | awk '{printf "%-20s %-16s %s\n", $1, $2, $NF}'
    return 0
  fi
  printf '%s\n' "(no systemd timers on this platform)"
  return 0
}

ltb_cmd cron "定时任务查看（只读）" "cron [list|user [NAME]|timers]" \
  --group "进程与服务" --risk low
