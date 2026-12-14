#!/usr/bin/env bash
#
# linux.sh —— LinuxToolbox 共享层：配置解析、检查记账、系统探测、路径约定。
# 约定（与 shellkit 一致）：
#   - stdout 只给数据；进度与结论说明走 log_*（stderr）
#   - 出参用 printf -v，不直接改调用方变量
#   - Bash 3.2 兼容：禁 declare -A / local -n / mapfile / ${v^^} / [[ -v ]]
#   - 空数组遍历写成 ${arr[@]+"${arr[@]}"}

# ---------- 常量 ----------

# 检查项状态词（人类模式下打印的前缀）
LIN_ST_OK=" OK "
LIN_ST_WARN="WARN"
LIN_ST_FAIL="FAIL"
LIN_ST_SKIP="SKIP"

# ---------- 配置取值（显式参数 > 环境变量 > 配置文件 > 默认值）----------

# lin_conf KEY DEFAULT —— 取值并去掉首尾空白
lin_conf() {
  local __key=${1:-} __default=${2:-} __raw=""
  __raw=$(conf_get_any "$__key" "$__default")
  str_trim __raw
  printf '%s\n' "$__raw"
}

# ---------- 前置检查 ----------

# lin_need_tools TOOL... —— 缺任何一个返回 SK_PRECOND，列出缺哪些
lin_need_tools() {
  local __missing="" __t=""
  for __t in "$@"; do
    if ! os_has_cmd "$__t"; then
      __missing="$__missing $__t"
    fi
  done
  if [ -n "$__missing" ]; then
    log_error "缺少工具:${__missing}（离线环境请先安装后重试）"
    return "$SK_PRECOND"
  fi
  return 0
}

# ---------- 系统探测 ----------

# lin_os —— linux | darwin | other（shellkit os_name 的语义别名，便于记忆）
lin_os() {
  os_name
}

# ---------- 发行版适配层 ----------
# 支持目标：OpenCloudOS / AliOS(alinux·anolis) / Ubuntu / CentOS / UOS(统信) /
# Kylin(麒麟，服务器与优麒麟桌面) —— 桌面与服务器形态都认。
# os-release 路径可用 LTB_OS_RELEASE 注入（测试喂 fixture 用）。

# _lin_osr_field KEY —— 从 os-release 取一个字段
_lin_osr_field() {
  local __key=${1:-} __file="${LTB_OS_RELEASE:-/etc/os-release}" __val=""
  [ -r "$__file" ] || return 1
  __val=$(sed -n "s/^${__key}=//p" "$__file" 2>/dev/null | head -1 | sed -e 's/^"//' -e 's/"$//')
  [ -n "$__val" ] || return 1
  printf '%s' "$__val"
  return 0
}

# lin_distro_id —— 发行版 ID（小写；未知为空）
lin_distro_id() {
  local __id=""
  __id=$(_lin_osr_field ID 2>/dev/null) || __id=""
  if [ -z "$__id" ]; then
    # 老系统兜底：/etc/*-release 里的特征文件
    if [ -f /etc/redhat-release ]; then
      __id="rhel"
    elif [ -f /etc/debian_version ]; then
      __id="debian"
    fi
  fi
  printf '%s\n' "$__id" | tr 'A-Z' 'a-z'
  return 0
}

# lin_distro_like —— ID_LIKE 原文（小写；可能为空）
lin_distro_like() {
  local __like=""
  __like=$(_lin_osr_field ID_LIKE 2>/dev/null) || __like=""
  printf '%s\n' "$__like" | tr 'A-Z' 'a-z'
  return 0
}

