# HyperOS 精简 Skill

一个给 AI Agent 用的技能包：在小米 / Redmi / POCO 手机上卸载和恢复预装组件、运营商遥测、统计埋点与广告 SDK。

重点解决一个现实问题：**HyperOS 4 已经把 `pm uninstall --user 0` 和 Shizuku + Canta 两条主流路线都堵死了**，网上绝大多数教程在这个版本上会直接失败。这个技能记录了实测可行的替代路径，以及哪些包看起来可疑但其实不能动。

## 它解决什么

在 HyperOS 4（Android 17）上，常规卸载会被拒绝：

```
Failure [only root can delete system app for a particular user]
SecurityException: Cannot disable system packages.
```

Shizuku 这条路也走不通 —— 系统拦截了 `grantRuntimePermission`，Shizuku 无法把 API 权限授予 Canta，界面会一直停在"仍要授权"。

本技能内置的脚本会先试常规命令，失败后自动降级到 `app_process` + `IPackageManager.deletePackageAsUser(..., DELETE_SYSTEM_APP)`，以 shell 身份绕过命令层的检查。整个过程不需要 root、不需要解锁 Bootloader。

## 安装

```bash
git clone https://github.com/SolarisObserver/hyperos-debloat-skill.git \
  ~/.workbuddy/skills/xiaomi-hyperos-debloat
```

目录名要保持 `xiaomi-hyperos-debloat`，与 `SKILL.md` 里的 `name` 一致。

装好后在对话里提「小米手机卸载 SystemHelper」「精简预装应用」「Shizuku 提示仍要授权」这类需求即可触发。

## 快速开始

```bash
cd ~/.workbuddy/skills/xiaomi-hyperos-debloat

./scripts/debloat.sh setup          # 准备 adb（dex 已内置，无需联网）
./scripts/debloat.sh status         # 看目标包当前状态
./scripts/debloat.sh remove carrier telemetry
./scripts/debloat.sh verify         # 状态 + 进程 + 崩溃 + 双卡通信
```

## 命令

| 命令 | 作用 |
|---|---|
| `setup` | 准备 adb 与 dex。dex 已在 `assets/classes.dex` 内置，仅缺 adb 时才联网下载 |
| `list` | 列出 profile 与包清单 |
| `status [profile\|pkg]` | 查看状态，缺省为全部 |
| `inspect <pkg>` | 单包详情：路径、版本、sharedUser、权限、进程数 |
| `remove <p> [p...]` | 卸载，profile 名与包名可混用 |
| `restore <p> [p...]` | 恢复，走 `install-existing` |
| `verify` | 状态 + 进程 + 崩溃日志 + 通信状态 |

环境变量：`DEBLOAT_YES=1` 跳过确认、`ADB_OVERRIDE=/path/to/adb` 指定 adb、`DEBLOAT_DEX=/path/to/classes.dex` 指定 dex、`DEBLOAT_CACHE=/path` 改缓存目录。

## Profile

| Profile | 内容 | 清楚它在做什么再执行 |
|---|---|---|
| `carrier` | 联通 `com.mobiletools.systemhelper`、电信 `com.xiaomi.registration`、移动 `com.miui.dmregservice` | 运营商入网自注册组件，实测卸载后双卡仍正常 |
| `telemetry` | `com.miui.analytics`、`com.miui.misightservice`、`com.miui.bugreport` | 统计埋点、诊断、反馈上报 |
| `ads` | `com.miui.systemAdSolution`、`com.miui.hybrid` | 系统广告 SDK、快应用平台 |
| `input` | `com.sohu.inputmethod.sogou.xiaomi` | 预装搜狗输入法。**执行前确认已有别的默认输入法** |
| `perf` | `com.xiaomi.joyose` | 性能云控。卸载后游戏加速的性能模式失效 |

## 安全边界

以下几条是这个仓库最值得看的部分 —— 都是实测踩出来的：

