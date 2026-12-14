#!/usr/bin/env bash
#
# disk 子命令：磁盘空间分析（只读）。
# 动作：df（默认）| top DIR [N]（大目录排行）| find DIR PATTERN（找大文件）
# stdout 是数据。

cmd_disk() {
  local __action="" __depth=""
  cli_opt_init
  cli_opt __depth --depth -d 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __action=${SK_OPTS_LEFT[0]:-df}
  case "$__action" in
    df) disk_df ;;
    top)
      disk_top "${SK_OPTS_LEFT[1]:-.}" "${SK_OPTS_LEFT[2]:-10}"
      ;;
    find)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox disk find <dir> <pattern>"
        return "$SK_USAGE"
      fi
      disk_find "${SK_OPTS_LEFT[1]}" "${SK_OPTS_LEFT[2]:-}"
      ;;
    inode) disk_inode ;;
    *)
      lin_suggest_action "${__action}" df top find inode
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# disk_df —— 挂载点使用率表（跳过伪文件系统）
disk_df() {
  local __warn="" __line="" __mp="" __pct=""
  __warn=$(lin_conf HEALTH_DISK_THRESHOLD "85")

  printf '%-40s %8s %8s %6s %s\n' "MOUNTPOINT" "SIZE" "USED" "USE%" "STATE"
  while IFS= read -r __line; do
    [ -z "$__line" ] && continue
    __mp=$(printf '%s\n' "$__line" | awk '{mp=""; for(i=6;i<=NF;i++) mp=mp (i>6?" ":"") $i; print mp}')
    case "$__mp" in
      /proc/* | /sys/* | /dev | /dev/* | /run | /run/* | /snap/* | /boot/efi) continue ;;
      /private/var/run/com.apple.security.cryptexd/*) continue ;;
      /*) ;;
      *) continue ;;
    esac
    __pct=$(printf '%s\n' "$__line" | awk '{gsub(/%/,"",$5); print $5}')
    local __state="ok"
    if lin_is_number "$__pct" && [ "$__pct" -ge "$__warn" ]; then
      __state="FULL"
    fi
    printf '%-40s %8s %8s %5s%% %s\n' \
      "$__mp" \
      "$(printf '%s\n' "$__line" | awk '{print $2}')" \
      "$(printf '%s\n' "$__line" | awk '{print $3}')" \
      "$__pct" "$__state"
  done < <(df -Ph 2>/dev/null | awk 'NR>1')
  return 0
}

# disk_top DIR N —— 目录占用排行（du，深度受 --depth 影响）
disk_top() {
  local __dir=${1:-.} __n=${2:-10}
  if [ ! -d "$__dir" ]; then
    log_error "目录不存在: $__dir"
    return "$SK_PRECOND"
  fi
  if ! lin_is_number "$__n" || [ "$__n" -le 0 ]; then
    log_error "N 必须是正整数: $__n"
    return "$SK_USAGE"
  fi
  log_info "扫描 ${__dir}（可能需要一会儿）..."
  # 不在管道中间用 head：head 提前退出会让上游吃 SIGPIPE(141)，
  # set -o pipefail 下整条管道判失败。awk 读完整个输入再截断。
  du -k -d "${__depth:-1}" "$__dir" 2>/dev/null \
    | sort -rn \
    | awk -v n="$__n" 'NR<=n {printf "%10.1fM  %s\n", $1/1024, $2}'
  return 0
}

# disk_find DIR PATTERN —— 按大小列出前 20 个文件（可按名字过滤）
# xargs -r 是 GNU 扩展，macOS 没有 —— 用 while-read 逐个 du，两边都能跑。
disk_find() {
  local __dir=${1:-.} __pat=${2:-} __size="+10M"
  if [ ! -d "$__dir" ]; then
    log_error "目录不存在: $__dir"
    return "$SK_PRECOND"
  fi
  log_info "扫描 $__dir 下最大的 20 个文件..."
  # awk NR<=200 读完整个输入再截断（head 在管道中间会触发 SIGPIPE/pipefail）
  if [ -n "$__pat" ]; then
    find "$__dir" -type f -name "$__pat" -size "$__size" 2>/dev/null \
      | awk 'NR<=200' \
      | while IFS= read -r __f; do du -k "$__f" 2>/dev/null; done \
      | sort -rn \
      | awk 'NR<=20 {printf "%10.1fM  %s\n", $1/1024, $2}'
  else
    find "$__dir" -type f -size "$__size" 2>/dev/null \
      | awk 'NR<=200' \
      | while IFS= read -r __f; do du -k "$__f" 2>/dev/null; done \
      | sort -rn \
      | awk 'NR<=20 {printf "%10.1fM  %s\n", $1/1024, $2}'
  fi
  return 0
}

# disk_inode —— inode 使用率（df -i；小文件爆炸的机器上比容量先满）
# 列布局 BSD 与 GNU 不同：BSD 是 iused=$6 ifree=$7 %iused=$8 mp=$9+，
# GNU 是 IUsed=$3 IFree=$4 IUse%=$5 mp=$6+。按平台分派，别猜列号。
disk_inode() {
  local __warn=""
  __warn=$(lin_conf HEALTH_DISK_THRESHOLD "85")

  printf '%-40s %10s %10s %6s %s\n' "MOUNTPOINT" "IUSED" "IFREE" "USE%" "STATE"

  local __prog=""
  if [ "$(os_name)" = "darwin" ]; then
    __prog='{mp=""; for(i=9;i<=NF;i++) mp=mp (i>9?" ":"") ${i}
      if (mp !~ /^\//) next
      if (mp ~ /^\/proc\/|^\/sys\/|^\/dev(\/|$)|^\/run(\/|$)|^\/snap\/|^\/boot\/efi/) next
      pct=$8; gsub(/%/,"",pct)
      state=(pct+0 >= '"$__warn"') ? "FULL" : "ok"
      printf "%-40s %10s %10s %5s%% %s\n", mp, $6, $7, pct, state}'
  else
    __prog='{mp=""; for(i=6;i<=NF;i++) mp=mp (i>6?" ":"") ${i}
      if (mp !~ /^\//) next
      if (mp ~ /^\/proc\/|^\/sys\/|^\/dev(\/|$)|^\/run(\/|$)|^\/snap\/|^\/boot\/efi/) next
      pct=$5; gsub(/%/,"",pct)
      state=(pct+0 >= '"$__warn"') ? "FULL" : "ok"
      printf "%-40s %10s %10s %5s%% %s\n", mp, $3, $4, pct, state}'
  fi
  df -Pi 2>/dev/null | awk "$__prog"
  return 0
}

ltb_cmd disk "磁盘空间与 inode 分析（只读）" "disk [df|inode|top DIR N|find DIR PATTERN] [-d DEPTH]" \
  --group "磁盘与清理" --risk low
