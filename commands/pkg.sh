#!/usr/bin/env bash
#
# pkg 子命令：软件包概览（只读）。
# 动作：list（默认，已装数量 + 最近安装）| updates（待升级，需要网络的会明确警告）
# 平台：apt / dnf / yum / apk / brew / pacman 自动探测。

cmd_pkg() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) pkg_list ;;
    updates) pkg_updates ;;
    *)
      lin_suggest_action "${__action}" list updates
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# pkg_backend —— 包管理器名（stdout；没有则空）
# 保留本地探测表而非直接用 os_pkg_manager：shellkit 版不认 pacman/brew
# 且 dnf 优先于 apt-get（多管理器并存时会误判）——已提上游 issue #192。
pkg_backend() {
  local __c=""
  for __c in apt-get dnf yum apk pacman zypper brew; do
    if os_has_cmd "$__c"; then
      printf '%s\n' "$__c"
      return 0
    fi
  done
  printf '\n'
  return 1
}

# pkg_list —— 已安装包数量与最近安装的几个
pkg_list() {
  local __be=""
  __be=$(pkg_backend || true)
  if [ -z "$__be" ]; then
    printf '%-14s %s\n' "Backend" "none detected"
    return 0
  fi
  printf '%-14s %s\n' "Backend" "$__be"

  case "$__be" in
    apt-get)
      printf '%-14s %s\n' "Installed" "$(dpkg -l 2>/dev/null | awk '/^ii/ {n++} END {print n+0}')"
      ;;
    dnf)
      printf '%-14s %s\n' "Installed" "$(dnf list installed 2>/dev/null | awk 'NR>1 {n++} END {print n+0}')"
      ;;
    yum)
      printf '%-14s %s\n' "Installed" "$(yum list installed 2>/dev/null | awk '/installed/ {n++} END {print n+0}')"
      ;;
    apk)
      printf '%-14s %s\n' "Installed" "$(apk info 2>/dev/null | lin_count_lines)"
      ;;
    pacman)
      printf '%-14s %s\n' "Installed" "$(pacman -Q 2>/dev/null | lin_count_lines)"
      ;;
    brew)
      printf '%-14s %s\n' "Installed" "$(brew list --formula 2>/dev/null | lin_count_lines)"
      printf '%-14s %s\n' "Casks" "$(brew list --cask 2>/dev/null | lin_count_lines)"
      ;;
    zypper)
      printf '%-14s %s\n' "Installed" "$(zypper se -i 2>/dev/null | awk '/^i/ {n++} END {print n+0}')"
      ;;
  esac
  return 0
}

# pkg_updates —— 待升级列表（查元数据可能要网络，失败要说明白）
pkg_updates() {
  local __be=""
  __be=$(pkg_backend || true)
  if [ -z "$__be" ]; then
    log_error "无包管理器"
    return "$SK_PRECOND"
  fi
  log_info "查询 $__be 待升级包（可能需要网络，离线环境会失败）"
  case "$__be" in
    apt-get)
      # --print-uris 不实际下载；离线时 lists 缺失会报错
      if apt-get -s upgrade 2>/dev/null | awk '/^Inst/ {n++} END {exit n==0}'; then
        apt-get -s upgrade 2>/dev/null | awk '/^Inst/ {print $2}'
      else
        printf '%s\n' "(no upgradable packages, or metadata unavailable)"
      fi
      ;;
    dnf)
      dnf check-update 2>/dev/null | awk 'NF >= 3 && $1 !~ /^Last|^Security|^Name/ {print $1, $2, $3}'
      # dnf check-update 有更新时退出码 100 —— 是「有结果」不是错误
      return 0
      ;;
    yum)
      yum check-update 2>/dev/null | awk 'NF >= 3 && $1 !~ /^Last|^Name/ {print $1, $2, $3}'
      return 0
      ;;
    apk)
      apk version -l '<' 2>/dev/null || printf '%s\n' "(none or offline)"
      ;;
    pacman)
      pacman -Qu 2>/dev/null || printf '%s\n' "(none or offline)"
      ;;
    brew)
      brew outdated --verbose 2>/dev/null || printf '%s\n' "(none or offline)"
      ;;
    *)
      log_error " $__be 暂不支持 updates 动作"
      return "$SK_USAGE"
      ;;
  esac
  return 0
}

ltb_cmd pkg "软件包概览（list/updates）" "pkg [list|updates]" \
  --group "软件与内核" --risk low
