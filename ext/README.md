# LinuxToolbox 扩展目录

把 `*.sh` 放进来就会被自动加载，命令出现在帮助、补全和交互菜单里。

```bash
linuxtoolbox extend new mytool   # 生成骨架（默认落在 ~/.linuxtoolbox/ext/）
linuxtoolbox extend list         # 看已加载的扩展
linuxtoolbox extend doc          # 开发要点
linuxtoolbox api                 # 公开 API
```

查找顺序：本目录 → `$LTB_EXT_DIR` → `~/.linuxtoolbox/ext`。

示例见 [example-hello.sh](example-hello.sh)。
