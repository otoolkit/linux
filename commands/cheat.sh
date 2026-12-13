#!/usr/bin/env bash
#
# cheat 子命令：离线命令速查（不依赖网络）。
# 动作：list（默认）| show TOPIC
# TOPIC: file | text | net | proc | disk | svc | perm | find

cmd_cheat() {
  local __action=""
  cli_opt_init
  cli_opts "$@" || return $?

  __action=${SK_OPTS_LEFT[0]:-list}
  case "$__action" in
    list) cheat_list ;;
    show)
      if [ -z "${SK_OPTS_LEFT[1]:-}" ]; then
        log_error "用法: linuxtoolbox cheat show <topic>"
        return "$SK_USAGE"
      fi
      cheat_show "${SK_OPTS_LEFT[1]}"
      ;;
    *)
      lin_suggest_action "${__action}" list show
      return "$SK_USAGE"
      ;;
  esac
  return $?
}

cheat_list() {
  cat <<'EOF'
file      文件与目录操作
text      文本查看与处理
net       网络诊断
proc      进程查看
disk      磁盘空间
svc       服务管理（systemd）
perm      权限与用户
find      查找文件
archive   打包与解包
EOF
  return 0
}

cheat_show() {
  local __topic=${1:-}
  case "$__topic" in
    file)
      cat <<'EOF'
ls -lah            长列表（含隐藏文件）
cd -               回上一目录
pwd -P             物理路径（穿透软链）
cp -a src dst      保属性复制（归档模式）
mv -n src dst      不覆盖移动
rm -rf dir         递归删除（不可逆！）
ln -s target link  软链
stat file          详细元数据
file file          判类型
EOF
      ;;
    text)
      cat <<'EOF'
cat / less / more  整文件 / 分页看
head -n 20 f       头 20 行（管道中间别用，见 SIGPIPE）
tail -n 100 f      尾 100 行
tail -f f          追踪
grep -rn pat dir   递归搜（-n 行号）
grep -v pat        反选
sed 's/a/b/g' f    替换
awk '{print $1}'   取列
sort | uniq -c     去重计数
wc -l              数行
cut -d: -f1        按分隔符切
EOF
      ;;
    net)
      cat <<'EOF'
ip addr / ifconfig 地址
ip route           路由
ss -tlnp           监听端口（netstat -tlnp 备选）
ping -c 3 host     连通性
curl -m 5 url      HTTP 探测
dig / nslookup     DNS
ssh -p 22 user@h   远程登录
scp file user@h:/  拷文件
EOF
      ;;
    proc)
      cat <<'EOF'
ps -ef             全部进程
ps -eo pid,pcpu,pmem,args --sort=-pcpu   按 CPU 排
top / htop         实时
kill -15 PID       温和终止（先 TERM 后 KILL）
kill -9 PID        强杀
lsof -i :8080      谁占着端口
/proc/PID/fd       进程打开的文件（Linux）
EOF
      ;;
    disk)
      cat <<'EOF'
df -h              挂载点使用率
du -sh dir         目录总量
du -h -d 1 dir     一层子目录排行
ls -lhS | head     当前目录大文件
find . -size +100M 超 100M 的文件
ncdu dir           交互式分析（有装才用）
EOF
      ;;
    svc)
      cat <<'EOF'
systemctl status NAME     状态
systemctl start/stop NAME 启停
systemctl enable NAME     开机自启
systemctl --failed        异常单元
journalctl -u NAME -n 100 服务日志
journalctl -f             追踪全部日志
EOF
      ;;
    perm)
      cat <<'EOF'
chmod 640 file     权限（r=4 w=2 x=1）
chown user:grp f  改属主
umask             默认权限掩码
id                当前身份
sudo -l           我的 sudo 权限
lsattr / chattr   不可变属性（chattr +i）
EOF
      ;;
    find)
      cat <<'EOF'
find / -name "*.conf"           按名
find . -mtime -7 -type f        7 天内改过的
find . -size +100M              超大文件
find . -type d -empty           空目录
find . -perm -4000              含 SUID
locate name                     索引查找（有 mlocate 才用）
EOF
      ;;
    archive)
      cat <<'EOF'
tar -czf a.tar.gz dir    打 tar.gz
tar -xzf a.tar.gz        解开
tar -tzf a.tar.gz        只看清单不解
tar -xzf a.tar.gz -C d   解到指定目录
zip -r a.zip dir         打 zip
unzip a.zip              解 zip
gzip -k file             压缩保留原文件
EOF
      ;;
    *)
      lin_suggest_action "${__topic}" file text net proc disk svc perm find archive
      return "$SK_USAGE"
      ;;
  esac
  return 0
}

ltb_cmd cheat "离线命令速查" "cheat [list|show TOPIC]" \
  --group "收集与工具" --risk low
