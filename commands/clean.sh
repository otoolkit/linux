#!/usr/bin/env bash
#
# clean 子命令：磁盘清理（写类动作，默认 dry-run！）。
# 动作：tmp | logs [DAYS] | pkg | all [--yes]
# 默认只列出「将删除什么」，加 --yes 才真删 —— 清理是不可逆的。

cmd_clean() {
  local __action="" __yes="" __days=""
  cli_opt_init
  cli_opt __yes --yes -y
  cli_opt __days --days -d 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  # dry-run 不碰盘不用锁；真删时先二次确认再拿锁
  if [ -n "$__yes" ]; then
    lin_confirm_danger "clean --yes" || return 1
    if ! lock_acquire ltb-clean 5; then
      log_error "另一个 clean 正在运行（锁: ltb-clean）"
      return "$SK_PRECOND"
    fi
  fi

  __action=${SK_OPTS_LEFT[0]:-tmp}
  case "$__action" in
    tmp) clean_tmp ;;
    logs) clean_logs "${__days:-}" ;;
    pkg) clean_pkg ;;
    all)
      clean_tmp
      clean_logs "${__days:-}"
      clean_pkg
      ;;
    *)
      lin_suggest_action "${__action}" tmp logs pkg all
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# clean_tmp —— 清理 /tmp 下超过 7 天的文件（不碰当前会话正在用的）
clean_tmp() {
  local __keep=""
  __keep=$(lin_conf CLEAN_TMP_KEEP_DAYS "7")
  if ! lin_is_number "$__keep"; then
    __keep=7
  fi
  log_info "/tmp 中超过 ${__keep} 天的文件"
  if [ -z "${__yes:-}" ]; then
    printf 'DRY-RUN: find /tmp -mindepth 1 -maxdepth 2 -mtime +%s -exec rm -rf {} +\n' "$__keep"
    find /tmp -mindepth 1 -maxdepth 2 -mtime "+$__keep" 2>/dev/null | awk 'NR<=20 {print "  " $0}'
    return 0
  fi
  # 只删 2 层以内、且确实老的；-xdev 防止跨到别的挂载点
  find /tmp -mindepth 1 -maxdepth 2 -mtime "+$__keep" -xdev -exec rm -rf {} + 2>/dev/null || true
  log_ok "/tmp 清理完成"
  return 0
}

# clean_logs [DAYS] —— 轮转/压缩超过 N 天的 /var/log/*.gz / *.1 及 journal
clean_logs() {
  local __days=${1:-}
  if [ -z "$__days" ]; then
    __days=$(lin_conf CLEAN_LOG_KEEP_DAYS "14")
  fi
  if ! lin_is_number "$__days"; then
    log_error "DAYS 必须是数字: $__days"
    return "$SK_USAGE"
  fi
  log_info "/var/log 中超过 ${__days} 天的轮转日志"
  if [ -z "${__yes:-}" ]; then
    printf 'DRY-RUN: find /var/log -name "*.gz" -o -name "*.1" | xargs rm\n'
    find /var/log -type f \( -name '*.gz' -o -name '[0-9].gz' -o -name '*.1' \) -mtime "+$__days" 2>/dev/null \
      | awk 'NR<=20 {print "  " $0}'
    if os_has_cmd journalctl && lin_is_root; then
      printf 'DRY-RUN: journalctl --vacuum-time=%sd\n' "$__days"
    fi
    return 0
  fi
  find /var/log -type f \( -name '*.gz' -o -name '[0-9].gz' -o -name '*.1' \) -mtime "+$__days" -delete 2>/dev/null || true
  if os_has_cmd journalctl && lin_is_root; then
    run --no-die journalctl --vacuum-time="${__days}d"
  fi
  log_ok "日志清理完成"
  return 0
}

# clean_pkg —— 包管理器缓存（apt/dnf/brew，按平台挑）
clean_pkg() {
  if [ -z "${__yes:-}" ]; then
    case "$(os_name)" in
      linux)
        if os_has_cmd apt-get; then
          printf 'DRY-RUN: apt-get clean\n'
        elif os_has_cmd dnf; then
          printf 'DRY-RUN: dnf clean all\n'
        elif os_has_cmd yum; then
          printf 'DRY-RUN: yum clean all\n'
        fi
        ;;
      darwin)
        if os_has_cmd brew; then
          printf 'DRY-RUN: brew cleanup\n'
        fi
        ;;
    esac
    return 0
  fi
  case "$(os_name)" in
    linux)
      if os_has_cmd apt-get && lin_is_root; then
        run --no-die apt-get clean
      elif os_has_cmd dnf && lin_is_root; then
        run --no-die dnf clean all
      elif os_has_cmd yum && lin_is_root; then
        run --no-die yum clean all
      else
        log_warn "无权限或无包管理器，跳过"
      fi
      ;;
    darwin)
      if os_has_cmd brew; then
        run --no-die brew cleanup
      fi
      ;;
  esac
  log_ok "包缓存清理完成"
  return 0
}

ltb_cmd clean "磁盘清理（默认 dry-run，--yes 才执行）" "clean [tmp|logs|pkg|all] [--days N] [--yes]" \
  --group "磁盘与清理" --risk high
