#!/usr/bin/env bash
#
# firewall 子命令：防火墙状态（只读）。
# 动作：status（默认，探测哪家在管）| rules（列出规则）
# 支持：nftables / iptables / ufw / firewalld；都没有就明确说明。

cmd_firewall() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-status}
  case "$__action" in
    status) firewall_status ;;
    rules) firewall_rules ;;
    *)
      log_error "未知动作: ${__action}（可用: status|rules）"
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# firewall_backend —— 探测当前防火墙后端（stdout 输出，没有则空）
# 判定用「先捕获再匹配」，不用 cmd | grep -q：grep 提前退出会让上游吃
# SIGPIPE，pipefail 下把「是 ufw」误判成否。
firewall_backend() {
  local __s=""
  if os_has_cmd ufw; then
    __s=$(ufw status 2>/dev/null || true)
    case "$__s" in
      *'Status: active'*)
        printf '%s\n' "ufw"
        return 0
        ;;
    esac
  fi
  if os_has_cmd firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
    printf '%s\n' "firewalld"
    return 0
  fi
  if os_has_cmd nft && nft list ruleset >/dev/null 2>&1; then
    printf '%s\n' "nftables"
    return 0
  fi
  if os_has_cmd iptables && iptables -L >/dev/null 2>&1; then
    printf '%s\n' "iptables"
    return 0
  fi
  printf '\n'
  return 1
}

# firewall_status —— 哪家在管、开没开
firewall_status() {
  local __be=""
  __be=$(firewall_backend || true)
  if [ -z "$__be" ]; then
    printf '%-14s %s\n' "Backend" "none detected"
    printf '%-14s %s\n' "Note" "本机未发现活跃防火墙（或无权限读取）"
    return 0
  fi
  printf '%-14s %s\n' "Backend" "$__be"
  case "$__be" in
    ufw)
      ufw status verbose 2>/dev/null | awk 'NR<=8 {print}'
      ;;
    firewalld)
      printf '%-14s %s\n' "Zone" "$(firewall-cmd --get-active-zones 2>/dev/null | awk 'NR==1 {print $1}')"
      printf '%-14s %s\n' "Default" "$(firewall-cmd --get-default-zone 2>/dev/null)"
      ;;
    nftables)
      printf '%-14s %s\n' "Tables" "$(nft list tables 2>/dev/null | lin_count_lines)"
      ;;
    iptables)
      local __n
      __n=$(iptables -L 2>/dev/null | grep -c '^Chain' || printf '0')
      printf '%-14s %s\n' "Chains" "$__n"
      ;;
  esac
  return 0
}

# firewall_rules —— 打印规则明细（只读）
firewall_rules() {
  local __be=""
  __be=$(firewall_backend || true)
  case "$__be" in
    ufw) ufw status numbered 2>/dev/null ;;
    firewalld) firewall-cmd --list-all 2>/dev/null ;;
    nftables) nft list ruleset 2>/dev/null ;;
    iptables) iptables -L -n -v 2>/dev/null ;;
    *)
      log_warn "未发现活跃防火墙"
      return 0
      ;;
  esac
  return 0
}

ltb_cmd firewall "防火墙状态（只读）" "firewall [status|rules]" \
  --group "安全与权限" --risk low
