#!/usr/bin/env bash
# 操作留痕：审计 JSONL / 步骤日志 / logs ops / 过期清理 / 日志失败不影响主功能。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"
T=$(mktemp -d "${TEST_TMP_ROOT}/log.XXXXXX")
export LTB_LOG_DIR="$T/logs"

# CASE: 跑一条命令 → 审计 JSONL 落盘且字段齐
"$ENTRY" version >/dev/null 2>&1
assert_true test -f "$T/logs/ops-$(date +%Y%m%d).jsonl"
line=$(cat "$T/logs/ops-$(date +%Y%m%d).jsonl" | tail -1)
for field in '"ts"' '"op"' '"args"' '"rc"' '"sec"' '"user"' '"tty"' '"pwd"'; do
  assert_contains "$line" "$field" "audit line has $field"
done
assert_contains "$line" '"op":"version"' "audit records the command"

# CASE: 失败操作也留痕（rc 进记录）
"$ENTRY" health no-such-scope >/dev/null 2>&1
line=$(cat "$T/logs/ops-$(date +%Y%m%d).jsonl" | tail -1)
assert_contains "$line" '"op":"health"' "failed op recorded"
assert_contains "$line" '"rc":2' "failed op records exit code"

# CASE: 步骤日志落盘（log_* 的输出被 SHELLKIT_LOG_FILE 接住）
"$ENTRY" health user >/dev/null 2>&1
assert_true test -f "$T/logs/toolbox-$(date +%Y%m%d).log"
assert_contains "$(cat "$T/logs/toolbox-"*.log)" "巡检" "step log captures log_section output"

# CASE: logs ops 可查（默认取尾部）
out=$("$ENTRY" logs ops -n 5 2>/dev/null)
assert_contains "$out" '"op"' "logs ops prints audit lines"
assert_contains "$out" "version" "logs ops shows earlier op"

# CASE: logs ops 参数校验
rc=0
"$ENTRY" logs ops -n 0 >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "logs ops rejects n=0"

# CASE: 过期日志自动清理（>30 天的审计/步骤文件被删）
old="$T/logs/ops-20200101.jsonl"
printf '{"ts":"old"}\n' >"$old"
old2="$T/logs/toolbox-20200101.log"
printf 'old\n' >"$old2"
touch -t 202001011200 "$old" "$old2"
"$ENTRY" version >/dev/null 2>&1
assert_false test -f "$old" "expired audit file pruned"
assert_false test -f "$old2" "expired step log pruned"

# CASE: 日志目录不可写 → 主功能不受影响（安静降级）
unset LTB_LOG_DIR
export LTB_LOG_DIR="$T/not-a-dir/child"
printf 'not-a-dir' >"$T/not-a-dir"
rc=0
out=$("$ENTRY" version 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "command works even when log dir unusable"
assert_contains "$out" "linuxtoolbox" "output unaffected by log failure"
