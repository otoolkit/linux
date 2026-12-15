# 这个工程：linuxToolbox

这是一个 shellkit 工程。库通常在 `vendor/shellkit/`，随工程走，不改全局环境；
也可由 `lib/find_shellkit.sh` 的查找链落到组装根共享副本 / 同级检出 / 用户·系统安装
（多工程组装成一个新工程时只留一份 shellkit）。

## 结构

    bin/linuxtoolbox         入口：定位自身 -> 加载库与应用 -> 交互或 cli_run
    lib/bootstrap.sh        基础层入口（给别人引用的就是这层）
    lib/find_shellkit.sh    shellkit 查找与加载（进程内只载一次）
    lib/linux.sh            Linux 领域 API（lin_*：配置/巡检记账/系统探测）
    lib/registry.sh         命令元数据（ltb_cmd：分组/依赖/风险）
    lib/app.sh              装配层：配置路径 + 加载 commands/*.sh + ext/ 发现
    lib/interactive.sh      交互前端（菜单 + REPL，元数据驱动）
    commands/*.sh           每个子命令一个文件，末尾 ltb_cmd 注册自己
    ext/*.sh                扩展（与内置同权）
    vendor/shellkit/        库副本（版本见 vendor/shellkit/VERSION；可剥离）
    tests/                  断言库 + 逐文件执行器
    config.example          配置模板

## 加一个子命令：改一处，分发器/菜单/补全都不用动

1. 新建 `commands/<cmd>.sh`，复制 `commands/cheat.sh` 改名，改函数名 `cmd_<cmd>`。
2. 文件末尾注册（必须在末尾，注册发生在 source 时）：

       ltb_cmd <cmd> "描述" "<cmd> [选项]" \
         --group "分组" --requires "tool1,tool2" --risk low

3. `make test`。

命令名带短横会自动派发到下划线函数名（`my-cmd` -> `cmd_my_cmd`）。

## 改行为之前先看这里

- 配置读写一律 `conf_get_any` / `conf_set`，不要自己 `grep` 配置文件。
- 日志一律 `log_*`（走 stderr），不要 `echo` 到 stdout。
- 出参用 `printf -v`；**出参名不能撞保留名**（`__n __i __out __v __var __rc
  __count __idx ...`，完整名单在 `vendor/shellkit/lib/core/str.sh` 的
  `_sk_check_out_name`），也别撞你调用的函数内部的局部变量名 —— 会静默写错层。
- 想改 `vendor/shellkit/` 里的东西？它是镜像，**会被下一次 vendor 覆盖**。
  需要新能力就升级库版本，而不是就地改。
- shellkit 的落点统一走 `lib/find_shellkit.sh`（`load_shellkit`），不要在
  各处硬编码 `vendor/shellkit` 路径。同一进程里只允许 source 一次 shellkit ——
  二次加载会重置 `SK_CLI_NAMES` 等全局，冲掉先注册的子命令。
- 组合复用：借同族其它 toolbox 的 API 用 `use_toolbox <NAME> [BASE]`（同在
  `lib/find_shellkit.sh`），如 `use_toolbox linuxtoolbox "$PWD"` 拿到 `lin_*`。
  只 source 目标的 `lib/bootstrap.sh`，它自带的 `vendor/shellkit` 不会被引用。

## Bash 3.2 硬约束（macOS 自带 bash 就是 3.2）

- 禁 `declare -A` / `local -n` / `mapfile` / `${v^^}` / `[[ -v ]]`
- 空数组遍历写 `${arr[@]+"${arr[@]}"}`
- `$var` 后面紧跟中文全角字符必须写 `${var}`（`$__dir（` 会解析失败）
- 管道中间别放 `head` / `grep -q`：提前退出让上游吃 SIGPIPE(141)，
  `set -o pipefail` 下整条管道判失败。截断用 `awk 'NR<=N'`。

## 交付前自检

    bash -n 改过的脚本
    shellcheck -S warning -x bin/linuxtoolbox lib/*.sh commands/*.sh ext/*.sh tests/*.sh
    make test
    ./bin/linuxtoolbox --help

三条判据同时成立才算过：**退出码 0**、**没有 FAIL 行**、**自己看过输出**。

## 退出码

| 码 | 含义 |
|---|---|
| 0 | 成功 |
| 1 | 一般错误（巡检命令：有 FAIL 项） |
| 2 | 用法错 |
| 3 | 前置条件不满足（缺工具/目录不存在/非交互） |
| 5 | 校验失败（sha256 不匹配） |
