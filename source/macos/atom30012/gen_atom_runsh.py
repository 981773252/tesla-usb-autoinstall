#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""由 cos003/tesla-infoz-300.12-mod 的 patches_300_12.json 生成车机端离线刷入脚本 run.sh。

机制对齐 aa8673045-lang/tesla-infoz-30012-revive/scripts/apply-30012-patches.py：
  1) 先全量 od 逐条校验（old / already-new），任一不符整批取消，不动任何字节
  2) 逐条 printf|dd 写 → 立刻回读 == new → 失败当场还原该条并按逆序回滚全部已写
  3) 全通过才 bind 挂载 4 个库/程序 → 重启 qtcar / qtcar-vehicle / qtcar-carserver → 全量回读
另按 restore-car.sh 附带 sdv 数据值与 /tmp/dashcam 标志文件。

用法：python3 gen_atom_runsh.py [patches_300_12.json] [out_run.sh]
"""
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
GROUPS = ["drive-modes-tlssc", "webcam-unlock", "theater-video", "smart-summon-utils", "vent-intro"]
EXPECT_SHA256 = "32563a32d52401362f75cb6a74ef048ee75621b46ae264408eedff14c7ceedc9"

# 逻辑库 -> (副本, 目标, 服务, 权限, 备用副本)
FILES = {
    "libQtCarGUI.so.1.0.0": ("/home/tesla/car-menu/libGUI.patch", "/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0", "qtcar", "644", []),
    "libQtCarVAPI.so.1.0.0": ("/home/tesla/car-menu/libVAPI.patch", "/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0", "qtcar-vehicle", "644", []),
    "libQtCarUtils.so.1.0.0": ("/home/tesla/car-menu/libUtils.eap.patch", "/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0", "qtcar-vehicle", "644",
                               ["/home/tesla/car-menu/libUtils.patch"]),
    "QtCarServer": ("/home/tesla/car-menu/QtCarServer.patch", "/usr/tesla/UI/bin/QtCarServer", "qtcar-carserver", "755", []),
}
ORIG_PATH = {k: v[1] for k, v in FILES.items()}


def sh_quote(s: str) -> str:
    return "'" + str(s).replace("'", "'\\''") + "'"


def build(patches: list[dict]) -> str:
    L = []
    a = L.append
    a("#!/bin/sh")
    a("# ATOM30012 · 2026.26.300.12 功能补丁离线刷入（75 条 / 5 组，cos003 移植表）")
    a("# 改编自 aa8673045-lang/tesla-infoz-30012-revive/scripts/apply-30012-patches.py")
    a("# 逐条 od 校验 → dd 写入 → 回读 → 失败逆序回滚 → bind 挂载 → 重启服务")
    a("PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
    a("export PATH")
    a("LOG=/tmp/atom30012.log")
    a(": > \"$LOG\"")
    a("say(){ echo \"[ATOM30012] $*\" | tee -a \"$LOG\"; }")
    a("getb(){ od -An -tx1 -j \"$2\" -N \"$3\" \"$1\" 2>/dev/null | tr -d ' \\n'; echo; }")
    a("hex2esc(){ echo \"$1\" | sed 's/../\\\\x&/g'; }")
    a("putb(){ printf '%b' \"$(hex2esc \"$4\")\" | dd of=\"$1\" bs=1 seek=\"$2\" conv=notrunc status=none 2>/dev/null; }")
    a("STAMP=$(date +%Y%m%d%H%M%S 2>/dev/null)")
    a("RB=/tmp/.atom30012_rollback.$$")
    a(": > $RB")
    a("say '=== ATOM30012 开始 ==='")
    a("say \"firmware=$(cat /etc/customer-version 2>/dev/null) platform=$(cat /etc/product-platform 2>/dev/null)\"")
    a("mkdir -p /home/tesla/car-menu")
    for f, (copy, _target, _svc, _mode, _alts) in FILES.items():
        a("[ -f %s ] && cp -f %s %s.bak.$STAMP 2>/dev/null || true" % (sh_quote(copy), sh_quote(copy), sh_quote(copy)))
    a("[ -e /sys/kernel/security/xpin/enforce ] && echo 0 > /sys/kernel/security/xpin/enforce || true")
    for f, (copy, _target, _svc, mode, alts) in FILES.items():
        if alts:
            a("if [ ! -f %s ]; then for a in %s; do [ -f \"$a\" ] && cp -f \"$a\" %s && chmod %s %s && break; done; fi" % (
                sh_quote(copy), " ".join(sh_quote(x) for x in alts), sh_quote(copy), mode, sh_quote(copy)))
        else:
            a("if [ ! -f %s ]; then cp -f %s %s && chmod %s %s; fi" % (
                sh_quote(copy), sh_quote(ORIG_PATH[f]), sh_quote(copy), mode, sh_quote(copy)))
    a("")
    # 全量预检（先读后写，任一不符整批取消）
    a("check_one(){")
    a("  id=$1; c=$2; o=$3; old=$4; new=$5")
    a("  lo=${#old}; ln=${#new}; lob=$((lo/2)); lnb=$((ln/2)); if [ $lnb -gt $lob ]; then spanb=$lnb; else spanb=$lob; fi")
    a("  g=$(getb \"$c\" \"$o\" \"$spanb\")")
    a("  newp=$(printf '%s' \"$g\" | cut -c1-$ln)")
    a("  [ \"$newp\" = \"$new\" ] && return 0")
    a("  oldp=$(printf '%s' \"$g\" | cut -c1-$lo)")
    a("  [ \"$oldp\" = \"$old\" ] && return 0")
    a("  say \"MISMATCH $id old=$old new=$new got=$g\"; return 1")
    a("}")
    a("BAD=0")
    a("say '--- 阶段 1/3：全量字节预检 ---'")
    for i, p in enumerate(patches):
        copy = FILES[p["file"]][0]
        a('check_one %s %s %d %s %s || BAD=$((BAD+1))' % (
            sh_quote("%s#%d" % (p["group"], i)), sh_quote(copy), p["off"],
            p["old"].lower(), p["new"].lower()))
    a("if [ $BAD != 0 ]; then say \"预检失败 $BAD 条，已中止，未写入任何字节\"; say 'ATOM30012_ABORT_PRECHECK'; exit 9; fi")
    a("say '预检通过：%d 条全部匹配 old 或 already-new'" % len(patches))
    a("")
    # 逐条写入 + 回读 + 逆序回滚
    a("write_one(){")
    a("  id=$1; c=$2; o=$3; old=$4; new=$5")
    a("  lo=${#old}; ln=${#new}; lob=$((lo/2)); lnb=$((ln/2)); if [ $lnb -gt $lob ]; then spanb=$lnb; else spanb=$lob; fi")
    a("  g=$(getb \"$c\" \"$o\" \"$spanb\")")
    a("  newp=$(printf '%s' \"$g\" | cut -c1-$ln)")
    a("  if [ \"$newp\" = \"$new\" ]; then say \"SKIP $id already-new\"; return 0; fi")
    a("  oldp=$(printf '%s' \"$g\" | cut -c1-$lo)")
    a("  if [ \"$oldp\" != \"$old\" ]; then say \"FAIL $id old-mismatch got=$g\"; return 1; fi")
    a("  putb \"$c\" \"$o\" \"$lnb\" \"$new\"")
    a("  g2=$(getb \"$c\" \"$o\" \"$lnb\")")
    a("  if [ \"$g2\" != \"$new\" ]; then say \"FAIL $id verify got=$g2\"; putb \"$c\" \"$o\" \"$spanb\" \"$g\"; return 1; fi")
    a("  echo \"$c|$o|$spanb|$g\" >> $RB")
    a("  return 0")
    a("}")
    a("rollback(){")
    a("  say \"ROLLBACK begin ($(wc -l < $RB 2>/dev/null) sites)\"")
    a("  awk '{l[NR]=$0} END{for(i=NR;i>0;i--) print l[i]}' $RB | while IFS='|' read -r c o l old; do putb \"$c\" \"$o\" \"$l\" \"$old\"; say \"  restored $c@$o\"; done")
    a("  say 'ROLLBACK done'")
    a("}")
    a("sv stop qtcar-carserver 2>/dev/null || true")
    a("say '--- 阶段 2/3：逐条写入并回读 ---'")
    a("FAILED=0; WRITTEN=0")
    for i, p in enumerate(patches):
        copy = FILES[p["file"]][0]
        a('write_one %s %s %d %s %s || FAILED=1' % (
            sh_quote("%s#%d" % (p["group"], i)), sh_quote(copy), p["off"],
            p["old"].lower(), p["new"].lower()))
        a('[ $FAILED = 0 ] || break')
        a('WRITTEN=$((WRITTEN+1))')
    a("if [ $FAILED != 0 ]; then rollback; say 'ATOM30012_ABORT_WRITE'; rm -f $RB; exit 9; fi")
    a("say \"写入完成：$WRITTEN 条写/跳过，全部回读一致\"")
    a("")
    # bind 挂载 + 重启服务
    a("say '--- 阶段 3/3：bind 挂载 + 重启 UI 服务 ---'")
    for f, (copy, target, _svc, _mode, _alts) in FILES.items():
        a("I=$(stat -c '%%d:%%i' %s 2>/dev/null); J=$(stat -c '%%d:%%i' %s 2>/dev/null); " % (sh_quote(target), sh_quote(copy)) +
          "if awk -v t=%s '$2==t' /proc/mounts 2>/dev/null | grep -q . && [ -n \"$I\" ] && [ \"$I\" = \"$J\" ]; then say 'mount-skip %s'; else " % (sh_quote(target), f) +
          "if awk -v t=%s '$2==t' /proc/mounts 2>/dev/null | grep -q .; then i=0; while [ $i -lt 8 ] && [ \"$(awk -v t=%s '$2==t' /proc/mounts 2>/dev/null | wc -l | tr -d ' ')\" != 0 ]; do umount %s 2>/dev/null || umount -l %s 2>/dev/null; sleep 1; i=$((i+1)); done; fi; " % (
              sh_quote(target), sh_quote(target), sh_quote(target), sh_quote(target)) +
          "if mount --bind %s %s && mount -o remount,bind,exec,nosuid,nodev %s; then say 'mount-ok %s'; else umount %s 2>/dev/null; say 'mount-FAIL %s'; fi; fi" % (
              sh_quote(copy), sh_quote(target), sh_quote(target), f, sh_quote(target), f))
    a("sv restart qtcar 2>/dev/null || sv start qtcar 2>/dev/null || true")
    a("sv restart qtcar-vehicle 2>/dev/null || sv start qtcar-vehicle 2>/dev/null || true")
    a("sv restart qtcar-carserver 2>/dev/null || sv start qtcar-carserver 2>/dev/null || true")
    a("sdv GUI_autoshiftDR true 2>/dev/null || true")
    a("sdv VAPI_smartShiftStatus Enabled 2>/dev/null || true")
    a("mkdir -p /tmp/dashcam")
    a(": > /tmp/dashcam/remote_dashcam_enabled; : > /tmp/dashcam/remote_photobooth_enabled")
    a("chmod 770 /tmp/dashcam/remote_dashcam_enabled /tmp/dashcam/remote_photobooth_enabled 2>/dev/null || true")
    a("chown tesla:tesla /tmp/dashcam/remote_dashcam_enabled /tmp/dashcam/remote_photobooth_enabled 2>/dev/null || true")
    a("for k in FEATURE_CamViewerServiceEnabled GUI_CamViewerServiceEnabled GUI_mobileCameraAccessEnabled GUI_mobileAccessEnabled FEATURE_webcamEnabled; do sdv \"$k\" true 2>/dev/null || true; done")
    a("sleep 3")
    a("rm -f $RB")
    a("say '=== 写入后全量回读 ==='")
    a("BAD2=0")
    for i, p in enumerate(patches):
        copy = FILES[p["file"]][0]
        a('check_one %s %s %d %s %s || BAD2=$((BAD2+1))' % (
            sh_quote("%s#%d" % (p["group"], i)), sh_quote(copy), p["off"],
            p["old"].lower(), p["new"].lower()))
    a("if [ $BAD2 != 0 ]; then say \"回读不一致 $BAD2 条\"; say 'ATOM30012_FAIL_VERIFY'; exit 5; fi")
    a("say 'ATOM30012_OK %d/%d 全部回读一致'" % (len(patches), len(patches)))
    return "\n".join(L) + "\n"


def main() -> int:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "patches_300_12.json"
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else HERE / "run.sh"
    raw = src.read_bytes()
    sha = hashlib.sha256(raw).hexdigest()
    if sha != EXPECT_SHA256:
        print(f"!! 补丁表 sha256 不符：{sha}（期望 {EXPECT_SHA256}）", file=sys.stderr)
        return 2
    data = json.loads(raw.decode("utf-8"))
    patches = [p for p in data["patches"] if p["group"] in GROUPS]
    if len(patches) != 75:
        print(f"!! 目标补丁数量异常：{len(patches)}（应为 75）", file=sys.stderr)
        return 2
    script = build(patches)
    out.write_text(script, encoding="utf-8")
    print(f"OK: {out}（{len(script)} 字节，{len(patches)} 条补丁）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
