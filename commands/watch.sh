#!/usr/bin/env bash
#
# watch 子命令：巡检循环 —— 把 health/audit 变成定时体检。
# 面向没有监控系统的场景（机房跳板机、单机巡检）：每 N 秒跑一轮，
# 一行汇总，--count 圈数跑满退出；有 FAIL 时最终退出码 1，可接告警。
#
# 用法：
#   watch [SCOPE] [--interval N] [--count N] [--json] [--fail-fast]
#   watch audit [SCOPE] ...         # 换成安全基线
# SCOPE 同 health / audit 的范围名，默认 all。
#
# 非交互且 --count 0（默认）时拒绝（exit 2）：cron 里不能挂一个永不退出的循环。

cmd_watch() {
  local __interval="" __cycles="" __json="" __failfast=""
  cli_opt_init
  cli_opt __interval --interval -i 1
  cli_opt __cycles --count -c 1
  cli_opt __json --json -j
  cli_opt __failfast --fail-fast
  cli_opts "$@" || return $?

  app_conf_load || return $?

  # 位置参数：watch [audit] [SCOPE]
  local __target="health" __scope=""
  if [ "${SK_OPTS_LEFT[0]:-}" = "audit" ]; then
    __target="audit"
    __scope=${SK_OPTS_LEFT[1]:-all}
  else
    __scope=${SK_OPTS_LEFT[0]:-all}
  fi

  # 范围先校验一次，别循环到一半才发现拼错
  case "$__target" in
    health)
      case "$__scope" in
        all | disk | inode | mem | load | swap | svc | time | user | reboot | cert | dns | conn | zombie | fd | raid | oom) ;;
        *)
          lin_suggest_action "${__scope}" all disk inode mem load swap svc time user reboot cert dns conn zombie fd raid oom
          return "$SK_USAGE"
          ;;
      esac
      ;;
    audit)
      case "$__scope" in
        all | passwd | sudoers | writable | suid | sshd) ;;
        *)
          lin_suggest_action "${__scope}" all passwd sudoers writable suid sshd
          return "$SK_USAGE"
          ;;
      esac
      ;;
  esac

  local __int="${__interval:-60}"
  if ! lin_is_number "$__int" || [ "$__int" -le 0 ]; then
    log_error "interval 必须是正整数: $__int"
    return "$SK_USAGE"
  fi

  local __cnt="${__cycles:-0}"
  if ! lin_is_number "$__cnt"; then
    log_error "count 必须是非负整数: $__cnt"
    return "$SK_USAGE"
  fi

  # 循环到天荒地老只对 TTY 开放；管道/cron 必须给圈数
  if [ "$__cnt" -eq 0 ] && [ ! -t 0 ]; then
    log_error "非交互下循环模式需要 --count N（防止 cron 里挂死）"
    return "$SK_USAGE"
  fi

  local __worst=0 __i=0 __json_line="" __fail=0
  while :; do
    __i=$((__i + 1))
    # 每轮在子 shell 里跑检查：记账计数器隔离，stdout 只留 JSON 汇总
    __json_line=$( (
      lin_check_begin "watch" >/dev/null 2>&1
      if [ "$__target" = "audit" ]; then
        _audit_dispatch "$__scope" >/dev/null 2>&1
      else
        _lin_health_dispatch "$__scope" >/dev/null 2>&1
      fi
      lin_check_summary_json
    ) 2>/dev/null)

    __fail=$(printf '%s' "$__json_line" | sed -n 's/.*"fail":\([0-9]*\).*/\1/p')
    lin_is_number "$__fail" || __fail=0
    [ "$__fail" -gt 0 ] && __worst=1

    if [ -n "$__json" ]; then
      printf '%s\n' "$__json_line"
    else
      local __ts=""
      __ts=$(date '+%Y-%m-%d %H:%M:%S')
      printf '%s  %-6s %s\n' "$__ts" "$__target" \
        "$(printf '%s' "$__json_line" | sed -e 's/^{//' -e 's/}$//' -e 's/"title":"[^"]*",//' -e 's/"//g')"
    fi

    if [ "$__fail" -gt 0 ] && [ -n "$__failfast" ]; then
      log_warn "第 ${__i} 轮出现 FAIL，--fail-fast 提前退出"
      break
    fi
    if [ "$__cnt" -gt 0 ] && [ "$__i" -ge "$__cnt" ]; then
      break
    fi
    sleep "$__int"
  done

  if [ "$__worst" -gt 0 ]; then
    return "$SK_ERR"
  fi
  return 0
}

ltb_cmd watch "巡检循环（health/audit 定时体检）" "watch [audit] [SCOPE] [--interval N] [--count N] [--json] [--fail-fast]" \
  --group "健康与排障" --risk low