# lin_distro_family —— 家族：debian | rhel | suse | alpine | arch | other
# 判定顺序：强信号 ID 表 → 歧义 ID（kylin/uos/deepin）走 ID_LIKE → ID_LIKE 扫描 → 默认
lin_distro_family() {
  local __id="" __like=""
  __id=$(lin_distro_id)
  __like=$(lin_distro_like)
  case "$__id" in
    debian | ubuntu | raspbian | linuxmint | kali | armbian | elementary | neon | ubuntukylin | deepin | uos)
      printf '%s\n' "debian"
      return 0
      ;;
    centos | rhel | fedora | rocky | almalinux | ol | alinux | alios | alinux3 | anolis | opencloudos | tencentos | tlinux | openeuler | euleros | amzn | oracle)
      printf '%s\n' "rhel"
      return 0
      ;;
    opensuse* | sles | suse)
      printf '%s\n' "suse"
      return 0
      ;;
    alpine)
      printf '%s\n' "alpine"
      return 0
      ;;
    arch | manjaro | endeavouros)
      printf '%s\n' "arch"
      return 0
      ;;
  esac
  # 歧义 ID 与未知 ID：先看 ID_LIKE
  case " $__like " in
    *debian* | *ubuntu*)
      printf '%s\n' "debian"
      return 0
      ;;
    *rhel* | *fedora* | *centos*)
      printf '%s\n' "rhel"
      return 0
      ;;
    *suse*)
      printf '%s\n' "suse"
      return 0
      ;;
  esac
  # 歧义 ID 的默认家族（无 ID_LIKE 时）：麒麟服务器 V10 是 rpm 系
  case "$__id" in
    kylin | kylin-desktop | kylin-server)
      printf '%s\n' "rhel"
      return 0
      ;;
  esac
  printf '%s\n' "other"
  return 0
}

# lin_distro_variant —— 桌面 | 服务器
# 判定：图形会话环境变量 / 会话定义目录。LTB_DISTRO_VARIANT 可直接覆盖（测试）。
lin_distro_variant() {
  if [ -n "${LTB_DISTRO_VARIANT:-}" ]; then
    printf '%s\n' "$LTB_DISTRO_VARIANT"
    return 0
  fi
  if [ -n "${XDG_CURRENT_DESKTOP:-}" ] || [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
    printf '%s\n' "desktop"
    return 0
  fi
  if [ -d /usr/share/xsessions ] || [ -d /usr/share/wayland-sessions ]; then
    printf '%s\n' "desktop"
    return 0
  fi
  printf '%s\n' "server"
  return 0
}

# lin_distro —— 发行版标识（读 /etc/os-release；读不到回退 uname）
lin_distro() {
  local __pretty="" __id=""
  __pretty=$(_lin_osr_field PRETTY_NAME 2>/dev/null) || __pretty=""
  if [ -n "$__pretty" ]; then
    printf '%s\n' "$__pretty"
    return 0
  fi
  __id=$(lin_distro_id)
  if [ -n "$__id" ]; then
    printf '%s\n' "$__id"
    return 0
  fi
  printf '%s\n' "$(uname -s 2>/dev/null || printf 'unknown')"
  return 0
}

# lin_svc_manager —— systemd | launchd | none（当前平台可用的服务管理器）
lin_svc_manager() {
  if [ -n "${SK_SVC_PLATFORM:-}" ]; then
    printf '%s\n' "$SK_SVC_PLATFORM"
    return 0
  fi
  case "$(os_name)" in
    linux)
      if os_has_cmd systemctl && [ -d /run/systemd/system ]; then
        printf '%s\n' "systemd"
      else
        printf '%s\n' "none"
      fi
      ;;
    darwin) printf '%s\n' "launchd" ;;
    *) printf '%s\n' "none" ;;
  esac
  return 0
}

# lin_is_root —— 当前是否 root（0=是）
lin_is_root() {
  if [ "$(id -u)" = "0" ]; then
    return 0
  fi
  return 1
}

# _lin_is_tty —— stdin 是不是终端；测试里可 stub 掉来验证提示路径
_lin_is_tty() {
  [ -t 0 ]
}

