#!/usr/bin/env bash
# 命令功能：只读命令跑得通，机器可读输出合法，dry-run 不落盘。
set -u
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_helper.sh"

ENTRY="$TEST_ROOT/bin/linuxtoolbox"

# CASE: sysinfo summary 输出含主机与内核字段
out=$("$ENTRY" sysinfo 2>/dev/null)
assert_exit_code 0 "$ENTRY" sysinfo
assert_contains "$out" "Host" "sysinfo has Host field"
assert_contains "$out" "Kernel" "sysinfo has Kernel field"

# CASE: sysinfo 拒绝未知范围
assert_exit_code 2 "$ENTRY" sysinfo nonsense-scope

# CASE: health 返回 0 或 1（1=有 FAIL 项，是合法巡检结果），不返回其它码
rc=0
"$ENTRY" health >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 1) ;;
  *) _fail "health returned $rc (want 0 or 1)" ;;
esac

# CASE: health --json 的 stdout 是单行合法 JSON
out=$("$ENTRY" health --json 2>/dev/null)
assert_contains "$out" '"ok"' "health json has ok field"
assert_contains "$out" '"fail"' "health json has fail field"
# JSON 行不含日志前缀
assert_not_contains "$out" "[INFO]" "json stdout must not have logs"

# CASE: disk df 输出挂载表头
out=$("$ENTRY" disk df 2>/dev/null)
assert_exit_code 0 "$ENTRY" disk df
assert_contains "$out" "MOUNTPOINT" "disk df has header"
assert_contains "$out" "USE%" "disk df has use% column"

# CASE: disk top 拒绝不存在的目录
assert_exit_code 3 "$ENTRY" disk top /definitely/not/here 5

# CASE: proc top 输出 PID 表头
out=$("$ENTRY" proc top 2>/dev/null)
assert_exit_code 0 "$ENTRY" proc top
assert_contains "$out" "PID" "proc top has PID header"

# CASE: net ip 输出接口地址
out=$("$ENTRY" net ip 2>/dev/null)
assert_exit_code 0 "$ENTRY" net ip
assert_contains "$out" "127.0.0.1" "net ip shows loopback"

# CASE: net port 参数校验（端口非数字 → 2）
assert_exit_code 2 "$ENTRY" net port localhost not-a-port

# CASE: cheat list 列出主题；show 拒绝未知主题
out=$("$ENTRY" cheat list 2>/dev/null)
assert_contains "$out" "file" "cheat list has file topic"
assert_exit_code 2 "$ENTRY" cheat show no-such-topic

# CASE: user list 跑得通
assert_exit_code 0 "$ENTRY" user list

# CASE: clean 默认 dry-run：不带 --yes 绝不执行删除
out=$("$ENTRY" clean tmp 2>/dev/null)
assert_contains "$out" "DRY-RUN" "clean defaults to dry-run"
assert_not_contains "$out" "[ OK ] /tmp 清理完成" "dry-run must not claim completion"

# CASE: service 在无 systemd 的平台返回 SK_PRECOND(3)（本测试在 macOS/容器都跑）
rc=0
"$ENTRY" service list >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 3) ;;
  *) _fail "service list returned $rc (want 0 or 3)" ;;
esac

# CASE: service failed 动作与 --failed 选项均被接受（无 systemd 也应是 0 或 3）
rc=0
"$ENTRY" service failed >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 3) ;;
  *) _fail "service failed returned $rc (want 0 or 3)" ;;
esac
rc=0
"$ENTRY" service list --failed >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 3) ;;
  *) _fail "service list --failed returned $rc (want 0 or 3)" ;;
esac

# ---- 常规运维命令（time/mount/cron/firewall/expiry/pkg/sysctl/smart）----

# CASE: time status 输出日期与时区
out=$("$ENTRY" time status 2>/dev/null)
assert_exit_code 0 "$ENTRY" time status
assert_contains "$out" "Date" "time status has Date"
assert_contains "$out" "Timezone" "time status has Timezone"

# CASE: time 未知动作 → 2
assert_exit_code 2 "$ENTRY" time nonsense

# CASE: mount list 输出挂载表
out=$("$ENTRY" mount list 2>/dev/null)
assert_exit_code 0 "$ENTRY" mount list
assert_contains "$out" "MOUNTPOINT" "mount list has header"

# CASE: disk inode 输出 inode 表（并且 awk 解析无语法错误）
out=$("$ENTRY" disk inode 2>/dev/null)
err=$("$ENTRY" disk inode 2>&1 >/dev/null)
assert_exit_code 0 "$ENTRY" disk inode
assert_contains "$out" "IUSED" "disk inode has IUSED column"
assert_contains "$out" "/" "disk inode lists filesystems"
assert_not_contains "$err" "syntax error" "disk inode awk parses cleanly"

# CASE: cron list 跑得通（无 cron 的平台也应优雅输出）
out=$("$ENTRY" cron list 2>/dev/null)
assert_exit_code 0 "$ENTRY" cron list
assert_contains "$out" "crontab" "cron list mentions crontab"

# CASE: firewall status 跑得通（没防火墙也是合法结果）
out=$("$ENTRY" firewall status 2>/dev/null)
assert_exit_code 0 "$ENTRY" firewall status
assert_contains "$out" "Backend" "firewall status has Backend"

# CASE: expiry list 跑得通
assert_exit_code 0 "$ENTRY" expiry list

# CASE: pkg list 输出包管理器
out=$("$ENTRY" pkg list 2>/dev/null)
assert_exit_code 0 "$ENTRY" pkg list
assert_contains "$out" "Backend" "pkg list has Backend"

# CASE: sysctl show 输出参数表
out=$("$ENTRY" sysctl show 2>/dev/null)
assert_exit_code 0 "$ENTRY" sysctl show
assert_contains "$out" "KEY" "sysctl show has KEY column"

# CASE: smart 无 smartctl → 3，有则 0
rc=0
"$ENTRY" smart list >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 3) ;;
  *) _fail "smart list returned $rc (want 0 or 3)" ;;
esac

# ---- 扩展巡检项（health 新 scope + audit）----

# CASE: health 新增 scope 各自可跑（0 或 1，1=有 FAIL 是合法结果）
for scope in inode reboot cert dns conn zombie fd raid oom; do
  rc=0
  "$ENTRY" health "$scope" >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0 | 1) ;;
    *) _fail "health $scope returned $rc (want 0 or 1)" ;;
  esac
done

# CASE: health 未知 scope → 2
assert_exit_code 2 "$ENTRY" health no-such-scope

# CASE: health all 的 JSON 汇总包含新检查后的计数
out=$("$ENTRY" health all --json 2>/dev/null)
assert_contains "$out" '"skip"' "health json has skip field"

# CASE: audit 全量扫描可跑（0 或 1）
rc=0
"$ENTRY" audit >/dev/null 2>&1 || rc=$?
case "$rc" in
  0 | 1) ;;
  *) _fail "audit returned $rc (want 0 or 1)" ;;
esac

# CASE: audit 输出含状态行
out=$("$ENTRY" audit 2>/dev/null)
assert_contains "$out" "OK" "audit has OK lines"

# CASE: audit 未知 scope → 2
assert_exit_code 2 "$ENTRY" audit no-such-scope

# CASE: audit 与 health 的 stdout 不混日志前缀以外的进度行
assert_not_contains "$out" "[INFO]" "audit stdout has no INFO logs"
