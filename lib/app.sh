#!/usr/bin/env bash
#
# app.sh —— 应用装配层。
#
# 职责边界：
#   bootstrap.sh   基础能力（被别的工程引用时只到那一层）
#   app.sh         把能力装配成「应用」：配置路径 + 内置命令 + 扩展发现
#   interactive.sh 交互式前端（只在需要时加载）
#   bin/           入口：决定走直接执行还是交互
#
# 扩展发现顺序（重名一律报错，不覆盖）：
#   1. $LTB_HOME/ext/*.sh            工程自带扩展
#   2. $LTB_EXT_DIR/*.sh             环境变量指定的扩展目录
#   3. $HOME/.linuxtoolbox/ext/*.sh  用户级扩展

APP_CONF="${APP_CONF:-$LTB_HOME/config}"
export APP_CONF

# app_conf_load —— 让后续 conf_get / conf_set 都落到 APP_CONF
app_conf_load() {
  conf_init "$APP_CONF" || return $?
}

# ---------- 加载器 ----------

# app_load_dir DIR KIND —— 逐个 source 目录下的 *.sh
# KIND 只影响日志与扩展来源标记；失败的扩展跳过并告警，不拖垮主程序。
app_load_dir() {
  local __dir=${1:-} __kind=${2:-ext} __f="" __name=""
  [ -d "$__dir" ] || return 0
  for __f in "$__dir"/*.sh; do
    [ -r "$__f" ] || continue
    __name=$(basename "$__f" .sh)
    log_debug "load $__kind: $__f"
    if [ "$__kind" = "ext" ]; then
      LTB_LOADING_EXT="$__name"
      export LTB_LOADING_EXT
    fi
    # shellcheck disable=SC1090
    if ! . "$__f"; then
      log_warn "扩展加载失败（已跳过）: $__f"
    fi
    if [ "$__kind" = "ext" ]; then
      unset LTB_LOADING_EXT
    fi
  done
  return 0
}

# app_load_extensions —— 按约定顺序发现扩展
app_load_extensions() {
  app_load_dir "$LTB_HOME/ext" ext
  if [ -n "${LTB_EXT_DIR:-}" ]; then
    app_load_dir "$LTB_EXT_DIR" ext
  fi
  app_load_dir "${HOME}/.linuxtoolbox/ext" ext
  return 0
}

# ---------- 装配 ----------

# 基础层（linux.sh / registry.sh）由 bin 或调用方先 source bootstrap.sh。
# 这里只补应用层的两件事：内置命令 + 扩展。

app_load_dir "$LTB_HOME/commands" core
app_load_extensions
