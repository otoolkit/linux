#!/usr/bin/env bash
#
# ai 子命令 —— 给 AI agent 的机器接口。
# 动作：guide（默认，人机都能读的使用指南）| commands（TSV 命令清单）| recipes（TSV 任务配方）
#
# 设计目标：agent 不用抓 --help 页面、不用猜退出码——三个动作覆盖
# 「有什么命令」「怎么组合用」「输出契约是什么」。

cmd_ai() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  __action=${SK_OPTS_LEFT[0]:-guide}
  case "$__action" in
    guide) ai_guide || return $? ;;
    commands) ai_commands || return $? ;;
    recipes) ai_recipes || return $? ;;
    *)
      lin_suggest_action "${__action}" guide commands recipes
      return "$SK_USAGE"
      ;;
  esac
  return 0
}

# ai_commands —— 结构化命令清单，TSV，一行一条
# 列：name  group  risk  requires  usage  desc
# agent 拿它做路由，比解析 --help 的对齐文本可靠。
ai_commands() {
  local __i=0
  printf '# name\tgroup\trisk\trequires\tusage\tdesc\n'
  while [ "$__i" -lt "${#LTB_REG_NAME[@]}" ]; do
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${LTB_REG_NAME[$__i]}" \
      "${LTB_REG_GROUP[$__i]}" \
      "${LTB_REG_RISK[$__i]}" \
      "${LTB_REG_REQUIRES[$__i]}" \
      "${LTB_REG_USAGE[$__i]}" \
      "${LTB_REG_DESC[$__i]}"
    __i=$((__i + 1))
  done
  return 0
}

# ai_recipes —— 任务 → 命令的映射，TSV
# 列：task  command  note
ai_recipes() {
  cat <<'EOF'
# task	command	note
一屏系统概况	linuxtoolbox sysinfo	只读；summary|cpu|mem|os
完整健康巡检	linuxtoolbox health all --json	退出码 1=有 FAIL 项；stdout 单行 JSON
单项巡检	linuxtoolbox health <scope>	scope: disk|inode|mem|load|swap|svc|time|user|reboot|cert|dns|conn|zombie|fd|raid|oom
安全基线扫描	linuxtoolbox audit --json	只读；退出码 1=有 FAIL
磁盘空间分析	linuxtoolbox disk df	只读；含 FULL 标记
inode 使用率	linuxtoolbox disk inode	小文件爆炸比容量先满
大目录排行	linuxtoolbox disk top /var 10	--depth 控制 du 深度
大文件查找	linuxtoolbox disk find /var *.log	默认只看 >10M
安全清理（演练）	linuxtoolbox clean tmp	默认 dry-run，输出 DRY-RUN 行
安全清理（执行）	linuxtoolbox clean tmp --yes	risk=high；不可逆
打包备份	linuxtoolbox backup /data -o /var/backups --tag daily	产物含 MANIFEST+sha256；stdout 是备份目录路径
校验并恢复	linuxtoolbox restore <dir> -C / --force	sha256 不匹配 exit 5；默认拒绝覆盖
现场诊断打包	linuxtoolbox collect -o /tmp	六件套 tar.gz，离线排障用
进程排行	linuxtoolbox proc top	--num N 控制条数
按名找进程	linuxtoolbox proc name <pattern>
服务状态	linuxtoolbox service status <name>	无 systemd 的平台 exit 3
服务日志	linuxtoolbox service log <name> -n 100
定时任务查看	linuxtoolbox cron list	crontab + cron.d + systemd timers
网络接口与监听	linuxtoolbox net ip / net listen
TCP 端口探测	linuxtoolbox net port <host> <port>	不通 exit 3
等端口就绪	linuxtoolbox net wait <host> <port> --timeout 60	部署脚本等依赖；超时 exit 4
日志尾部	linuxtoolbox logs file <path> -n 200
日志内搜索	linuxtoolbox logs grep <path> <pattern>
NTP 状态	linuxtoolbox time status
触发校时	linuxtoolbox time sync	需 root；risk=medium
防火墙状态	linuxtoolbox firewall status	nft/iptables/ufw/firewalld 自动探测
账户过期检查	linuxtoolbox expiry list	依赖 chage
软件包概览	linuxtoolbox pkg list	apt/dnf/yum/apk/pacman/brew 自动探测
内核参数速览	linuxtoolbox sysctl show
命令速查	linuxtoolbox cheat show <topic>	topic: file|text|net|proc|disk|svc|perm|find|archive
环境自检	linuxtoolbox doctor	哪些能力可用、哪些因缺工具跳过
结构化命令清单	linuxtoolbox ai commands	本文件格式：TSV
任务配方	linuxtoolbox ai recipes	本文件
使用指南	linuxtoolbox ai guide	输出契约与退出码
EOF
  return 0
}

