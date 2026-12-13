#!/usr/bin/env bash
# 扩展机制：ext/ 自动加载、extend new 骨架可加载、扩展与内置同权。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"

# CASE: 工程自带 ext/example-hello.sh 已加载
out=$("$ENTRY" hello 2>/dev/null)
assert_exit_code 0 "$ENTRY" hello
assert_contains "$out" "hello world" "default hello greets world"
assert_contains "$out" "api v" "hello prints api version"

# CASE: hello --who 传参
out=$("$ENTRY" hello --who tester 2>/dev/null)
assert_contains "$out" "hello tester" "hello accepts --who"

# CASE: extend list 显示扩展来源
out=$("$ENTRY" extend list 2>/dev/null)
assert_contains "$out" "ext:example-hello" "extend list shows ext origin"
assert_contains "$out" "hello" "extend list shows ext command"
assert_contains "$out" "total=" "extend list has total line"

# CASE: extend path 列出三个查找目录
out=$("$ENTRY" extend path 2>/dev/null)
assert_contains "$out" "ext" "extend path lists project ext dir"
assert_contains "$out" ".linuxtoolbox" "extend path lists user ext dir"

# CASE: extend new 生成的骨架立刻能加载（写到临时 EXT_DIR）
export LTB_EXT_DIR="$TEST_TMP_ROOT/ext-new"
rm -rf "$LTB_EXT_DIR"
rc=0
out=$("$ENTRY" extend new mytool 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "extend new succeeds"
assert_contains "$out" "mytool.sh" "extend new prints file path"
assert_true test -f "$LTB_EXT_DIR/mytool.sh"

# 新扩展在同一次启动即注册（骨架模板生成 hello ... from mytool）
rc=0
out=$("$ENTRY" mytool 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "generated skeleton runs"
assert_contains "$out" "from mytool" "skeleton output has extension name"

# CASE: extend new 重名拒绝
assert_exit_code 3 "$ENTRY" extend new mytool

# CASE: extend new 非法名拒绝
assert_exit_code 2 "$ENTRY" extend new "bad name!"

# CASE: LTB_EXT_DIR 里的扩展出现在帮助里
out=$("$ENTRY" --help 2>/dev/null)
assert_contains "$out" "mytool" "help lists ext command from LTB_EXT_DIR"

# CASE: extend doc 打印开发要点
out=$("$ENTRY" extend doc 2>/dev/null)
assert_contains "$out" "ltb_cmd" "extend doc shows registration API"
assert_contains "$out" "stdout" "extend doc states stdout convention"
