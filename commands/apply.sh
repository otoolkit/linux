#!/usr/bin/env bash
#
# apply 子命令：导入采集包（gather 产物）并把配置应用到本机。
# 用法：apply <bundle.tar.gz|gather-dir> [--item ntp|resolv|hosts|sysctl|all] [--yes] [--root DIR]
#
# 默认 dry-run：只打印「将要写什么」；--yes 才动手（TTY 下再过二次确认）。
# 应用前目标文件一律 fs_backup 留退路；每一步写操作日志。
# --root DIR 给所有目标路径加前缀（默认 /）——测试与镜像构建用。
#
# 条目映射（gather 目录 → 本机目标）：
#   ntp     ntp/chrony.conf→/etc/chrony.conf  ntp/ntp.conf→/etc/ntp.conf
#           ntp/timesyncd.conf→/etc/systemd/timesyncd.conf
#   resolv  net/resolv.conf→/etc/resolv.conf
#   hosts   net/hosts→/etc/hosts
#   sysctl  sysctl/*→/etc/sysctl.d/99-linuxtoolbox-gather.conf（合并）+ sysctl --system

cmd_apply() {
  local __yes="" __item="" __root=""
  cli_opt_init
  cli_opt __yes --yes -y
  cli_opt __item --item -i 1
  cli_opt __root --root -r 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  local __src=${SK_OPTS_LEFT[0]:-}
  if [ -z "$__src" ]; then
    log_error "用法: linuxtoolbox apply <bundle.tar.gz|gather-dir> [--item ...] [--yes] [--root DIR]"
    return "$SK_USAGE"
  fi

  # ---- 导入：tar 包先解开（路径穿越防护），目录直接用 ----
  local __dir="" __tmp=""
  if [ -f "$__src" ]; then
    __tmp=$(mktemp -d "${TMPDIR:-/tmp}/ltb-apply.XXXXXX") || return "$SK_ERR"
    trap_push "rm -rf '$__tmp'"
    trap_install
    log_info "导入采集包: $__src"
    archive_extract "$__src" "$__tmp" || {
      local __rc=$?
      log_error "导入失败（rc=${__rc}）"
      return "$__rc"
    }
    __dir=$(find "$__tmp" -maxdepth 2 -name MANIFEST -type f 2>/dev/null | awk 'NR==1')
    if [ -z "$__dir" ]; then
      # 也许 MANIFEST 就在顶层
      [ -f "$__tmp/MANIFEST" ] && __dir="$__tmp"
    fi
    if [ -z "$__dir" ]; then
      log_error "不是有效的采集包（找不到 MANIFEST）"
      return "$SK_VERIFY"
    fi
    __dir=$(dirname "$__dir")
  elif [ -d "$__src" ]; then
    if [ ! -f "$__src/MANIFEST" ]; then
      log_error "不是有效的采集目录（找不到 MANIFEST）: $__src"
      return "$SK_VERIFY"
    fi
    __dir="$__src"
  else
    log_error "导入源不存在: $__src"
    return "$SK_PRECOND"
  fi

  # ---- 校验 MANIFEST 里的 sha256（对不上就一个字节不应用）----
  apply_verify_manifest "$__dir" || return $?

  local __to="${__root:-/}"
  case "$__to" in
    */) ;;
    *) __to="$__to/" ;;
  esac

  # --yes 真写系统配置：TTY 下二次确认（非交互放行，--yes 即授权）
  if [ -n "$__yes" ]; then
    lin_confirm_danger "apply ${__item:-all} --yes" || return 1
  fi

  local __item="${__item:-all}"
  case "$__item" in
    all | ntp | resolv | hosts | sysctl) ;;
    *)
      lin_suggest_action "${__item}" all ntp resolv hosts sysctl
      return "$SK_USAGE"
      ;;
  esac

  local __count=0
  case "$__item" in
    all | ntp)
      apply_file "$__dir/ntp/chrony.conf" "${__to}etc/chrony.conf" || return $?
      apply_file "$__dir/ntp/ntp.conf" "${__to}etc/ntp.conf" || return $?
      apply_file "$__dir/ntp/timesyncd.conf" "${__to}etc/systemd/timesyncd.conf" || return $?
      ;;
  esac
  case "$__item" in
    all | resolv)
      apply_file "$__dir/net/resolv.conf" "${__to}etc/resolv.conf" || return $?
      ;;
  esac
  case "$__item" in
    all | hosts)
      apply_file "$__dir/net/hosts" "${__to}etc/hosts" || return $?
      ;;
  esac
  case "$__item" in
    all | sysctl)
      apply_sysctl_bundle "$__dir" "$__to" || return $?
      ;;
  esac

  if [ -z "${__dryrun:-}" ] && [ -n "$__yes" ]; then
    log_ok "应用完成"
  fi
  return 0
}

