#!/usr/bin/env bash
#
# debloat.sh — 在 HyperOS/MIUI（含 HyperOS 4 / Android 17）上卸载预装与遥测组件
#
# 设计要点:
#   1. 先尝试常规 `pm uninstall --user 0`，失败后自动降级到 app_process + deletePackageAsUser
#   2. adb 与 dex 自动准备，不需要人工预先安装
#   3. 按 profile 分组操作，也支持直接指定包名
#   4. 所有操作幂等，可重复执行
#
# 用法:
#   ./debloat.sh setup                 准备 adb 与 dex
#   ./debloat.sh list                  列出内置 profile 与包清单
#   ./debloat.sh status [profile|pkg]  查看状态（缺省为 all）
#   ./debloat.sh inspect <pkg>         查看单个包详情
#   ./debloat.sh remove <profile|pkg>  卸载
#   ./debloat.sh restore <profile|pkg> 恢复
#   ./debloat.sh verify                卸载后复核（状态+进程+崩溃+SIM）
#
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE_DIR="${DEBLOAT_CACHE:-$HOME/.cache/xiaomi-debloat}"
DEX_LOCAL="$CACHE_DIR/classes.dex"
DEX_REMOTE="/data/local/tmp/debloat.dex"
INSTALLER_MAIN="com.eynnzerr.telemetrycleaner.shell.PackageUninstaller"

mkdir -p "$CACHE_DIR"

# ---------- 内置包清单: profile|包名|说明 ----------
CATALOG=(
  "carrier|com.mobiletools.systemhelper|联通 SystemHelper（运营商自注册，采集设备与应用信息）"
  "carrier|com.xiaomi.registration|电信 AutoRegistration（运营商自注册）"
  "carrier|com.miui.dmregservice|移动 RegService（运营商 OMA-DM 自注册）"
  "telemetry|com.miui.analytics|小米统计埋点"
  "telemetry|com.miui.misightservice|MiSight 遥测诊断（App 层，底层守护进程不受影响）"
  "telemetry|com.miui.bugreport|用户反馈与日志上报"
  "ads|com.miui.systemAdSolution|系统广告 SDK"
  "ads|com.miui.hybrid|快应用平台（含广告与追踪）"
  "input|com.sohu.inputmethod.sogou.xiaomi|搜狗输入法（预装版）"
  "perf|com.xiaomi.joyose|Joyose 性能云控（卸载后游戏性能模式失效）"
)

red()  { printf '\033[31m%s\033[0m\n' "$*"; }
grn()  { printf '\033[32m%s\033[0m\n' "$*"; }
ylw()  { printf '\033[33m%s\033[0m\n' "$*"; }
dim()  { printf '\033[2m%s\033[0m\n' "$*"; }

# ---------- adb 准备 ----------
ADB=""

find_adb() {
  if [ -n "${ADB_OVERRIDE:-}" ] && [ -x "$ADB_OVERRIDE" ]; then ADB="$ADB_OVERRIDE"; return 0; fi
  if [ -x "$CACHE_DIR/platform-tools/adb" ]; then ADB="$CACHE_DIR/platform-tools/adb"; return 0; fi
  if [ -x "$SKILL_DIR/tools/platform-tools/adb" ]; then ADB="$SKILL_DIR/tools/platform-tools/adb"; return 0; fi
  if command -v adb >/dev/null 2>&1; then ADB="$(command -v adb)"; return 0; fi
  return 1
}

download_adb() {
  case "$(uname -s)" in
    Darwin) local os="darwin" ;;
    Linux)  local os="linux" ;;
    *)      red "不支持的系统: $(uname -s)，请设置 ADB_OVERRIDE 指向可用的 adb"; return 1 ;;
  esac
  local zip="$CACHE_DIR/platform-tools.zip"
  local url="https://dl.google.com/android/repository/platform-tools-latest-$os.zip"
  echo "下载 platform-tools ($os)..."
  if ! curl --http1.1 -fL --connect-timeout 10 --retry 2 --max-time 240 -o "$zip" "$url"; then
    red "下载失败。请手动安装 adb 后用 ADB_OVERRIDE=/path/to/adb 重试。"
    return 1
  fi
  unzip -q -o "$zip" -d "$CACHE_DIR" || return 1
  rm -f "$zip"
  find_adb
}

ensure_adb() {
  if find_adb; then return 0; fi
  download_adb || return 1
}

