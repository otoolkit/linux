#!/usr/bin/env bash
#
# bootstrap.sh —— LinuxToolbox 基础层入口（**给别人引用的唯一入口**）
#
# 只装配「能力」，不装配「界面」：source 它拿到 API，不会注册子命令、
# 不会进交互菜单、不会跑 cli_run。想做自己的运维脚本，从这里起步：
#
#     . /path/to/linuxtoolbox/lib/bootstrap.sh
#     lin_need_tools tar || exit $?
#     lin_check_begin "巡检"; lin_check_ok "ok"; lin_check_end
#
# 分层（由下往上）：
#   vendor/shellkit   通用 Bash 能力（日志/配置/原子写/重试/锁/CLI 框架）
#   lib/linux.sh      Linux 领域 API（配置、检查记账、系统探测、路径约定）
#   lib/registry.sh   命令元数据（分组/依赖/风险），给交互与扩展用
#   ---- 以上是基础层，被引用时就是这些 ----
#   lib/app.sh        应用装配：配置 + 内置命令 + ext/ 扩展发现
#   lib/interactive.sh 交互式前端
#   bin/linuxtoolbox  入口：直接执行 / 交互
#
# 稳定性：API_VERSION 会变的函数都标了 @stability；
#         lin_* / ltb_* 公开名视为稳定接口，改动走 API_VERSION 升版。

# ---- 定位自身 ----
# 被 source 时 BASH_SOURCE 是本文件；被软链进来时要先解软链。
__ltb_self=${BASH_SOURCE[0]}
while [ -L "$__ltb_self" ]; do
  __ltb_linkdir=$(cd -P "$(dirname "$__ltb_self")" &>/dev/null && pwd)
  __ltb_self=$(readlink "$__ltb_self")
  case "$__ltb_self" in
    /*) ;;
    *) __ltb_self="$__ltb_linkdir/$__ltb_self" ;;
  esac
done
LTB_ROOT="$(cd -P "$(dirname "$__ltb_self")/.." &>/dev/null && pwd)"
export LTB_ROOT
unset __ltb_self __ltb_linkdir

# LTB_HOME 允许外部覆盖安装位置（嵌入到别的工程时由装配方设置）
LTB_HOME="${LTB_HOME:-$LTB_ROOT}"
export LTB_HOME

# ---- 公开 API 版本 ----
# 语义：+1 = 有破坏性改动（改名/删函数/改退出码语义）。
LTB_API_VERSION=1
export LTB_API_VERSION

# ---- 依赖：shellkit 库（优先工程自带副本）----
if [ -r "$LTB_ROOT/vendor/shellkit/lib/bootstrap.sh" ]; then
  # shellcheck disable=SC1091
  . "$LTB_ROOT/vendor/shellkit/lib/bootstrap.sh"
elif [ -r "$LTB_HOME/vendor/shellkit/lib/bootstrap.sh" ]; then
  # shellcheck disable=SC1091
  . "$LTB_HOME/vendor/shellkit/lib/bootstrap.sh"
else
  printf '[ERROR] LinuxToolbox: 找不到 vendor/shellkit（%s）\n' "$LTB_ROOT" >&2
  printf '        嵌入到别的工程时请连 vendor/ 一起拷，或先执行 linuxtoolbox embed\n' >&2
  return 3 2>/dev/null || exit 3
fi

# ---- 领域层 ----
# shellcheck disable=SC1091
. "$LTB_ROOT/lib/linux.sh"
# shellcheck disable=SC1091
. "$LTB_ROOT/lib/registry.sh"

# _t 的可用性：shellkit 自带 i18n；这里给个兜底，让基础层不依赖 i18n 也能跑
if ! declare -F _t >/dev/null 2>&1; then
  _t() { printf '%s' "${1:-}"; }
fi