# ai_guide —— 输出契约 + 退出码 + 配方摘要（stdout 是数据）
ai_guide() {
  printf 'linuxtoolbox AI guide (api v%s)\n' "$LTB_API_VERSION"
  cat <<'EOF'

## WHAT
Offline Linux ops toolbox. 35 subcommands: health inspection, disk/inode,
process/service, network, logs, backup/restore, NTP, firewall, security audit,
collect, cheat sheet. Interactive menu + REPL when run with no args.

## INVOKE
  linuxtoolbox <command> [args]        # direct execution (scriptable, cron-safe)
  linuxtoolbox                         # interactive menu; "c" enters REPL
  linuxtoolbox ai commands             # TSV command list (name/group/risk/requires/usage/desc)
  linuxtoolbox ai recipes              # TSV task->command mapping
  linuxtoolbox ai guide                # this file
  linuxtoolbox --completion bash       # completion script (includes extensions)

## OUTPUT CONTRACT
- stdout = data only. Logs/progress go to stderr with prefixes [INFO]/[OK]/[WARN]/[ERROR].
- Check-style commands (health, audit) print report lines on stdout:
    [ OK ] ...  [WARN] ...  [FAIL] ...  [SKIP] ...
  followed by a summary line: ----- <title> 汇总: ok=N warn=N fail=N skip=N -----
- With --json: stdout is exactly ONE line of JSON; details move to stderr.
  Schema: {"title":str,"ok":int,"warn":int,"fail":int,"skip":int}
- Exit code is the interface (see below). Do not scrape stderr for success.

## EXIT CODES
  0  success (check commands: no FAIL; WARN allowed)
  1  general error (check commands: at least one FAIL)
  2  usage error (bad args / unknown scope / unknown command)
  3  precondition unmet (missing tool, dir not found, non-interactive needed, port closed)
  4  network failure
  5  verification failure (sha256 mismatch)

## SAFETY
- clean defaults to DRY-RUN (prints "DRY-RUN: ..." lines); requires --yes to act.
- restore refuses to overwrite without --force; tampered tarball exits 5 before extracting.
- Mutating commands take a lock (ltb-backup/restore/collect/clean): a second
  concurrent run exits 3 instead of racing.
- DANGEROUS OPS NEED DOUBLE CONFIRMATION on a TTY:
    1) y/N prompt (default no)
    2) type the exact action name to proceed (e.g. "service stop nginx")
  Covered: clean --yes, restore --force, service start/stop/restart,
  mount on/off, time sync, sysctl set.
  Non-TTY (pipes/cron/CI) passes through — explicit flags (--yes/--force)
  are the authorization there. Global -y (SHELLKIT_NONINTERACTIVE=1) skips
  prompts as a pre-authorization escape hatch.
- Interactive menu: risk=high defaults to reject, risk=medium defaults to no;
  after that the dangerous-action type-to-confirm still applies (2 prompts total).

## VALIDATION & SUGGESTIONS
- Ports go through shellkit validate_port (1-65535); bad input exits 2 with reason.
- Unknown actions/scopes are edit-distance suggested:
    [ERROR] 未知输入: statuz（可用: status sync）
    [INFO] 你是想输入 status 吗？