# apply_verify_manifest DIR —— 逐文件 sha256 对 MANIFEST
apply_verify_manifest() {
  local __dir=${1:-} __bad=0 __line="" __want="" __f="" __got=""
  while IFS= read -r __line; do
    case "$__line" in
      '#'* | '' | *=*) continue ;;
    esac
    __want=$(printf '%s\n' "$__line" | awk '{print $1}')
    __f=$(printf '%s\n' "$__line" | awk '{print $2}')
    [ -f "$__dir/$__f" ] || continue
    if os_has_cmd shasum; then
      __got=$(shasum -a 256 "$__dir/$__f" | awk '{print $1}')
    elif os_has_cmd sha256sum; then
      __got=$(sha256sum "$__dir/$__f" | awk '{print $1}')
    else
      log_warn "无 sha256 工具，跳过清单校验"
      return 0
    fi
    if [ "$__got" != "$__want" ]; then
      log_error "采集包校验失败: ${__f}（期望 ${__want}，实际 ${__got}）"
      __bad=1
    fi
  done <"$__dir/MANIFEST"
  if [ "$__bad" -ne 0 ]; then
    return "$SK_VERIFY"
  fi
  log_ok "采集包校验通过（MANIFEST）"
  return 0
}

# apply_file SRC DST —— 单文件应用（dry-run 打计划；--yes 才写）
apply_file() {
  local __src=${1:-} __dst=${2:-}
  [ -f "$__src" ] || return 0 # gather 里没有该项就跳过
  if [ -z "${__yes:-}" ]; then
    printf 'DRY-RUN: %s → %s\n' "$__src" "$__dst"
    return 0
  fi
  log_info "应用: $__src → $__dst"
  fs_backup "$__dst" 5 >/dev/null 2>&1 || true
  fs_ensure_dir "$(dirname "$__dst")" >/dev/null 2>&1 || true
  fs_atomic_copy "$__src" "$__dst" || {
    log_error "写入失败: $__dst"
    return "$SK_ERR"
  }
  log_ok "已应用: $__dst"
  return 0
}

# apply_sysctl_bundle DIR TO —— sysctl 合并写入 /etc/sysctl.d/ 并生效
apply_sysctl_bundle() {
  local __dir=${1:-} __to=${2:-} __dst="" __f=""
  __dst="${__to}etc/sysctl.d/99-linuxtoolbox-gather.conf"
  if [ -z "${__yes:-}" ]; then
    printf 'DRY-RUN: %s/sysctl/* → %s （合并）\n' "$__dir" "$__dst"
    return 0
  fi
  log_info "合并 sysctl 配置 → $__dst"
  fs_backup "$__dst" 5 >/dev/null 2>&1 || true
  fs_ensure_dir "$(dirname "$__dst")" >/dev/null 2>&1 || true
  {
    printf '# merged by linuxtoolbox apply (%s)\n' "$(lin_ts)"
    if [ -f "$__dir/sysctl/sysctl.conf" ]; then
      cat "$__dir/sysctl/sysctl.conf"
    fi
    for __f in "$__dir"/sysctl/sysctl.d/*; do
      [ -f "$__f" ] || continue
      printf '\n# from %s\n' "$(basename "$__f")"
      cat "$__f"
    done
  } >"$__dst.tmp" 2>/dev/null
  mv "$__dst.tmp" "$__dst" 2>/dev/null || {
    rm -f "$__dst.tmp"
    log_error "写入失败: $__dst"
    return "$SK_ERR"
  }
  log_ok "已应用: $__dst"
  # 真实根才尝试生效（测试的 --root 树下不碰真内核）
  if [ "$__to" = "/" ] && os_has_cmd sysctl && lin_is_root; then
    run --no-die sysctl --system >/dev/null 2>&1 && log_ok "sysctl --system 已生效" \
      || log_warn "sysctl 生效失败（可手动执行 sysctl --system）"
  fi
  return 0
}

ltb_cmd apply "导入采集包并应用配置（默认 dry-run）" "apply <bundle|dir> [--item ntp|resolv|hosts|sysctl|all] [--yes] [--root DIR]" \
  --group "收集与工具" --risk high