- **`com.qualcomm.qti.services.systemhelper` 不要动**。它和联通的 SystemHelper 完全无关，是高通平台组件，与 `system_server` 共享 UID 1000，自身未申请 `INTERNET`。卸载收益接近零，风险不成比例。
- **红线包**：`com.miui.securitycenter`、`com.lbe.security.miui`、`com.miui.guardprovider`、`com.miui.packageinstaller`、`com.xiaomi.finddevice`、`com.miui.home`、`com.xiaomi.xmsf`。可能导致卡米或无法安装 APK。
- **输入法**：卸掉最后一个可用输入法，设备就无法打字了。
- **`sharedUser=android.uid.system` 的包风险上调**，`inspect` 会显示这一项。
- **App 层卸载不等于行为停止**：`com.miui.misightservice` 卸载后，`/system_ext/bin/misight` 这个 root 级 init 守护进程照旧运行。详见 `references/misight-daemon.md`。

## 验证标准

一次成功的卸载应同时满足：

```
cmd package list packages               → 包已消失
dumpsys package <pkg> | grep "User 0:"  → installed=false, ceDataInode=-1
cmd package path <pkg>                  → 空
ps -A | grep <pkg>                      → 无进程
cmd package list packages -u            → 仍有记录（可以恢复）
```

`verify` 会连同崩溃日志与双卡服务状态一起检查。运营商组件卸载后双卡应仍为 `IN_SERVICE`。

## 恢复

```bash
./scripts/debloat.sh restore carrier telemetry
```

或对单个包：

```bash
adb shell cmd package install-existing --user 0 <包名>
```

卸载只作用于当前用户，APK 仍留在只读分区。恢复出厂或大版本 OTA 后组件可能回来，升级后跑一次 `status` 复查。

## 已验证环境

Xiaomi 17，HyperOS 4.0.6.0（Android 17 / API 37），未 root、未解锁 Bootloader。文中所有限制与副作用均来自该环境实测。

较早的 MIUI / HyperOS 2 限制更松，`pm uninstall` 可能直接成功，脚本会自动适配。

## 结构

```
SKILL.md                     技能主入口：触发条件、工作流、避坑清单
scripts/debloat.sh           全部操作命令
assets/classes.dex           卸载用的 dex（来自 TelemetryCleaner）
references/packages.md       包清单、四档风险评级、红线与误判点、取证来源
references/hyperos4-limits.md  拦截机制、失败原因、错误对照表、OTA 后处理
references/misight-daemon.md   APK 层与 init 守护进程层、采集模板与上报配额
```

## 免责声明

修改系统预装组件存在风险。脚本对每个包都保留恢复路径，但**请自行判断是否需要**，尤其是运营商合约机（可能依赖入网自注册）和依赖游戏加速的场景。

这不是"一键去毒瘤"工具，而是一套带边界说明的操作方法。有些组件看起来可疑，实际删了没收益还有风险；有些删了确实有效但有功能代价 —— 两者在 `references/packages.md` 里分开标注。

## 许可

MIT。`assets/classes.dex` 提取自 [Eynnzerr/TelemetryCleaner](https://github.com/Eynnzerr/TelemetryCleaner)（MIT），仅用于其原本的用途：调用系统包管理接口卸载。

## 参考来源

- [XNH-DEV/systemhelper-lockdown](https://github.com/XNH-DEV/systemhelper-lockdown) — HyperOS 4 拦截机制实测
- [Eynnzerr/TelemetryCleaner](https://github.com/Eynnzerr/TelemetryCleaner) — 运营商组件清单与卸载实现
- [Universal-Debloater-Alliance/UAD-NG](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation) — 5399 条包名数据库与四级风险标注
- [acxun/hyperos-dm-report](https://github.com/acxun/hyperos-dm-report)、[DreamingCats/com.mobiletools.systemhelper_analysis](https://github.com/DreamingCats/com.mobiletools.systemhelper_analysis) — 联通/电信/移动组件的取证报告
