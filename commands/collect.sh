#!/usr/bin/env bash
#
# collect 子命令：打包现场诊断信息（离线排障用）。
# 用法：collect [-o DIR] [--tag TAG]
# 产物：<root>/collect-<TAG>-<ts>/collect.tar.gz（只读信息，无敏感配置）

cmd_collect() {
  local __outdir="" __tag=""
  cli_opt_init
  cli_opt __outdir --out -o 1
  cli_opt __tag --tag -t 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  # 并发收集会互相覆盖同秒目录 —— 拿锁
  if ! lock_acquire ltb-collect 5; then
    log_error "另一个 collect 正在运行（锁: ltb-collect）"
    return "$SK_PRECOND"
  fi

  local __dir="" __rc=0
  if [ -n "$__outdir" ]; then
    __dir="$__outdir/collect-$(lin_ts)"
    fs_ensure_dir "$__dir" 700 || return "$SK_ERR"
  else
    lin_new_backup_dir __dir "collect-${__tag:-diag}" || return $?
  fi

  log_info "收集现场信息 → $__dir"
  # 每项独立收集，单项失败不拖垮整体
  {
    printf '== date ==\n'; date 2>/dev/null
    printf '\n== uname ==\n'; uname -a 2>/dev/null
    printf '\n== distro ==\n'; lin_distro
    printf '\n== uptime ==\n'; uptime 2>/dev/null
  } >"$__dir/00-system.txt" 2>&1 || __rc=0

  {
    printf '== df -Ph ==\n'; df -Ph 2>/dev/null
    printf '\n== mount ==\n'; mount 2>/dev/null
  } >"$__dir/10-disk.txt" 2>&1 || true

  {
    if [ -r /proc/meminfo ]; then
      cat /proc/meminfo 2>/dev/null
    else
      vm_stat 2>/dev/null; sysctl hw.memsize 2>/dev/null
    fi
    printf '\n== loadavg ==\n'
    if [ -r /proc/loadavg ]; then cat /proc/loadavg; else uptime; fi
  } >"$__dir/20-mem.txt" 2>&1 || true

  {
    if [ "$(os_name)" = "linux" ]; then
      ps -eo pid,ppid,user,pcpu,pmem,etime,args 2>/dev/null
    else
      ps -axo pid,ppid,user,pcpu,pmem,etime,command 2>/dev/null
    fi
  } >"$__dir/30-ps.txt" 2>&1 || true

  {
    printf '== ip/addr ==\n'
    if os_has_cmd ip; then ip addr 2>/dev/null; elif os_has_cmd ifconfig; then ifconfig 2>/dev/null; fi
    printf '\n== route ==\n'
    if os_has_cmd ip; then ip route 2>/dev/null; elif os_has_cmd netstat; then netstat -rn 2>/dev/null; fi
    printf '\n== listen ==\n'
    if os_has_cmd ss; then ss -tlnp 2>/dev/null; elif os_has_cmd netstat; then netstat -tln 2>/dev/null; fi
  } >"$__dir/40-net.txt" 2>&1 || true

  {
    printf '== recent syslog ==\n'
    if [ -r /var/log/syslog ]; then tail -n 500 /var/log/syslog 2>/dev/null; fi
    if [ -r /var/log/messages ]; then tail -n 500 /var/log/messages 2>/dev/null; fi
    printf '\n== journal (if any) ==\n'
    if os_has_cmd journalctl; then journalctl -n 300 --no-pager 2>/dev/null; fi
  } >"$__dir/50-logs.txt" 2>&1 || true

  {
    printf '== failed units ==\n'
    if os_has_cmd systemctl; then systemctl --failed --no-pager 2>/dev/null; fi
    printf '\n== listening summary ==\n'
    printf 'open files (ulimit): '; ulimit -n 2>/dev/null
    printf '\n== env (filtered) ==\n'
    env | grep -E '^(PATH|HOME|SHELL|LANG|TZ)=' 2>/dev/null
  } >"$__dir/60-extra.txt" 2>&1 || true

  printf 'time=%s\nhost=%s\n' "$(lin_ts)" "$(uname -n 2>/dev/null || printf '?')" >"$__dir/MANIFEST"

  # tar 包最终要落在 __dir 里 —— 直接往里写会造成「归档文件在被归档目录里」
  # 的自噬（GNU tar 报 file is the archive），--exclude 的模式又匹配不上
  # ./collect.tar.gz。解法：先在目录外打好，再 mv 进去。
  local __tar="$__dir/collect.tar.gz" __tmp=""
  __tmp=$(mktemp "${TMPDIR:-/tmp}/ltb-collect.XXXXXX") || {
    log_error "无法创建临时文件"
    return "$SK_ERR"
  }
  rm -f "$__tmp" # mktemp 建的是空文件，tar 要自己创建它
  if ! tar -czf "$__tmp" -C "$__dir" . 2>/dev/null; then
    rm -f "$__tmp"
    log_error "打包失败"
    return "$SK_ERR"
  fi
  mv "$__tmp" "$__tar" || {
    rm -f "$__tmp"
    log_error "移动归档失败"
    return "$SK_ERR"
  }

  log_ok "收集完成: $__tar"
  printf '%s\n' "$__dir"
  return 0
}

ltb_cmd collect "打包现场诊断信息（离线排障）" "collect [-o DIR] [--tag TAG]" \
  --group "收集与工具" --requires "tar" --risk low
