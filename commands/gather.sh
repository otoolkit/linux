#!/usr/bin/env bash
#
# gather 子命令：主机信息 / 软件清单 / NTP 等配置 —— 结构化采集 + 导出包。
# 动作：all（默认）| host | pkgs | ntp | net | sysctl
# 产物：gather-<ts>/ 目录（结构化文件 + MANIFEST 含逐文件 sha256）+ bundle.tar.gz
# 全部只读本机，不改任何东西；配合 transfer 传走、apply 用起来。
#
# 目录结构：
#   host.json / host.txt        主机概况（sysinfo 同源数据）
#   pkgs.txt                    软件安装清单（apt/rpm/apk/pacman/brew 自动探测）
#   ntp/                        chrony.conf / ntp.conf / timesyncd.conf / timedatectl.txt
#   net/                        resolv.conf / hosts / hostname / ip-addr / routes / listen
#   sysctl/                     sysctl.conf / sysctl.d/* / sysctl-a.txt
#   MANIFEST                    采集元数据 + 每个文件的 sha256（apply 时校验用）
#   bundle.tar.gz               导出包（整个目录的 tar）

cmd_gather() {
  local __outdir="" __tag=""
  cli_opt_init
  cli_opt __outdir --out -o 1
  cli_opt __tag --tag -t 1
  cli_opts "$@" || return $?

  app_conf_load || return $?

  local __what=${SK_OPTS_LEFT[0]:-all}
  case "$__what" in
    all | host | pkgs | ntp | net | sysctl) ;;
    *)
      lin_suggest_action "${__what}" all host pkgs ntp net sysctl
      return "$SK_USAGE"
      ;;
  esac

  local __root="" __dir=""
  if [ -n "$__outdir" ]; then
    __dir="$__outdir/gather-$(lin_ts)"
  else
    __root=$(lin_conf GATHER_DIR "${HOME}/.local/share/linuxtoolbox/gather")
    fs_ensure_dir "$__root" 700 || return "$SK_ERR"
    __dir="$__root/gather-$(lin_ts)"
  fi
  fs_ensure_dir "$__dir" 700 || return "$SK_ERR"
  log_info "采集目录: $__dir"

  case "$__what" in
    all)
      gather_host "$__dir" || true
      gather_pkgs "$__dir" || true
      gather_ntp "$__dir" || true
      gather_net "$__dir" || true
      gather_sysctl "$__dir" || true
      ;;
    host) gather_host "$__dir" || true ;;
    pkgs) gather_pkgs "$__dir" || true ;;
    ntp) gather_ntp "$__dir" || true ;;
    net) gather_net "$__dir" || true ;;
    sysctl) gather_sysctl "$__dir" || true ;;
  esac

  # MANIFEST：元数据 + 逐文件 sha256（apply 校验的依据）
  {
    printf 'time=%s\n' "$(lin_ts)"
    printf 'host=%s\n' "$(uname -n 2>/dev/null || printf '?')"
    printf 'distro=%s\n' "$(lin_distro)"
    printf 'gather=%s\n' "$__what"
    printf 'linuxtoolbox=%s\n' "${SK_VERSION:-dev}"
    printf '\n# files (sha256  path)\n'
    (cd "$__dir" && find . -type f ! -name MANIFEST ! -name bundle.tar.gz 2>/dev/null | sort | while IFS= read -r __f; do
      if os_has_cmd shasum; then
        shasum -a 256 "$__f" 2>/dev/null | awk '{print $1, $2}'
      elif os_has_cmd sha256sum; then
        sha256sum "$__f" 2>/dev/null | awk '{print $1, $2}'
      fi
    done)
  } >"$__dir/MANIFEST"

  # 导出包：目录外打好再移入（collect 的归档自噬教训）
  local __tar="$__dir/bundle.tar.gz" __tmp=""
  __tmp=$(mktemp "${TMPDIR:-/tmp}/ltb-gather.XXXXXX") || return "$SK_ERR"
  rm -f "$__tmp"
  if ! tar -czf "$__tmp" -C "$__dir" . 2>/dev/null; then
    rm -f "$__tmp"
    log_error "打包 bundle 失败"
    return "$SK_ERR"
  fi
  mv "$__tmp" "$__tar" || {
    rm -f "$__tmp"
    log_error "移动 bundle 失败"
    return "$SK_ERR"
  }

  log_ok "采集完成: $__dir"
  printf '%s\n' "$__dir"
  return 0
}

