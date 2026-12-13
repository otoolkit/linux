#!/usr/bin/env bash
#
# smart 子命令：磁盘 S.M.A.R.T. 健康（只读）。
# 动作：list（默认，列磁盘）| health DISK（健康摘要）| attr DISK（关键属性）
# 依赖 smartctl（smartmontools）；没有就明确报前置条件错。

cmd_smart() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  if ! lin_need_tools smartctl; then
    return "$SK_PRECOND"
  fi

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) smart_list ;;
    health)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox smart health <disk>"
        return "$SK_USAGE"
      fi
      smart_health "${SK_OPTS_LEFT[1]}"
      ;;
    attr)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox smart attr <disk>"
        return "$SK_USAGE"
      fi
      smart_attr "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      log_error "未知动作: ${__action}（可用: list|health|attr）"
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# smart_list —— 枚举磁盘设备
smart_list() {
  printf '%-16s %s\n' "DEVICE" "MODEL"
  if [ -r /proc/scsi/scsi ]; then
    awk '/Type: Disk/ {print}' /proc/scsi/scsi 2>/dev/null
  fi
  local __d=""
  for __d in /dev/sd[a-z] /dev/nvme[0-9]n[0-9] /dev/vd[a-z] /dev/hd[a-z]; do
    [ -b "$__d" ] || continue
    printf '%-16s %s\n' "$__d" "$(smartctl -i "$__d" 2>/dev/null | awk -F': *' '/Device Model|Model Number/ {print $2; exit}')"
  done
  # macOS：diskutil 列盘（smartctl 通常不可用）
  if [ "$(os_name)" = "darwin" ] && os_has_cmd diskutil; then
    diskutil list 2>/dev/null | awk '/^\/dev\/disk/ {print $1, $2, $3}'
  fi
  return 0
}

# smart_health DISK —— 整体健康判定
smart_health() {
  local __disk=${1:-}
  if [ ! -b "$__disk" ] && [ ! -e "$__disk" ]; then
    log_error "设备不存在: $__disk"
    return "$SK_PRECOND"
  fi
  log_info "smartctl -H $__disk"
  local __out=""
  __out=$(smartctl -H "$__disk" 2>/dev/null)
  printf '%s\n' "$__out"
  if printf '%s' "$__out" | grep -q 'PASSED\|OK'; then
    log_ok "健康状态: PASSED"
    return 0
  fi
  if printf '%s' "$__out" | grep -q 'FAILED'; then
    log_error "健康状态: FAILED —— 磁盘可能即将故障，立即备份！"
    return "$SK_ERR"
  fi
  log_warn "无法判定（可能需要 root 或设备不支持 SMART）"
  return "$SK_PRECOND"
}

# smart_attr DISK —— 关键属性（5 Reallocated/197/198/187 等）
smart_attr() {
  local __disk=${1:-}
  if [ ! -b "$__disk" ] && [ ! -e "$__disk" ]; then
    log_error "设备不存在: $__disk"
    return "$SK_PRECOND"
  fi
  log_info "关键属性（RAW 值非 0 需关注）"
  smartctl -A "$__disk" 2>/dev/null \
    | awk 'NR==1 || /Reallocated|Current_Pending|Offline_Uncorrectable|Reported_Uncorrectable|UDMA_CRC|Power_On_Hours|Temperature/'
  return 0
}

ltb_cmd smart "磁盘 S.M.A.R.T. 健康（只读）" "smart [list|health DISK|attr DISK]" \
  --group "磁盘与清理" --requires "smartctl" --risk low
