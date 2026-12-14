#!/usr/bin/env bash
#
# update 子命令：自升级（安装副本就地更新）。
# 动作：check（默认只查版本）| run（下载/校验/替换，真正更新）
# 在线：GitHub Release（http_github_* + net_download 校验）
# 离线：--from 本地 tar 包（配 --sha256 或同目录 SHA256SUMS）
#
# 边界：git 检出的源码树不许用本命令覆盖（exit 3，请 git pull）——
# 把 release 覆盖到 .git 上会造出说不清的工作区。

cmd_update() {
  local __check="" __prefix="" __from="" __sha="" __force=""
  cli_opt_init
  cli_opt __check --check -c
  cli_opt __prefix --prefix -p 1
  cli_opt __from --from -f 1
  cli_opt __sha --sha256 "" 1
  cli_opt __force --force
  cli_opts "$@" || return $?

  app_conf_load || return $?

  local __action=${SK_OPTS_LEFT[0]:-check}
  case "$__action" in
    check) ;;
    run) ;;
    *)
      lin_suggest_action "${__action}" check run
      return "$SK_USAGE"
      ;;
  esac
  [ -n "$__check" ] && __action=check

  # 目标安装位置：--prefix > 当前工具箱所在位置
  local __target="${__prefix:-$LTB_ROOT}"
  if [ -d "$__target/.git" ]; then
    log_error "${__target} 是 git 检出，请用 git pull 更新；本命令只更新安装副本"
    return "$SK_PRECOND"
  fi

  local __cur=""
  __cur=$(tr -d '[:space:]' <"$__target/VERSION" 2>/dev/null || printf 'dev')

  # ---- check：只查最新版本 ----
  if [ "$__action" = "check" ]; then
    local __latest=""
    __latest=$(http_github_latest_tag yi-nology/linuxtoolbox)
    if [ -z "$__latest" ]; then
      log_error "查不到最新版本（网络不可达，或还没有 Release）"
      return "$SK_NET"
    fi
    printf '%s\n' "$__latest"
    local __cmp=""
    __cmp=$(ver_cmp "$__latest" "$__cur") || __cmp=0
    if [ "$__cmp" -gt 0 ]; then
      log_info "有新版本: ${__cur} → ${__latest}"
    else
      log_info "已是最新（当前 ${__cur}）"
    fi
    return 0
  fi

  # ---- run：真正更新 ----
  if [ ! -d "$__target" ]; then
    log_error "安装目录不存在: $__target"
    return "$SK_PRECOND"
  fi

  local __work="" __tar="" __sum=""
  __work=$(mktemp -d "${TMPDIR:-/tmp}/ltb-update.XXXXXX") || {
    log_error "无法创建临时目录"
    return "$SK_ERR"
  }
  trap_push "rm -rf '$__work'"
  trap_install

  if [ -n "$__from" ]; then
    # 离线路径：本地包
    if [ ! -f "$__from" ]; then
      log_error "本地包不存在: $__from"
      return "$SK_PRECOND"
    fi
    __tar="$__from"
    if [ -n "$__sha" ]; then
      :
    elif [ -f "$(dirname "$__from")/SHA256SUMS" ]; then
      __sum="$(dirname "$__from")/SHA256SUMS"
      __sha=$(awk -v f="$(basename "$__from")" '$2 ~ f "$" {print $1; exit}' "$__sum")
      [ -z "$__sha" ] && __sha=$(awk '{print $1; exit}' "$__sum")
    else
      log_warn "未提供 --sha256 且同目录无 SHA256SUMS，跳过校验"
    fi
  else
    # 在线路径：拉最新 Release
    local __latest="" __tar_url="" __sum_url=""
    __latest=$(http_github_latest_tag yi-nology/linuxtoolbox)
    if [ -z "$__latest" ]; then
      log_error "查不到最新版本（网络不可达，或还没有 Release）"
      return "$SK_NET"
    fi
    if [ -z "$__force" ]; then
      local __cmp=""
      __cmp=$(ver_cmp "$__latest" "$__cur") || __cmp=0
      if [ "$__cmp" -le 0 ]; then
        log_ok "已是最新（当前 ${__cur}），--force 可强制重装"
        return 0
      fi
    fi
    log_info "目标版本: ${__cur} → ${__latest}"
    __tar_url=$(http_github_release_asset yi-nology/linuxtoolbox "linuxtoolbox-.*\.tar\.gz")
    __sum_url=$(http_github_release_asset yi-nology/linuxtoolbox "SHA256SUMS")
    if [ -z "$__tar_url" ] || [ -z "$__sum_url" ]; then
      log_error "Release 资产不完整（缺 tar 包或 SHA256SUMS）"
      return "$SK_NET"
    fi
    __sum="$__work/SHA256SUMS"
    net_download "$__sum_url" "$__sum" || {
      log_error "下载 SHA256SUMS 失败"
      return "$SK_NET"
    }
    __sha=$(awk -v f="linuxtoolbox-${__latest}.tar.gz" '$2 ~ f "$" {print $1; exit}' "$__sum")
    [ -z "$__sha" ] && __sha=$(awk '{print $1; exit}' "$__sum")
    __tar="$__work/linuxtoolbox-${__latest}.tar.gz"
    net_download "$__tar_url" "$__tar" "$__sha" || {
      local __rc=$?
      log_error "下载/校验 tar 包失败（rc=${__rc}）"
      return "$__rc"
    }
    log_ok "下载校验通过: linuxtoolbox-${__latest}.tar.gz"
  fi

  # 解包（archive_extract 自带路径穿越防护）
  local __x="$__work/x"
  archive_extract "$__tar" "$__x" ${__sha:+"$__sha"} || {
    local __rc=$?
    log_error "解包失败（rc=${__rc}）"
    return "$__rc"
  }

  # 找到包内含 bin/ 的那层
  local __inner=""
  __inner=$(find "$__x" -maxdepth 2 -type d -name bin 2>/dev/null | awk 'NR==1')
  if [ -z "$__inner" ] || [ ! -f "$(dirname "$__inner")/bin/linuxtoolbox" ]; then
    log_error "包结构异常（找不到 bin/linuxtoolbox）"
    return "$SK_VERIFY"
  fi
  local __src=""
  __src=$(dirname "$__inner")

  # 替换代码目录（config 等用户文件保留）——与 install.sh 同一套清单
  log_info "更新安装目录: $__target"
  # ${__target:?} 防空值把 rm 变成 rm -rf /bin（SC2115）
  rm -rf "${__target:?}/bin" "${__target:?}/lib" "${__target:?}/commands" "${__target:?}/ext" \
    "${__target:?}/vendor" "${__target:?}/tests" "${__target:?}/docs"
  local __d="" __f=""
  for __d in bin lib commands ext vendor tests docs; do
    [ -d "$__src/$__d" ] && cp -R "$__src/$__d" "$__target/"
  done
  for __f in Makefile README.md AGENTS.md VERSION config.example .shellcheckrc install.sh; do
    [ -f "$__src/$__f" ] && cp "$__src/$__f" "$__target/"
  done
  chmod +x "$__target/bin/linuxtoolbox" 2>/dev/null || true

  # 装完自证
  if ! "$__target/bin/linuxtoolbox" --version >/dev/null 2>&1; then
    log_error "更新后自检失败（$__target/bin/linuxtoolbox --version）"
    return "$SK_ERR"
  fi

  local __new=""
  __new=$(tr -d '[:space:]' <"$__target/VERSION" 2>/dev/null || printf '?')
  log_ok "更新完成: ${__cur} → ${__new}"
  printf '%s\n' "$__new"
  return 0
}

ltb_cmd update "自升级（check 查版本 / run 更新）" "update [check|run] [--prefix DIR] [--from PKG.tar.gz] [--sha256 SUM] [--force]" \
  --group "扩展与基础" --risk medium
