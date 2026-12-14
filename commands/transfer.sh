#!/usr/bin/env bash
#
# transfer 子命令：跨主机文件传输（scp 通道 + 双向 sha256 校验）。
# 动作：push（本机→远端）| pull（远端→本机）| relay（远端→远端，经本机中转）
#
#   linuxtoolbox transfer push ./bundle.tar.gz user@host:/tmp/
#   linuxtoolbox transfer pull user@host:/etc/chrony.conf ./backup/
#   linuxtoolbox transfer relay a@h1:/tmp/b.tar.gz b@h2:/tmp/b.tar.gz
#
# 传输后自动双端 sha256 比对（--no-verify 跳过）；--dry-run 只打印计划。
# 依赖 ssh/scp（离线环境常见密钥直连；跳板环境请在跳板上跑本命令）。

cmd_transfer() {
  local __port="" __identity="" __timeout="" __noverify="" __dryrun=""
  cli_opt_init
  cli_opt __port --port -p 1
  cli_opt __identity --identity -i 1
  cli_opt __timeout --timeout "" 1
  cli_opt __noverify --no-verify
  cli_opt __dryrun --dry-run
  cli_opts "$@" || return $?

  app_conf_load || return $?

  local __action=${SK_OPTS_LEFT[0]:-}
  case "$__action" in
    push | pull | relay) ;;
    *)
      lin_suggest_action "${__action}" push pull relay
      return "$SK_USAGE"
      ;;
  esac

  lin_need_tools ssh scp || return "$SK_PRECOND"

  # ssh/scp 公共参数 —— 端口旗标两家不同（scp -P / ssh -p），分开建
  local __sshopts="" __scpopts=""
  [ -n "$__port" ] && {
    __sshopts="$__sshopts -p $__port"
    __scpopts="$__scpopts -P $__port"
  }
  [ -n "$__identity" ] && {
    __sshopts="$__sshopts -i $__identity"
    __scpopts="$__scpopts -i $__identity"
  }
  [ -n "$__timeout" ] && {
    __sshopts="$__sshopts -o ConnectTimeout=$__timeout"
    __scpopts="$__scpopts -o ConnectTimeout=$__timeout"
  }
  # 批处理模式：不问密码/主机指纹（脚本场景）；交互式输密码仍可用
  __sshopts="$__sshopts -o BatchMode=yes"
  __scpopts="$__scpopts -o BatchMode=yes"

  case "$__action" in
    push) transfer_push "${SK_OPTS_LEFT[1]:-}" "${SK_OPTS_LEFT[2]:-}" "$__sshopts" "$__scpopts" ;;
    pull) transfer_pull "${SK_OPTS_LEFT[1]:-}" "${SK_OPTS_LEFT[2]:-}" "$__sshopts" "$__scpopts" ;;
    relay) transfer_relay "${SK_OPTS_LEFT[1]:-}" "${SK_OPTS_LEFT[2]:-}" "$__sshopts" "$__scpopts" ;;
  esac
  return $?
}

# _transfer_parse SPEC OUTVAR_HOST OUTVAR_PATH —— user@host:path 拆开
_transfer_parse() {
  local __spec=${1:-} __hvar=${2:-} __pvar=${3:-} __host="" __path=""
  case "$__spec" in
    *:*) ;;
    *)
      log_error "远端地址格式应为 user@host:path，收到: ${__spec}"
      return "$SK_USAGE"
      ;;
  esac
  __host=${__spec%%:*}
  __path=${__spec#*:}
  if [ -z "$__host" ] || [ -z "$__path" ]; then
    log_error "远端地址格式应为 user@host:path，收到: ${__spec}"
    return "$SK_USAGE"
  fi
  printf -v "$__hvar" '%s' "$__host"
  printf -v "$__pvar" '%s' "$__path"
  return 0
}

# _transfer_sha FILE —— 本机 sha256
_transfer_sha() {
  if os_has_cmd shasum; then
    shasum -a 256 "$1" 2>/dev/null | awk '{print $1}'
  elif os_has_cmd sha256sum; then
    sha256sum "$1" 2>/dev/null | awk '{print $1}'
  else
    printf ''
  fi
}

# _transfer_sha_remote HOST SSH_OPTS PATH —— 远端 sha256（两套命令都试）
_transfer_sha_remote() {
  local __host=${1:-} __opts=${2:-} __path=${3:-}
  # shellcheck disable=SC2086
  ssh $__opts "$__host" "sha256sum '$__path' 2>/dev/null || shasum -a 256 '$__path' 2>/dev/null || openssl dgst -sha256 '$__path' 2>/dev/null" \
    | awk '{print $NF; exit}'
}

