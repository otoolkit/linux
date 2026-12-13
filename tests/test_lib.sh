#!/usr/bin/env bash
# 基础层 lib：lin_* 领域函数与 ltb_* 注册表（source bootstrap，不走 CLI）。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

# 直接 source 基础层（这正是「别人引用 linuxtoolbox」的路径）
# shellcheck disable=SC1091
. "$TEST_ROOT/lib/bootstrap.sh"

# CASE: bootstrap 只装能力不装界面
assert_eq "1" "${LTB_API_VERSION:-}" "API version exported"
if declare -F cli_run >/dev/null 2>&1; then
  : # shellkit 的 cli_run 在（由 shellkit 提供），正常
fi
# 注册表在 source bootstrap 后应为空（命令由 app.sh 装配）
assert_eq "0" "${#LTB_REG_NAME[@]}" "bootstrap alone registers no commands"

# CASE: lin_is_number
assert_true lin_is_number 42
assert_false lin_is_number "4a"
assert_false lin_is_number ""

# CASE: lin_human_size
assert_eq "512B" "$(lin_human_size 512)" "human_size bytes"
assert_eq "1K" "$(lin_human_size 1024)" "human_size 1k"
assert_eq "1M" "$(lin_human_size 1048576)" "human_size 1m"

# CASE: lin_count_lines
assert_eq "3" "$(printf 'a\nb\nc\n' | lin_count_lines)" "count_lines 3"
assert_eq "0" "$(printf '' | lin_count_lines)" "count_lines empty=0"

# CASE: lin_json_escape
assert_eq 'say \"hi\"' "$(lin_json_escape 'say "hi"')" "json escape quote"

# CASE: 检查记账：ok/warn 计数与 fail 退出码
out=$(lin_check_begin "t"; lin_check_ok a; lin_check_warn b; lin_check_end)
assert_contains "$out" "ok=1" "check counts ok"
assert_contains "$out" "warn=1" "check counts warn"
rc=0
lin_check_begin "t2" >/dev/null; lin_check_fail x >/dev/null; lin_check_end >/dev/null || rc=$?
assert_eq "1" "$rc" "check_end returns 1 on FAIL"

# CASE: lin_check_summary_json
out=$(lin_check_begin "t3" >/dev/null; lin_check_ok y >/dev/null; lin_check_summary_json)
assert_contains "$out" '"ok":1' "summary json ok count"

# CASE: lin_need_tools 缺工具返回 3
rc=0
lin_need_tools definitely-not-a-real-tool 2>/dev/null || rc=$?
assert_eq "3" "$rc" "missing tool returns SK_PRECOND"

# CASE: lin_distro / lin_svc_manager 有输出
assert_ne "" "$(lin_distro)" "distro non-empty"
assert_ne "" "$(lin_svc_manager)" "svc manager non-empty"

# CASE: lin_load_avg 出参链（撞名陷阱回归：出参不能写回函数内部）
_ltb_test_load=""
lin_load_avg _ltb_test_load
assert_ne "" "$_ltb_test_load" "lin_load_avg fills caller var"

# CASE: lin_confirm_danger 单元（stub TTY + stub confirm/ask，测两步逻辑本身）
# shellkit 的 confirm 自己也查 TTY，管道输入会直接走默认 n —— 所以这里
# 把 confirm/ask 换成可控 stub，验证的是本函数的编排与标签比对。
_lin_is_tty() { return 0; } # 强制认为在终端上

# 第一步拒绝（用户答 n）→ 取消（1）
confirm() { return 1; }
rc=0
lin_confirm_danger "demo" || rc=$?
assert_eq "1" "$rc" "refuses when first y/N is no"

# 两步都过：confirm ok + ask 给精确标签 → 放行（0）
confirm() { return 0; }
ask() { printf -v "$1" '%s' "demo"; return 0; }
rc=0
lin_confirm_danger "demo" || rc=$?
assert_eq "0" "$rc" "accepts y + exact label"

# 标签输错 → 取消（1）
ask() { printf -v "$1" '%s' "nope"; return 0; }
rc=0
lin_confirm_danger "demo" || rc=$?
assert_eq "1" "$rc" "refuses mismatched label"

# confirmed 标记：跳过第一步（confirm 若被调用会返回 1 导致失败）
confirm() { return 1; }
ask() { printf -v "$1" '%s' "demo"; return 0; }
rc=0
lin_confirm_danger "demo" confirmed || rc=$?
assert_eq "0" "$rc" "confirmed flag skips first y/N, only label needed"

# 菜单环境变量等价于 confirmed（interactive.sh 会 export 它）
confirm() { return 1; }
LTB_INTERACTIVE_CONFIRMED=1
export LTB_INTERACTIVE_CONFIRMED
rc=0
lin_confirm_danger "demo" || rc=$?
assert_eq "0" "$rc" "LTB_INTERACTIVE_CONFIRMED skips first step too"
unset LTB_INTERACTIVE_CONFIRMED

# 全局 -y（SHELLKIT_NONINTERACTIVE=1）= 预授权，两步全跳
SHELLKIT_NONINTERACTIVE=1
export SHELLKIT_NONINTERACTIVE
rc=0
lin_confirm_danger "demo" || rc=$?
assert_eq "0" "$rc" "SHELLKIT_NONINTERACTIVE skips danger confirm"
unset SHELLKIT_NONINTERACTIVE

# 非 TTY 直接放行（脚本/cron 路径）
_lin_is_tty() { return 1; }
rc=0
lin_confirm_danger "demo" || rc=$?
assert_eq "0" "$rc" "non-tty passes through"

# 空标签 → 用法错（2）
_lin_is_tty() { return 0; }
rc=0
lin_confirm_danger "" || rc=$?
assert_eq "2" "$rc" "empty label is usage error"

# CASE: 注册表 API（现场注册一条测试命令）
ltb_test_handler() { printf 'test-cmd-ok\n'; }
ltb_cmd test-cmd "test command" "test-cmd" --group "其它" --risk low \
  --handler ltb_test_handler
assert_eq "test-cmd" "$(ltb_cmd_get test-cmd name)" "cmd_get name"
assert_eq "其它" "$(ltb_cmd_get test-cmd group)" "cmd_get group"
assert_eq "low" "$(ltb_cmd_get test-cmd risk)" "cmd_get risk"
assert_eq "ltb_test_handler" "$(ltb_cmd_get test-cmd handler)" "cmd_get handler"
assert_contains "$(ltb_cmd_list)" "test-cmd" "cmd_list contains test-cmd"

# 重复注册拒绝
rc=0
ltb_cmd test-cmd "dup" 2>/dev/null || rc=$?
assert_eq "2" "$rc" "duplicate registration returns 2"

# CASE: 嵌入路径（embed 的目标结构在 test_backup 外单独验证）
# shellcheck disable=SC1091
if [ -r "$TEST_ROOT/vendor/shellkit/lib/bootstrap.sh" ]; then
  assert_true true
else
  _fail "vendor/shellkit missing"
fi
