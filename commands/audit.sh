#!/usr/bin/env bash
#
# audit 子命令：安全基线只读扫描。
# 检查项：空密码账户 / sudoers 权限 / 全局可写目录 / SUID 数量 / sshd 策略
# 退出码：0=无 FAIL（可有 WARN），1=存在 FAIL 项。全部只读，不改任何配置。

cmd_audit() {
  local __scope="" __json="" __drc=0

  cli_opt_init
  cli_opt __json --json -j
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __scope=${SK_OPTS_LEFT[0]:-all}

  # --json：明细走 stderr，stdout 只留一行 JSON（与 health 同一契约）
  if [ -n "$__json" ]; then
    {
      lin_check_begin "安全基线扫描 ($__scope)"
      _audit_dispatch "$__scope" || __drc=$?
    } >&2
    if [ "$__drc" -ne 0 ]; then
      return "$__drc"
    fi
    lin_check_summary_json
    if [ "${LIN_CHK_FAIL:-0}" -gt 0 ]; then
      return "$SK_ERR"
    fi
    return 0
  fi

  lin_check_begin "安全基线扫描 ($__scope)"
  _audit_dispatch "$__scope" || __drc=$?
  if [ "$__drc" -ne 0 ]; then
    return "$__drc"
  fi
  lin_check_end
}

# _audit_dispatch SCOPE —— 按范围跑检查项
_audit_dispatch() {
  local __scope=${1:-all}
  case "$__scope" in
    all)
      audit_passwd || true
      audit_sudoers || true
      audit_worldwritable || true
      audit_suid || true
      audit_sshd || true
      ;;
    passwd) audit_passwd || true ;;
    sudoers) audit_sudoers || true ;;
    writable) audit_worldwritable || true ;;
    suid) audit_suid || true ;;
    sshd) audit_sshd || true ;;
    *)
      lin_suggest_action "${__scope}" all passwd sudoers writable suid sshd
      return "$SK_USAGE"
      ;;
  esac
  return 0
}

# audit_passwd —— 空密码账户（读 /etc/shadow 第 2 字段，需要 root）
audit_passwd() {
  if [ ! -r /etc/shadow ]; then
    lin_check_skip "空密码检查: 读不到 /etc/shadow（需要 root）"
    return 0
  fi
  local __hits=""
  __hits=$(awk -F: '$2 == "" {print $1}' /etc/shadow 2>/dev/null)
  if [ -n "$__hits" ]; then
    local __u=""
    while IFS= read -r __u; do
      [ -z "$__u" ] && continue
      lin_check_fail "空密码账户: $__u"
    done <<<"$__hits"
  else
    lin_check_ok "无空密码账户"
  fi
  return 0
}

