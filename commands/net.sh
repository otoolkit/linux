#!/usr/bin/env bash
#
# net 子命令：网络诊断（只读探测）。
# 动作：ip（默认）| route | port HOST PORT（TCP 探测）| wait HOST PORT（等到通为止）
# | dns NAME（解析）| listen（监听端口）| ping HOST
# stdout 是数据；离线环境只有局域网时，外网探测失败是正常结果不是脚本错。

cmd_net() {
  local __action="" __limit="30"
  cli_opt_init
  cli_opt __limit --timeout -t 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-ip}
  case "$__action" in
    ip) net_ip ;;
    route) net_route ;;
    listen) net_listen ;;
    port)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ] || [ -z "${SK_OPTS_LEFT[2]:-}" ]; then
        log_error "用法: linuxtoolbox net port <host> <port>"
        return "$SK_USAGE"
      fi
      net_port "${SK_OPTS_LEFT[1]}" "${SK_OPTS_LEFT[2]}"
      ;;
    wait)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ] || [ -z "${SK_OPTS_LEFT[2]:-}" ]; then
        log_error "用法: linuxtoolbox net wait <host> <port> [--timeout N]"
        return "$SK_USAGE"
      fi
      net_wait "${SK_OPTS_LEFT[1]}" "${SK_OPTS_LEFT[2]}" "$__limit"
      ;;
    dns)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox net dns <name>"
        return "$SK_USAGE"
      fi
      lin_validated validate_not_empty "${SK_OPTS_LEFT[1]}" || return $?
      net_dns "${SK_OPTS_LEFT[1]}"
      ;;
    ping)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox net ping <host>"
        return "$SK_USAGE"
      fi
      net_ping "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      lin_suggest_action "${__action}" ip route listen port wait dns ping
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# net_ip —— 接口与地址
net_ip() {
  if os_has_cmd ip; then
    ip -brief address 2>/dev/null || ip addr 2>/dev/null
    return 0
  fi
  if os_has_cmd ifconfig; then
    ifconfig 2>/dev/null | awk '/^[a-z]/{iface=$1} /inet /{print iface, $2}'
    return 0
  fi
  log_error "ip/ifconfig 都不可用"
  return "$SK_PRECOND"
}

# net_route —— 路由表
net_route() {
  if os_has_cmd ip; then
    ip route 2>/dev/null
    return 0
  fi
  if os_has_cmd netstat; then
    netstat -rn 2>/dev/null
    return 0
  fi
  if os_has_cmd route; then
    route -n get default 2>/dev/null
    return 0
  fi
  log_error "无可用的路由查询工具"
  return "$SK_PRECOND"
}

# net_listen —— 监听端口
net_listen() {
  if os_has_cmd ss; then
    ss -tlnp 2>/dev/null || ss -tln 2>/dev/null
    return 0
  fi
  if os_has_cmd netstat; then
    netstat -tln 2>/dev/null
    return 0
  fi
  log_error "ss/netstat 都不可用"
  return "$SK_PRECOND"
}

# net_port HOST PORT —— TCP 连接探测（3 秒超时）
# 探测失败返回 SK_PRECOND 并说明原因：这是「结果」不是脚本崩了，
# 但退出码要能让调用方区分通/不通。
net_port() {
  local __host=${1:-} __port=${2:-}
  lin_validated validate_port "$__port" || return $?
  log_info "探测 ${__host}:${__port}（超时 3s）"
  if os_has_cmd nc; then
    if nc -z -G 3 "$__host" "$__port" 2>/dev/null || nc -z -w 3 "$__host" "$__port" 2>/dev/null; then
      printf '%s:%s OPEN\n' "$__host" "$__port"
      return 0
    fi
    printf '%s:%s CLOSED/FILTERED\n' "$__host" "$__port"
    return "$SK_PRECOND"
  fi
  # 没有 nc：用 bash 自带的 /dev/tcp。
  # 连接放在子 shell 里做：exec 的重定向会落到调用方 shell（shellkit 文档里的坑）。
  if (: <"/dev/tcp/${__host}/${__port}") 2>/dev/null; then
    printf '%s:%s OPEN\n' "$__host" "$__port"
    return 0
  fi
  printf '%s:%s CLOSED/FILTERED\n' "$__host" "$__port"
  return "$SK_PRECOND"
}

# net_wait HOST PORT TIMEOUT —— 等到端口通为止（部署脚本里等依赖服务就绪）
# 走 shellkit 的 net_wait_port：每秒探一次，超时返回 SK_NET(4)。
net_wait() {
  local __host=${1:-} __port=${2:-} __limit=${3:-30}
  lin_validated validate_port "$__port" || return $?
  if ! lin_is_number "$__limit" || [ "$__limit" -le 0 ]; then
    log_error "timeout 必须是正整数: $__limit"
    return "$SK_USAGE"
  fi
  log_info "等待 ${__host}:${__port} 就绪（最多 ${__limit}s）..."
  if net_wait_port "$__host" "$__port" "$__limit"; then
    printf '%s:%s READY\n' "$__host" "$__port"
    log_ok "已就绪: ${__host}:${__port}"
    return 0
  fi
  printf '%s:%s TIMEOUT\n' "$__host" "$__port"
  log_error "${__limit}s 内未就绪: ${__host}:${__port}"
  return "$SK_NET"
}

# net_dns NAME —— 域名解析
net_dns() {
  local __name=${1:-}
  if os_has_cmd getent; then
    getent hosts "$__name" 2>/dev/null && return 0
  fi
  if os_has_cmd dscacheutil; then
    dscacheutil -q host -a name "$__name" 2>/dev/null && return 0
  fi
  if os_has_cmd nslookup; then
    nslookup "$__name" 2>/dev/null && return 0
  fi
  log_error "解析失败或无解析工具: $__name"
  return "$SK_PRECOND"
}

# net_ping HOST —— ping 3 次（离线环境失败是正常结果）
net_ping() {
  local __host=${1:-}
  log_info "ping ${__host}（3 次）"
  if os_has_cmd ping; then
    if [ "$(os_name)" = "darwin" ]; then
      ping -c 3 "$__host"
    else
      ping -c 3 -W 2 "$__host"
    fi
    return $?
  fi
  log_error "无 ping 命令"
  return "$SK_PRECOND"
}

ltb_cmd net "网络诊断（只读探测）" "net [ip|route|listen|ping HOST|port HOST PORT|wait HOST PORT|dns NAME] [--timeout N]" \
  --group "网络" --risk low