# gather_host —— 主机概况
gather_host() {
  local __dir=${1:-}
  log_info "采集主机信息"
  # json 一份（机器可读）+ 文本一份（人读）
  "$APP_ROOT/bin/linuxtoolbox" sysinfo --json >"$__dir/host.json" 2>/dev/null || true
  "$APP_ROOT/bin/linuxtoolbox" sysinfo >"$__dir/host.txt" 2>/dev/null || true
  {
    printf '== uname ==\n'
    uname -a 2>/dev/null
    printf '\n== uptime ==\n'
    uptime 2>/dev/null
    printf '\n== distro ==\n'
    lin_distro
  } >>"$__dir/host.txt" 2>&1
  return 0
}

# gather_pkgs —— 软件安装清单
gather_pkgs() {
  local __dir=${1:-} __be=""
  log_info "采集软件清单"
  __be=$(pkg_backend 2>/dev/null || true)
  {
    printf '# backend=%s\n' "${__be:-unknown}"
    case "$__be" in
      apt-get) dpkg-query -W -f '${Package} ${Version}\n' 2>/dev/null ;;
      dnf) rpm -qa --qf '%{NAME} %{VERSION}-%{RELEASE}\n' 2>/dev/null ;;
      yum) rpm -qa --qf '%{NAME} %{VERSION}-%{RELEASE}\n' 2>/dev/null ;;
      apk) apk list --installed 2>/dev/null ;;
      pacman) pacman -Q 2>/dev/null ;;
      brew) brew list --versions 2>/dev/null ;;
      zypper) zypper se -i 2>/dev/null | awk 'NR>2 {print $3, $4}' ;;
      *) printf '# no known package manager\n' ;;
    esac
  } >"$__dir/pkgs.txt"
  log_ok "软件清单: $(lin_count_lines <"$__dir/pkgs.txt") 行（含表头）"
  return 0
}

# gather_ntp —— 时间同步相关配置
gather_ntp() {
  local __dir=${1:-} __f=""
  fs_ensure_dir "$__dir/ntp" || return "$SK_ERR"
  log_info "采集 NTP/时间配置"
  # 当前状态
  {
    printf '== date ==\n'
    date 2>/dev/null
    printf '\n== timedatectl ==\n'
    timedatectl status 2>/dev/null || printf '(no timedatectl)\n'
    printf '\n== timedatectl show ==\n'
    timedatectl show 2>/dev/null || true
    printf '\n== chronyc tracking ==\n'
    chronyc tracking 2>/dev/null || printf '(no chronyc)\n'
    printf '\n== chronyc sources ==\n'
    chronyc sources 2>/dev/null || true
  } >"$__dir/ntp/timedatectl.txt" 2>&1
  # 配置文件（存在才拷）
  for __f in /etc/chrony.conf /etc/chrony/chrony.conf /etc/ntp.conf \
    /etc/systemd/timesyncd.conf /etc/ntpsec/ntp.conf; do
    if [ -f "$__f" ]; then
      cp "$__f" "$__dir/ntp/$(basename "$__f")" 2>/dev/null || true
    fi
  done
  return 0
}

# gather_net —— 网络配置与状态
gather_net() {
  local __dir=${1:-} __f=""
  fs_ensure_dir "$__dir/net" || return "$SK_ERR"
  log_info "采集网络配置"
  for __f in /etc/resolv.conf /etc/hosts /etc/hostname /etc/hosts.allow /etc/hosts.deny; do
    [ -f "$__f" ] && cp "$__f" "$__dir/net/$(basename "$__f")" 2>/dev/null || true
  done
  {
    printf '== ip addr ==\n'
    ip addr 2>/dev/null || ifconfig 2>/dev/null
    printf '\n== routes ==\n'
    ip route 2>/dev/null || netstat -rn 2>/dev/null
    printf '\n== listening ==\n'
    ss -tlnp 2>/dev/null || netstat -tln 2>/dev/null
  } >"$__dir/net/netstate.txt" 2>&1
  return 0
}

# gather_sysctl —— 内核参数配置
gather_sysctl() {
  local __dir=${1:-} __f=""
  fs_ensure_dir "$__dir/sysctl" || return "$SK_ERR"
  log_info "采集 sysctl 配置"
  sysctl -a 2>/dev/null >"$__dir/sysctl/sysctl-a.txt" || true
  [ -f /etc/sysctl.conf ] && cp /etc/sysctl.conf "$__dir/sysctl/sysctl.conf" 2>/dev/null || true
  if [ -d /etc/sysctl.d ]; then
    fs_ensure_dir "$__dir/sysctl/sysctl.d" || true
    for __f in /etc/sysctl.d/*; do
      [ -f "$__f" ] && cp "$__f" "$__dir/sysctl/sysctl.d/$(basename "$__f")" 2>/dev/null || true
    done
  fi
  return 0
}

ltb_cmd gather "采集主机信息/软件清单/NTP 等配置（导出包）" "gather [all|host|pkgs|ntp|net|sysctl] [-o DIR] [--tag TAG]" \
  --group "收集与工具" --risk low
