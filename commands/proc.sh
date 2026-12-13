#!/usr/bin/env bash
#
# proc 子命令：进程查看（只读）。
# 动作：top（默认，CPU/内存前 N）| name PATTERN（按名找）| pid PID（单进程详情）
# stdout 是数据。

cmd_proc() {
  local __action="" __num=""
  cli_opt_init
  cli_opt __num --num -n 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-top}
  case "$__action" in
    top) proc_top "${__num:-10}" ;;
    name)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox proc name <pattern>"
        return "$SK_USAGE"
      fi
      proc_name "${SK_OPTS_LEFT[1]}"
      ;;
    pid)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox proc pid <PID>"
        return "$SK_USAGE"
      fi
      proc_pid "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      log_error "未知动作: ${__action}（可用: top|name|pid）"
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# proc_top N —— CPU 占用前 N 的进程
proc_top() {
  local __n=${1:-10}
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    log_error "N 必须是正整数: $__n"
    return "$SK_USAGE"
  fi
  if os_has_cmd ps; then
    # BSD/macOS 与 Linux 的 ps 参数不同，各走各的
    if [ "$(os_name)" = "linux" ]; then
      ps -eo pid,ppid,user,pcpu,pmem,etime,args --sort=-pcpu 2>/dev/null \
        | awk -v n="$__n" 'NR==1 || NR<=n+1 {printf "%-8s %-8s %-10s %5s %5s %-12s %s\n", $1,$2,$3,$4,$5,$6,$7}'
    else
      ps -axo pid,ppid,user,pcpu,pmem,etime,command 2>/dev/null \
        | awk -v n="$__n" 'NR==1 || NR<=n+1 {printf "%-8s %-8s %-10s %5s %5s %-12s %s\n", $1,$2,$3,$4,$5,$6,$7}'
    fi
    return 0
  fi
  log_error "ps 不可用"
  return "$SK_PRECOND"
}

# proc_name PATTERN —— 按进程名/命令行过滤（grep -i）
proc_name() {
  local __pat=${1:-}
  if [ -z "$__pat" ]; then
    return "$SK_USAGE"
  fi
  log_info "匹配: $__pat"
  if [ "$(os_name)" = "linux" ]; then
    ps -eo pid,user,pcpu,pmem,args 2>/dev/null \
      | awk -v p="$__pat" 'NR==1 || tolower($0) ~ tolower(p) {printf "%-8s %-10s %5s %5s %s\n", $1,$2,$3,$4,$5}'
  else
    ps -axo pid,user,pcpu,pmem,command 2>/dev/null \
      | awk -v p="$__pat" 'NR==1 || tolower($0) ~ tolower(p) {printf "%-8s %-10s %5s %5s %s\n", $1,$2,$3,$4,$5}'
  fi
  return 0
}

# proc_pid PID —— 单进程详情（状态、父子、启动时间、打开文件数）
proc_pid() {
  local __pid=${1:-}
  if ! lin_is_number "$__pid"; then
    log_error "PID 必须是数字: $__pid"
    return "$SK_USAGE"
  fi
  if [ ! -d "/proc/$__pid" ] && ! kill -0 "$__pid" 2>/dev/null; then
    log_error "进程不存在: $__pid"
    return "$SK_PRECOND"
  fi
  printf '%-14s %s\n' "PID" "$__pid"
  if [ -r "/proc/$__pid/status" ]; then
    printf '%-14s %s\n' "Name" "$(awk '/^Name:/ {print $2}' "/proc/$__pid/status" 2>/dev/null)"
    printf '%-14s %s\n' "State" "$(awk '/^State:/ {print $2, $3}' "/proc/$__pid/status" 2>/dev/null)"
    printf '%-14s %s\n' "PPid" "$(awk '/^PPid:/ {print $2}' "/proc/$__pid/status" 2>/dev/null)"
    printf '%-14s %s\n' "Threads" "$(awk '/^Threads:/ {print $2}' "/proc/$__pid/status" 2>/dev/null)"
  fi
  printf '%-14s %s\n' "Command" "$(ps -p "$__pid" -o command= 2>/dev/null || printf '?')"
  printf '%-14s %s\n' "Start" "$(ps -p "$__pid" -o lstart= 2>/dev/null || printf '?')"
  if [ -r "/proc/$__pid/fd" ]; then
    local __fds
    __fds=$(ls "/proc/$__pid/fd" 2>/dev/null | lin_count_lines)
    printf '%-14s %s\n' "OpenFiles" "$__fds"
  fi
  return 0
}

ltb_cmd proc "进程查看（只读）" "proc [top|name PATTERN|pid PID] [-n N]" \
  --group "进程与服务" --risk low
