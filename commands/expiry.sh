#!/usr/bin/env bash
#
# expiry 子命令：密码与账户过期检查（只读）。
# 动作：list（默认，全部系统账户）| user NAME
# 依赖 chage（shadow-utils）；没有就退化为读 /etc/shadow 的字段说明。

cmd_expiry() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) expiry_list ;;
    user)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox expiry user <name>"
        return "$SK_USAGE"
      fi
      expiry_user "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      log_error "未知动作: ${__action}（可用: list|user NAME）"
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# expiry_list —— 账户的密码有效期
# 不按 UID 阈值过滤：macOS 人类账户从 501 起，Linux 从 1000 起，阈值必错一边。
# 改为：跳过 shell 是 nologin/false 的（系统服务账户），负数 UID（nobody）由
# lin_is_number 挡掉，root 保留（root 的密码过期策略也值得看）。
expiry_list() {
  printf '%-20s %-12s %-12s %s\n' "USER" "EXPIRES" "LAST-CHAGE" "WARN-DAYS"
  if os_has_cmd chage; then
    local __line="" __name="" __uid="" __shell="" __exp="" __last="" __warn=""
    while IFS=: read -r __name _ __uid _ _ _ __shell; do
      lin_is_number "$__uid" || continue
      case "$__shell" in
        */nologin | */false) continue ;;
      esac
      __line=$(chage -l "$__name" 2>/dev/null || true)
      __exp=$(printf '%s\n' "$__line" | awk -F': ' '/Account expires/ {print $2}')
      __last=$(printf '%s\n' "$__line" | awk -F': ' '/Last password change/ {print $2}')
      __warn=$(printf '%s\n' "$__line" | awk -F': ' '/Number of days of warning/ {print $2}')
      printf '%-20s %-12s %-12s %s\n' \
        "$__name" \
        "${__exp:-never}" \
        "${__last:-?}" \
        "${__warn:-?}"
    done </etc/passwd
    return 0
  fi
  log_warn "无 chage 命令（装 shadow-utils 后可用）"
  return 0
}

# expiry_user NAME —— 单账户完整过期信息
expiry_user() {
  local __name=${1:-}
  if os_has_cmd chage; then
    chage -l "$__name" 2>/dev/null || {
      log_error "查不到账户: $__name"
      return "$SK_PRECOND"
    }
    return 0
  fi
  # 退化：直接看 shadow 第 3/4/5 字段（需要 root）
  if lin_is_root && [ -r /etc/shadow ]; then
    local __rec=""
    __rec=$(awk -F: -v u="$__name" '$1 == u {print $3, $4, $5}' /etc/shadow 2>/dev/null)
    if [ -n "$__rec" ]; then
      # shellcheck disable=SC2086
      set -- $__rec
      printf '%-24s %s\n' "Last change (days)" "${1:-?}"
      printf '%-24s %s\n' "Min days" "${2:-?}"
      printf '%-24s %s\n' "Max days" "${3:-?}"
      return 0
    fi
    log_error "查不到账户: $__name"
    return "$SK_PRECOND"
  fi
  log_error "无 chage 且读不到 /etc/shadow（需要 root）"
  return "$SK_PRECOND"
}

ltb_cmd expiry "密码与账户过期检查（只读）" "expiry [list|user NAME]" \
  --group "安全与权限" --risk low