# audit_sudoers —— sudoers 及 sudoers.d 权限（组/其他可写即不合格）
audit_sudoers() {
  local __f="" __mode="" __bad=0 __g=0 __o=0
  for __f in /etc/sudoers /etc/sudoers.d/*; do
    [ -f "$__f" ] || continue
    __mode=$(stat -c '%a' "$__f" 2>/dev/null || stat -f '%Lp' "$__f" 2>/dev/null || printf '')
    [ -n "$__mode" ] || continue
    lin_is_number "$__mode" || continue
    # 位运算：组写位 = (mode/10)%10 的 bit1，其他写位 = mode%10 的 bit1
    __g=$(( (__mode / 10) % 10 ))
    __o=$(( __mode % 10 ))
    if [ $(( __g & 2 )) -ne 0 ] || [ $(( __o & 2 )) -ne 0 ]; then
      lin_check_fail "sudoers 可被写入(${__mode}): $__f"
      __bad=1
    fi
  done
  if [ "$__bad" -eq 0 ]; then
    lin_check_ok "sudoers 权限正常"
  fi
  return 0
}

# audit_worldwritable —— 常见目录下的全局可写目录（限深度，不扫全盘）
audit_worldwritable() {
  local __hits="" __d=""
  if ! os_has_cmd find; then
    lin_check_skip "可写目录检查: 无 find"
    return 0
  fi
  # shellcheck disable=SC2086  # __roots 本来就要按空格分词
  __hits=$(find /etc /usr/local /opt /srv /home -xdev -maxdepth 4 -type d -perm -0002 2>/dev/null | awk 'NR<=20')
  if [ -n "$__hits" ]; then
    while IFS= read -r __d; do
      [ -z "$__d" ] && continue
      lin_check_warn "全局可写目录: $__d"
    done <<<"$__hits"
  else
    lin_check_ok "常见目录下无全局可写目录"
  fi
  return 0
}

# audit_suid —— SUID/SGID 文件数量与清单（数量异常多要警惕）
audit_suid() {
  local __n=0 __list="" __all=""
  if [ ! -d /usr ]; then
    lin_check_skip "SUID 检查: 无 /usr"
    return 0
  fi
  # 数量与清单分开取：清单截断到 30 个，总数要数全，否则「>40」永远触发不了
  __all=$(find /usr /bin /sbin -xdev -type f \( -perm -4000 -o -perm -2000 \) 2>/dev/null)
  if [ -z "$__all" ]; then
    lin_check_ok "无 SUID/SGID 文件"
    return 0
  fi
  __n=$(printf '%s\n' "$__all" | lin_count_lines)
  __list=$(printf '%s\n' "$__all" | awk 'NR<=30')
  if [ "$__n" -gt 40 ]; then
    lin_check_warn "SUID/SGID 文件偏多: ${__n}（审计清单前 30 个）"
  else
    lin_check_ok "SUID/SGID 文件: $__n 个"
  fi
  local __f=""
  while IFS= read -r __f; do
    [ -z "$__f" ] && continue
    printf '       %s\n' "$__f"
  done <<<"$__list"
  return 0
}

# audit_sshd —— sshd 关键策略（PermitRootLogin / PasswordAuthentication）
audit_sshd() {
  local __cfg="" __root="" __pw=""
  for __cfg in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
    [ -f "$__cfg" ] || continue
    __root=$(awk 'BEGIN{IGNORECASE=1} /^[[:space:]]*PermitRootLogin/ {print $2; exit}' "$__cfg" 2>/dev/null)
    __pw=$(awk 'BEGIN{IGNORECASE=1} /^[[:space:]]*PasswordAuthentication/ {print $2; exit}' "$__cfg" 2>/dev/null)
    [ -n "$__root" ] && break
  done

  if [ -z "$__root" ] && [ -z "$__pw" ]; then
    # 文件读到了但两项都是注释默认值 ≠ 读不到文件，提示要说清楚
    if [ -r /etc/ssh/sshd_config ] || [ -d /etc/ssh/sshd_config.d ]; then
      lin_check_skip "sshd: 配置存在，但未显式设置 PermitRootLogin/PasswordAuthentication"
    else
      lin_check_skip "sshd 检查: 读不到 sshd_config（未安装或无权限）"
    fi
    return 0
  fi

  case "$__root" in
    yes)
      lin_check_warn "sshd 允许 root 登录（PermitRootLogin yes）"
      ;;
    no)
      lin_check_ok "sshd 禁止 root 登录"
      ;;
    '')
      lin_check_skip "sshd: 未显式配置 PermitRootLogin（默认值随版本变）"
      ;;
    *)
      lin_check_ok "sshd PermitRootLogin=$__root"
      ;;
  esac

  case "$__pw" in
    yes)
      lin_check_warn "sshd 允许密码登录（PasswordAuthentication yes）"
      ;;
    no)
      lin_check_ok "sshd 仅密钥登录"
      ;;
    '')
      lin_check_skip "sshd: 未显式配置 PasswordAuthentication"
      ;;
    *)
      lin_check_ok "sshd PasswordAuthentication=$__pw"
      ;;
  esac
  return 0
}

ltb_cmd audit "安全基线扫描（只读）" "audit [all|passwd|sudoers|writable|suid|sshd]" \
  --group "安全与权限" --risk low