# lin_confirm_danger LABEL [confirmed] —— 危险操作二次确认
# 两步（只在 TTY 下发生）：
#   1. y/N 确认（默认拒绝）—— 若已在交互菜单的风险确认里问过，传 confirmed 跳过
#   2. 逐字输入 LABEL 才放行（回车/输错 = 取消）
# 非交互（管道/cron/CI）直接放行：脚本路径已由 --yes/--force 等显式开关把关；
# 全局 -y（SHELLKIT_NONINTERACTIVE=1）同样跳过，作为预授权逃生口。
# 交互菜单里调用时由 interactive.sh 设 LTB_INTERACTIVE_CONFIRMED=1，
# 避免「风险确认 + 这里再问一遍 y/N」变成三连问。
# @exitcode 0 放行
# @exitcode 1 用户取消（两步任一没过）
# @stability stable
lin_confirm_danger() {
  local __label=${1:-} __typed=""
  if [ -z "$__label" ]; then
    return "$SK_USAGE"
  fi
  if ! _lin_is_tty; then
    return 0
  fi
  if [ "${SHELLKIT_NONINTERACTIVE:-0}" = "1" ]; then
    return 0
  fi
  # 第一步：y/N（交互菜单已问过则跳过）
  if [ "${2:-}" != "confirmed" ] && [ "${LTB_INTERACTIVE_CONFIRMED:-0}" != "1" ]; then
    if ! confirm "危险操作: ${__label} ，确认继续？" n; then
      log_warn "已取消"
      return 1
    fi
  fi
  # 第二步：逐字输入操作名
  if ! ask __typed "二次确认: 请逐字输入「${__label}」（回车取消）" "" ""; then
    log_warn "已取消"
    return 1
  fi
  if [ "$__typed" != "$__label" ]; then
    log_warn "输入不匹配，已取消"
    return 1
  fi
  log_ok "二次确认通过: ${__label}"
  return 0
}

# ---------- 路径与时间 ----------

# ---------- 操作留痕（后台日志） ----------
# 两层日志，互为补充：
#   1. 步骤日志  $LTB_LOG_DIR/toolbox-YYYYMMDD.log
#      SHELLKIT_LOG_FILE 接管 —— 所有 log_info/warn/error/section 原样落盘，
#      每个操作内部的每一步都留痕（下载、校验、写盘……）。
#   2. 操作审计  $LTB_LOG_DIR/ops-YYYYMMDD.jsonl
#      每次命令调用一行 JSONL：ts/op/args/rc/sec/user/tty/pid。
#      机器可读，AI 与告警系统都能直接消费。
# 目录：环境变量 LTB_LOG_DIR > config LTB_LOG_DIR > ~/.local/share/linuxtoolbox/logs
# 原则：日志失败绝不影响主功能（静默降级，stderr 最多告警一次）。

# lin_log_init —— 建目录 + 接管 SHELLKIT_LOG_FILE + 顺手清过期日志
# @exitcode 0 就绪（或安静降级）
# @stability stable
lin_log_init() {
  local __dir="" __keep="" __today=""
  __dir=$(lin_conf LTB_LOG_DIR "${HOME}/.local/share/linuxtoolbox/logs")
  if ! fs_ensure_dir "$__dir" 700 2>/dev/null; then
    log_warn "日志目录不可写，操作留痕停用: $__dir"
    return 0
  fi
  LTB_LOG_DIR="$__dir"
  export LTB_LOG_DIR

  # 步骤日志：同一次调用共用当天的文件
  __today=$(date +%Y%m%d)
  if [ -z "${SHELLKIT_LOG_FILE:-}" ]; then
    SHELLKIT_LOG_FILE="$__dir/toolbox-${__today}.log"
    export SHELLKIT_LOG_FILE
  fi

  # 顺手清理：默认保留 30 天（文件名里的日期比 find -mtime 可靠）
  __keep=$(lin_conf LOG_KEEP_DAYS "30")
  if lin_is_number "$__keep" && [ "$__keep" -gt 0 ]; then
    find "$__dir" -maxdepth 1 -type f \( -name 'ops-*.jsonl' -o -name 'toolbox-*.log' \) \
      -mtime "+$__keep" -delete 2>/dev/null || true
  fi
  return 0
}

