#!/usr/bin/env bash
#
# sysinfo 子命令：系统概况（只读）。
# 范围：summary（默认，一屏摘要）| cpu | mem | os
# stdout 是数据，进度说明走 stderr。

cmd_sysinfo() {
  local __scope="" __json=""

  cli_opt_init
  cli_opt __json --json -j
  cli_opts "$@" || return $?

  app_conf_load || return $?

  __scope=${SK_OPTS_LEFT[0]:-summary}

  # --json：stdout 单行 JSON（agent 契约，与 health/audit 一致）
  if [ -n "$__json" ]; then
    case "$__scope" in
      summary) sysinfo_summary_json ;;
      *)
        log_error "--json 目前只支持 summary（收到: ${__scope}）"
        return "$SK_USAGE"
        ;;
    esac
    return $?
  fi

  case "$__scope" in
    summary) sysinfo_summary ;;
    cpu) sysinfo_cpu ;;
    mem) sysinfo_mem ;;
    os) sysinfo_os ;;
    *)
      lin_suggest_action "${__scope}" summary cpu mem os
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# sysinfo_summary —— 一屏摘要：主机 / 系统 / 资源 / 网络
sysinfo_summary() {
  local __load=""
  printf '%-14s %s\n' "Host" "$(uname -n 2>/dev/null || printf '?')"
  printf '%-14s %s\n' "OS" "$(lin_distro)"
  printf '%-14s %s\n' "Distro" "$(lin_distro_id) / $(lin_distro_family) / $(lin_distro_variant)"
  printf '%-14s %s\n' "Kernel" "$(uname -sr 2>/dev/null || printf '?')"
  printf '%-14s %s\n' "Arch" "$(uname -m 2>/dev/null || printf '?')"
  printf '%-14s %s\n' "Uptime" "$(sysinfo_uptime)"
  lin_load_avg __load
  printf '%-14s %s\n' "Load(1/5/15)" "${__load:-?}"
  printf '%-14s %s\n' "CPU cores" "$(sysinfo_cpu_count)"
  sysinfo_mem_lines
  printf '%-14s %s\n' "Root FS" "$(df -h / 2>/dev/null | awk 'NR==2 {print $3" used / "$2" ("$5")"}')"
  printf '%-14s %s\n' "Primary IP" "$(sysinfo_primary_ip)"
  printf '%-14s %s\n' "SVC manager" "$(lin_svc_manager)"
  return 0
}

# sysinfo_os —— 操作系统明细
sysinfo_os() {
  printf '%-14s %s\n' "Distro" "$(lin_distro)"
  printf '%-14s %s\n' "Kernel" "$(uname -sr 2>/dev/null || printf '?')"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    printf '%-14s %s\n' "ID" "${ID:-?}"
    printf '%-14s %s\n' "Version" "${VERSION_ID:-?}"
    printf '%-14s %s\n' "Family" "$(lin_distro_family)"
    printf '%-14s %s\n' "Variant" "$(lin_distro_variant)"
  fi
  printf '%-14s %s\n' "Shell" "${BASH_VERSION:-?}"
  return 0
}

# sysinfo_cpu —— CPU 明细
sysinfo_cpu() {
  printf '%-14s %s\n' "Cores" "$(sysinfo_cpu_count)"
  if [ -r /proc/cpuinfo ]; then
    printf '%-14s %s\n' "Model" "$(awk -F': ' '/model name/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || printf '?')"
  else
    printf '%-14s %s\n' "Model" "$(sysctl -n machdep.cpu.brand_string 2>/dev/null || printf '?')"
  fi
  local __load=""
  lin_load_avg __load
  printf '%-14s %s\n' "Load(1/5/15)" "${__load:-?}"
  return 0
}

# sysinfo_mem —— 内存明细
sysinfo_mem() {
  sysinfo_mem_lines
  return 0
}

