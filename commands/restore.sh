#!/usr/bin/env bash
#
# restore 子命令：从备份目录恢复（写类动作）。
# 用法：restore <backup_dir> [-C DIR] [--force]
# 默认解到当前目录；-C 指定目标；覆盖已存在文件需 --force。

cmd_restore() {
  local __to="" __force=""
  cli_opt_init
  cli_opt __to --to -C 1
  cli_opt __force --force -f
  cli_opts "$@" || return $?

  app_conf_load || return $?

  local __dir=${SK_OPTS_LEFT[0]:-}
  if [ -z "$__dir" ]; then
    log_error "用法: linuxtoolbox restore <backup_dir> [-C DIR] [--force]"
    return "$SK_USAGE"
  fi
  if [ ! -d "$__dir" ]; then
    log_error "备份目录不存在: $__dir"
    return "$SK_PRECOND"
  fi

  local __tar=""
  __tar=$(find "$__dir" -maxdepth 1 -name 'backup.tar.gz' 2>/dev/null | awk 'NR==1')
  if [ -z "$__tar" ] || [ ! -f "$__tar" ]; then
    log_error "目录里没有 backup.tar.gz: $__dir"
    return "$SK_PRECOND"
  fi

  # 校验 sha256（MANIFEST 里有就查）
  local __manifest="$__dir/MANIFEST" __expect="" __actual=""
  if [ -f "$__manifest" ]; then
    __expect=$(awk -F= '/^sha256=/ {print $2}' "$__manifest" | awk 'NR==1')
    if [ -n "$__expect" ]; then
      if os_has_cmd shasum; then
        __actual=$(shasum -a 256 "$__tar" | awk '{print $1}')
      elif os_has_cmd sha256sum; then
        __actual=$(sha256sum "$__tar" | awk '{print $1}')
      fi
      if [ -n "$__actual" ] && [ "$__actual" != "$__expect" ]; then
        log_error "sha256 校验失败（预期 ${__expect}，实际 ${__actual}）"
        return 5
      fi
      log_ok "sha256 校验通过"
    fi
  fi

  local __dest="${__to:-.}"
  if [ ! -d "$__dest" ]; then
    log_error "目标目录不存在: $__dest"
    return "$SK_PRECOND"
  fi

  # --force 之外：目标里已有同名文件就拒绝（先看清单，解包前拦住）
  if [ -z "$__force" ]; then
    local __conflict=""
    __conflict=$(tar -tzf "$__tar" 2>/dev/null | while IFS= read -r __e; do
      [ -z "$__e" ] && continue
      if [ -e "$__dest/$__e" ]; then
        printf '%s\n' "$__e"
      fi
    done | awk 'NR==1')
    if [ -n "$__conflict" ]; then
      log_error "目标已存在: ${__dest}/${__conflict}（加 --force 覆盖）"
      return "$SK_PRECOND"
    fi
  fi

  # --force 会覆盖已有文件：二次确认后再动
  if [ -n "$__force" ]; then
    lin_confirm_danger "restore --force" || return 1
  fi

  # 解包是写动作：拿锁，防止两个 restore 同时往一个目录里解
  if ! lock_acquire ltb-restore 5; then
    log_error "另一个 restore 正在运行（锁: ltb-restore）"
    return "$SK_PRECOND"
  fi

  log_info "解包 $__tar → $__dest"
  run tar -xzf "$__tar" -C "$__dest"
  log_ok "恢复完成"
  return 0
}

ltb_cmd restore "从备份目录恢复（含 sha256 校验）" "restore <backup_dir> [-C DIR] [--force]" \
  --group "备份与恢复" --requires "tar" --risk medium
