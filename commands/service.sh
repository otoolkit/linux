#!/usr/bin/env bash
#
# service 子命令：系统服务状态（只读为主）。
# 动作：status NAME | list [failed] | failed | log NAME [-n N]
# 需要 systemd；macOS/无 systemd 时明确报前置条件错（退出码 3）。

cmd_service() {
  local __action="" __num="" __only_failed=""
  cli_opt_init
  cli_opt __num --num -n 1
  cli_opt __only_failed --failed
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list)
      if [ "${__only_failed:-}" = "1" ] || [ "${SK_OPTS_LEFT[1]:-}" = "failed" ]; then
        service_list failed
      else
        service_list "${SK_OPTS_LEFT[1]:-}"
      fi
      ;;
    failed) service_list failed ;;
    status)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox service status <name>"
        return "$SK_USAGE"
      fi
      service_status "${SK_OPTS_LEFT[1]}"
      ;;
    log)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox service log <name> [-n N]"
        return "$SK_USAGE"
      fi
      service_log "${SK_OPTS_LEFT[1]}" "${__num:-50}"
      ;;
    restart | start | stop)
      # 写类动作：风险 medium，交互模式会要求确认
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox service $__action <name>"
        return "$SK_USAGE"
      fi
      service_ctl "$__action" "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      lin_suggest_action "${__action}" list failed status log start stop restart
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# _service_need —— 前置：systemctl 可用
_service_need() {
  local __mgr
  __mgr=$(lin_svc_manager)
  if [ "$__mgr" != "systemd" ] && [ -z "${SK_SVC_PLATFORM:-}" ]; then
    log_error "本机无 systemd（当前: ${__mgr}），service 子命令不可用"
    return "$SK_PRECOND"
  fi
  lin_need_tools systemctl || return $?
  return 0
}

# service_list [failed] —— 列服务；带 failed 只列异常
service_list() {
  local __only=${1:-}
  _service_need || return $?
  if [ "$__only" = "failed" ]; then
    printf '%-40s %s\n' "UNIT" "STATE"
    systemctl --failed --no-legend --no-pager 2>/dev/null \
      | awk '{printf "%-40s %s\n", $1, $2}'
    return 0
  fi
  printf '%-50s %-10s %s\n' "UNIT" "STATE" "DESCRIPTION"
  systemctl list-units --type=service --no-legend --no-pager 2>/dev/null \
    | awk '{printf "%-50s %-10s %s\n", $1, $3, substr($0, index($0,$5))}'
  return 0
}

# service_status NAME —— 单服务状态
service_status() {
  local __name=${1:-}
  _service_need || return $?
  if ! systemctl cat "$__name" >/dev/null 2>&1; then
    log_error "服务不存在: $__name"
    return "$SK_PRECOND"
  fi
  printf '%-14s %s\n' "Unit" "$__name"
  # is-active/is-enabled 非 0 时也会先打印状态词（inactive/disabled），
  # 用 `$(cmd || printf '?')` 会把 '?' 拼在状态词后面还带换行 —— 先捕获再兜底。
  local __act="" __en="" __pid=""
  __act=$(systemctl is-active "$__name" 2>/dev/null || true)
  __en=$(systemctl is-enabled "$__name" 2>/dev/null || true)
  __pid=$(systemctl show -p MainPID --value "$__name" 2>/dev/null || true)
  printf '%-14s %s\n' "Active" "${__act:-?}"
  printf '%-14s %s\n' "Enabled" "${__en:-?}"
  printf '%-14s %s\n' "MainPID" "${__pid:-?}"
  local __since
  __since=$(systemctl show -p ActiveEnterTimestamp --value "$__name" 2>/dev/null || true)
  [ -n "$__since" ] && printf '%-14s %s\n' "Since" "$__since"
  return 0
}

# service_log NAME N —— 最近 N 行日志
service_log() {
  local __name=${1:-} __n=${2:-50}
  _service_need || return $?
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    log_error "N 必须是正整数: $__n"
    return "$SK_USAGE"
  fi
  lin_need_tools journalctl || return $?
  journalctl -u "$__name" -n "$__n" --no-pager 2>/dev/null
  return 0
}

# service_ctl ACTION NAME —— start/stop/restart（写类动作，交互模式有确认）
service_ctl() {
  local __action=${1:-} __name=${2:-}
  # 启停/重启会造成中断：二次确认
  lin_confirm_danger "service $__action $__name" || return 1
  _service_need || return $?
  # 与 status/log 一致：不存在的服务返回前置不满足(3)，不把 systemctl 的
  # 原生退出码（如 5 = unit not found）直接漏成工具箱的「校验失败(5)」。
  if ! systemctl cat "$__name" >/dev/null 2>&1; then
    log_error "服务不存在: $__name"
    return "$SK_PRECOND"
  fi
  log_info "systemctl $__action $__name"
  if run systemctl "$__action" "$__name"; then
    return 0
  fi
  log_error "systemctl $__action $__name 执行失败"
  return "$SK_ERR"
}

ltb_cmd service "系统服务管理（systemd）" "service [list [failed]|failed|status NAME|log NAME|start|stop|restart NAME] [-n N]" \
  --group "进程与服务" --requires "systemctl" --risk medium
