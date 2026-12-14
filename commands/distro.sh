#!/usr/bin/env bash
#
# distro 子命令：发行版识别与适配信息（只读）。
# 覆盖：OpenCloudOS / AliOS(alinux·anolis) / Ubuntu / CentOS / UOS(统信) /
# Kylin(麒麟，服务器与优麒麟桌面) / Debian / 其他 —— 桌面与服务器形态都认。
# 动作：show（默认）| quirks（本发行版注意事项）
# --json：机器可读（给脚本与 AI）。

cmd_distro() {
  local __json=""
  cli_opt_init
  cli_opt __json --json -j
  cli_opts "$@" || return $?

  app_conf_load || return $?

  local __action=${SK_OPTS_LEFT[0]:-show}
  case "$__action" in
    show)
      if [ -n "$__json" ]; then
        distro_json
      else
        distro_show
      fi
      ;;
    quirks) distro_quirks ;;
    *)
      lin_suggest_action "${__action}" show quirks
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

# distro_show —— 一屏适配信息
distro_show() {
  local __id="" __like="" __family="" __variant="" __be=""
  __id=$(lin_distro_id)
  __like=$(lin_distro_like)
  __family=$(lin_distro_family)
  __variant=$(lin_distro_variant)
  __be=$(pkg_backend 2>/dev/null || true)

  printf '%-14s %s\n' "Distro" "$(lin_distro)"
  printf '%-14s %s\n' "ID" "${__id:-?}"
  printf '%-14s %s\n' "ID_LIKE" "${__like:-—}"
  printf '%-14s %s\n' "Family" "$__family"
  printf '%-14s %s\n' "Variant" "$__variant"
  printf '%-14s %s\n' "Kernel" "$(uname -sr 2>/dev/null || printf '?')"
  printf '%-14s %s\n' "PkgMgr" "${__be:-none}"
  printf '%-14s %s\n' "SvcMgr" "$(lin_svc_manager)"
  printf '%-14s %s\n' "Firewall" "$(distro_firewall_value)"
  distro_security_line
  printf '%-14s %s\n' "TimeSync" "$(distro_timesync)"
  return 0
}

# distro_json —— 单行 JSON
distro_json() {
  local __id="" __like="" __family="" __variant="" __be=""
  __id=$(lin_distro_id)
  __like=$(lin_distro_like)
  __family=$(lin_distro_family)
  __variant=$(lin_distro_variant)
  __be=$(pkg_backend 2>/dev/null || true)
  printf '{"pretty":"%s","id":"%s","id_like":"%s","family":"%s","variant":"%s","kernel":"%s","pkg":"%s","svc":"%s","firewall":"%s","security":"%s","timesync":"%s"}\n' \
    "$(lin_json_escape "$(lin_distro)")" \
    "$(lin_json_escape "$__id")" \
    "$(lin_json_escape "$__like")" \
    "$(lin_json_escape "$__family")" \
    "$(lin_json_escape "$__variant")" \
    "$(lin_json_escape "$(uname -sr 2>/dev/null || printf '?')")" \
    "$(lin_json_escape "${__be:-none}")" \
    "$(lin_json_escape "$(lin_svc_manager)")" \
    "$(lin_json_escape "$(distro_firewall_value)")" \
    "$(lin_json_escape "$(distro_security_status)")" \
    "$(lin_json_escape "$(distro_timesync)")"
  return 0
}

# distro_security_status —— 安全模块一句话状态
distro_security_status() {
  local __sec=""
  if os_has_cmd getenforce; then
    __sec="selinux=$(getenforce 2>/dev/null || printf '?')"
  fi
  if os_has_cmd aa-enabled && aa-enabled >/dev/null 2>&1; then
    __sec="$__sec apparmor=on"
  elif [ -r /sys/module/apparmor/parameters/enabled ]; then
    case "$(cat /sys/module/apparmor/parameters/enabled 2>/dev/null)" in
      Y*) __sec="$__sec apparmor=on" ;;
    esac
  fi
  if os_has_cmd kysec_status; then
    __sec="$__sec kysec=$(kysec_status 2>/dev/null | awk 'NR==1 {print $NF}')"
  fi
  if [ -r /sys/kernel/security/lockdown ]; then
    case "$(cat /sys/kernel/security/lockdown 2>/dev/null)" in
      *"[none]"*) ;;
      *"[integrity]"*) __sec="$__sec lockdown=integrity" ;;
      *"[confidentiality]"*) __sec="$__sec lockdown=confidentiality" ;;
    esac
  fi
  __sec="${__sec:-none}"
  str_trim __sec 2>/dev/null || true
  printf '%s' "$__sec"
  return 0
}

