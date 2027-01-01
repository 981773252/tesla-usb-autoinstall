#!/bin/sh
# ATOM30012 overlay · 75 条 300.12 功能补丁，叠加到标准 Box 商店 + AllPlay 完整安装流程
# 改编自 aa8673045-lang/tesla-infoz-30012-revive/scripts/apply-30012-patches.py
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
LOG=/tmp/atom30012.log
: > "$LOG"
say(){ echo "[ATOM30012] $*" | tee -a "$LOG"; }
getb(){ od -An -tx1 -j "$2" -N "$3" "$1" 2>/dev/null | tr -d ' \n'; echo; }
hex2esc(){ echo "$1" | sed 's/../\\x&/g'; }
putb(){ printf '%b' "$(hex2esc "$4")" | dd of="$1" bs=1 seek="$2" conv=notrunc status=none 2>/dev/null; }
for _cg in /sys/fs/cgroup/cgroup.procs /sys/fs/cgroup/memory/cgroup.procs /sys/fs/cgroup/memory/tasks; do
  [ -w "$_cg" ] && echo $$ > "$_cg" 2>/dev/null || true
done
[ -e /sys/kernel/security/xpin/enforce ] && echo 0 > /sys/kernel/security/xpin/enforce 2>/dev/null || true
say '=== ATOM30012 overlay 开始（Box 商店 + AllPlay + 75 条补丁）==='
mkdir -p /var/car-menu
if [ ! -f '/var/car-menu/libGUI.patch' ]; then
  if [ -f '/var/car-menu/stock/libQtCarGUI.so.1.0.0' ]; then cp -f '/var/car-menu/stock/libQtCarGUI.so.1.0.0' '/var/car-menu/libGUI.patch'; else cp -f '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' '/var/car-menu/libGUI.patch'; fi
  chmod 644 '/var/car-menu/libGUI.patch' 2>/dev/null || true
fi
if [ ! -f '/var/car-menu/libVAPI.patch' ]; then
  if [ -f '/var/car-menu/stock/libQtCarVAPI.so.1.0.0' ]; then cp -f '/var/car-menu/stock/libQtCarVAPI.so.1.0.0' '/var/car-menu/libVAPI.patch'; else cp -f '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' '/var/car-menu/libVAPI.patch'; fi
  chmod 644 '/var/car-menu/libVAPI.patch' 2>/dev/null || true
fi
if [ ! -f '/var/car-menu/libUtils.patch' ]; then
  if [ -f '/var/car-menu/stock/libQtCarUtils.so.1.0.0' ]; then cp -f '/var/car-menu/stock/libQtCarUtils.so.1.0.0' '/var/car-menu/libUtils.patch'; else cp -f '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' '/var/car-menu/libUtils.patch'; fi
  chmod 644 '/var/car-menu/libUtils.patch' 2>/dev/null || true
fi
if [ ! -f '/var/car-menu/QtCarServer.patch' ]; then
  if [ -f '/var/car-menu/stock/QtCarServer' ]; then cp -f '/var/car-menu/stock/QtCarServer' '/var/car-menu/QtCarServer.patch'; else cp -f '/usr/tesla/UI/bin/QtCarServer' '/var/car-menu/QtCarServer.patch'; fi
  chmod 644 '/var/car-menu/QtCarServer.patch' 2>/dev/null || true
