#!/usr/bin/env bash
#
# user 子命令：用户与权限检查（只读）。
# 动作：list（登录用户）| sudo（sudo 组成员）| last（最近登录）| id [NAME]
# stdout 是数据。

cmd_user() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) user_list ;;
    sudo) user_sudo ;;
    last) user_last ;;
    id)
      user_id "${SK_OPTS_LEFT[1]:-}"
      ;;
    *)
      log_error "未知动作: ${__action}（可用: list|sudo|last|id [NAME]）"
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# user_list —— 当前登录的用户与会话
user_list() {
  printf '%-20s %-8s %-16s %s\n' "USER" "TTY" "FROM" "LOGIN-TIME"
  who 2>/dev/null | awk '{printf "%-20s %-8s %-16s %s %s %s\n", $1, $2, $3, $4, $5, $6}'
  # 没有 who 输出时至少给一行占位，避免「空表 vs 没跑」的歧义
  if [ -z "$(who 2>/dev/null)" ]; then
    printf '%s\n' "(no active sessions)"
  fi
  return 0
}

# user_sudo —— sudo/wheel 组成员（只读）
user_sudo() {
  local __found=0
  if [ -r /etc/group ]; then
    local __line
    while IFS= read -r __line; do
      case "$__line" in
        sudo:* | wheel:* | admin:*)
          printf '%s\n' "$__line"
          __found=1
          ;;
      esac
    done </etc/group
  fi
  if [ "$__found" -eq 0 ]; then
    if os_has_cmd id; then
      # macOS：dscl 查 admin 组
      if os_has_cmd dscl; then
        dscl . -read /Groups/admin GroupMembership 2>/dev/null || printf '%s\n' "(no sudo group found)"
      else
        printf '%s\n' "(no sudo group found)"
      fi
    fi
  fi
  return 0
}

# user_last —— 最近登录记录
user_last() {
  if os_has_cmd last; then
    last -n 20 2>/dev/null | awk 'NR<=21'
    return 0
  fi
  if os_has_cmd lastlog; then
    lastlog 2>/dev/null | awk 'NR==1 || $NF != "**Never logged in**"'
    return 0
  fi
  log_error "无 last/lastlog 命令"
  return "$SK_PRECOND"
}

# user_id [NAME] —— 用户身份明细（省略 NAME 则查当前用户）
user_id() {
  local __name=${1:-}
  if [ -n "$__name" ]; then
    id "$__name"
  else
    id
  fi
  return $?
}

ltb_cmd user "用户与权限检查（只读）" "user [list|sudo|last|id [NAME]]" \
  --group "安全与权限" --risk low