# distro_firewall_value —— 防火墙后端（trim + none 兜底）
distro_firewall_value() {
  local __fw=""
  __fw=$(firewall_backend 2>/dev/null) || __fw=""
  str_trim __fw 2>/dev/null || true
  printf '%s' "${__fw:-none}"
  return 0
}

# distro_security_line —— show 用的安全行
distro_security_line() {
  printf '%-14s %s\n' "Security" "$(distro_security_status)"
  return 0
}

# distro_timesync —— 时间同步机制一句话
distro_timesync() {
  if os_has_cmd timedatectl; then
    local __s=""
    __s=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)
    case "$__s" in
      yes) printf 'ntp:synced' ;;
      no) printf 'ntp:unsynced' ;;
      *) printf 'timedatectl' ;;
    esac
    return 0
  fi
  if os_has_cmd chronyc; then
    printf 'chrony'
    return 0
  fi
  if os_has_cmd ntpstat; then
    printf 'ntpd'
    return 0
  fi
  printf 'none'
  return 0
}

# distro_quirks —— 本发行版/家族的注意事项
distro_quirks() {
  local __id="" __family="" __variant=""
  __id=$(lin_distro_id)
  __family=$(lin_distro_family)
  __variant=$(lin_distro_variant)

  printf '# %s（%s / %s）注意事项\n' "$(lin_distro)" "$__id" "$__family"

  # 按具体发行版
  case "$__id" in
    opencloudos)
      printf -- '- OpenCloudOS：腾讯主导，RHEL 兼容；dnf/yum + firewalld + chronyd\n'
      printf -- '- 与 CentOS 互迁成本低；巡检/备份命令直接可用\n'
      ;;
    alinux | alinux3 | alios)
      printf -- '- Alibaba Cloud Linux（AliOS）：dnf/yum + firewalld；云镜像默认无桌面\n'
      printf -- '- pkg updates 对应 dnf check-update；ECS 场景注意云厂商 repo\n'
      ;;
    anolis)
      printf -- '- Anolis OS（阿里龙蜥）：RHEL 兼容；dnf/yum + firewalld\n'
      ;;
    centos)
      printf -- '- CentOS 7 已 EOL：yum 源可能失效，需换 vault.centos.org 或迁 Rocky/Alma\n'
      printf -- '- CentOS Stream 是滚动版，dnf 与 RHEL 同族\n'
      ;;
    ubuntu)
      printf -- '- Ubuntu：apt/dpkg；防火墙 ufw（桌面版常默认关闭）；时间同步 systemd-timesyncd\n'
      printf -- '- 桌面版 snap 包多，clean pkg 需另跑 snap list（暂不纳入自动清理）\n'
      ;;
    uos | deepin)
      printf -- '- 统信 UOS：Debian 系 dpkg/apt；商业环境常见离线 apt 源\n'
      printf -- '- 部分 UOS 有安全增强模块；巡检的 security 项会自动识别 SELinux/KySec\n'
      printf -- '- 系统目录/权限策略较严，root 操作按需 sudo\n'
      ;;
    kylin | kylin-server | kylin-desktop | ubuntukylin)
      printf -- '- 麒麟：服务器版 V10 为 rpm 系（dnf/yum + firewalld）；优麒麟桌面基于 Ubuntu（apt）\n'
      printf -- '- 常开 SELinux 与 KySec 安全模块：脚本执行受限时先看 audit/安全日志\n'
      printf -- '- kysec_status 可查安全模块状态；巡检 security 项自动覆盖\n'
      ;;
    debian | raspbian)
      printf -- '- Debian 系：apt/dpkg；服务器无防火墙管理器时可用 iptables 直查\n'
      ;;
  esac

  # 按家族的通用提示
  case "$__family" in
    rhel)
      printf -- '- [家族] RHEL 系：firewalld、chronyd、dnf；日志在 /var/log/messages 或 journalctl\n'
      ;;
    debian)
      printf -- '- [家族] Debian 系：apt、journalctl；日志也可看 /var/log/syslog\n'
      ;;
    other)
      printf -- '- [家族] 未识别家族：包管理器/服务管理器以 doctor 实测为准\n'
      ;;
  esac

  # 桌面/服务器形态
  case "$__variant" in
    desktop)
      printf -- '- [桌面] 有图形会话：部分巡检（fd/负载）在桌面负载下阈值更敏感\n'
      printf -- '- [桌面] 防火墙常未启用；远程排障优先查 GUI 会话与电源策略\n'
      ;;
    server)
      printf -- '- [服务器] cron/systemd timer 是常规任务入口；logs ops 审计默认保留 30 天\n'
      ;;
  esac

  printf -- '- 通用：linuxtoolbox doctor 看本机可用能力；缺失工具相关命令会 SKIP 并告警\n'
  return 0
}

ltb_cmd distro "发行版识别与适配信息（show/quirks）" "distro [show|quirks] [--json]" \
  --group "系统信息" --risk low
