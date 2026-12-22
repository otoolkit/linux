# linuxToolbox

[![OToolkit 官网](https://img.shields.io/badge/🌐-OToolkit%20官网-0d7a5f)](https://otoolkit.github.io/)

[![Pages](https://img.shields.io/badge/🌐-使用网站-otoolkit.github.io/linux-3fb950)](https://otoolkit.github.io/linux/)
[![Bash](https://img.shields.io/badge/bash-3.2%2B-4EAA25)](https://github.com/yi-nology/shellkit)
[![shellkit](https://img.shields.io/badge/built%20on-shellkit-8A8A8A)](https://github.com/yi-nology/shellkit)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

**OToolkit 家族**（同一套 ShellKit 架构的离线运维工具，覆盖操作系统 / 集群 / 虚拟机 / 镜像 / 数据库 / 中间件 / 可观测性）：

[统一官网](https://otoolkit.github.io/toolboxes/) · [K8sToolbox](https://otoolkit.github.io/k8s/) · [LinuxToolbox](https://otoolkit.github.io/linux/) · [vmToolbox](https://otoolkit.github.io/vm/) · [imgToolbox](https://otoolkit.github.io/img/) · [离线使用指南](https://otoolkit.github.io/usage/) · [AI 使用指南（可选）](https://otoolkit.github.io/ai-guide/) · [站点 llms.txt](https://otoolkit.github.io/llms.txt)

> 离线、无 AI 也能完整使用：直接运行 `linuxtoolbox` 进入交互菜单，`linuxtoolbox --help` / `doctor` / `cheat` 均随包提供。

离线可用、可交互、可扩展的 **Linux 系统运维工具箱** —— 也可以被别的工程**当基础库引用**。

一套 shell 覆盖**系统概况、健康巡检、磁盘分析与清理、进程与服务、网络诊断、日志排障、
备份恢复、NTP 校时、防火墙、安全基线、用户权限、现场信息打包、命令速查**，
面向没有外网的机房与堡垒机环境。
用 [shellkit](https://github.com/yi-nology/shellkit) 装配：日志走 stderr、失败有固定退出码、
写文件原子、Bash 3.2+ 兼容（macOS 自带 bash 直接跑）。

## 安装

```bash
# 在线一键（拉最新 Release，校验 SHA256 后装到 ~/.local，无需 root）
curl -fsSL https://raw.githubusercontent.com/otoolkit/linux/main/install.sh | bash

# 本地 / 离线（克隆或拷贝仓库后）
./install.sh

# 自定义位置 / 非交互
./install.sh --prefix /opt/linuxtoolbox --link-dir /usr/local/bin --yes

# 卸载
./install.sh --uninstall --yes
```

装完软链到 `~/.local/bin/linuxtoolbox`（不在 PATH 会提示怎么加）。
`config` 在升级时保留；清理只删下载临时目录，绝不碰源码树。

**操作留痕**：每次调用自动写后台审计（`ops-*.jsonl`，JSONL：命令/参数/退出码/耗时/用户）
与步骤日志（`toolbox-*.log`），`linuxtoolbox logs ops` 查询，30 天自动清理——
排查「这台机器昨天发生过什么」不用再猜。

**危险操作二次确认**：`clean --yes`、`restore --force`、服务启停、挂载、
`time sync`、`sysctl set` 在终端上先问 y/N、再要求逐字输入操作名；
脚本/cron（非 TTY）放行，`-y` 可整体跳过。

## 三种用法

```bash
linuxtoolbox                     # 无参数 → 交互式菜单（分组/向导/风险确认）
linuxtoolbox --interactive       # 同上
linuxtoolbox health all          # 直接执行（可脚本化、可接 cron）
linuxtoolbox --completion bash   # 生成补全脚本（含扩展命令）
```

交互菜单里的 `c) 命令行模式` 是一个真正的 REPL：逐条输入命令、`help` 列表、
`exit` 退出，单条命令失败不结束会话。

```bash
. vendor/linuxtoolbox/lib/bootstrap.sh   # 别的工程引用它 → 只拿能力，不带界面
lin_check_begin "巡检"
lin_check_ok "磁盘正常"
lin_check_end
```

## 架构

分层自下而上，每层只认下一层的接口：

```
shellkit               通用 Bash 能力（日志/配置/原子写/重试/锁/CLI 框架）
   ↑ 落点由 lib/find_shellkit.sh 查找（见下「共享一份 shellkit」）
lib/bootstrap.sh       ★ 基础层入口（别人引用的就是这层）
  ├─ lib/linux.sh        Linux 领域 API（配置、巡检记账、系统探测、路径约定）
  └─ lib/registry.sh     命令元数据（分组 / 依赖工具 / 风险等级 / 来源）
   ↑
lib/app.sh             应用装配：配置 + 内置命令 + ext/ 扩展发现
lib/interactive.sh     交互式前端（菜单 + REPL，元数据驱动）
   ↑
bin/linuxtoolbox       入口：直接执行 / 交互 / 补全
commands/*.sh          每个子命令一个文件，末尾 ltb_cmd 注册自己
ext/*.sh               扩展（与内置命令同权）
```

设计原则（与 k8stoolbox 同源）：

- **stdout 只给数据**，日志一律走 stderr —— 管道里拿到的永远是干净结果
- **元数据驱动的交互**：分组、依赖、风险全部来自注册表，加命令不用改菜单
- **默认安全**：`clean` 默认 dry-run，`restore` 默认拒绝覆盖，高危动作交互中默认拒绝
- **离线优先**：零外网依赖，测试用真实二进制跑，不 mock

## 共享一份 shellkit（多工程组装）

同族多个 toolbox 可以组装进同一个新工程，**只需要一份 shellkit**。
查找链（先命中先用，见 `lib/find_shellkit.sh`）：

1. `$SHELLKIT_DIR` —— 显式指定
2. `<项目>/../vendor/shellkit` —— 组装根共享副本
3. `<项目>/../shellkit` —— 开发时同级检出
4. `<项目>/vendor/shellkit` —— 工程自带副本（独立发布 / 离线）
5. `$PROJECT_HOME/vendor/shellkit` / `~/.local/share/shellkit` / `/usr/local/share/shellkit`

组装布局：

```
newproject/
  vendor/shellkit/      ← 全局只留这一份
  linuxtoolbox/         ← 可以剥掉自带的 vendor/
  k8stoolbox/
  vmtoolbox/
```

同一 bash 进程里 source 多个工程的 `bootstrap.sh` 是安全的：`load_shellkit`
有加载守卫，第二次不会再 source shellkit，也就不会冲掉先注册的子命令。

## 组合复用（借同族其它 toolbox）

`use_toolbox` 是借同族其它 toolbox 能力的标准入口（`lib/find_shellkit.sh` 里，
四个 toolbox 通用）：

```bash
. /path/to/linuxtoolbox/lib/bootstrap.sh     # 先装好 shellkit 与 lin_*
use_toolbox k8stoolbox "$PWD" || exit $?     # 借来 k8s_*
use_toolbox vmtoolbox "$PWD" || exit $?      # 借来 vm_*
lin_need_tools tar && k8s_kubectl get nodes  # 多套 API 同时可用
```

解析顺序：`../<NAME>` → `vendor/<NAME>` → `~/.local/share/<NAME>` → `/usr/local/share/<NAME>`。
只 source 目标的 `lib/bootstrap.sh`（基础层，不带它的命令与界面）；
shellkit 只用调用方已加载的那一份 —— 目标自带的 `vendor/shellkit` **不会被引用**。
同一 NAME 一个进程只加载一次（记在 `SK_TOOLBOX_LOADED`），出参 `TOOLBOX_ROOT`。
退出码：0 成功（含已借过）/ 2 借不到 / 3 找不到。

同级检出、上面的组装布局、`embed` 出的 `vendor/<toolbox>` 布局都在第一级
`../<NAME>` 命中；独立安装走 `~/.local/share/<NAME>`。

## 命令一览

| 分组 | 命令 | 说明 |
|---|---|---|
| 系统信息 | `sysinfo` | 主机/内核/CPU/内存/负载/网络一屏摘要 |
| 系统信息 | `time` | 时间同步（NTP）状态与校时（`status`/`sync`） |
| 健康与排障 | `health` | 16 项巡检：磁盘/inode/内存/负载/swap/服务/时间/用户/重启待定/证书/DNS/连通性/僵尸/fd/RAID/OOM，支持 `--json` |
| 磁盘与清理 | `disk` | 挂载点分析、**inode 用量**、大目录排行、大文件查找 |
| 磁盘与清理 | `clean` | tmp/日志/包缓存清理，**默认 dry-run** |
| 磁盘与清理 | `mount` | 挂载表查看、挂载/卸载（幂等、需 root） |
| 磁盘与清理 | `smart` | 磁盘 S.M.A.R.T. 健康（依赖 smartctl） |
| 进程与服务 | `proc` | CPU/内存排行、按名查找、单进程详情 |
| 进程与服务 | `service` | systemd 服务状态/日志/启停（无 systemd 明确报 3） |
| 进程与服务 | `cron` | 定时任务查看：crontab / cron.d / systemd timers |
| 网络 | `net` | 接口/路由/监听/端口探测/DNS/ping |
| 日志 | `logs` | 文件尾部/文件内搜索/journal |
| 备份与恢复 | `backup` | tar 打包 + MANIFEST + sha256（相对路径打包） |
| 备份与恢复 | `restore` | sha256 校验恢复，默认拒绝覆盖 |
| 安全与权限 | `user` | 登录会话/sudo 组/最近登录/身份 |
| 安全与权限 | `firewall` | 防火墙状态（nft/iptables/ufw/firewalld 自动探测） |
| 安全与权限 | `expiry` | 密码与账户过期检查（chage） |
| 安全与权限 | `audit` | 安全基线扫描：空密码/sudoers 权限/全局可写/SUID/sshd 策略 |
| 软件与内核 | `pkg` | 软件包概览与待升级列表（apt/dnf/yum/apk/pacman/brew） |
| 软件与内核 | `sysctl` | 关键内核参数速览与调整（set 仅运行时生效） |
| 收集与工具 | `collect` | 现场诊断信息打包（离线排障） |
| 收集与工具 | `cheat` | 离线命令速查（10 个主题） |
| 扩展与基础 | `doctor` | 工具链与工程自检 |
| 扩展与基础 | `extend` | 扩展管理（list/path/new/doc） |
| 扩展与基础 | `embed` | 嵌出基础库到别的工程 |
| 扩展与基础 | `api` / `version` | 公开 API / 版本 |
| 扩展与基础 | `ai` | AI agent 接口（guide / commands / recipes） |
| 扩展与基础 | `update` | 自升级（check 查版本 / run 就地更新，离线 `--from`） |
| 健康与排障 | `watch` | 巡检循环：health/audit 定时体检（`--count`/`--json`/`--fail-fast`） |
| 系统信息 | `distro` | 发行版识别与适配提示（show/quirks，`--json`） |
| 收集与工具 | `gather` | 采集主机信息/软件清单/NTP/网络/sysctl 配置，导出 bundle.tar.gz |
| 收集与工具 | `transfer` | 跨主机传输（scp + 双端 sha256 校验，push/pull/relay） |
| 收集与工具 | `apply` | 导入采集包并应用配置（默认 dry-run，`--yes` 才写） |

## 扩展：别人可以往你身上加命令

```bash
linuxtoolbox extend new mytool    # 生成骨架到 ~/.linuxtoolbox/ext/
linuxtoolbox extend list          # 确认已加载
```

扩展查找顺序：`$LTB_HOME/ext/` → `$LTB_EXT_DIR/` → `~/.linuxtoolbox/ext/`。
扩展与内置命令同权：进帮助、进补全、进交互菜单，同样能标 `--requires` 与 `--risk`。

## 给 AI 用

工具自带机器接口，agent 不用抓网页、不用猜退出码：

```bash
linuxtoolbox ai guide       # 输出契约 / 退出码 / 安全边界 / 配方（stdout 是数据）
linuxtoolbox ai commands    # TSV 命令清单：name group risk requires usage desc
linuxtoolbox ai recipes     # TSV 任务配方：task command note
linuxtoolbox health all --json   # 单行 JSON，明细走 stderr
linuxtoolbox audit --json        # 同上
linuxtoolbox sysinfo --json      # 一屏摘要对象
```

机器可读入口（网页同款内容）：<https://otoolkit.github.io/linux/llms.txt>

约定：stdout 只给数据，日志走 stderr；退出码即接口
（0 成功 / 1 巡检有 FAIL / 2 用法错 / 3 前置不满足 / 5 校验失败）。
`tests/test_ai_docs.sh` 守卫 llms.txt、`ai commands` 与注册表三者不漂移。

## 被别人引用：embed

```bash
linuxtoolbox embed to /path/to/other-project
# 对方工程里一行接入：
. vendor/linuxtoolbox/lib/bootstrap.sh
```

只拷基础层（`lib/` + `VERSION` + `API.md`），不拷 commands/tests/ext ——
应用层让对方自己长。shellkit 落共享槽 `vendor/shellkit/`（嵌 N 个 toolbox
只留一份，已有就跳过）；本工程没自带也能嵌出，对方靠 `lib/find_shellkit.sh`
的查找链用共享 shellkit。公开 API 见 `linuxtoolbox api`。

## 发行版支持

`linuxtoolbox distro` 识别发行版并给出适配提示（`distro quirks`），`--json` 供脚本消费。

| 发行版 | 家族 | 包管理 | 服务/防火墙 | 备注 |
|---|---|---|---|---|
| Ubuntu（桌面/服务器） | debian | apt/dpkg | systemd · ufw | 桌面版 snap 需单独清理 |
| Debian / 优麒麟桌面 | debian | apt/dpkg | systemd | — |
| CentOS / Rocky / Alma | rhel | dnf/yum | systemd · firewalld | CentOS 7 EOL 注意换源 |
| OpenCloudOS | rhel | dnf/yum | systemd · firewalld | 腾讯主导，RHEL 兼容 |
| AliOS / Alibaba Cloud Linux / Anolis | rhel | dnf/yum | systemd · firewalld | 阿里系，云镜像默认无桌面 |
| UOS 统信（桌面/服务器） | debian | apt/dpkg | systemd | 常见离线 apt 源；安全模块看 security 项 |
| Kylin 麒麟服务器 V10 | rhel | dnf/yum | systemd · firewalld | 常开 SELinux/KySec |
| Kylin 麒麟桌面 / 优麒麟 | debian/rhel 自动判定 | apt 或 dnf | systemd | 按 ID_LIKE 自动归族 |

- **桌面 / 服务器形态**自动判定（`distro` 的 Variant），桌面形态的注意事项进 `quirks`
- **安全模块巡检**：`health security` 识别 SELinux / AppArmor / KySec / 内核 lockdown
  （国产系统常开安全模块，脚本被拦时第一个看这里）
- 其他发行版按 `ID_LIKE` 自动归族；doctor 实测能力为准

## 开发

```bash
make test          # 全部测试（真实二进制，离线可跑）
make lint          # shellcheck
make completion    # 打印补全脚本
```

加一个子命令：新建 `commands/<cmd>.sh`，写 `cmd_<cmd>` 函数，文件末尾
`ltb_cmd <cmd> "描述" "<cmd> [选项]" --group "分组"`，然后 `make test`。
分发器、菜单、补全自动跟着注册表走，不用改。

## 兼容性

- Bash 3.2+（macOS 自带 3.2.57 直接跑）
- Linux（systemd 服务类命令）与 macOS（只读类命令全部可用）
- 退出码：0 成功 / 1 一般错误（巡检有 FAIL）/ 2 用法错 / 3 前置不满足 / 5 校验失败
