# misight：卸载 App 也停不掉的底层守护进程

用户问"某个组件还在跑吗 / 会上传数据吗"时，先区分 **APK 层** 与 **init 守护进程层**。misight 是典型案例。

## 一、两层结构

| 层 | 对象 | 能否卸载 |
|---|---|---|
| App 层 | `com.miui.misightservice`（`/product/app/MiSightServiceCn`） | 可以，用 `debloat.sh remove telemetry` |
| 守护进程 | `/system_ext/bin/misight`（root, init 服务） | 免 root 不行 |

卸载 App 后，`init.svc.misight` 仍为 `running`。

## 二、识别方法

```bash
adb shell ps -A | grep ' misight'        # root 身份、PPID=1
adb shell getprop init.svc.misight       # running
adb shell getprop | grep misight         # 相关属性
adb shell cat /system_ext/etc/init/init.misight.rc
```

`init.misight.rc` 内容：

```
service misight /system_ext/bin/misight
   class main
   user root
   group system cache log readproc media_rw everybody nfc
   seclabel u:r:misight:s0
   onrestart restart vendor.mi_misight
```

要点：`user root`、独立 SELinux 域 `u:r:misight:s0`、`group` 含 `readproc`（可读其他进程信息）与 `log`。

shell 对其 `/proc/<pid>/` 下的 `fd`、`maps`、`io`、`attr` 全部 `Permission denied`，因此**无法确认实时网络连接**，不要臆断。

## 三、它做什么

`adb shell dumpsys misight` 输出插件列表：

```
PluginName:EventInfoPack
PluginName:EventLogProcessor
PluginName:EventPrivacyCompliance
PluginName:EventRadiator
PluginName:EventStorageManager
PluginName:HighProbFaultDetect
PluginName:OtEventCompliance
pipelineName:dftFaultEvent
pipelineName:otEvent
```

`/system_ext/etc/misight/plugin_config` 给出流水线：

```
dftFaultEvent: EventPrivacyCompliance → EventStorageManager → HighProbFaultDetect → EventLogProcessor → EventInfoPack
otEvent:       OtEventCompliance → EventStorageManager → EventInfoPack
触发者:         EventRadiator
```

定性：**系统故障诊断与日志采集上报框架**，不是营销埋点。`otEvent` 那条接的是小米 OneTrack 埋点事件流。

## 四、采集范围（`event_upload.xml`）

`/system_ext/etc/misight/` 目录可直接读，25 个采集模板：

| 模板 | 抓取内容 | 敏感度 |
|---|---|---|
| `TPL_GPS_LOCATION_LOG` | GPS 定位日志 | 高 |
| `TPL_QC_TCPDUMP_LOG` | 网络抓包 | 高 |
| `TPL_BASE_LOGCAT_LOG_ALL` | 全量 logcat | 高 |
| `TPL_QSEE_TZ_LOG` | TEE 安全世界日志（`cat /proc/tzdbg/qsee_log`、`tz_log`） | 中 |
| `TPL_QC_DRIVER_LOG` / `TPL_QC_FW_LOG` | WiFi 驱动与固件日志 | 中 |
| `TPL_BASE_DMESG_LOG` | 内核 dmesg | 中 |
| `TPL_QC_BTDUMP_LOG` | 蓝牙 HCI dump | 中 |
| `TPL_QC_WLAN_LOG` / `TPL_QC_DUMPSYS_TIME` | WLAN、dumpsys | 低 |
| 相机 12 个模板 | aftersale / offline / tombstone / camermind / trace / PPM | 低 |

## 五、上报约束（`event_quota.xml`）

```xml
defDailyCnt="200"  defLogCnt="10"  defLogSpace="300"
UploadExpireYear="3"
Level1Month="3" Level1Max="8"
Level2Month="12" Level2Max="5"
Level3Month="24" Level3Max="3"
```

每日上限 200 条事件，按等级限频，上报数据保留 3 年。说明上报链路真实存在。

## 六、隐私策略（`privacy.xml`）

```xml
<Region name="cn" locale="zh-CN" code="156" mcc="460"
  allowPrv="3-2" allowDevPrv="3" allowDevEvent="1" allowEvent="2"/>
```

按区域（中国、mcc 460）配置允许级别。相关系统属性：

| 属性 | 观察到的值 | 含义 |
|---|---|---|
| `persist.sys.misight.ue_mode` | `off` | 用户体验上报模式关闭 |
| `persist.sys.misight.detectswtich` | `1` | 故障检测开关开启 |
| `persist.sys.misight.dbg.ver` | `commerical` | 商用版 |

## 七、免 root 能做什么

```bash
adb shell stop misight                                  # 临时停，重启恢复
adb shell setprop persist.sys.misight.detectswtich 0     # 关检测开关，可能被 SELinux 拒
```

限制：

- `stop` 只到下次重启；`onrestart restart vendor.mi_misight` 可能触发联动
- `setprop persist.*` 在 shell 下常被 SELinux 拒绝
- 彻底停用需改 `system_ext` 分区的 init.rc，即需 root 或可写 system 分区

## 八、如何向用户表述

据实说明三点，不要夸大也不要淡化：

1. 它是故障诊断框架，行为模式是"出事才抓日志"，不是持续追踪
2. 上报链路存在，有配额与保留期
3. 一旦触发采集面很广（含 GPS 日志与 tcpdump），这两项超出"故障诊断"的必要范围

若用户要求处理，`stop misight` 是当场生效、可逆、重启即恢复的手段，风险最低；同时明确告知这不是永久方案。
