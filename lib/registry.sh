#!/usr/bin/env bash
#
# registry.sh —— 命令注册表（元数据层）
#
# 分工：shellkit 的 cli_cmd 管「叫什么、怎么派发、帮助怎么列」；
# 这里补一层**业务元数据**，让交互式前端、doctor、扩展脚手架能问出：
#   这条命令属于哪组？要哪些工具才跑得起来？危不危险？离线能不能用？
#
# 用法（命令文件末尾）：
#   ltb_cmd backup "描述" "backup [动作] [-o DIR]" \
#     --group "备份与恢复" --requires "tar" --risk medium
#
# 扩展也走同一套 API —— 扩展不是二等公民。
#
# Bash 3.2：无关联数组，用平行数组 + 下标查找。

# ---------- 存储（平行数组）----------
LTB_REG_NAME=()
LTB_REG_DESC=()
LTB_REG_USAGE=()
LTB_REG_GROUP=()
LTB_REG_REQUIRES=()
LTB_REG_RISK=()
LTB_REG_HANDLER=()
LTB_REG_ORIGIN=() # core | ext:<file>

# 分组显示顺序（交互菜单按这个排，新分组追加到末尾）
LTB_GROUP_ORDER="系统信息|健康与排障|磁盘与清理|进程与服务|网络|日志|备份与恢复|安全与权限|收集与工具|扩展与基础|其它"

# ---------- 内部 ----------

# _ltb_reg_find NAME → 输出下标；找不到返回 1
_ltb_reg_find() {
  local __want=${1:-} __i=0
  while [ "$__i" -lt "${#LTB_REG_NAME[@]}" ]; do
    if [ "${LTB_REG_NAME[$__i]}" = "$__want" ]; then
      printf '%s\n' "$__i"
      return 0
    fi
    __i=$((__i + 1))
  done
  return 1
}

# _ltb_origin_tag —— 当前正在 source 的文件属于 core 还是 ext
# app.sh 在加载 ext/ 之前会 export LTB_LOADING_EXT，这里据此打标。
_ltb_origin_tag() {
  if [ -n "${LTB_LOADING_EXT:-}" ]; then
    printf 'ext:%s' "$LTB_LOADING_EXT"
  else
    printf 'core'
  fi
}

# ---------- 公开 API ----------

