# 包清单与风险评估

按处置意愿分组。评级参考 Universal-Debloater-Alliance 的 `uad_lists.json`（`Recommended` / `Advanced` / `Expert` / `Unsafe` 四级）。

## A 组 — 建议卸载（`Recommended`，无功能代价）

| 包名 | 名称 | 常见位置 | 副作用 |
|---|---|---|---|
| `com.mobiletools.systemhelper` | 联通 SystemHelper | `/product/app` | 无。运营商自注册，卸载不影响入网 |
| `com.xiaomi.registration` | 电信 AutoRegistration | `/system_ext/priv-app` | 无 |
| `com.miui.dmregservice` | 移动 RegService | `/product/priv-app` | 无 |
| `com.miui.analytics` | 小米统计埋点 | `/data/app` | 「用户体验计划」页面可能报错 |
| `com.miui.misightservice` | MiSight 遥测诊断（App 层） | `/product/app` | 无。底层 `misight` 守护进程仍在跑 |
| `com.miui.systemAdSolution` | 系统广告 SDK | `/data/app` | 系统广告减少 |
| `com.miui.hybrid` | 快应用平台 | `/product/app` | 快应用不可用 |
| `com.miui.bugreport` | 用户反馈上报 | `/data/app` | 不能提交系统 bug 反馈 |
| `com.sohu.inputmethod.sogou.xiaomi` | 搜狗输入法 | `/product/app` | 无，前提是已有其他默认输入法 |

## B 组 — 有代价，按需决定

| 包名 | 名称 | 评级 | 具体代价 |
|---|---|---|---|
| `com.xiaomi.joyose` | GPU/性能云控 | `Expert` | 游戏加速性能模式失效；`GameIslandJoyoseHelper` 退避重试后放弃；多指手势增强回调失败。`sharedUser=android.uid.system` |
| `com.xiaomi.metoknlp` | 网络定位 | `Recommended` | 部分 App 定位变慢变粗（GPS 仍在） |
| `com.miui.powerkeeper` | 省电策略 | `Expert` | 内含 DRM Manager，可能影响部分视频 App 的 DRM 播放 |
| `com.xiaomi.aon` | 常感知 | `Recommended` | 注视不息屏、人脸感知相关功能失效 |
| `com.miui.voiceassist` / `com.miui.voicetrigger` | 小爱同学 | `Recommended` | 语音唤醒与助手不可用 |
| `com.miui.bugreport` | 反馈工具 | `Recommended` | 仅影响 bug 反馈入口 |

## C 组 — 红线，不要动

以下包卸载可能导致卡米（bootloop）、无法安装 APK、丢失查找设备功能或触发风控：

```
com.miui.securitycenter
com.lbe.security.miui
com.miui.guardprovider
com.miui.packageinstaller
com.xiaomi.finddevice
com.miui.home
com.xiaomi.xmsf
com.miui.securityadd          # MIUI 13 以下卸载会 bootloop
com.miui.powerinsight         # 电池页耗电排行依赖
com.miui.contentcatcher       # 验证码/应用扩展
```

## 特别注意：同名不同包

`com.qualcomm.qti.services.systemhelper` 与 `com.mobiletools.systemhelper` 完全无关。

- 位于 `/system_ext/priv-app/`，高通平台组件
- `sharedUser=android.uid.system/1000`，与 `system_server` 同 UID
- 自身 `requested permissions` 未申请 `INTERNET`，`dumpsys` 中看到的 `INTERNET` 继承自 system UID
- 仅一个 `.BootReceiver`，无常驻进程、0 活跃服务

**不要为了"清理 SystemHelper"而卸载它。** 禁用/卸载的收益接近零，风险不成比例。

## 判断包是否值得动的检查清单

1. `codePath` 在哪 —— `/system`、`/system_ext`、`/product` 是预装；`/data/app` 多为预装应用的更新
2. `sharedUser` 是否含 `android.uid.system` —— 若是，风险等级上调
3. `requested permissions` 里有没有 `INTERNET`、`READ_PRIVILEGED_PHONE_STATE`、`ACCESS_FINE_LOCATION`、`READ_CONTACTS`、`READ_SMS`
4. 是否有常驻进程或活跃 binder 服务（`ps -A`、`dumpsys activity services <pkg>`）
5. UAD 评级是什么；`Unsafe` 一律跳过
6. 卸载后有没有其他组件引用它（查 `logcat` 里的 `getService failed`、`not available`）

## 遥测组件的实际证据

如需向用户解释"是不是真的在上传"，引用这些公开分析，而不是推测：

- `acxun/hyperos-dm-report` —— 真机抓包，运营商组件上报 `dm.wo.com.cn:18080`、`a.fxltsbl.com:443`、`zzhc.vnet.cn:443`，明文 HTTP + AES-ECB，约每 30 分钟采集位置/基站/WiFi/应用清单
- `DreamingCats/com.mobiletools.systemhelper_analysis` —— realme 实机取证；对 Redmi K40 仅做静态分析并明确标注"无实机上传证明"
- `Eynnzerr/TelemetryCleaner` —— 引用 WiSec 2023 论文，部分国行样机观测到移动组件上报已安装应用列表
- UAD 对 `com.miui.analytics` 的描述引用 2016 年逆向结论：可在 24 小时内静默替换签名包

客观表述：这些是运营商入网自注册 / OMA-DM 组件，有真实业务理由；争议点在默认满速采集设备指纹与应用清单、无用户开关。它们不读短信/通讯录/通话记录，也不能静默装 App。
