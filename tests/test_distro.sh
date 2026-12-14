#!/usr/bin/env bash
# 发行版适配层：探测矩阵（OpenCloudOS/AliOS/Ubuntu/CentOS/UOS/麒麟…）、
# family 映射、桌面/服务器形态、distro 命令与 health security。
# 用 LTB_OS_RELEASE 注入假 os-release —— 不依赖真装过这些系统。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"
T=$(mktemp -d "${TEST_TMP_ROOT}/distro.XXXXXX")

fixture() {
  # fixture NAME CONTENT —— 造一份假 os-release，echo 路径
  printf '%s\n' "$2" >"$T/$1.release"
  printf '%s\n' "$T/$1.release"
}

# CASE: 发行版探测矩阵（id → family）
# Ubuntu（桌面与服务器同 ID，family 都是 debian）
f=$(fixture ubuntu 'PRETTY_NAME="Ubuntu 24.04.5 LTS"
ID=ubuntu
ID_LIKE=debian')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"id":"ubuntu"' "detects ubuntu"
assert_contains "$out" '"family":"debian"' "ubuntu family=debian"

# CentOS
f=$(fixture centos 'PRETTY_NAME="CentOS Linux 7"
ID=centos
ID_LIKE="rhel fedora"')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"family":"rhel"' "centos family=rhel"

# OpenCloudOS（腾讯，RHEL 兼容）
f=$(fixture ocos 'PRETTY_NAME="OpenCloudOS 8.8"
ID=opencloudos
ID_LIKE="rhel fedora"')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"id":"opencloudos"' "detects opencloudos"
assert_contains "$out" '"family":"rhel"' "opencloudos family=rhel"

# AliOS / Alibaba Cloud Linux
f=$(fixture alinux 'PRETTY_NAME="Alibaba Cloud Linux 3"
ID=alinux
ID_LIKE="rhel fedora centos"')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"family":"rhel"' "alinux family=rhel"
# Anolis（龙蜥）
f=$(fixture anolis 'PRETTY_NAME="Anolis OS 8.8"
ID=anolis
ID_LIKE="rhel fedora"')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"family":"rhel"' "anolis family=rhel"

# UOS 统信（Debian 系）
f=$(fixture uos 'PRETTY_NAME="UnionTech OS Desktop 20"
ID=uos
ID_LIKE=debian')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"id":"uos"' "detects uos"
assert_contains "$out" '"family":"debian"' "uos family=debian"

# 麒麟服务器（无 ID_LIKE 时按 rpm 系兜底）
f=$(fixture kylin 'PRETTY_NAME="Kylin V10 SP3"
ID=kylin')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"id":"kylin"' "detects kylin"
assert_contains "$out" '"family":"rhel"' "kylin (no ID_LIKE) family=rhel"
# 优麒麟桌面（ID_LIKE=ubuntu → debian）
f=$(fixture ukylin 'PRETTY_NAME="Ubuntu Kylin 22.04"
ID=ubuntukylin
ID_LIKE=ubuntu')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"family":"debian"' "ubuntukylin family=debian"

# Debian / 麒麟带 ID_LIKE=ubuntu（桌面）
f=$(fixture kdesk 'PRETTY_NAME="Kylin Desktop V10"
ID=kylin
ID_LIKE=ubuntu')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"family":"debian"' "kylin desktop (ID_LIKE=ubuntu) family=debian"

# CASE: 桌面 / 服务器形态（LTB_DISTRO_VARIANT 覆盖）
f=$(fixture ubuntu 'ID=ubuntu')
out=$(LTB_OS_RELEASE="$f" LTB_DISTRO_VARIANT=desktop "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"variant":"desktop"' "variant desktop"
out=$(LTB_OS_RELEASE="$f" LTB_DISTRO_VARIANT=server "$ENTRY" distro --json 2>/dev/null)
assert_contains "$out" '"variant":"server"' "variant server"

# CASE: distro show 人读输出与 quirks
f=$(fixture uos 'PRETTY_NAME="UnionTech OS Server 20"
ID=uos')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro show 2>/dev/null)
assert_contains "$out" "Family" "show has Family"
assert_contains "$out" "Security" "show has Security"
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro quirks 2>/dev/null)
assert_contains "$out" "统信" "quirks covers UOS"
f=$(fixture kylin 'ID=kylin')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro quirks 2>/dev/null)
assert_contains "$out" "麒麟" "quirks covers Kylin"
f=$(fixture ocos 'ID=opencloudos')
out=$(LTB_OS_RELEASE="$f" "$ENTRY" distro quirks 2>/dev/null)
assert_contains "$out" "OpenCloudOS" "quirks covers OpenCloudOS"

# CASE: 未知动作 → 2
rc=0
"$ENTRY" distro nonsense >/dev/null 2>&1 || rc=$?
assert_eq "2" "$rc" "bad distro action exits 2"

# CASE: health security 可跑（本机没有安全模块则 SKIP，有则 OK/WARN）
rc=0
"$ENTRY" health security >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 1) ;;
  *) _fail "health security returned $rc (want 0 or 1)" ;;
esac

# CASE: sysinfo 输出含发行版识别行
out=$("$ENTRY" sysinfo 2>/dev/null)
assert_contains "$out" "Distro" "sysinfo shows distro id/family/variant"

# CASE: 空 os-release 不炸（回退链活着）
: >"$T/empty.release"
rc=0
out=$(LTB_OS_RELEASE="$T/empty.release" "$ENTRY" distro --json 2>/dev/null) || rc=$?
assert_eq "0" "$rc" "empty os-release tolerated"
assert_contains "$out" '"family"' "json still produced"