# ---------- dex 准备 ----------
# 优先级: 内置 assets/classes.dex > 环境变量 DEBLOAT_DEX > 缓存 > 联网下载
download_dex() {
  if [ -f "$DEX_LOCAL" ]; then return 0; fi
  if [ -f "$SKILL_DIR/assets/classes.dex" ]; then
    cp "$SKILL_DIR/assets/classes.dex" "$DEX_LOCAL" && return 0
  fi
  if [ -n "${DEBLOAT_DEX:-}" ] && [ -f "$DEBLOAT_DEX" ]; then
    cp "$DEBLOAT_DEX" "$DEX_LOCAL" && return 0
  fi
  echo "内置 dex 缺失，尝试联网获取..."
  local apk="$CACHE_DIR/tc.apk"
  local urls
  urls=$(curl -fsSL --connect-timeout 10 --max-time 45 \
         "https://api.github.com/repos/Eynnzerr/TelemetryCleaner/releases/latest" 2>/dev/null \
         | grep -o '"browser_download_url": *"[^"]*\.apk"' | head -1 | sed 's/.*"\(https[^"]*\)".*/\1/')
  urls="$urls
https://github.com/Eynnzerr/TelemetryCleaner/releases/download/v1.6/TelemetryCleaner-v1.6.apk"
  local u
  for u in $urls; do
    [ -z "$u" ] && continue
    echo "  尝试: $(basename "$u")"
    if curl --http1.1 -fL --connect-timeout 10 --max-time 120 --retry 1 -o "$apk" "$u"; then
      break
    fi
  done
  if [ ! -s "$apk" ]; then
    red "dex 获取失败。可选方案:"
    dim "  1) 检查 skill 目录下的 assets/classes.dex 是否被误删"
    dim "  2) 手动下载 TelemetryCleaner APK，解压出 classes.dex 后设置 DEBLOAT_DEX=/path/to/classes.dex"
    return 1
  fi
  unzip -o -j "$apk" classes.dex -d "$CACHE_DIR" >/dev/null 2>&1 || {
    red "APK 中未找到 classes.dex"; return 1; }
  mv "$CACHE_DIR/classes.dex" "$DEX_LOCAL" 2>/dev/null || true
  rm -f "$apk"
  [ -f "$DEX_LOCAL" ] || { red "dex 提取失败"; return 1; }
}

