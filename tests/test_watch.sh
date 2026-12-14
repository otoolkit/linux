#!/usr/bin/env bash
# watch 巡检循环：圈数 / json / 非交互防挂死 / 范围校验。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"

# CASE: --count 2 跑满两轮退出 0（user 范围无 FAIL）
rc=0
out=$("$ENTRY" watch user --count 2 --interval 1 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "watch user count=2 exits 0"
assert_eq "2" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "prints one line per cycle"
assert_contains "$out" "ok:" "human line has counts"

# CASE: --json 每轮一行合法 JSON
out=$("$ENTRY" watch user --count 1 --json 2>/dev/null)
assert_contains "$out" '"title"' "json line has title"
assert_contains "$out" '"ok"' "json line has ok"
assert_not_contains "$out" "[INFO]" "json stdout clean"

# CASE: 非交互且无 --count → 拒绝（防 cron 挂死，exit 2）
rc=0
"$ENTRY" watch user </dev/null >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "non-tty without --count refuses"

# CASE: audit 目标可用
rc=0
"$ENTRY" watch audit sudoers --count 1 >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 1) ;;
  *) _fail "watch audit returned $rc (want 0 or 1)" ;;
esac

# CASE: 范围拼错 → 2 + 建议
rc=0
err=$("$ENTRY" watch diskx --count 1 2>&1 >/dev/null) || rc=$?
assert_eq "2" "$rc" "bad scope exits 2"
assert_contains "$err" "你是想输入" "scope suggestion"

# CASE: interval 非法 → 2
rc=0
"$ENTRY" watch user --count 1 --interval 0 >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "interval=0 rejected"
