#!/usr/bin/env bash
# AI 接口守卫：ai 子命令可用，且 llms.txt / ai commands 与注册表不漂移。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"

# CASE: help 列出 ai 命令
out=$("$ENTRY" --help 2>/dev/null)
assert_contains "$out" "ai" "help lists ai command"

# CASE: ai guide 退出 0，含输出契约与退出码
assert_exit_code 0 "$ENTRY" ai guide
out=$("$ENTRY" ai guide 2>/dev/null)
assert_contains "$out" "EXIT CODES" "guide has exit codes"
assert_contains "$out" "OUTPUT CONTRACT" "guide has output contract"
assert_contains "$out" "stdout = data only" "guide states stdout contract"

# CASE: ai commands 是 TSV：表头 + 每条注册命令一行
out=$("$ENTRY" ai commands 2>/dev/null)
assert_contains "$out" $'# name\tgroup\trisk\trequires\tusage\tdesc' "commands has TSV header"
# 与 --help 对照：每个 help 里出现的命令都必须在 TSV 里
help_cmds=$("$ENTRY" --help 2>/dev/null | awk '/^Commands:/{f=1;next} /^$/{f=0} f{print $1}')
missing=0
for c in $help_cmds; do
  case "$out" in
    *"$c"*) ;;
    *)
      missing=1
      _fail "ai commands missing: $c"
      ;;
  esac
done
assert_eq "0" "$missing" "all help commands present in ai commands"

# CASE: ai recipes 是 TTSV 且含关键配方
out=$("$ENTRY" ai recipes 2>/dev/null)
assert_contains "$out" $'# task\tcommand\tnote' "recipes has TSV header"
assert_contains "$out" "health all --json" "recipes has health recipe"
assert_contains "$out" "audit --json" "recipes has audit recipe"

# CASE: ai 未知动作 → 2
assert_exit_code 2 "$ENTRY" ai no-such-action

# CASE: llms.txt 存在且覆盖全部命令名
assert_true test -f "$TEST_ROOT/docs/llms.txt"
llms=$(cat "$TEST_ROOT/docs/llms.txt")
for c in $help_cmds; do
  case "$llms" in
    *"\`$c\`"* | *"$c"*) ;;
    *)
      _fail "llms.txt missing command: $c"
      ;;
  esac
done
assert_contains "$llms" "退出码" "llms.txt has exit codes (zh)"
assert_contains "$llms" "ai commands" "llms.txt points at machine interface"

# CASE: audit --json 输出单行 JSON，stdout 无日志前缀
out=$("$ENTRY" audit --json 2>/dev/null)
assert_contains "$out" '"ok"' "audit json has ok"
assert_contains "$out" '"fail"' "audit json has fail"
assert_not_contains "$out" "[INFO]" "audit json stdout clean"
assert_not_contains "$out" "[ OK ]" "audit json stdout has no report lines"

# CASE: sysinfo --json 是单行 JSON 对象
out=$("$ENTRY" sysinfo --json 2>/dev/null)
assert_contains "$out" '"host"' "sysinfo json has host"
assert_contains "$out" '"cores"' "sysinfo json has cores"
assert_contains "$out" '"svc_manager"' "sysinfo json has svc_manager"
assert_not_contains "$out" "[INFO]" "sysinfo json stdout clean"
# 单行：不含换行
case "$out" in
  *$'\n'*) _fail "sysinfo json must be one line" ;;
esac

# CASE: sysinfo --json 拒绝非 summary 范围
assert_exit_code 2 "$ENTRY" sysinfo cpu --json
