#!/usr/bin/env bash
# shellkit 深度集成：编辑距离建议、validate_* 校验、彩色输出、net wait、并发锁。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"

# CASE: 未知动作给出编辑距离建议（str_suggest），退出码仍是 2
rc=0
err=$("$ENTRY" time statuz 2>&1 >/dev/null) || rc=$?
assert_eq "2" "$rc" "unknown action exits 2"
assert_contains "$err" "你是想输入 status 吗？" "suggests nearest action"
assert_contains "$err" "status sync" "lists available actions"

# CASE: health scope 拼错也给建议
err=$("$ENTRY" health al 2>&1 >/dev/null) || true
assert_contains "$err" "你是想输入 all 吗？" "health scope suggestion"

# CASE: validate_port 拒绝非数字端口，原因来自 shellkit SK_VALIDATE_ERR
rc=0
err=$("$ENTRY" net port 127.0.0.1 notaport 2>&1 >/dev/null) || rc=$?
assert_eq "2" "$rc" "bad port exits 2"
assert_contains "$err" "输入无效" "lin_validated reports"
assert_contains "$err" "port must be a number" "shellkit validate reason surfaced"

# CASE: 彩色输出 —— SHELLKIT_COLOR=always 时检查行带 ANSI；默认非 TTY 不带
esc=$'\033'
out=$(SHELLKIT_COLOR=always "$ENTRY" health user 2>/dev/null)
assert_contains "$out" "${esc}[1;32m[ OK ]" "always: green OK with ANSI"
out=$("$ENTRY" health user 2>/dev/null)
assert_not_contains "$out" "$esc" "auto/non-tty: plain text"

# CASE: --no-color 全局开关压过 always（cli 在命令前处理）
out=$(SHELLKIT_COLOR=always "$ENTRY" --no-color health user 2>/dev/null)
assert_not_contains "$out" "$esc" "--no-color disables ANSI"

# CASE: net wait 超时 → exit 4（SK_NET）
rc=0
"$ENTRY" net wait 127.0.0.1 1 --timeout 2 >/dev/null 2>&1 || rc=$?
assert_eq "4" "$rc" "net wait timeout exits 4"

# CASE: net wait 端口通 → exit 0（python3 起临时监听器；没有 python3 就跳过）
if command -v python3 >/dev/null 2>&1; then
  _portfile="$TEST_TMP_ROOT/lport"
  python3 -c "
import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', 0))
open('$_portfile', 'w').write(str(s.getsockname()[1]))
s.listen(1); time.sleep(10)
" >/dev/null 2>&1 &
  _lpid=$!
  _i=0
  while [ ! -s "$_portfile" ] && [ "$_i" -lt 30 ]; do sleep 0.1; _i=$((_i + 1)); done
  _port=$(cat "$_portfile" 2>/dev/null || printf '')
  if [ -n "$_port" ]; then
    rc=0
    out=$("$ENTRY" net wait 127.0.0.1 "$_port" --timeout 4 2>/dev/null) || rc=$?
    assert_eq "0" "$rc" "net wait ready exits 0"
    assert_contains "$out" "READY" "net wait prints READY"
  fi
  kill "$_lpid" 2>/dev/null || true
  wait "$_lpid" 2>/dev/null || true
else
  printf '%s\n' "skip: python3 not available for listener test" >&2
fi

# CASE: 危险操作二次确认 —— 非交互（stdin 非 TTY）直接放行到业务前置检查
# 用不含 sysctl 的最小 PATH：非 root 卡在 root 检查（3），root 卡在缺 sysctl（3）。
# 两种身份都到 3，且 root 下也不会真的去改 /proc/sys（避免测试污染宿主机）。
rc=0
PATH="/usr/bin:/bin" "$ENTRY" sysctl set vm.swappiness 60 >/dev/null 2>&1 || rc=$?
assert_eq "3" "$rc" "non-tty: danger confirm passes through to precondition"

# service stop 同理：不存在的 unit 应落到前置不满足(3)（macOS 无 systemd → 3）
rc=0
"$ENTRY" service stop definitely-not-a-unit >/dev/null 2>&1 || rc=$?
assert_eq "3" "$rc" "service stop nonexistent unit returns 3"

# CASE: 并发锁 —— 锁被持有时 backup 拒绝（exit 3），释放后成功
T=$(mktemp -d "${TEST_TMP_ROOT}/lock.XXXXXX")
LOCKDIR="${TMPDIR:-/tmp}/shellkit-ltb-backup.lock"
mkdir -p "$LOCKDIR"
echo $$ >"$LOCKDIR/pid"
rc=0
"$ENTRY" backup /etc/hosts -o "$T/bk" >/dev/null 2>&1 || rc=$?
assert_eq "3" "$rc" "backup refuses while lock held"
rm -rf "$LOCKDIR"
assert_exit_code 0 "$ENTRY" backup /etc/hosts -o "$T/bk"
# 成功后锁已自动释放（trap）
assert_false test -d "$LOCKDIR"
rm -rf "$T"