# lin_op_log OP RC SEC [ARGS_STRING] —— 写一行操作审计（JSONL）
# 调用方：bin 入口（直接执行/交互会话）与 _ltb_dispatch（菜单/REPL 里的每条命令）
# @exitcode 0 总是（写不进就丢，不拦调用方）
# @stability stable
lin_op_log() {
  local __op=${1:-} __rc=${2:-0} __sec=${3:-0} __args=${4:-}
  local __dir="${LTB_LOG_DIR:-}" __today __file __rcn=0 __secn=0
  [ -n "$__dir" ] || return 0
  lin_is_number "$__rc" && __rcn=${__rc}
  lin_is_number "$__sec" && __secn=${__sec}
  __today=$(date +%Y%m%d)
  __file="$__dir/ops-${__today}.jsonl"
  printf '{"ts":"%s","op":"%s","args":"%s","rc":%s,"sec":%s,"user":"%s","uid":"%s","tty":%s,"pid":%s,"pwd":"%s"}\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" \
    "$(lin_json_escape "$__op")" \
    "$(lin_json_escape "$__args")" \
    "$__rcn" "$__secn" \
    "$(lin_json_escape "$(id -un 2>/dev/null || printf '?')")" \
    "$(id -u 2>/dev/null || printf '0')" \
    "$([ -t 0 ] && printf true || printf false)" \
    "$$" \
    "$(lin_json_escape "$PWD")" >>"$__file" 2>/dev/null || true
  return 0
}

# lin_ts —— 时间戳（备份/收集目录名用）
lin_ts() {
  date +%Y%m%d%H%M%S
}

# lin_backup_root OUTVAR —— 备份根目录（默认 /var/backups/linuxtoolbox）
lin_backup_root() {
  local __tgt=${1:-} __d=""
  if [ -z "$__tgt" ]; then
    return "$SK_USAGE"
  fi
  __d=$(lin_conf BACKUP_DIR "/var/backups/linuxtoolbox")
  printf -v "$__tgt" '%s' "$__d"
  return 0
}

# lin_collect_root OUTVAR —— 收集产物根目录（默认 /var/tmp/linuxtoolbox）
lin_collect_root() {
  local __tgt=${1:-} __d=""
  if [ -z "$__tgt" ]; then
    return "$SK_USAGE"
  fi
  __d=$(lin_conf COLLECT_DIR "/var/tmp/linuxtoolbox")
  printf -v "$__tgt" '%s' "$__d"
  return 0
}

# lin_new_backup_dir OUTVAR [TAG] —— 建一个 <root>/<TAG>-<ts> 并把路径写进 OUTVAR
lin_new_backup_dir() {
  local __tgt=${1:-} __tag=${2:-backup} __root="" __dir=""
  if [ -z "$__tgt" ]; then
    return "$SK_USAGE"
  fi
  lin_backup_root __root
  __dir="$__root/$__tag-$(lin_ts)"
  fs_ensure_dir "$__dir" 700 || return "$SK_ERR"
  printf -v "$__tgt" '%s' "$__dir"
  return 0
}

# ---------- 检查项记账 ----------
# 内部计数器以 LIN_CHK_ 前缀暴露，仅供 lin_check_* 自身读写；
# 调用方只用 lin_check_begin / _ok / _warn / _fail / _skip / _end 这一组。
# 状态词颜色跟随 shellkit 的 SK_COLOR_ON（TTY 自动开；--no-color /
# SHELLKIT_COLOR=never 关闭；--json 时明细走 stderr，颜色不影响 stdout）。

# _lin_paint LABEL COLOR TEXT —— 按 SK_COLOR_ON 决定带不带 ANSI
_lin_paint() {
  local __label=${1:-} __color=${2:-} __text=${3:-}
  if [ "${SK_COLOR_ON:-0}" = "1" ] && [ -n "$__color" ]; then
    printf '\033[%sm[%s]\033[0m %s' "$__color" "$__label" "$__text"
  else
    printf '[%s] %s' "$__label" "$__text"
  fi
  return 0
}

