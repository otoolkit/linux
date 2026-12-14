#!/usr/bin/env bash
# gather 采集导出 + apply 导入应用：产物结构 / MANIFEST 校验 / dry-run /
# --root 沙箱应用 / 篡改拦截 / transfer 参数与 dry-run。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"
T=$(mktemp -d "${TEST_TMP_ROOT}/gather.XXXXXX")

# CASE: gather all 产出完整结构 + MANIFEST + bundle.tar.gz
rc=0
out=$("$ENTRY" gather all -o "$T" 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "gather succeeds"
G=$(printf '%s' "$out" | tail -1)
assert_true test -d "$G"
for f in host.json host.txt pkgs.txt MANIFEST bundle.tar.gz; do
  assert_true test -f "$G/$f"
done
for d in ntp net sysctl; do
  assert_true test -d "$G/$d"
done
manifest=$(cat "$G/MANIFEST")
assert_contains "$manifest" "time=" "manifest has metadata"
assert_contains "$manifest" "sha256" "manifest has checksum section" || true
# 哈希段格式：至少一行 "hex path"
hash_lines=$(grep -cE '^[0-9a-f]{64} ' "$G/MANIFEST" || true)
assert_ne "0" "$hash_lines" "manifest lists file checksums"

# bundle 包含 MANIFEST 且不含自身
members=$(tar -tzf "$G/bundle.tar.gz")
assert_contains "$members" "MANIFEST" "bundle has MANIFEST"
case "$members" in
  *bundle.tar.gz*) _fail "bundle must not contain itself" ;;
esac

# CASE: gather 范围校验（拼错给建议）
rc=0
err=$("$ENTRY" gather hostx 2>&1 >/dev/null) || rc=$?
assert_eq "2" "$rc" "bad gather scope exits 2"
assert_contains "$err" "你是想输入" "gather suggests scope"

# CASE: apply 默认 dry-run：只打印计划，沙箱目录原样
ROOT="$T/root"
mkdir -p "$ROOT"
rc=0
out=$("$ENTRY" apply "$G" --root "$ROOT" 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "apply dry-run succeeds"
assert_contains "$out" "DRY-RUN" "apply defaults to dry-run"
assert_false test -f "$ROOT/etc/hosts" "dry-run writes nothing"

# CASE: apply --yes 写入沙箱（--root），内容与采集一致
rc=0
"$ENTRY" apply "$G" --root "$ROOT" --yes >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "apply --yes succeeds"
assert_true test -f "$ROOT/etc/hosts"
assert_true test -f "$ROOT/etc/sysctl.d/99-linuxtoolbox-gather.conf"
if [ -f "$G/net/hosts" ]; then
  assert_eq "$(cat "$G/net/hosts")" "$(cat "$ROOT/etc/hosts")" "applied hosts matches gathered"
fi

# CASE: 重复 apply 幂等（覆盖写入，内容不变，退出码 0）
"$ENTRY" apply "$G" --root "$ROOT" --yes >/dev/null 2>&1
assert_true test -f "$ROOT/etc/hosts"
if [ -f "$G/net/hosts" ]; then
  assert_eq "$(cat "$G/net/hosts")" "$(cat "$ROOT/etc/hosts")" "re-apply keeps content consistent"
fi

# CASE: MANIFEST 篡改 → 拦住（exit 5）
printf 'deadbeef  host.json\n' >>"$G/MANIFEST"
rc=0
"$ENTRY" apply "$G" --root "$T/root2" --yes >/dev/null 2>&1 || rc=$?
assert_eq "5" "$rc" "tampered manifest rejected"
assert_false test -d "$T/root2/etc" "nothing applied on verify fail"

# CASE: apply 非采集包 → 3 或 5
rc=0
mkdir -p "$T/notabundle"
"$ENTRY" apply "$T/notabundle" >/dev/null 2>&1 || rc=$?
assert_eq "5" "$rc" "bundle without MANIFEST rejected"

# CASE: transfer 参数校验与 dry-run（不真连网络）
rc=0
"$ENTRY" transfer push >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "transfer push without args exits 2"
rc=0
err=$("$ENTRY" transfer pull not-a-spec ./x 2>&1 >/dev/null) || rc=$?
assert_eq "2" "$rc" "transfer rejects bad spec"
out=$("$ENTRY" transfer push "$G/MANIFEST" user@host:/tmp/manifest --dry-run 2>/dev/null) || true
assert_contains "$out" "DRY-RUN: scp" "transfer dry-run prints plan"
