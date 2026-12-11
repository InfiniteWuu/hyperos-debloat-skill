---
name: xiaomi-hyperos-debloat
description: 在小米、Redmi、POCO 手机的 HyperOS 或 MIUI 上卸载与恢复预装组件，覆盖运营商遥测（SystemHelper、AutoRegistration、RegService）、小米统计埋点与广告 SDK、快应用、Joyose 性能云控、预装输入法和用户反馈上报。当用户要求禁用或卸载小米手机后台可疑服务、精简预装应用、排查 Shizuku 或 Canta 卸载失败、或遇到仅 root 可删除系统应用的报错时使用。
agent_created: true
---

# 小米 HyperOS 精简

在 HyperOS / MIUI 上安全卸载预装与遥测组件，并在需要时还原。核心价值是绕过 HyperOS 4 对 `pm uninstall` 的拦截，同时避免把系统关键包当成"毒瘤"删掉。

## 何时使用

- 要求处理 SystemHelper、联通/电信/移动组件、小米统计、广告 SDK、快应用、Joyose 等
- `pm uninstall` 报 `Failure [only root can delete system app for a particular user]`
- Shizuku 显示"未运行"、Canta 一直提示"仍要授权"
- 询问某个系统组件"还在跑吗""会上传数据吗"

## 前置检查

按顺序确认三件事，再动任何包：

```bash
adb devices -l                                              # 设备已连接且 authorized
adb shell getprop ro.product.model                          # 机型
adb shell getprop ro.mi.os.version.incremental              # 系统版本
adb shell "cmd package list packages | grep -i <关键词>"    # 目标包是否存在
```

HyperOS 4 上 `pm list packages` 可能返回空，枚举一律用 `cmd package list packages`。

## 核心事实

HyperOS 4 判定依据是**是否预装**，不是安装位置。`/data/app` 下的预装应用更新版同样被拦。因此：

1. 先试 `pm uninstall --user 0 <包名>`，成功即结束
2. 失败则用 `app_process` 调 `IPackageManager.deletePackageAsUser(..., DELETE_SYSTEM_APP)`
3. **不要尝试 Shizuku + Canta**，这版系统拦截 `grantRuntimePermission`，该路线走不通

`scripts/debloat.sh` 已内置两档降级，直接调用即可，无需手写命令。

## 工作流程

1. **准备**：`./scripts/debloat.sh setup`（首次运行，自动下载 adb 与 dex）
2. **确认目标**：`./scripts/debloat.sh list` 查看内置 profile 与包清单
3. **体检**：`./scripts/debloat.sh inspect <包名>` 查看路径、版本、sharedUser、权限、进程数
4. **对照红线**：查 `references/packages.md` 的 C 组，确认目标不在其中
5. **卸载**：`./scripts/debloat.sh remove <profile|包名>`
6. **复核**：`./scripts/debloat.sh verify`
7. **重启后复查**：`adb reboot` 后再跑一次 `verify`，确认未复活

命令一览：

| 命令 | 作用 |
|---|---|
| `setup` | 准备 adb 与 dex。dex 已内置在 `assets/classes.dex`，仅缺 adb 时才联网下载 |
| `list` | 列出 profile 与包清单 |
| `status [profile\|pkg]` | 查看状态，缺省为全部 |
| `inspect <pkg>` | 单包详情 |
| `remove <p> [p...]` | 卸载，可混用 profile 名与包名 |
| `restore <p> [p...]` | 恢复 |
| `verify` | 状态 + 进程 + 崩溃 + 通信状态 |

内置 profile：`carrier`、`telemetry`、`ads`、`input`、`perf`。

无人值守时设 `DEBLOAT_YES=1` 跳过确认；`ADB_OVERRIDE` 可指定 adb 路径，`DEBLOAT_DEX` 可指定已备好的 dex。

## 必须避开的坑

- **`com.qualcomm.qti.services.systemhelper` 是高通组件**，与联通 SystemHelper 无关。它与 `system_server` 同 UID，自身未申请 `INTERNET`，卸载收益接近零、风险高，不要动
- **红线包**：`com.miui.securitycenter`、`com.lbe.security.miui`、`com.miui.guardprovider`、`com.miui.packageinstaller`、`com.xiaomi.finddevice`、`com.miui.home`、`com.xiaomi.xmsf`。删除可能导致卡米或无法安装 APK
- **卸载输入法前确认已有其他默认输入法**，否则设备无法打字
- **`sharedUser=android.uid.system` 的包风险上调**，`inspect` 会显示这一项
- **App 层卸载不等于行为停止**：`com.miui.misightservice` 卸载后，`/system_ext/bin/misight` 这个 root 级 init 守护进程照旧运行。遇到"还在跑吗"的追问，读 `references/misight-daemon.md`
- **重启后 `adb devices` 变空是 USB 未重新枚举**，不是授权问题，请用户重新插拔

## 验证标准

一次成功的卸载应满足：`cmd package list packages` 中消失、`dumpsys package <pkg> | grep "User 0:"` 为 `installed=false`、`ceDataInode=-1`、`cmd package path` 为空、无进程、`cmd package list packages -u` 中仍有记录（可恢复）。

`verify` 会一并检查崩溃日志与双卡服务状态。运营商组件卸载后双卡应仍为 `IN_SERVICE`。

## 参考文件

- `references/packages.md` —— 包清单、四档风险评级、红线与误判点、公开取证来源
- `references/hyperos4-limits.md` —— 拦截机制、失败方案的原因、可用方法原理、错误信息对照表、OTA 后处理
- `references/misight-daemon.md` —— APK 层与 init 守护进程层的区分、采集模板与上报配额、免 root 的可选项

## 输出要求

交付时说明三件事：处理了哪些包（含原版本与当前状态）、实际观察到的副作用（以日志为证，不要推测）、如何恢复。若涉及仍有运行的底层服务，明确区分"已卸载"与"仍在运行"，不要含糊表述。
