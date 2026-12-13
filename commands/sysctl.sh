#!/usr/bin/env bash
#
# sysctl 子命令：关键内核参数速览（只读）。
# 动作：show（默认，常用参数一屏）| get KEY | set KEY VALUE（写类，risk medium）
# set 只改运行时（/proc/sys），持久化要写 /etc/sysctl.d —— 会在输出里提醒。

cmd_sysctl() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-show}
  case "$__action" in
    show) sysctl_show ;;
    get)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox sysctl get <key>"
        return "$SK_USAGE"
      fi
      sysctl_get "${SK_OPTS_LEFT[1]}"
      ;;
    set)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ] || [ -z "${SK_OPTS_LEFT[2]:-}" ]; then
        log_error "用法: linuxtoolbox sysctl set <key> <value>"
        return "$SK_USAGE"
      fi
      sysctl_set "${SK_OPTS_LEFT[1]}" "${SK_OPTS_LEFT[2]}"
      ;;
    *)
      lin_suggest_action "${__action}" show get set
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# sysctl_show —— 网络/内存/文件系统常用参数
sysctl_show() {
  if ! os_has_cmd sysctl; then
    log_error "无 sysctl 命令"
    return "$SK_PRECOND"
  fi
  local __keys="\
net.ipv4.ip_forward
net.ipv4.tcp_syncookies
net.core.somaxconn
net.ipv4.tcp_max_syn_backlog
vm.swappiness
vm.overcommit_memory
fs.file-max
fs.inotify.max_user_watches
kernel.pid_max
kernel.panic"
  local __k="" __v=""
  printf '%-40s %s\n' "KEY" "VALUE"
  for __k in $__keys; do
    __v=$(sysctl -n "$__k" 2>/dev/null || printf '?')
    printf '%-40s %s\n' "$__k" "$__v"
  done
  # macOS 的 sysctl 用点路径但键不同；上面的键大多不存在（? 即可），再补几项 Darwin 的
  if [ "$(os_name)" = "darwin" ]; then
    local __dk="kern.maxfiles kern.maxproc sysctl.proc_translated kern.hz"
    for __k in $__dk; do
      __v=$(sysctl -n "$__k" 2>/dev/null || printf '?')
      printf '%-40s %s\n' "$__k" "$__v"
    done
  fi
  return 0
}

# sysctl_get KEY —— 单个参数
sysctl_get() {
  local __key=${1:-}
  if ! os_has_cmd sysctl; then
    log_error "无 sysctl 命令"
    return "$SK_PRECOND"
  fi
  __key=${__key#kernel.} # 兼容写法（sysctl -n 不带 kernel. 前缀也能查）
  local __v=""
  __v=$(sysctl -n "$__key" 2>/dev/null) || {
    # 再试原样
    __v=$(sysctl -n "${1:-}" 2>/dev/null) || {
      log_error "参数不存在: $1"
      return "$SK_PRECOND"
    }
  }
  printf '%s\n' "$__v"
  return 0
}

# sysctl_set KEY VALUE —— 改运行时参数（root）
sysctl_set() {
  local __key=${1:-} __val=${2:-}
  # 值不允许换行（会破坏 sysctl -w 的 KEY=VALUE 解析）
  lin_validated validate_single_line "$__val" || return $?
  # 改内核参数：二次确认
  lin_confirm_danger "sysctl set ${__key}" || return 1
  if ! lin_is_root; then
    log_error "sysctl set 需要 root"
    return "$SK_PRECOND"
  fi
  if ! os_has_cmd sysctl; then
    log_error "无 sysctl 命令"
    return "$SK_PRECOND"
  fi
  run sysctl -w "${__key}=${__val}"
  log_warn "仅运行时生效，重启失效；持久化请写 /etc/sysctl.d/99-linuxtoolbox.conf"
  printf '%s = %s\n' "$__key" "$__val"
  return 0
}

ltb_cmd sysctl "内核参数速览与调整" "sysctl [show|get KEY|set KEY VALUE]" \
  --group "软件与内核" --risk medium