# _transfer_verify LOCAL HOST REMOTE SSH_OPTS —— 双端比对（0 一致 / 5 不一致）
_transfer_verify() {
  local __local=${1:-} __host=${2:-} __remote=${3:-} __opts=${4:-}
  local __lh="" __rh=""
  __lh=$(_transfer_sha "$__local")
  __rh=$(_transfer_sha_remote "$__host" "$__opts" "$__remote")
  if [ -z "$__lh" ] || [ -z "$__rh" ]; then
    log_warn "无法完成双端校验（本机=${__lh:-?} 远端=${__rh:-?}），按未验证处理"
    return 0
  fi
  if [ "$__lh" = "$__rh" ]; then
    log_ok "双端 sha256 一致: ${__lh}"
    return 0
  fi
  log_error "双端 sha256 不一致（本机 ${__lh}，远端 ${__rh}）"
  return "$SK_VERIFY"
}

transfer_push() {
  local __local=${1:-} __spec=${2:-} __opts=${3:-} __scp=${4:-}
  local __host="" __remote=""
  if [ -z "$__local" ] || [ -z "$__spec" ]; then
    log_error "用法: linuxtoolbox transfer push <local> <user@host>:<remote>"
    return "$SK_USAGE"
  fi
  if [ ! -f "$__local" ]; then
    log_error "本地文件不存在: $__local"
    return "$SK_PRECOND"
  fi
  _transfer_parse "$__spec" __host __remote || return $?
  # shellcheck disable=SC2086
  log_info "push $__local → ${__host}:${__remote}"
  if [ -n "${__dryrun:-}" ]; then
    printf 'DRY-RUN: scp %s %s %s\n' "$__scp" "$__local" "$__spec"
    return 0
  fi
  # shellcheck disable=SC2086
  run scp $__scp "$__local" "${__host}:${__remote}" || return $?
  if [ -z "${__noverify:-}" ]; then
    _transfer_verify "$__local" "$__host" "$__remote" "$__opts" || return $?
  fi
  printf '%s\n' "$__spec"
  return 0
}

transfer_pull() {
  local __spec=${1:-} __local=${2:-} __opts=${3:-} __scp=${4:-}
  local __host="" __remote=""
  if [ -z "$__spec" ] || [ -z "$__local" ]; then
    log_error "用法: linuxtoolbox transfer pull <user@host>:<remote> <local>"
    return "$SK_USAGE"
  fi
  _transfer_parse "$__spec" __host __remote || return $?
  log_info "pull ${__host}:${__remote} → $__local"
  if [ -n "${__dryrun:-}" ]; then
    printf 'DRY-RUN: scp %s %s %s\n' "$__scp" "$__spec" "$__local"
    return 0
  fi
  # shellcheck disable=SC2086
  run scp $__scp "${__host}:${__remote}" "$__local" || return $?
  if [ -z "${__noverify:-}" ] && [ -f "$__local" ]; then
    _transfer_verify "$__local" "$__host" "$__remote" "$__opts" || return $?
  fi
  printf '%s\n' "$__local"
  return 0
}

transfer_relay() {
  local __src=${1:-} __dst=${2:-} __opts=${3:-} __scp=${4:-}
  local __shost="" __spath="" __dhost="" __dpath="" __tmp=""
  if [ -z "$__src" ] || [ -z "$__dst" ]; then
    log_error "用法: linuxtoolbox transfer relay <user@host>:<src> <user@host>:<dst>"
    return "$SK_USAGE"
  fi
  _transfer_parse "$__src" __shost __spath || return $?
  _transfer_parse "$__dst" __dhost __dpath || return $?
  log_info "relay ${__shost}:${__spath} → ${__dhost}:${__dpath}（经本机中转）"
  if [ -n "${__dryrun:-}" ]; then
    printf 'DRY-RUN: scp %s %s TMP && scp %s TMP %s\n' "$__scp" "$__src" "$__scp" "$__dst"
    return 0
  fi
  __tmp=$(mktemp "${TMPDIR:-/tmp}/ltb-relay.XXXXXX") || return "$SK_ERR"
  rm -f "$__tmp"
  trap_push "rm -f '$__tmp'"
  trap_install
  transfer_pull "$__src" "$__tmp" "$__opts" "$__scp" >/dev/null || return $?
  transfer_push "$__tmp" "$__dst" "$__opts" "$__scp" >/dev/null || return $?
  log_ok "中转完成: ${__src} → ${__dst}"
  printf '%s\n' "$__dst"
  return 0
}

ltb_cmd transfer "跨主机传输（scp + 双端 sha256 校验）" "transfer [push|pull|relay] ... [--port P] [--identity F] [--timeout N] [--no-verify] [--dry-run]" \
  --group "收集与工具" --requires "scp" --risk medium