lin_check_begin() {
  local __title=${1:-检查}
  LIN_CHK_OK=0
  LIN_CHK_WARN=0
  LIN_CHK_FAIL=0
  LIN_CHK_SKIP=0
  LIN_CHK_TITLE="$__title"
  log_section "$__title"
  return 0
}

# lin_check_note STATE TEXT —— 记一条并打印到 stdout（报告本身就是数据）
lin_check_note() {
  local __state=${1:-} __text=${2:-}
  case "$__state" in
    ok)
      LIN_CHK_OK=$((${LIN_CHK_OK:-0} + 1))
      _lin_paint "$LIN_ST_OK" "1;32" "$__text"
      printf '\n'
      ;;
    warn)
      LIN_CHK_WARN=$((${LIN_CHK_WARN:-0} + 1))
      _lin_paint "$LIN_ST_WARN" "1;33" "$__text"
      printf '\n'
      ;;
    fail)
      LIN_CHK_FAIL=$((${LIN_CHK_FAIL:-0} + 1))
      _lin_paint "$LIN_ST_FAIL" "1;31" "$__text"
      printf '\n'
      ;;
    skip)
      LIN_CHK_SKIP=$((${LIN_CHK_SKIP:-0} + 1))
      _lin_paint "$LIN_ST_SKIP" "1;30" "$__text"
      printf '\n'
      ;;
    *)
      printf '[????] %s\n' "$__text"
      ;;
  esac
  return 0
}

lin_check_ok() { lin_check_note ok "${1:-}"; }
lin_check_warn() { lin_check_note warn "${1:-}"; }
lin_check_fail() { lin_check_note fail "${1:-}"; }
lin_check_skip() { lin_check_note skip "${1:-}"; }

# lin_check_end —— 打印汇总行；有 FAIL 返回 SK_ERR，只有 WARN 返回 SK_OK
# （告警不阻断巡检脚本的退出码语义：0=可接受，1=有故障需要处理）
# 汇总行有 FAIL 时整行标红，扫一眼就知道要不要管。
lin_check_end() {
  local __sum=""
  __sum="----- ${LIN_CHK_TITLE:-检查} 汇总: ok=${LIN_CHK_OK:-0} warn=${LIN_CHK_WARN:-0} fail=${LIN_CHK_FAIL:-0} skip=${LIN_CHK_SKIP:-0} -----"
  if [ "${LIN_CHK_FAIL:-0}" -gt 0 ] && [ "${SK_COLOR_ON:-0}" = "1" ]; then
    printf '\033[1;31m%s\033[0m\n' "$__sum"
  else
    printf '%s\n' "$__sum"
  fi
  if [ "${LIN_CHK_FAIL:-0}" -gt 0 ]; then
    return "$SK_ERR"
  fi
  return 0
}

# lin_check_summary_json —— 把本轮检查结果以单行 JSON 输出（stdout）
lin_check_summary_json() {
  printf '{"title":"%s","ok":%s,"warn":%s,"fail":%s,"skip":%s}\n' \
    "$(lin_json_escape "${LIN_CHK_TITLE:-}")" \
    "${LIN_CHK_OK:-0}" "${LIN_CHK_WARN:-0}" \
    "${LIN_CHK_FAIL:-0}" "${LIN_CHK_SKIP:-0}"
  return 0
}

# ---------- 小工具 ----------

