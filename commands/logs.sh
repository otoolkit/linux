#!/usr/bin/env bash
#
# logs 子命令：日志查看（只读）。
# 动作：file PATH [-n N]（看文件尾部）| grep PATH PATTERN（文件内搜索）
# | journal NAME [-n N]（systemd journal）
# stdout 是数据。

cmd_logs() {
  local __action="" __num="" __days=""
  cli_opt_init
  cli_opt __num --num -n 1
  cli_opt __days --days -d 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-file}
  case "$__action" in
    file)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox logs file <path> [-n N]"
        return "$SK_USAGE"
      fi
      logs_file "${SK_OPTS_LEFT[1]}" "${__num:-}"
      ;;
    grep)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ] || [ -z "${SK_OPTS_LEFT[2]:-}" ]; then
        log_error "用法: linuxtoolbox logs grep <path> <pattern>"
        return "$SK_USAGE"
      fi
      logs_grep "${SK_OPTS_LEFT[1]}" "${SK_OPTS_LEFT[2]}" "${__num:-}"
      ;;
    journal)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox logs journal <unit> [-n N]"
        return "$SK_USAGE"
      fi
      logs_journal "${SK_OPTS_LEFT[1]}" "${__num:-}"
      ;;
    ops)
      logs_ops "${__num:-}" "${__days:-}"
      ;;
    *)
      lin_suggest_action "${__action}" file grep journal ops
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# logs_file PATH [N] —— 日志尾部（默认取配置 LOG_TAIL_LINES）
logs_file() {
  local __path=${1:-} __n=${2:-}
  if [ ! -f "$__path" ]; then
    log_error "文件不存在: $__path"
    return "$SK_PRECOND"
  fi
  if [ -z "$__n" ]; then
    __n=$(lin_conf LOG_TAIL_LINES "500")
  fi
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    log_error "N 必须是正整数: $__n"
    return "$SK_USAGE"
  fi
  tail -n "$__n" "$__path"
  return 0
}

# logs_grep PATH PATTERN [N] —— 文件内搜索，最多输出 N 行（默认 100）
logs_grep() {
  local __path=${1:-} __pat=${2:-} __n=${3:-100}
  if [ ! -f "$__path" ]; then
    log_error "文件不存在: $__path"
    return "$SK_PRECOND"
  fi
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    __n=100
  fi
  # awk 读完整个输入再截断：head 在管道中间会 SIGPIPE 上游（pipefail 陷阱）
  grep -n -e "$__pat" -- "$__path" 2>/dev/null | awk -v n="$__n" -F: 'NR<=n'
  return 0
}

# logs_journal UNIT [N] —— systemd journal 尾部
logs_journal() {
  local __unit=${1:-} __n=${2:-}
  lin_need_tools journalctl || return $?
  if [ -z "$__n" ]; then
    __n=$(lin_conf JOURNAL_LINES "200")
  fi
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    log_error "N 必须是正整数: $__n"
    return "$SK_USAGE"
  fi
  journalctl -u "$__unit" -n "$__n" --no-pager 2>/dev/null
  return 0
}

# logs_ops [N] [DAYS] —— 操作审计（JSONL）最近 N 条，默认当天
logs_ops() {
  local __n=${1:-50} __days=${2:-1} __dir="${LTB_LOG_DIR:-}" __d=0 __f="" __i=0
  __dir=$(lin_conf LTB_LOG_DIR "${HOME}/.local/share/linuxtoolbox/logs")
  if [ ! -d "$__dir" ]; then
    log_warn "暂无操作日志（目录不存在: ${__dir}）"
    return 0
  fi
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    log_error "N 必须是正整数: $__n"
    return "$SK_USAGE"
  fi
  if ! lin_is_number "$__days" || [ "$__days" -le 0 ]; then
    log_error "days 必须是正整数: $__days"
    return "$SK_USAGE"
  fi
  # 今天起往前 DAYS-1 天的文件按时间正序拼接，再取尾 N 条
  local __files=""
  __d=0
  while [ "$__d" -lt "$__days" ]; do
    __f="$__dir/ops-$(date -v-"$__d"d +%Y%m%d 2>/dev/null || date -d "-${__d} day" +%Y%m%d 2>/dev/null).jsonl"
    [ -f "$__f" ] && __files="$__f $__files"
    __d=$((__d + 1))
  done
  if [ -z "$__files" ]; then
    log_warn "所选日期范围内没有操作日志"
    return 0
  fi
  # shellcheck disable=SC2086  # __files 是按空格分好的文件列表
  cat $__files 2>/dev/null | tail -n "$__n"
  return 0
}

ltb_cmd logs "日志查看（file/grep/journal/ops）" "logs [file PATH|grep PATH PATTERN|journal UNIT|ops] [-n N] [-d DAYS]" \
  --group "日志" --risk low
