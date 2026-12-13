#!/usr/bin/env bash
# backup/restore 往返：打包 → 校验 → 恢复 → 内容一致；sha256 篡改必须拦住。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"
WORK="$TEST_TMP_ROOT/backup-work"
mkdir -p "$WORK/src"
printf 'hello-linuxtoolbox\n' >"$WORK/src/a.txt"
printf 'second\n' >"$WORK/src/b.txt"

# CASE: backup 产出 backup.tar.gz 与 MANIFEST（含 sha256）
out=$("$ENTRY" backup "$WORK/src" -o "$WORK/backups" --tag test 2>/dev/null)
assert_exit_code 0 "$ENTRY" backup "$WORK/src" -o "$WORK/backups" --tag test
assert_true test -d "$out"
assert_true test -f "$out/backup.tar.gz"
assert_true test -f "$out/MANIFEST"
manifest=$(cat "$out/MANIFEST")
assert_contains "$manifest" "sha256=" "manifest records sha256"
assert_contains "$manifest" "source=" "manifest records source"

# CASE: 包内是相对路径（绝对路径恢复时会被剥前导 /，深层错位）
members=$(tar -tzf "$out/backup.tar.gz")
assert_contains "$members" "src/a.txt" "member is relative path"
case "$members" in
  /*) _fail "tarball members must not be absolute: $members" ;;
esac

# CASE: restore 校验通过并恢复内容
mkdir -p "$WORK/restore"
assert_exit_code 0 "$ENTRY" restore "$out" -C "$WORK/restore"
assert_eq "hello-linuxtoolbox" "$(cat "$WORK/restore/src/a.txt" 2>/dev/null)" "restored content matches"
assert_eq "second" "$(cat "$WORK/restore/src/b.txt" 2>/dev/null)" "second file restored"

# CASE: 目标已有文件且无 --force → SK_PRECOND(3)
assert_exit_code 3 "$ENTRY" restore "$out" -C "$WORK/restore"

# CASE: --force 覆盖恢复
assert_exit_code 0 "$ENTRY" restore "$out" -C "$WORK/restore" --force

# CASE: 篡改 tarball 后 sha256 校验失败 → 5
printf 'tamper' >>"$out/backup.tar.gz"
assert_exit_code 5 "$ENTRY" restore "$out" -C "$WORK/restore" --force

# CASE: collect 现场打包（GNU tar 归档自噬回归 —— tar 必须在目录外打好再移入）
rc=0
out=$("$ENTRY" collect -o "$WORK/collect" 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "collect succeeds"
assert_true test -f "$out/collect.tar.gz"
assert_true test -f "$out/MANIFEST"
# 包内含数据文件与 MANIFEST，且不含 collect.tar.gz 自身
members=$(tar -tzf "$out/collect.tar.gz")
assert_contains "$members" "00-system.txt" "archive has system info"
assert_contains "$members" "MANIFEST" "archive has MANIFEST"
case "$members" in
  *collect.tar.gz*) _fail "archive must not contain itself" ;;
esac

# CASE: backup 拒绝不存在的源路径
assert_exit_code 3 "$ENTRY" backup /definitely/not/here -o "$WORK/backups"

# CASE: backup 无参数 → SK_USAGE(2)
assert_exit_code 2 "$ENTRY" backup