# lin_json_escape STR —— JSON 字符串转义（只处理控制字符、反斜杠与引号）
lin_json_escape() {
  local __s=${1:-}
  __s=$(printf '%s' "$__s" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t' '  ')
  printf '%s' "$__s"
}

# lin_count_lines —— 从 stdin 数行数，空输入算 0
lin_count_lines() {
  local __n=0 __l=""
  while IFS= read -r __l || [ -n "$__l" ]; do
    __n=$((__n + 1))
  done
  printf '%s\n' "$__n"
  return 0
}

# lin_is_number V —— 是十进制数字返回 0
lin_is_number() {
  case "${1:-}" in
    '' | *[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

# lin_suggest_action BAD ACTION1 ACTION2... —— 未知输入时用编辑距离给建议
# 包一层 shellkit 的 str_suggest；BAD 与候选完全相同或没有候选时只报错。
# 用法（命令的未知分支）：lin_suggest_action "$__action" a b c; return ${SK_USAGE}
# @exitcode 0 总是（错误信息已打到 stderr，调用方自己 return SK_USAGE）
# @stability stable
lin_suggest_action() {
  local __bad=${1:-} __best=""
  shift
  if [ "$#" -eq 0 ]; then
    return 0
  fi
  __best=$(str_suggest "$__bad" "$@" 2>/dev/null) || __best=""
  if [ -n "$__best" ] && [ "$__best" != "$__bad" ]; then
    log_error "未知输入: ${__bad}（可用: $*）"
    log_info "你是想输入 ${__best} 吗？"
  else
    log_error "未知输入: ${__bad}（可用: $*）"
  fi
  return 0
}

# lin_validated VALIDATE_FN VALUE —— 调 shellkit validate_*，失败把原因说清楚
# 用法：lin_validated validate_port "$__port" || return $?
# @exitcode 0 校验通过
# @exitcode 2 校验失败（SK_USAGE）
# @stability stable
lin_validated() {
  local __fn=${1:-} __val=${2:-}
  if "$__fn" "$__val"; then
    return 0
  fi
  log_error "输入无效: ${__val}（${SK_VALIDATE_ERR:-校验失败}）"
  return "$SK_USAGE"
}

# lin_tool_version CMD —— 工具版本号（各家参数不一致，逐个试）
lin_tool_version() {
  local __c=${1:-} __line=""
  if [ -z "$__c" ] || ! os_has_cmd "$__c"; then
    printf '\n'
    return 1
  fi
  __line=$("$__c" --version 2>/dev/null | head -1)
  if [ -z "$__line" ]; then
    __line=$("$__c" -V 2>/dev/null | head -1)
  fi
  if [ -z "$__line" ]; then
    __line=$("$__c" -v 2>/dev/null | head -1)
  fi
  printf '%s\n' "${__line:-?}"
  return 0
}

# lin_percent_used MOUNTPOINT —— 磁盘已用百分比（整数）；取不到输出空
lin_percent_used() {
  local __mp=${1:-} __p=""
  __p=$(df -P "$__mp" 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
  if lin_is_number "$__p"; then
    printf '%s\n' "$__p"
    return 0
  fi
  printf '\n'
  return 1
}

# lin_human_size BYTES —— 人类可读大小
lin_human_size() {
  local __b=${1:-0} __u=0
  lin_is_number "$__b" || __b=0
  while [ "$__b" -ge 1024 ] && [ "$__u" -lt 4 ]; do
    __b=$((__b / 1024))
    __u=$((__u + 1))
  done
  case "$__u" in
    0) printf '%sB\n' "$__b" ;;
    1) printf '%sK\n' "$__b" ;;
    2) printf '%sM\n' "$__b" ;;
    3) printf '%sG\n' "$__b" ;;
    *) printf '%sT\n' "$__b" ;;
  esac
  return 0
}

# lin_load_avg OUTVAR —— 1/5/15 分钟负载写入 OUTVAR（空格分隔）；取不到为空
# 内部局部变量用 __lin_lavg_* 前缀：出参名与内部局部同名时 printf -v 会
# 静默写回本函数作用域（shellkit 出参链陷阱），前缀能把它挡在名单外。
lin_load_avg() {
  local __tgt=${1:-} __lin_lavg_raw=""
  if [ -z "$__tgt" ]; then
    return "$SK_USAGE"
  fi
  __lin_lavg_raw=$(awk '{print $1" "$2" "$3}' /proc/loadavg 2>/dev/null || uptime | sed -n 's/.*load average[s]*: *//p' | tr ',' ' ')
  printf -v "$__tgt" '%s' "$__lin_lavg_raw"
  return 0
}