# sysinfo_summary_json —— 一屏摘要的机器可读版（stdout 单行 JSON）
sysinfo_summary_json() {
  local __load="" __ip="" __mem_used="" __mem_total=""
  lin_load_avg __load
  __ip=$(sysinfo_primary_ip)

  if [ -r /proc/meminfo ]; then
    local __total_kb="" __avail_kb=""
    __total_kb=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    __avail_kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    lin_is_number "$__total_kb" || __total_kb=0
    lin_is_number "$__avail_kb" || __avail_kb=0
    __mem_total=${__total_kb}
    __mem_used=$((__total_kb - __avail_kb))
  elif os_has_cmd vm_stat; then
    # macOS：Pages active × 4096 估字节，再换算 KB（与 sysinfo mem 同一口径）
    local __pages="" __total_b=""
    __pages=$(vm_stat 2>/dev/null | awk '/Pages active/ {print $3}' | tr -d '.')
    __total_b=$(sysctl -n hw.memsize 2>/dev/null || printf '0')
    lin_is_number "$__pages" || __pages=0
    lin_is_number "$__total_b" || __total_b=0
    __mem_used=$((__pages * 4096 / 1024))
    __mem_total=$((__total_b / 1024))
  fi

  printf '{"host":"%s","os":"%s","kernel":"%s","arch":"%s","uptime":"%s","load":"%s","cores":%s,"mem_used_kb":%s,"mem_total_kb":%s,"root_fs":"%s","ip":"%s","svc_manager":"%s"}\n' \
    "$(lin_json_escape "$(uname -n 2>/dev/null || printf '?')")" \
    "$(lin_json_escape "$(lin_distro)")" \
    "$(lin_json_escape "$(uname -sr 2>/dev/null || printf '?')")" \
    "$(lin_json_escape "$(uname -m 2>/dev/null || printf '?')")" \
    "$(lin_json_escape "$(sysinfo_uptime)")" \
    "$(lin_json_escape "${__load:-}")" \
    "$(sysinfo_cpu_count)" \
    "${__mem_used:-0}" \
    "${__mem_total:-0}" \
    "$(lin_json_escape "$(df -h / 2>/dev/null | awk 'NR==2 {print $3" used / "$2" ("$5")"}')")" \
    "$(lin_json_escape "${__ip:-}")" \
    "$(lin_json_escape "$(lin_svc_manager)")"
  return 0
}

# ---- 内部小工具 ----

sysinfo_uptime() {
  if [ -r /proc/uptime ]; then
    local __s=""
    __s=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || printf '0')
    local __d=$((__s / 86400)) __h=$(((__s % 86400) / 3600)) __m=$(((__s % 3600) / 60))
    printf '%sd %sh %sm\n' "$__d" "$__h" "$__m"
    return 0
  fi
  uptime 2>/dev/null | sed 's/^ *//;s/.*up *//;s/,.*load.*//' | sed 's/ *$//'
  return 0
}

sysinfo_cpu_count() {
  local __n=""
  if [ -r /proc/cpuinfo ]; then
    __n=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || printf '0')
  else
    __n=$(sysctl -n hw.ncpu 2>/dev/null || printf '0')
  fi
  printf '%s\n' "${__n:-0}"
  return 0
}

# sysinfo_mem_lines —— 打印 MemTotal/Available/Used（Linux 读 /proc，macOS 读 vm_stat）
sysinfo_mem_lines() {
  local __total=0 __avail=0 __used=0
  if [ -r /proc/meminfo ]; then
    __total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    __avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    if [ "${__avail:-0}" -eq 0 ] 2>/dev/null; then
      local __free __buff __cache
      __free=$(awk '/^MemFree:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
      __buff=$(awk '/^Buffers:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
      __cache=$(awk '/^Cached:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
      __avail=$((${__free:-0} + ${__buff:-0} + ${__cache:-0}))
    fi
    __used=$((${__total:-0} - ${__avail:-0}))
    printf '%-14s %s\n' "Memory" "$(lin_human_size $((__used * 1024))) used / $(lin_human_size $((${__total:-0} * 1024))) total"
    local __swap_total __swap_free
    __swap_total=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    __swap_free=$(awk '/^SwapFree:/ {print $2}' /proc/meminfo 2>/dev/null || printf '0')
    if [ "${__swap_total:-0}" -gt 0 ] 2>/dev/null; then
      printf '%-14s %s\n' "Swap" "$(lin_human_size $(((${__swap_total:-0} - ${__swap_free:-0}) * 1024))) used / $(lin_human_size $((${__swap_total:-0} * 1024))) total"
    fi
  else
    local __total __pages __used
    __total=$(sysctl -n hw.memsize 2>/dev/null || printf '0')
    # vm_stat 的 Pages active 以页（4096B）为单位，要乘页大小才是字节
    __pages=$(vm_stat 2>/dev/null | awk '/Pages active/ {print $3}' | tr -d '.')
    lin_is_number "$__pages" || __pages=0
    __used=$((__pages * 4096))
    printf '%-14s %s\n' "Memory" "$(lin_human_size "$__used") used / $(lin_human_size "${__total:-0}") total"
  fi
  return 0
}

sysinfo_primary_ip() {
  local __ip=""
  if os_has_cmd ip; then
    __ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')
  fi
  if [ -z "$__ip" ] && os_has_cmd route; then
    __ip=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}')
    [ -n "$__ip" ] && __ip=$(ipconfig getifaddr "$__ip" 2>/dev/null || printf '')
  fi
  printf '%s\n' "${__ip:-?}"
  return 0
}

ltb_cmd sysinfo "系统概况（只读）" "sysinfo [summary|cpu|mem|os]" \
  --group "系统信息" --risk low
