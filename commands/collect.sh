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

  local __tar="$__dir/collect.tar.gz"
  if tar -czf "$__tar" -C "$__dir" --exclude='collect.tar.gz' . 2>/dev/null; then
    :
  else
    # --exclude 是 GNU 扩展；BSD tar 不支持时先移走再打
    mv "$__tar" "$__tar.part" 2>/dev/null || true
    (cd "$__dir" && tar -czf "$__tar" --exclude collect.tar.gz . 2>/dev/null) || {
      log_error "打包失败"
      return "$SK_ERR"
    }
  fi

  printf 'time=%s\nhost=%s\n' "$(lin_ts)" "$(uname -n 2>/dev/null || printf '?')" >"$__dir/MANIFEST"
  log_ok "收集完成: $__tar"
  printf '%s\n' "$__dir"
  return 0
}

ltb_cmd collect "打包现场诊断信息（离线排障）" "collect [-o DIR] [--tag TAG]" \
  --group "收集与工具" --requires "tar" --risk low