# ltb_cmd NAME DESC [USAGE] [--group G] [--requires A,B] [--risk R] [--handler FN]
#   注册一条命令：同时进 shellkit 的 CLI 分发表与本表。
#   NAME/DESC 必填，USAGE 可省；之后的 --key value 是元数据选项。
# @exitcode 0 注册成功
# @exitcode 2 参数错（名字非法、重复注册、选项不认识）
# @stability stable
ltb_cmd() {
  local __name=${1:-} __desc=${2:-} __usage=""
  local __group="其它" __requires="" __risk="low" __handler="" __origin=""

  if [ -z "$__name" ] || [ -z "$__desc" ]; then
    log_error "用法: ltb_cmd NAME DESC [USAGE] [--group G] [--requires A,B] [--risk R] [--handler FN]"
    return "$SK_USAGE"
  fi
  shift 2

  # 先吃掉 USAGE（首个不以 -- 开头的剩余参数）
  if [ $# -gt 0 ]; then
    case "$1" in
      --*) ;;
      *)
        __usage=$1
        shift
        ;;
    esac
  fi

  if _ltb_reg_find "$__name" >/dev/null 2>&1; then
    log_error "命令已注册: $__name"
    return "$SK_USAGE"
  fi

  while [ $# -gt 0 ]; do
    case "$1" in
      --group)
        shift
        __group=${1:-其它}
        [ $# -gt 0 ] && shift
        ;;
      --requires)
        shift
        __requires=${1:-}
        [ $# -gt 0 ] && shift
        ;;
      --risk)
        shift
        __risk=${1:-low}
        [ $# -gt 0 ] && shift
        ;;
      --handler)
        shift
        __handler=${1:-}
        [ $# -gt 0 ] && shift
        ;;
      --group=*)
        __group=${1#*=}
        shift
        ;;
      --requires=*)
        __requires=${1#*=}
        shift
        ;;
      --risk=*)
        __risk=${1#*=}
        shift
        ;;
      --handler=*)
        __handler=${1#*=}
        shift
        ;;
      *)
        log_error "ltb_cmd: 未知选项 $1"
        return "$SK_USAGE"
        ;;
    esac
  done

  case "$__risk" in
    low | medium | high) ;;
    *)
      log_error "ltb_cmd: --risk 只能是 low|medium|high，收到 $__risk"
      return "$SK_USAGE"
      ;;
  esac

  if [ -z "$__handler" ]; then
    __handler="cmd_$(printf '%s' "$__name" | tr '-' '_')"
  fi

  if ! cli_cmd "$__name" "$__desc" "$__usage"; then
    return "$?"
  fi

  __origin=$(_ltb_origin_tag)

  LTB_REG_NAME[${#LTB_REG_NAME[@]}]="$__name"
  LTB_REG_DESC[${#LTB_REG_DESC[@]}]="$__desc"
  LTB_REG_USAGE[${#LTB_REG_USAGE[@]}]="$__usage"
  LTB_REG_GROUP[${#LTB_REG_GROUP[@]}]="$__group"
  LTB_REG_REQUIRES[${#LTB_REG_REQUIRES[@]}]="$__requires"
  LTB_REG_RISK[${#LTB_REG_RISK[@]}]="$__risk"
  LTB_REG_HANDLER[${#LTB_REG_HANDLER[@]}]="$__handler"
  LTB_REG_ORIGIN[${#LTB_REG_ORIGIN[@]}]="$__origin"

  # 新分组自动进显示顺序
  case "|$LTB_GROUP_ORDER|" in
    *"|$__group|"*) ;;
    *) LTB_GROUP_ORDER="$LTB_GROUP_ORDER|$__group" ;;
  esac
  return 0
}

# ltb_cmd_get NAME FIELD —— 读一条元数据；字段名见下面 case
# @exitcode 0 成功（stdout 给值）
# @exitcode 2 字段名错
# @exitcode 3 命令不存在
# @stability stable
ltb_cmd_get() {
  local __name=${1:-} __field=${2:-} __idx=""
  __idx=$(_ltb_reg_find "$__name") || {
    log_error "命令不存在: $__name"
    return "$SK_PRECOND"
  }
  case "$__field" in
    name) printf '%s\n' "${LTB_REG_NAME[$__idx]}" ;;
    desc) printf '%s\n' "${LTB_REG_DESC[$__idx]}" ;;
    usage) printf '%s\n' "${LTB_REG_USAGE[$__idx]}" ;;
    group) printf '%s\n' "${LTB_REG_GROUP[$__idx]}" ;;
    requires) printf '%s\n' "${LTB_REG_REQUIRES[$__idx]}" ;;
    risk) printf '%s\n' "${LTB_REG_RISK[$__idx]}" ;;
    handler) printf '%s\n' "${LTB_REG_HANDLER[$__idx]}" ;;
    origin) printf '%s\n' "${LTB_REG_ORIGIN[$__idx]}" ;;
    *)
      log_error "未知字段: ${__field}（name|desc|usage|group|requires|risk|handler|origin）"
      return "$SK_USAGE"
      ;;
  esac
  return 0
}

# ltb_cmd_list [GROUP] —— 列命令名，一行一个；给 GROUP 就只列那组
# @exitcode 0 成功
# @stability stable
ltb_cmd_list() {
  local __group=${1:-} __i=0
  while [ "$__i" -lt "${#LTB_REG_NAME[@]}" ]; do
    if [ -z "$__group" ] || [ "${LTB_REG_GROUP[$__i]}" = "$__group" ]; then
      printf '%s\n' "${LTB_REG_NAME[$__i]}"
    fi
    __i=$((__i + 1))
  done
  return 0
}

# ltb_group_list —— 按显示顺序列分组名，一行一个
# @exitcode 0 成功
# @stability stable
ltb_group_list() {
  local __rest="$LTB_GROUP_ORDER" __g=""
  while [ -n "$__rest" ]; do
    __g=${__rest%%|*}
    if [ "$__g" = "$__rest" ]; then
      __rest=""
    else
      __rest=${__rest#*|}
    fi
    [ -n "$__g" ] && printf '%s\n' "$__g"
  done
  return 0
}

# ltb_group_has GROUP —— 该分组下有没有命令（0=有）
# @exitcode 0 有
# @exitcode 1 没有
# @stability stable
ltb_group_has() {
  local __group=${1:-} __i=0
  while [ "$__i" -lt "${#LTB_REG_NAME[@]}" ]; do
    if [ "${LTB_REG_GROUP[$__i]}" = "$__group" ]; then
      return 0
    fi
    __i=$((__i + 1))
  done
  return 1
}

# ltb_cmd_ready NAME —— 依赖工具齐不齐（0=齐，3=缺）
# 缺哪些打进 stderr，stdout 不污染。
# @exitcode 0 依赖满足
# @exitcode 3 缺工具
# @exitcode 2 命令不存在
# @stability stable
ltb_cmd_ready() {
  local __name=${1:-} __req="" __miss="" __t=""
  __req=$(ltb_cmd_get "$__name" requires) || return "$?"
  [ -z "$__req" ] && return 0
  # 逗号分隔 → 逐个查
  __req=$(printf '%s' "$__req" | tr ',' ' ')
  for __t in $__req; do
    if ! os_has_cmd "$__t"; then
      __miss="$__miss $__t"
    fi
  done
  if [ -n "$__miss" ]; then
    log_error "命令 $__name 缺工具:$__miss"
    return "$SK_PRECOND"
  fi
  return 0
}