## COLOR
- Report lines [ OK ]/[WARN]/[FAIL]/[SKIP] are colored when stderr is a TTY.
- SHELLKIT_COLOR=always|never overrides; --no-color disables; colors never
  touch stdout data (safe for pipes); --json stdout stays plain.

## RECIPES (most useful for agents)
  machine checkup    linuxtoolbox health all --json
  security baseline  linuxtoolbox audit --json
  one-liner summary  linuxtoolbox sysinfo --json
  bundle forensics   linuxtoolbox collect -o /tmp
  backup a dir       linuxtoolbox backup <path> -o <outdir>
  probe a port       linuxtoolbox net port <host> <port>   # exit 0=open, 3=closed
  wait for a port    linuxtoolbox net wait <host> <port> --timeout 60  # 0=ready 4=timeout
find the command   linuxtoolbox ai commands | awk -F'\t' '$2 ~ /磁盘/'
  looped health      linuxtoolbox watch health --interval 60 --count 10 --json
self upgrade       linuxtoolbox update check        # run 更新；--from 离线包
  gather configs     linuxtoolbox gather all -o /tmp   # 主机/软件/NTP/网络/sysctl 导出包
  cross-host copy    linuxtoolbox transfer push ./f user@host:/tmp/f  # 双端 sha256 校验
  apply gathered     linuxtoolbox apply <bundle> --item ntp --yes  # 默认 dry-run

## BUILT ON SHELLKIT
Core primitives delegate to shellkit (os_sha256, os_is_root, os_release_field,
os_distro_id, str_trim, str_lower, net_download, archive_extract, ver_cmp,
lock_acquire, validate_*, http_github_*). Upstream gaps #192-#196 were fixed and shipped in shellkit v1.14.0
(pkg manager coverage, cli_opt positional args, http exit codes SK_NET=4,
log-file date templates, release path compare).

## DISTRO SUPPORT
`linuxtoolbox distro --json` returns {pretty,id,id_like,family,variant,kernel,
pkg,svc,firewall,security,timesync}. Covers Ubuntu/CentOS/OpenCloudOS/AliOS/
UOS/Kylin (desktop+server); family via ID_LIKE with fallback table.
`linuxtoolbox distro quirks` prints per-distro notes. `health security`
identifies SELinux/AppArmor/KySec/lockdown.

## OPERATION LOG (background audit trail)
Every invocation leaves two background logs (default dir
~/.local/share/linuxtoolbox/logs; override with LTB_LOG_DIR or config key):

  ops-YYYYMMDD.jsonl     one JSON line per command:
    {"ts":..,"op":..,"args":..,"rc":..,"sec":..,"user":..,"uid":..,"tty":..,"pid":..,"pwd":..}
  toolbox-YYYYMMDD.log   step-by-step log (every log_info/warn/error of the operation)

Read them: `linuxtoolbox logs ops [-n N] [-d DAYS]` (raw JSONL to stdout).
Files older than LOG_KEEP_DAYS (default 30) are pruned automatically.
If the log dir is unusable, commands still work — logging degrades silently.

## EXTEND
Drop a .sh into $LTB_HOME/ext, $LTB_EXT_DIR, or ~/.linuxtoolbox/ext;
register with:  ltb_cmd NAME DESC "usage" --group G --requires t1,t2 --risk low|medium|high
Then it appears in help, completion, menu, and ai commands automatically.

## EMBED AS A LIBRARY
  linuxtoolbox embed to <target-project>
  . <target>/vendor/linuxtoolbox/lib/bootstrap.sh
  # gives lin_* (conf/check ledger/probes) + ltb_* (registry) + shellkit (log/fs/run/ask)
  # full API: linuxtoolbox api
  # shellkit is resolved by lib/find_shellkit.sh: $SHELLKIT_DIR →
  #   ../vendor/shellkit (assembly root) → ../shellkit → vendor/shellkit →
  #   user/system install. Multiple toolboxes may share ONE shellkit; load_shellkit
  #   sources it at most once per process so command registries survive.
EOF
  return 0
}

ltb_cmd ai "AI agent 接口（guide|commands|recipes）" "ai [guide|commands|recipes]" \
  --group "扩展与基础" --risk low