fi
APPLIED=0; ALREADY=0; CONFLICT=0; VERIFY_BAD=0
apply_one(){
  id=$1; c=$2; o=$3; old=$4; new=$5
  lo=${#old}; ln=${#new}; lob=$((lo/2)); lnb=$((ln/2)); if [ $lnb -gt $lob ]; then spanb=$lnb; else spanb=$lob; fi
  g=$(getb "$c" "$o" "$spanb")
  newp=$(printf '%s' "$g" | cut -c1-$ln)
  if [ "$newp" = "$new" ]; then ALREADY=$((ALREADY+1)); return 0; fi
  oldp=$(printf '%s' "$g" | cut -c1-$lo)
  if [ "$oldp" != "$old" ]; then say "CONFLICT $id got=$g（标准功能补丁已改此位，跳过）"; CONFLICT=$((CONFLICT+1)); return 0; fi
  putb "$c" "$o" "$lnb" "$new"
  g2=$(getb "$c" "$o" "$lnb")
  if [ "$g2" != "$new" ]; then say "VERIFY-FAIL $id got=$g2"; putb "$c" "$o" "$lnb" "$old"; VERIFY_BAD=$((VERIFY_BAD+1)); return 0; fi
  APPLIED=$((APPLIED+1))
  return 0
}
apply_one 'vent-intro#0' '/var/car-menu/libGUI.patch' 63931344 e9 b001c39090
apply_one 'vent-intro#1' '/var/car-menu/libGUI.patch' 63828496 55534883 b001c39090
apply_one 'theater-video#2' '/var/car-menu/libGUI.patch' 47276720 415455534883ec2064488b b001c39090909090909090909090
apply_one 'theater-video#3' '/var/car-menu/libGUI.patch' 53520176 4156534883ec b801000000c3
apply_one 'theater-video#4' '/var/car-menu/libGUI.patch' 63842880 4156534883ec28 b001c3909090
apply_one 'webcam-unlock#5' '/var/car-menu/libGUI.patch' 55732208 4883ec08e8 b001c39090
apply_one 'webcam-unlock#6' '/var/car-menu/libGUI.patch' 63903152 55534883ec b001c39090
apply_one 'webcam-unlock#7' '/var/car-menu/libGUI.patch' 63903552 4156534883 b001c39090
apply_one 'webcam-unlock#8' '/var/car-menu/libGUI.patch' 63858208 55534883ec b001c39090
apply_one 'webcam-unlock#9' '/var/car-menu/libGUI.patch' 63858336 55534883ec b001c39090
apply_one 'webcam-unlock#10' '/var/car-menu/libGUI.patch' 63903280 55534883ec b001c39090
apply_one 'webcam-unlock#11' '/var/car-menu/libGUI.patch' 63903920 4154554531 b000c39090
apply_one 'webcam-unlock#12' '/var/car-menu/libGUI.patch' 63953664 4883ec08e8 b001c39090
apply_one 'webcam-unlock#13' '/var/car-menu/libGUI.patch' 63953712 4883ec08e8 b001c39090
apply_one 'webcam-unlock#14' '/var/car-menu/libGUI.patch' 63902304 e9 b001c39090
apply_one 'webcam-unlock#15' '/var/car-menu/libGUI.patch' 63856848 e9 b001c39090
apply_one 'webcam-unlock#16' '/var/car-menu/libGUI.patch' 63858864 e9 b001c39090
apply_one 'webcam-unlock#17' '/var/car-menu/libVAPI.patch' 7613104 55534883ec b001c39090
apply_one 'webcam-unlock#18' '/var/car-menu/libVAPI.patch' 7613504 4156534883 b001c39090
apply_one 'webcam-unlock#19' '/var/car-menu/libVAPI.patch' 7568160 55534883ec b001c39090
apply_one 'webcam-unlock#20' '/var/car-menu/libVAPI.patch' 7568288 55534883ec b001c39090
apply_one 'webcam-unlock#21' '/var/car-menu/libVAPI.patch' 7613232 55534883ec b001c39090
apply_one 'webcam-unlock#22' '/var/car-menu/libVAPI.patch' 7613872 4154554531 b000c39090
apply_one 'webcam-unlock#23' '/var/car-menu/libVAPI.patch' 7663616 4883ec08e8 b001c39090
apply_one 'webcam-unlock#24' '/var/car-menu/libVAPI.patch' 7663664 4883ec08e8 b001c39090
apply_one 'webcam-unlock#25' '/var/car-menu/libVAPI.patch' 7612256 e9 b001c39090
apply_one 'webcam-unlock#26' '/var/car-menu/libVAPI.patch' 7566800 e9 b001c39090
apply_one 'webcam-unlock#27' '/var/car-menu/libVAPI.patch' 7568816 e9 b001c39090
apply_one 'webcam-unlock#28' '/var/car-menu/QtCarServer.patch' 12733312 55534883ec b001c39090
apply_one 'webcam-unlock#29' '/var/car-menu/QtCarServer.patch' 12733840 4154555348 b001c39090
apply_one 'webcam-unlock#30' '/var/car-menu/QtCarServer.patch' 12682816 55534883ec b001c39090
apply_one 'webcam-unlock#31' '/var/car-menu/QtCarServer.patch' 12683120 5553488d35 b001c39090
apply_one 'webcam-unlock#32' '/var/car-menu/QtCarServer.patch' 12733568 55534883ec b001c39090
apply_one 'webcam-unlock#33' '/var/car-menu/QtCarServer.patch' 12734256 5553488d35 b000c39090
apply_one 'webcam-unlock#34' '/var/car-menu/QtCarServer.patch' 12793072 4154555348 b001c39090
apply_one 'webcam-unlock#35' '/var/car-menu/QtCarServer.patch' 12793328 55534883ec b001c39090
apply_one 'webcam-unlock#36' '/var/car-menu/QtCarServer.patch' 12731984 4154555348 b001c39090
apply_one 'webcam-unlock#37' '/var/car-menu/QtCarServer.patch' 12680928 4154555348 b001c39090
apply_one 'webcam-unlock#38' '/var/car-menu/QtCarServer.patch' 12683872 4154555348 b001c39090
apply_one 'drive-modes-tlssc#39' '/var/car-menu/libGUI.patch' 63987968 55534883ec28 b001c3909090
apply_one 'drive-modes-tlssc#40' '/var/car-menu/libGUI.patch' 63988144 415455534883ec20 b001c39090909090
apply_one 'drive-modes-tlssc#41' '/var/car-menu/libGUI.patch' 63988320 4883ec08 b001c390
apply_one 'drive-modes-tlssc#42' '/var/car-menu/libGUI.patch' 63855664 55534883ec28 b001c3909090
apply_one 'drive-modes-tlssc#43' '/var/car-menu/libVAPI.patch' 7697920 55534883ec28 b001c3909090
apply_one 'drive-modes-tlssc#44' '/var/car-menu/libVAPI.patch' 7698096 415455534883ec20 b001c39090909090
apply_one 'drive-modes-tlssc#45' '/var/car-menu/libVAPI.patch' 7698272 4883ec08 b001c390
apply_one 'drive-modes-tlssc#46' '/var/car-menu/libVAPI.patch' 7565616 55534883ec28 b001c3909090
apply_one 'drive-modes-tlssc#47' '/var/car-menu/libVAPI.patch' 7667488 4883ec08 b001c390
apply_one 'drive-modes-tlssc#48' '/var/car-menu/libGUI.patch' 64081547 48 68
apply_one 'drive-modes-tlssc#49' '/var/car-menu/libGUI.patch' 63850464 4883ec08 b001c390
apply_one 'drive-modes-tlssc#50' '/var/car-menu/libGUI.patch' 63850512 55534883 b001c390
apply_one 'drive-modes-tlssc#51' '/var/car-menu/libVAPI.patch' 7560416 4883ec08 b001c390
apply_one 'drive-modes-tlssc#52' '/var/car-menu/libVAPI.patch' 7560464 55534883 b001c390
apply_one 'drive-modes-tlssc#53' '/var/car-menu/libVAPI.patch' 7901637 83e07f 83c880
apply_one 'drive-modes-tlssc#54' '/var/car-menu/libVAPI.patch' 7933774 83e001 31c090
apply_one 'drive-modes-tlssc#55' '/var/car-menu/libVAPI.patch' 10068871 0f85e3000000 909090909090
apply_one 'drive-modes-tlssc#56' '/var/car-menu/libVAPI.patch' 10070931 f9f23e00 011e3f00
apply_one 'drive-modes-tlssc#57' '/var/car-menu/libGUI.patch' 66724381 0f85bd000000 909090909090
apply_one 'drive-modes-tlssc#58' '/var/car-menu/libGUI.patch' 66724453 e8c6503bfe e9e9020000
apply_one 'drive-modes-tlssc#59' '/var/car-menu/libGUI.patch' 66630330 be03000000 be02000000
apply_one 'drive-modes-tlssc#60' '/var/car-menu/libGUI.patch' 66630384 400fb6f68d4602c3 b8020000009090c3
apply_one 'drive-modes-tlssc#61' '/var/car-menu/libGUI.patch' 68896799 e8dc3a1afe b801000000
apply_one 'drive-modes-tlssc#62' '/var/car-menu/libGUI.patch' 68900002 e8592e1afe b801000000
apply_one 'smart-summon-utils#63' '/var/car-menu/libGUI.patch' 47448929 c5f857c06685c90f85b2010000c5fa114318 c7431800007a449090909090909090909090
apply_one 'smart-summon-utils#64' '/var/car-menu/libGUI.patch' 47448961 c5f857c06685c90f8582010000c5fa11431c c7431c00007a449090909090909090909090
apply_one 'smart-summon-utils#65' '/var/car-menu/libUtils.patch' 4706215 e8a474e3ff b801000000
apply_one 'theater-video#66' '/var/car-menu/libGUI.patch' 48190834 e8690956ff b801000000
apply_one 'theater-video#67' '/var/car-menu/libGUI.patch' 48190971 e8e00856ff b801000000
apply_one 'theater-video#68' '/var/car-menu/libGUI.patch' 48190993 e8ca0856ff b801000000
apply_one 'theater-video#69' '/var/car-menu/libGUI.patch' 48191269 e8b60756ff b801000000
apply_one 'theater-video#70' '/var/car-menu/libGUI.patch' 48192264 e8d30356ff b801000000
apply_one 'theater-video#71' '/var/car-menu/libGUI.patch' 48046378 e8913d58ff 31c0909090
apply_one 'theater-video#72' '/var/car-menu/libGUI.patch' 48046941 e85e3b58ff 31c0909090
apply_one 'theater-video#73' '/var/car-menu/libGUI.patch' 48046949 7504 eb59
apply_one 'theater-video#74' '/var/car-menu/libGUI.patch' 48192517 e8d61456ff e8b61456ff
say "ATOM30012_DONE applied=$APPLIED already=$ALREADY conflict=$CONFLICT verify_fail=$VERIFY_BAD total=75"
[ $VERIFY_BAD = 0 ] || exit 5
exit 0