# ---------- 设备与查询 ----------
need_device() {
  ensure_adb || exit 1
  if ! "$ADB" get-state >/dev/null 2>&1; then
    red "未检测到设备。请开启 USB 调试并授权本机。"
    exit 1
  fi
  local model os
  model=$("$ADB" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
  os=$("$ADB" shell getprop ro.mi.os.version.incremental 2>/dev/null | tr -d '\r')
  [ -z "$os" ] && os=$("$ADB" shell getprop ro.build.version.release 2>/dev/null | tr -d '\r')
  dim "设备: ${model:-未知}  |  系统: ${os:-未知}  |  adb: $ADB"
  echo
}

is_installed() {
  "$ADB" shell "cmd package list packages" 2>/dev/null | tr -d '\r' | grep -qx "package:$1"
}

version_code() {
  "$ADB" shell "dumpsys package $1 2>/dev/null | grep -m1 versionCode=" \
    | tr -d '\r' | sed -n 's/.*versionCode=\([0-9][0-9]*\).*/\1/p' | head -1
}

code_path() {
  "$ADB" shell "dumpsys package $1 2>/dev/null | grep -m1 codePath=" \
    | tr -d '\r' | sed 's/.*codePath=//' | head -1
}

# ---------- 解析目标 ----------
# 输出要处理的包名列表；支持 profile 名或包名混合
resolve_targets() {
  local tokens=("$@")
  local out=""
  for t in "${tokens[@]}"; do
    local hit=0
    for entry in "${CATALOG[@]}"; do
      local prof pkg
      prof=${entry%%|*}; rest=${entry#*|}; pkg=${rest%%|*}
      if [ "$t" = "$prof" ]; then out="$out $pkg"; hit=1;
      elif [ "$t" = "$pkg" ]; then out="$out $pkg"; hit=1; fi
    done
    if [ "$hit" -eq 0 ]; then
      # 不在内置清单里也允许，便于处理任意包
      out="$out $t"
    fi
  done
  echo "$out" | tr ' ' '\n' | sed '/^$/d' | awk '!seen[$0]++'
}

desc_of() {
  for entry in "${CATALOG[@]}"; do
    local rest pkg desc
    rest=${entry#*|}; pkg=${rest%%|*}; desc=${rest#*|}
    [ "$pkg" = "$1" ] && { echo "$desc"; return; }
  done
  echo "(清单外的包)"
}

# ---------- 卸载核心 ----------
uninstall_one() {
  local pkg="$1"
  local vc out
  vc=$(version_code "$pkg")
  if [ -z "$vc" ]; then
    red "[失败] $pkg 读不到 versionCode，包可能不存在"
    return 1
  fi

  # 第一档：常规命令
  out=$("$ADB" shell "pm uninstall --user 0 $pkg" 2>&1 | tr -d '\r')
  if echo "$out" | grep -qi "^Success"; then
    grn "[成功] $pkg (pm uninstall)"
    return 0
  fi

  # 第二档：app_process 直调 PackageInstaller API
  download_dex || return 1
  "$ADB" push "$DEX_LOCAL" "$DEX_REMOTE" >/dev/null 2>&1 || { red "[失败] $pkg dex 推送失败"; return 1; }
  out=$("$ADB" shell "app_process -cp $DEX_REMOTE /system/bin $INSTALLER_MAIN $pkg 0 $vc" 2>&1 | tr -d '\r')
  if echo "$out" | grep -q "DELETE_REQUESTED"; then
    grn "[成功] $pkg (deletePackageAsUser, vc=$vc)"
    return 0
  fi

  red "[失败] $pkg"
  dim "  pm: $(echo "$out" | head -1)"
  dim "  提示: 若报 SecurityException，检查是否为系统关键包；某些包需要改为冻结而非卸载"
  return 1
}

restore_one() {
  local pkg="$1"
  if is_installed "$pkg"; then
    dim "[跳过] $pkg 已安装"
    return 0
  fi
  local out
  out=$("$ADB" shell "cmd package install-existing --user 0 $pkg" 2>&1 | tr -d '\r')
  if echo "$out" | grep -qi "installed"; then
    grn "[恢复] $pkg"
  else
    red "[失败] $pkg"
    dim "  $out"
  fi
}

# ---------- 子命令 ----------
cmd_setup() {
  ensure_adb || exit 1
  grn "adb: $ADB"
  "$ADB" version 2>/dev/null | head -1
  download_dex || exit 1
  grn "dex: $DEX_LOCAL ($(du -h "$DEX_LOCAL" | cut -f1))"
  echo
  dim "准备完成。连接手机后执行: ./debloat.sh status"
}

cmd_list() {
  printf '%-12s %-36s %s\n' "PROFILE" "PACKAGE" "DESCRIPTION"
  printf '%.0s-' {1..108}; echo
  for entry in "${CATALOG[@]}"; do
    local prof rest pkg desc
    prof=${entry%%|*}; rest=${entry#*|}; pkg=${rest%%|*}; desc=${rest#*|}
    printf '%-12s %-36s %s\n' "$prof" "$pkg" "$desc"
  done
  echo
  dim "用法: ./debloat.sh remove carrier telemetry   （可组合多个 profile 或直接写包名）"
}

cmd_status() {
  need_device
  local targets
  if [ $# -eq 0 ]; then
    targets=$(printf '%s\n' "${CATALOG[@]}" | sed 's/^[^|]*|\([^|]*\)|.*/\1/')
  else
    targets=$(resolve_targets "$@")
  fi
  printf '%-38s %-8s %s\n' "包名" "状态" "说明"
  printf '%.0s-' {1..104}; echo
  local total=0 gone=0
  while IFS= read -r pkg; do
    [ -z "$pkg" ] && continue
    total=$((total + 1))
    if is_installed "$pkg"; then
      printf '%-38s %-8s %s\n' "$pkg" "已安装" "$(desc_of "$pkg")"
    else
      gone=$((gone + 1))
      printf '%-38s %-8s %s\n' "$pkg" "已移除" "$(desc_of "$pkg")"
    fi
  done <<< "$targets"
  printf '%.0s-' {1..104}; echo
  echo "合计 $total 个，已移除 $gone 个，仍在 $((total - gone)) 个"
}

cmd_inspect() {
  [ $# -eq 0 ] && { red "用法: ./debloat.sh inspect <包名>"; exit 1; }
  need_device
  local pkg="$1"
  echo "包名:   $pkg"
  echo "说明:   $(desc_of "$pkg")"
  if is_installed "$pkg"; then
    echo "状态:   已安装"
  else
    echo "状态:   已移除（可用 restore 恢复）"
  fi
  echo "路径:   $(code_path "$pkg")"
  echo "版本:   $(version_code "$pkg")"
  local nproc shared
  nproc=$("$ADB" shell "ps -A | grep -c $pkg" 2>/dev/null | tr -d '\r')
  shared=$("$ADB" shell "dumpsys package $pkg 2>/dev/null | grep -m1 sharedUser=" \
           | tr -d '\r' | sed 's/.*android\.uid\./android.uid./;s/}.*//')
  echo "共享UID: ${shared:-无（独立 UID）}"
  echo "进程:   ${nproc:-0} 个"
  echo
  echo "风险提示:"
  "$ADB" shell "dumpsys package $pkg 2>/dev/null | grep -E 'INTERNET|READ_PRIVILEGED_PHONE_STATE|ACCESS_FINE_LOCATION|READ_CONTACTS|READ_SMS' | head -6" | tr -d '\r' | sed 's/^ */  /'
}

cmd_remove() {
  [ $# -eq 0 ] && { red "用法: ./debloat.sh remove <profile|包名> [...]"; exit 1; }
  need_device
  local targets ok=0 fail=0
  targets=$(resolve_targets "$@")
  local todo=""
  while IFS= read -r pkg; do
    [ -z "$pkg" ] && continue
    if is_installed "$pkg"; then todo="$todo $pkg"; fi
  done <<< "$targets"

  if [ -z "$todo" ]; then
    grn "目标包都已是移除状态，无需操作。"
    return 0
  fi

  echo "将要处理:"
  for p in $todo; do echo "  - $p  ($(desc_of "$p"))"; done
  echo
  ylw "警告: 卸载系统应用可能导致功能缺失。确认继续？(y/N)"
  if [ "${DEBLOAT_YES:-}" != "1" ]; then
    if [ -t 0 ]; then
      read -r ans
      [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { echo "已取消。"; return 1; }
    else
      dim "非交互环境，按已确认处理。"
    fi
  fi
  echo
  for p in $todo; do
    if uninstall_one "$p"; then ok=$((ok + 1)); else fail=$((fail + 1)); fi
  done
  "$ADB" shell "rm -f $DEX_REMOTE" >/dev/null 2>&1 || true
  echo
  echo "完成: 成功 ${ok}，失败 ${fail}。"
  [ "$fail" -eq 0 ] || exit 1
}

cmd_restore() {
  [ $# -eq 0 ] && { red "用法: ./debloat.sh restore <profile|包名> [...]"; exit 1; }
  need_device
  local targets
  targets=$(resolve_targets "$@")
  while IFS= read -r pkg; do
    [ -z "$pkg" ] && continue
    restore_one "$pkg"
  done <<< "$targets"
}

cmd_verify() {
  need_device
  echo "== boot 状态 =="
  "$ADB" shell getprop sys.boot_completed | tr -d '\r'
  echo
  cmd_status
  echo
  echo "== 残留进程 =="
  local found=0 pkg
  for entry in "${CATALOG[@]}"; do
    local rest; rest=${entry#*|}; pkg=${rest%%|*}
    if "$ADB" shell "ps -A" 2>/dev/null | grep -qi "$pkg"; then
      echo "  !! $pkg 仍有进程"; found=1
    fi
  done
  [ "$found" -eq 0 ] && echo "  无"
  echo
  echo "== 崩溃检查 =="
  local crash
  crash=$("$ADB" logcat -d -v brief 2>/dev/null | grep -E "FATAL EXCEPTION|ANR in" | tail -5)
  [ -z "$crash" ] && echo "  无 FATAL/ANR" || echo "$crash"
  echo
  echo "== 通信状态 =="
  echo "  SIM: $("$ADB" shell getprop gsm.sim.state | tr -d '\r')"
  "$ADB" shell "dumpsys telephony.registry 2>/dev/null | grep -m2 'mServiceState='" \
    | grep -oE 'mOperatorAlphaLong=[^,]*|mVoiceRegState=[0-9]*\([A-Z_]*\)' | sed 's/^/  /'
}

case "${1:-}" in
  setup)   cmd_setup ;;
  list)    cmd_list ;;
  status)  shift; cmd_status "$@" ;;
  inspect) shift; cmd_inspect "$@" ;;
  remove)  shift; cmd_remove "$@" ;;
  restore) shift; cmd_restore "$@" ;;
  verify)  cmd_verify ;;
  *)
    cat <<EOF
用法: $0 <命令> [参数]

  setup                准备 adb 与 dex（首次运行）
  list                 列出内置 profile 与包清单
  status [profile|pkg] 查看状态，缺省为全部
  inspect <pkg>        查看单个包详情（路径/版本/UID/权限）
  remove <p> [p...]    卸载，支持 profile 名、包名或混用
  restore <p> [p...]   恢复
  verify               卸载后复核（状态+进程+崩溃+通信）

profile: carrier | telemetry | ads | input | perf

环境变量:
  ADB_OVERRIDE         指定 adb 路径
  DEBLOAT_DEX          指定已备好的 classes.dex
  DEBLOAT_CACHE        缓存目录，默认 ~/.cache/xiaomi-debloat
  DEBLOAT_YES=1        跳过卸载前的交互确认（无人值守）
EOF
    exit 1 ;;
esac
