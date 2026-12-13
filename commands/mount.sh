#!/usr/bin/env bash
#
# mount 子命令：挂载点维护。
# 动作：list（默认，只读）| df（同 disk df）| on SRC DST [-o OPTS] | off DST
# on/off 是写类动作（risk 见注册），需要 root。

cmd_mount() {
  local __opts="" __action=""
  cli_opt_init
  cli_opt __opts --opts -o 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) mount_list ;;
    on)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ] || [ -z "${SK_OPTS_LEFT[2]:-}" ]; then
        log_error "用法: linuxtoolbox mount on <source> <mountpoint> [-o OPTS]"
        return "$SK_USAGE"
      fi
      lin_confirm_danger "mount on ${SK_OPTS_LEFT[2]}" || return 1
      mount_on "${SK_OPTS_LEFT[1]}" "${SK_OPTS_LEFT[2]}" "$__opts"
      ;;
    off)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox mount off <mountpoint>"
        return "$SK_USAGE"
      fi
      lin_confirm_danger "mount off ${SK_OPTS_LEFT[1]}" || return 1
      mount_off "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      lin_suggest_action "${__action}" list on off
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# mount_list —— 挂载表（含文件系统类型与选项）
mount_list() {
  printf '%-40s %-14s %s\n' "MOUNTPOINT" "TYPE" "SOURCE"
  # mount 输出格式各家不同；Linux 用 /proc/mounts 最稳
  if [ -r /proc/mounts ]; then
    awk '{printf "%-40s %-14s %s\n", $2, $3, $1}' /proc/mounts
    return 0
  fi
  # macOS/BSD：mount 每行 dev on mp (type, opts)
  mount 2>/dev/null | awk '{mp=$3; type=$5; gsub(/[(),]/, "", type); printf "%-40s %-14s %s\n", mp, type, $1}'
  return 0
}

# mount_on SRC DST [OPTS] —— 挂载（root；OPTS 逗号分隔）
mount_on() {
  local __src=${1:-} __dst=${2:-} __opts=${3:-}
  if ! lin_is_root; then
    log_error "mount 需要 root"
    return "$SK_PRECOND"
  fi
  if [ ! -e "$__src" ]; then
    log_error "源不存在: $__src"
    return "$SK_PRECOND"
  fi
  if [ ! -d "$__dst" ]; then
    fs_ensure_dir "$__dst" 755 || return "$SK_ERR"
  fi
  # 已挂载就不重复挂（幂等）
  if awk -v d="$__dst" '$2 == d {found=1} END {exit !found}' /proc/mounts 2>/dev/null; then
    log_ok "已挂载: $__dst"
    return 0
  fi
  if [ -n "$__opts" ]; then
    run mount -o "$__opts" "$__src" "$__dst"
  else
    run mount "$__src" "$__dst"
  fi
  log_ok "挂载完成: $__src → $__dst"
  return 0
}

# mount_off DST —— 卸载（busy 时报错，不强拆）
mount_off() {
  local __dst=${1:-}
  if ! lin_is_root; then
    log_error "umount 需要 root"
    return "$SK_PRECOND"
  fi
  if [ ! -d "$__dst" ]; then
    log_error "挂载点不存在: $__dst"
    return "$SK_PRECOND"
  fi
  run umount "$__dst"
  log_ok "已卸载: $__dst"
  return 0
}

ltb_cmd mount "挂载点维护（list/on/off）" "mount [list|on SRC DST|off DST] [-o OPTS]" \
  --group "磁盘与清理" --risk medium
