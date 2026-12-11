# NOTICE

## assets/classes.dex

提取自 [Eynnzerr/TelemetryCleaner](https://github.com/Eynnzerr/TelemetryCleaner)，该项目以 MIT 许可证发布。

原始文件为 TelemetryCleaner APK 中的 `classes.dex`，本仓库未做任何修改。其中用于本技能的入口类是：

```
com.eynnzerr.telemetrycleaner.shell.PackageUninstaller
```

它通过 `app_process` 以 shell 身份调用 `IPackageManager.deletePackageAsUser(..., DELETE_SYSTEM_APP)`，用途与该类在 TelemetryCleaner 中的用途一致：卸载系统预装应用。

如果你介意分发第三方二进制，可以删除 `assets/classes.dex`，改用环境变量指向自己准备的 dex：

```bash
export DEBLOAT_DEX=/path/to/classes.dex
```

`scripts/debloat.sh` 在缺少内置 dex 时会尝试从上游 release 下载。
