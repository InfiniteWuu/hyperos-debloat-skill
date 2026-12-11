# HyperOS 4 的限制与可行方案

适用于 HyperOS 4.x（Android 17 / API 37），在小米 17（`OS4.0.6.0.XPCCNXM`）上逐条实测。较早的 MIUI / HyperOS 2 限制更松，脚本会自动降级。

## 一、常规命令为什么失效

```bash
adb shell pm uninstall --user 0 <包名>
# Failure [only root can delete system app for a particular user]

adb shell pm disable-user --user 0 <包名>
# SecurityException: Cannot disable system packages.

adb shell pm uninstall --user all <包名>
# 同样被拒
```

判定依据是**是否为预装应用**，而不是实际安装位置。因此：

- `/system`、`/system_ext`、`/product` 下的包会被拦
- **`/data/app` 下的预装应用更新版同样被拦**（这一点容易误判，实测 `com.miui.analytics` 就装在这里）

`pm` 的 `--user` 参数、`disable-user`、`suspend` 均无法绕过。

## 二、Shizuku + Canta 为什么走不通

授权环节被 ROM 层拦截：

```
SecurityException: grantRuntimePermission:
Neither user 2000 nor current process has
android.permission.GRANT_RUNTIME_PERMISSIONS
```

矛盾之处：`dumpsys package com.android.shell` 显示 `GRANT_RUNTIME_PERMISSIONS: granted=true`，名义上有、实际调用被拦。

连带现象：

- Shizuku 卡片显示「未运行」，但 `ps -A` 里 `shizuku_server` 进程仍然存活（验证握手失败）
- `pm grant`、`cmd package grant`、`cmd appops set` 三条通道全部失败
- 手动改写 `/data/local/tmp/shizuku/shizuku.json` 授权表也不被认可
- Android 16+ 需要 Shizuku 的 fork（`thedjchi/Shizuku`），但 fork 同样卡在授权

结论：在这版系统上不要浪费时间在 Shizuku 路线，直接走下面的方法。

## 三、可用方法：app_process + deletePackageAsUser

以 shell 身份直接调用 `IPackageManager.deletePackageAsUser(..., DELETE_SYSTEM_APP)`，绕开 `pm` 命令层的检查（服务端只校验 `DELETE_PACKAGES`）。

```bash
adb push classes.dex /data/local/tmp/debloat.dex
adb shell app_process -cp /data/local/tmp/debloat.dex /system/bin \
  com.eynnzerr.telemetrycleaner.shell.PackageUninstaller <包名> 0 <versionCode>
# DELETE_REQUESTED <包名> user=0 versionCode=<vc> flags=4
```

要点：

- `versionCode` 必须与当前安装的一致，用 `dumpsys package <pkg> | grep versionCode=` 读取
- `flags=4` 即 `DELETE_SYSTEM_APP`
- 参数顺序是 `包名 userId versionCode`，顺序错会失败且不报错（会被当成 userId）
- dex 来自 TelemetryCleaner APK 的 `classes.dex`，本 skill 已内置一份于 `assets/classes.dex`，无需联网；`scripts/debloat.sh` 会自动复制到缓存目录后推送

## 四、卸载后的状态含义

```bash
cmd package list packages      | grep <pkg>   # 应为空
cmd package list packages -u   | grep <pkg>   # 仍有记录 → 可恢复
dumpsys package <pkg> | grep "User 0:"
# installed=false, ceDataInode=-1 → 数据已清
cmd package path <pkg>                        # 应为空
```

注意 `dumpsys` 里可能残留 `suspended=true`，那是卸载前的旧标记，以 `installed=false` 为准。

## 五、HyperOS 4 上容易踩的坑

| 现象 | 说明 |
|---|---|
| `pm list packages` 输出为空 | 这版要用 `cmd package list packages` |
| `adb install -g` 失败 | 不允许 adb 直接授予运行时权限，去掉 `-g` |
| `adb install` 被「USB 安装」拦 | 把 APK 推到 `/sdcard/Download/` 让用户在手机上点安装 |
| `adb shell input tap` 无效 | 禁止 shell 注入触摸事件，需要用户手动点 |
| 重启后 `adb devices` 为空 | USB 需要重新插拔才能重新枚举，不是授权问题 |
| `dumpsys` 输出 `[writeDump] write ERROR: Broken pipe` | `grep -m1` 提前关闭管道导致，可忽略 |
| 卸载后重启出现 `OUT_OF_SERVICE` | 开机搜网瞬态，等待 5-15 秒即恢复 `IN_SERVICE` |

## 六、OTA 之后

大版本升级可能把预装包装回来，且 `versionCode` 会变。`scripts/debloat.sh` 每次都动态读取，无需改参数。升级后执行：

```bash
./scripts/debloat.sh status
./scripts/debloat.sh remove <profile>   # 有复活项时
```

## 七、被卸载的包如何恢复

```bash
adb shell cmd package install-existing --user 0 <包名>
```

卸载只作用于当前用户，包体仍在原分区（例如 `/product/app/SogouIME` 的 APK 不会消失），因此恢复是可靠的。恢复出厂设置也会让它们回来。

## 八、无法通过卸载处理的对象

某些遥测行为由 init 守护进程承担，不在 APK 里，卸载 App 层无效。见 `references/misight-daemon.md`。这类需要 root 或修改 system 分区，免 root 只能临时 `stop`。
