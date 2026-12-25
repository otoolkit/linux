#!/usr/bin/env bash
# update 自升级：git 检出拒绝 / 离线 --from 升级流 / 校验拦截 / config 保留。
# 全程离线（--from 本地包），不依赖 GitHub。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"

# ---- 造一个 9.9.9 的 release 包 ----
T=$(mktemp -d "${TEST_TMP_ROOT}/upd.XXXXXX")
PKG="$T/linuxtoolbox-9.9.9"
mkdir -p "$PKG"
for d in bin lib commands ext vendor tests docs; do
  cp -R "$TEST_ROOT/$d" "$PKG/"
done
for f in Makefile README.md AGENTS.md VERSION config.example .shellcheckrc install.sh; do
  [ -f "$TEST_ROOT/$f" ] && cp "$TEST_ROOT/$f" "$PKG/"
done
printf '9.9.9\n' >"$PKG/VERSION"
chmod +x "$PKG/bin/linuxtoolbox"
COPYFILE_DISABLE=1 tar -czf "$T/linuxtoolbox-9.9.9.tar.gz" -C "$T" "linuxtoolbox-9.9.9" 2>/dev/null
shasum -a 256 "$T/linuxtoolbox-9.9.9.tar.gz" 2>/dev/null | awk '{print $1"  linuxtoolbox-9.9.9.tar.gz"}' >"$T/SHA256SUMS" \
  || sha256sum "$T/linuxtoolbox-9.9.9.tar.gz" | awk '{print $1"  linuxtoolbox-9.9.9.tar.gz"}' >"$T/SHA256SUMS"

# ---- 造一个旧版本安装（0.0.1，带用户 config） ----
TARGET="$T/prefix"
mkdir -p "$TARGET/bin"
cp -R "$TEST_ROOT/lib" "$TEST_ROOT/vendor" "$TARGET/"
cp "$TEST_ROOT/bin/linuxtoolbox" "$TARGET/bin/"
printf '0.0.1\n' >"$TARGET/VERSION"
printf 'KEEP=this-marker\n' >"$TARGET/config"

# CASE: git 检出的目标目录拒绝被 update 覆盖（exit 3）
GITCHECK="$T/gitcheck"
mkdir -p "$GITCHECK/.git"
rc=0
"$ENTRY" update check --prefix "$GITCHECK" >/dev/null 2>&1 || rc=$?
assert_eq "3" "$rc" "refuses to update a git checkout"

# CASE: --from 离线升级：版本替换、二进制可用、config 保留
rc=0
out=$("$ENTRY" update run --from "$T/linuxtoolbox-9.9.9.tar.gz" --prefix "$TARGET" 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "offline update succeeds"
assert_contains "$out" "9.9.9" "update prints new version"
assert_eq "9.9.9" "$(tr -d '[:space:]' <"$TARGET/VERSION")" "VERSION replaced"
assert_contains "$(cat "$TARGET/config")" "KEEP=this-marker" "user config preserved"
assert_true test -x "$TARGET/bin/linuxtoolbox"
out=$("$TARGET/bin/linuxtoolbox" --version 2>/dev/null)
assert_contains "$out" "9.9.9" "updated binary runs and reports new version"

# CASE: tar 包被篡改 → SHA256SUMS 拦下（exit 5）
printf 'tamper' >>"$T/linuxtoolbox-9.9.9.tar.gz"
rc=0
"$ENTRY" update run --from "$T/linuxtoolbox-9.9.9.tar.gz" --prefix "$TARGET" >/dev/null 2>&1 || rc=$?
assert_eq "5" "$rc" "tampered package rejected (verify fail)"
# 没被换坏：版本还是 9.9.9
assert_eq "9.9.9" "$(tr -d '[:space:]' <"$TARGET/VERSION")" "target untouched on verify fail"

# CASE: 未知动作 → 2 + 建议
rc=0
err=$("$ENTRY" update nonsense 2>&1 >/dev/null) || rc=$?
assert_eq "2" "$rc" "unknown action exits 2"
assert_contains "$err" "check" "suggests nearest action"
