#!/usr/bin/env bash
#
# backup 子命令：目录/文件打包备份（写类动作）。
# 用法：backup <path>... [-o DIR] [--tag TAG]
# 产物：<root>/<TAG>-<ts>/backup.tar.gz + MANIFEST（含 sha256）
# stdout 只输出备份目录路径（机器可读）。

cmd_backup() {
  local __outdir="" __tag="" __i=0
  cli_opt_init
  cli_opt __outdir --out -o 1
  cli_opt __tag --tag -t 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  if [ "${#SK_OPTS_LEFT[@]}" -eq 0 ]; then
    log_error "用法: linuxtoolbox backup <path>... [-o DIR] [--tag TAG]"
    return "$SK_USAGE"
  fi

  # 校验源路径都存在（先全查再动手，不留半份）
  for __i in "${SK_OPTS_LEFT[@]}"; do
    if [ ! -e "$__i" ]; then
      log_error "路径不存在: $__i"
      return "$SK_PRECOND"
    fi
  done

  # tag 进目录名：单行校验，防换行注入路径
  if [ -n "$__tag" ]; then
    lin_validated validate_single_line "$__tag" || return $?
  fi

  # 同一秒同 tag 会撞目录；并发跑互相踩 —— 拿锁（等 5s，拿不到退出 3）
  if ! lock_acquire ltb-backup 5; then
    log_error "另一个 backup 正在运行（锁: ltb-backup）"
    return "$SK_PRECOND"
  fi

  local __dir="" __tar="" __manifest="" __src="" __rc=0
  if [ -n "$__outdir" ]; then
    __dir="$__outdir/$(lin_ts)"
    fs_ensure_dir "$__dir" 700 || return "$SK_ERR"
  else
    lin_new_backup_dir __dir "${__tag:-backup}" || return $?
  fi

  __tar="$__dir/backup.tar.gz"
  __manifest="$__dir/MANIFEST"

  log_info "打包 ${#SK_OPTS_LEFT[@]} 个路径 → $__tar"

  # 绝对路径直接进 tar 会在恢复时被剥掉前导 /（GNU/BSD tar 都这样），
  # 解出来变成 restore/var/... 的深层目录。改成 -C <dir> <basename>：
  # 包内是相对路径，恢复到 -C 目标即原样重建。
  local -a __tar_args=()
  local __srcdir="" __srcbase="" __abs=""
  for __src in "${SK_OPTS_LEFT[@]}"; do
    __srcdir=$(dirname "$__src")
    __srcbase=$(basename "$__src")
    if [ -d "$__srcdir" ]; then
      __abs=$(cd "$__srcdir" && pwd) || return "$SK_ERR"
    else
      log_error "源路径无效: $__src"
      return "$SK_PRECOND"
    fi
    __tar_args[${#__tar_args[@]}]="-C"
    __tar_args[${#__tar_args[@]}]="$__abs"
    __tar_args[${#__tar_args[@]}]="$__srcbase"
  done

  if tar -czf "$__tar" ${__tar_args[@]+"${__tar_args[@]}"} 2>/dev/null; then
    :
  else
    # 非 root 常见：某些文件读不到。降级为「尽量打」
    log_warn "部分文件无法读取，降级为尽力打包"
    tar -czf "$__tar" ${__tar_args[@]+"${__tar_args[@]}"} 2>/dev/null || __rc=$?
    if [ "$__rc" -ne 0 ] && [ ! -f "$__tar" ]; then
      log_error "打包失败"
      return "$SK_ERR"
    fi
  fi

  {
    printf 'time=%s\n' "$(lin_ts)"
    printf 'host=%s\n' "$(uname -n 2>/dev/null || printf '?')"
    printf 'tar=%s\n' "$(basename "$__tar")"
    if os_has_cmd shasum; then
      printf 'sha256=%s\n' "$(shasum -a 256 "$__tar" | awk '{print $1}')"
    elif os_has_cmd sha256sum; then
      printf 'sha256=%s\n' "$(sha256sum "$__tar" | awk '{print $1}')"
    fi
    for __src in "${SK_OPTS_LEFT[@]}"; do
      printf 'source=%s\n' "$__src"
    done
  } >"$__manifest"

  log_ok "备份完成: $__dir"
  printf '%s\n' "$__dir"
  return 0
}

ltb_cmd backup "目录/文件打包备份" "backup <path>... [-o DIR] [--tag TAG]" \
  --group "备份与恢复" --requires "tar" --risk medium
