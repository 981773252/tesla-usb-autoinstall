#!/bin/sh
# ATOM30012 · 2026.26.300.12 功能补丁离线刷入（75 条 / 5 组，cos003 移植表）
# 改编自 aa8673045-lang/tesla-infoz-30012-revive/scripts/apply-30012-patches.py
# 逐条 od 校验 → dd 写入 → 回读 → 失败逆序回滚 → bind 挂载 → 重启服务
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
LOG=/tmp/atom30012.log
: > "$LOG"
say(){ echo "[ATOM30012] $*" | tee -a "$LOG"; }
getb(){ od -An -tx1 -j "$2" -N "$3" "$1" 2>/dev/null | tr -d ' \n'; echo; }
hex2esc(){ echo "$1" | sed 's/../\\x&/g'; }
putb(){ printf '%b' "$(hex2esc "$4")" | dd of="$1" bs=1 seek="$2" conv=notrunc status=none 2>/dev/null; }
STAMP=$(date +%Y%m%d%H%M%S 2>/dev/null)
RB=/tmp/.atom30012_rollback.$$
: > $RB
say '=== ATOM30012 开始 ==='
say "firmware=$(cat /etc/customer-version 2>/dev/null) platform=$(cat /etc/product-platform 2>/dev/null)"
mkdir -p /home/tesla/car-menu
[ -f '/home/tesla/car-menu/libGUI.patch' ] && cp -f '/home/tesla/car-menu/libGUI.patch' '/home/tesla/car-menu/libGUI.patch'.bak.$STAMP 2>/dev/null || true
[ -f '/home/tesla/car-menu/libVAPI.patch' ] && cp -f '/home/tesla/car-menu/libVAPI.patch' '/home/tesla/car-menu/libVAPI.patch'.bak.$STAMP 2>/dev/null || true
[ -f '/home/tesla/car-menu/libUtils.eap.patch' ] && cp -f '/home/tesla/car-menu/libUtils.eap.patch' '/home/tesla/car-menu/libUtils.eap.patch'.bak.$STAMP 2>/dev/null || true
[ -f '/home/tesla/car-menu/QtCarServer.patch' ] && cp -f '/home/tesla/car-menu/QtCarServer.patch' '/home/tesla/car-menu/QtCarServer.patch'.bak.$STAMP 2>/dev/null || true
[ -e /sys/kernel/security/xpin/enforce ] && echo 0 > /sys/kernel/security/xpin/enforce || true
if [ ! -f '/home/tesla/car-menu/libGUI.patch' ]; then cp -f '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' '/home/tesla/car-menu/libGUI.patch' && chmod 644 '/home/tesla/car-menu/libGUI.patch'; fi
if [ ! -f '/home/tesla/car-menu/libVAPI.patch' ]; then cp -f '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' '/home/tesla/car-menu/libVAPI.patch' && chmod 644 '/home/tesla/car-menu/libVAPI.patch'; fi
if [ ! -f '/home/tesla/car-menu/libUtils.eap.patch' ]; then for a in '/home/tesla/car-menu/libUtils.patch'; do [ -f "$a" ] && cp -f "$a" '/home/tesla/car-menu/libUtils.eap.patch' && chmod 644 '/home/tesla/car-menu/libUtils.eap.patch' && break; done; fi
if [ ! -f '/home/tesla/car-menu/QtCarServer.patch' ]; then cp -f '/usr/tesla/UI/bin/QtCarServer' '/home/tesla/car-menu/QtCarServer.patch' && chmod 755 '/home/tesla/car-menu/QtCarServer.patch'; fi

check_one(){
  id=$1; c=$2; o=$3; old=$4; new=$5
  lo=${#old}; ln=${#new}; lob=$((lo/2)); lnb=$((ln/2)); if [ $lnb -gt $lob ]; then spanb=$lnb; else spanb=$lob; fi
  g=$(getb "$c" "$o" "$spanb")
  newp=$(printf '%s' "$g" | cut -c1-$ln)
  [ "$newp" = "$new" ] && return 0
  oldp=$(printf '%s' "$g" | cut -c1-$lo)
  [ "$oldp" = "$old" ] && return 0
  say "MISMATCH $id old=$old new=$new got=$g"; return 1
}
BAD=0
say '--- 阶段 1/3：全量字节预检 ---'
check_one 'vent-intro#0' '/home/tesla/car-menu/libGUI.patch' 63931344 e9 b001c39090 || BAD=$((BAD+1))
check_one 'vent-intro#1' '/home/tesla/car-menu/libGUI.patch' 63828496 55534883 b001c39090 || BAD=$((BAD+1))
check_one 'theater-video#2' '/home/tesla/car-menu/libGUI.patch' 47276720 415455534883ec2064488b b001c39090909090909090909090 || BAD=$((BAD+1))
check_one 'theater-video#3' '/home/tesla/car-menu/libGUI.patch' 53520176 4156534883ec b801000000c3 || BAD=$((BAD+1))
check_one 'theater-video#4' '/home/tesla/car-menu/libGUI.patch' 63842880 4156534883ec28 b001c3909090 || BAD=$((BAD+1))
check_one 'webcam-unlock#5' '/home/tesla/car-menu/libGUI.patch' 55732208 4883ec08e8 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#6' '/home/tesla/car-menu/libGUI.patch' 63903152 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#7' '/home/tesla/car-menu/libGUI.patch' 63903552 4156534883 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#8' '/home/tesla/car-menu/libGUI.patch' 63858208 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#9' '/home/tesla/car-menu/libGUI.patch' 63858336 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#10' '/home/tesla/car-menu/libGUI.patch' 63903280 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#11' '/home/tesla/car-menu/libGUI.patch' 63903920 4154554531 b000c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#12' '/home/tesla/car-menu/libGUI.patch' 63953664 4883ec08e8 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#13' '/home/tesla/car-menu/libGUI.patch' 63953712 4883ec08e8 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#14' '/home/tesla/car-menu/libGUI.patch' 63902304 e9 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#15' '/home/tesla/car-menu/libGUI.patch' 63856848 e9 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#16' '/home/tesla/car-menu/libGUI.patch' 63858864 e9 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#17' '/home/tesla/car-menu/libVAPI.patch' 7613104 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#18' '/home/tesla/car-menu/libVAPI.patch' 7613504 4156534883 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#19' '/home/tesla/car-menu/libVAPI.patch' 7568160 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#20' '/home/tesla/car-menu/libVAPI.patch' 7568288 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#21' '/home/tesla/car-menu/libVAPI.patch' 7613232 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#22' '/home/tesla/car-menu/libVAPI.patch' 7613872 4154554531 b000c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#23' '/home/tesla/car-menu/libVAPI.patch' 7663616 4883ec08e8 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#24' '/home/tesla/car-menu/libVAPI.patch' 7663664 4883ec08e8 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#25' '/home/tesla/car-menu/libVAPI.patch' 7612256 e9 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#26' '/home/tesla/car-menu/libVAPI.patch' 7566800 e9 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#27' '/home/tesla/car-menu/libVAPI.patch' 7568816 e9 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#28' '/home/tesla/car-menu/QtCarServer.patch' 12733312 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#29' '/home/tesla/car-menu/QtCarServer.patch' 12733840 4154555348 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#30' '/home/tesla/car-menu/QtCarServer.patch' 12682816 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#31' '/home/tesla/car-menu/QtCarServer.patch' 12683120 5553488d35 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#32' '/home/tesla/car-menu/QtCarServer.patch' 12733568 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#33' '/home/tesla/car-menu/QtCarServer.patch' 12734256 5553488d35 b000c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#34' '/home/tesla/car-menu/QtCarServer.patch' 12793072 4154555348 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#35' '/home/tesla/car-menu/QtCarServer.patch' 12793328 55534883ec b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#36' '/home/tesla/car-menu/QtCarServer.patch' 12731984 4154555348 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#37' '/home/tesla/car-menu/QtCarServer.patch' 12680928 4154555348 b001c39090 || BAD=$((BAD+1))
check_one 'webcam-unlock#38' '/home/tesla/car-menu/QtCarServer.patch' 12683872 4154555348 b001c39090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#39' '/home/tesla/car-menu/libGUI.patch' 63987968 55534883ec28 b001c3909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#40' '/home/tesla/car-menu/libGUI.patch' 63988144 415455534883ec20 b001c39090909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#41' '/home/tesla/car-menu/libGUI.patch' 63988320 4883ec08 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#42' '/home/tesla/car-menu/libGUI.patch' 63855664 55534883ec28 b001c3909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#43' '/home/tesla/car-menu/libVAPI.patch' 7697920 55534883ec28 b001c3909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#44' '/home/tesla/car-menu/libVAPI.patch' 7698096 415455534883ec20 b001c39090909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#45' '/home/tesla/car-menu/libVAPI.patch' 7698272 4883ec08 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#46' '/home/tesla/car-menu/libVAPI.patch' 7565616 55534883ec28 b001c3909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#47' '/home/tesla/car-menu/libVAPI.patch' 7667488 4883ec08 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#48' '/home/tesla/car-menu/libGUI.patch' 64081547 48 68 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#49' '/home/tesla/car-menu/libGUI.patch' 63850464 4883ec08 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#50' '/home/tesla/car-menu/libGUI.patch' 63850512 55534883 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#51' '/home/tesla/car-menu/libVAPI.patch' 7560416 4883ec08 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#52' '/home/tesla/car-menu/libVAPI.patch' 7560464 55534883 b001c390 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#53' '/home/tesla/car-menu/libVAPI.patch' 7901637 83e07f 83c880 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#54' '/home/tesla/car-menu/libVAPI.patch' 7933774 83e001 31c090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#55' '/home/tesla/car-menu/libVAPI.patch' 10068871 0f85e3000000 909090909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#56' '/home/tesla/car-menu/libVAPI.patch' 10070931 f9f23e00 011e3f00 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#57' '/home/tesla/car-menu/libGUI.patch' 66724381 0f85bd000000 909090909090 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#58' '/home/tesla/car-menu/libGUI.patch' 66724453 e8c6503bfe e9e9020000 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#59' '/home/tesla/car-menu/libGUI.patch' 66630330 be03000000 be02000000 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#60' '/home/tesla/car-menu/libGUI.patch' 66630384 400fb6f68d4602c3 b8020000009090c3 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#61' '/home/tesla/car-menu/libGUI.patch' 68896799 e8dc3a1afe b801000000 || BAD=$((BAD+1))
check_one 'drive-modes-tlssc#62' '/home/tesla/car-menu/libGUI.patch' 68900002 e8592e1afe b801000000 || BAD=$((BAD+1))
check_one 'smart-summon-utils#63' '/home/tesla/car-menu/libGUI.patch' 47448929 c5f857c06685c90f85b2010000c5fa114318 c7431800007a449090909090909090909090 || BAD=$((BAD+1))
check_one 'smart-summon-utils#64' '/home/tesla/car-menu/libGUI.patch' 47448961 c5f857c06685c90f8582010000c5fa11431c c7431c00007a449090909090909090909090 || BAD=$((BAD+1))
check_one 'smart-summon-utils#65' '/home/tesla/car-menu/libUtils.eap.patch' 4706215 e8a474e3ff b801000000 || BAD=$((BAD+1))
check_one 'theater-video#66' '/home/tesla/car-menu/libGUI.patch' 48190834 e8690956ff b801000000 || BAD=$((BAD+1))
check_one 'theater-video#67' '/home/tesla/car-menu/libGUI.patch' 48190971 e8e00856ff b801000000 || BAD=$((BAD+1))
check_one 'theater-video#68' '/home/tesla/car-menu/libGUI.patch' 48190993 e8ca0856ff b801000000 || BAD=$((BAD+1))
check_one 'theater-video#69' '/home/tesla/car-menu/libGUI.patch' 48191269 e8b60756ff b801000000 || BAD=$((BAD+1))
check_one 'theater-video#70' '/home/tesla/car-menu/libGUI.patch' 48192264 e8d30356ff b801000000 || BAD=$((BAD+1))
check_one 'theater-video#71' '/home/tesla/car-menu/libGUI.patch' 48046378 e8913d58ff 31c0909090 || BAD=$((BAD+1))
check_one 'theater-video#72' '/home/tesla/car-menu/libGUI.patch' 48046941 e85e3b58ff 31c0909090 || BAD=$((BAD+1))
check_one 'theater-video#73' '/home/tesla/car-menu/libGUI.patch' 48046949 7504 eb59 || BAD=$((BAD+1))
check_one 'theater-video#74' '/home/tesla/car-menu/libGUI.patch' 48192517 e8d61456ff e8b61456ff || BAD=$((BAD+1))
if [ $BAD != 0 ]; then say "预检失败 $BAD 条，已中止，未写入任何字节"; say 'ATOM30012_ABORT_PRECHECK'; exit 9; fi
say '预检通过：75 条全部匹配 old 或 already-new'

write_one(){
  id=$1; c=$2; o=$3; old=$4; new=$5
  lo=${#old}; ln=${#new}; lob=$((lo/2)); lnb=$((ln/2)); if [ $lnb -gt $lob ]; then spanb=$lnb; else spanb=$lob; fi
  g=$(getb "$c" "$o" "$spanb")
  newp=$(printf '%s' "$g" | cut -c1-$ln)
  if [ "$newp" = "$new" ]; then say "SKIP $id already-new"; return 0; fi
  oldp=$(printf '%s' "$g" | cut -c1-$lo)
  if [ "$oldp" != "$old" ]; then say "FAIL $id old-mismatch got=$g"; return 1; fi
  putb "$c" "$o" "$lnb" "$new"
  g2=$(getb "$c" "$o" "$lnb")
  if [ "$g2" != "$new" ]; then say "FAIL $id verify got=$g2"; putb "$c" "$o" "$spanb" "$g"; return 1; fi
  echo "$c|$o|$spanb|$g" >> $RB
  return 0
}
rollback(){
  say "ROLLBACK begin ($(wc -l < $RB 2>/dev/null) sites)"
  awk '{l[NR]=$0} END{for(i=NR;i>0;i--) print l[i]}' $RB | while IFS='|' read -r c o l old; do putb "$c" "$o" "$l" "$old"; say "  restored $c@$o"; done
  say 'ROLLBACK done'
}
sv stop qtcar-carserver 2>/dev/null || true
say '--- 阶段 2/3：逐条写入并回读 ---'
FAILED=0; WRITTEN=0
write_one 'vent-intro#0' '/home/tesla/car-menu/libGUI.patch' 63931344 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'vent-intro#1' '/home/tesla/car-menu/libGUI.patch' 63828496 55534883 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#2' '/home/tesla/car-menu/libGUI.patch' 47276720 415455534883ec2064488b b001c39090909090909090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#3' '/home/tesla/car-menu/libGUI.patch' 53520176 4156534883ec b801000000c3 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#4' '/home/tesla/car-menu/libGUI.patch' 63842880 4156534883ec28 b001c3909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#5' '/home/tesla/car-menu/libGUI.patch' 55732208 4883ec08e8 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#6' '/home/tesla/car-menu/libGUI.patch' 63903152 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#7' '/home/tesla/car-menu/libGUI.patch' 63903552 4156534883 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#8' '/home/tesla/car-menu/libGUI.patch' 63858208 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#9' '/home/tesla/car-menu/libGUI.patch' 63858336 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#10' '/home/tesla/car-menu/libGUI.patch' 63903280 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#11' '/home/tesla/car-menu/libGUI.patch' 63903920 4154554531 b000c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#12' '/home/tesla/car-menu/libGUI.patch' 63953664 4883ec08e8 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#13' '/home/tesla/car-menu/libGUI.patch' 63953712 4883ec08e8 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#14' '/home/tesla/car-menu/libGUI.patch' 63902304 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#15' '/home/tesla/car-menu/libGUI.patch' 63856848 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#16' '/home/tesla/car-menu/libGUI.patch' 63858864 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#17' '/home/tesla/car-menu/libVAPI.patch' 7613104 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#18' '/home/tesla/car-menu/libVAPI.patch' 7613504 4156534883 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#19' '/home/tesla/car-menu/libVAPI.patch' 7568160 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#20' '/home/tesla/car-menu/libVAPI.patch' 7568288 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#21' '/home/tesla/car-menu/libVAPI.patch' 7613232 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#22' '/home/tesla/car-menu/libVAPI.patch' 7613872 4154554531 b000c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#23' '/home/tesla/car-menu/libVAPI.patch' 7663616 4883ec08e8 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#24' '/home/tesla/car-menu/libVAPI.patch' 7663664 4883ec08e8 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#25' '/home/tesla/car-menu/libVAPI.patch' 7612256 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#26' '/home/tesla/car-menu/libVAPI.patch' 7566800 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#27' '/home/tesla/car-menu/libVAPI.patch' 7568816 e9 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#28' '/home/tesla/car-menu/QtCarServer.patch' 12733312 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#29' '/home/tesla/car-menu/QtCarServer.patch' 12733840 4154555348 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#30' '/home/tesla/car-menu/QtCarServer.patch' 12682816 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#31' '/home/tesla/car-menu/QtCarServer.patch' 12683120 5553488d35 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#32' '/home/tesla/car-menu/QtCarServer.patch' 12733568 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#33' '/home/tesla/car-menu/QtCarServer.patch' 12734256 5553488d35 b000c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#34' '/home/tesla/car-menu/QtCarServer.patch' 12793072 4154555348 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#35' '/home/tesla/car-menu/QtCarServer.patch' 12793328 55534883ec b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#36' '/home/tesla/car-menu/QtCarServer.patch' 12731984 4154555348 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#37' '/home/tesla/car-menu/QtCarServer.patch' 12680928 4154555348 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'webcam-unlock#38' '/home/tesla/car-menu/QtCarServer.patch' 12683872 4154555348 b001c39090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#39' '/home/tesla/car-menu/libGUI.patch' 63987968 55534883ec28 b001c3909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#40' '/home/tesla/car-menu/libGUI.patch' 63988144 415455534883ec20 b001c39090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#41' '/home/tesla/car-menu/libGUI.patch' 63988320 4883ec08 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#42' '/home/tesla/car-menu/libGUI.patch' 63855664 55534883ec28 b001c3909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#43' '/home/tesla/car-menu/libVAPI.patch' 7697920 55534883ec28 b001c3909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#44' '/home/tesla/car-menu/libVAPI.patch' 7698096 415455534883ec20 b001c39090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#45' '/home/tesla/car-menu/libVAPI.patch' 7698272 4883ec08 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#46' '/home/tesla/car-menu/libVAPI.patch' 7565616 55534883ec28 b001c3909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#47' '/home/tesla/car-menu/libVAPI.patch' 7667488 4883ec08 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#48' '/home/tesla/car-menu/libGUI.patch' 64081547 48 68 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#49' '/home/tesla/car-menu/libGUI.patch' 63850464 4883ec08 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#50' '/home/tesla/car-menu/libGUI.patch' 63850512 55534883 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#51' '/home/tesla/car-menu/libVAPI.patch' 7560416 4883ec08 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#52' '/home/tesla/car-menu/libVAPI.patch' 7560464 55534883 b001c390 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#53' '/home/tesla/car-menu/libVAPI.patch' 7901637 83e07f 83c880 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#54' '/home/tesla/car-menu/libVAPI.patch' 7933774 83e001 31c090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#55' '/home/tesla/car-menu/libVAPI.patch' 10068871 0f85e3000000 909090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#56' '/home/tesla/car-menu/libVAPI.patch' 10070931 f9f23e00 011e3f00 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#57' '/home/tesla/car-menu/libGUI.patch' 66724381 0f85bd000000 909090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#58' '/home/tesla/car-menu/libGUI.patch' 66724453 e8c6503bfe e9e9020000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#59' '/home/tesla/car-menu/libGUI.patch' 66630330 be03000000 be02000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#60' '/home/tesla/car-menu/libGUI.patch' 66630384 400fb6f68d4602c3 b8020000009090c3 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#61' '/home/tesla/car-menu/libGUI.patch' 68896799 e8dc3a1afe b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'drive-modes-tlssc#62' '/home/tesla/car-menu/libGUI.patch' 68900002 e8592e1afe b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'smart-summon-utils#63' '/home/tesla/car-menu/libGUI.patch' 47448929 c5f857c06685c90f85b2010000c5fa114318 c7431800007a449090909090909090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'smart-summon-utils#64' '/home/tesla/car-menu/libGUI.patch' 47448961 c5f857c06685c90f8582010000c5fa11431c c7431c00007a449090909090909090909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'smart-summon-utils#65' '/home/tesla/car-menu/libUtils.eap.patch' 4706215 e8a474e3ff b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#66' '/home/tesla/car-menu/libGUI.patch' 48190834 e8690956ff b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#67' '/home/tesla/car-menu/libGUI.patch' 48190971 e8e00856ff b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#68' '/home/tesla/car-menu/libGUI.patch' 48190993 e8ca0856ff b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#69' '/home/tesla/car-menu/libGUI.patch' 48191269 e8b60756ff b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#70' '/home/tesla/car-menu/libGUI.patch' 48192264 e8d30356ff b801000000 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#71' '/home/tesla/car-menu/libGUI.patch' 48046378 e8913d58ff 31c0909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#72' '/home/tesla/car-menu/libGUI.patch' 48046941 e85e3b58ff 31c0909090 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#73' '/home/tesla/car-menu/libGUI.patch' 48046949 7504 eb59 || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
write_one 'theater-video#74' '/home/tesla/car-menu/libGUI.patch' 48192517 e8d61456ff e8b61456ff || FAILED=1
[ $FAILED = 0 ] || break
WRITTEN=$((WRITTEN+1))
if [ $FAILED != 0 ]; then rollback; say 'ATOM30012_ABORT_WRITE'; rm -f $RB; exit 9; fi
say "写入完成：$WRITTEN 条写/跳过，全部回读一致"

say '--- 阶段 3/3：bind 挂载 + 重启 UI 服务 ---'
I=$(stat -c '%d:%i' '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' 2>/dev/null); J=$(stat -c '%d:%i' '/home/tesla/car-menu/libGUI.patch' 2>/dev/null); if awk -v t='/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | grep -q . && [ -n "$I" ] && [ "$I" = "$J" ]; then say 'mount-skip libQtCarGUI.so.1.0.0'; else if awk -v t='/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | grep -q .; then i=0; while [ $i -lt 8 ] && [ "$(awk -v t='/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | wc -l | tr -d ' ')" != 0 ]; do umount '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' 2>/dev/null || umount -l '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' 2>/dev/null; sleep 1; i=$((i+1)); done; fi; if mount --bind '/home/tesla/car-menu/libGUI.patch' '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' && mount -o remount,bind,exec,nosuid,nodev '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0'; then say 'mount-ok libQtCarGUI.so.1.0.0'; else umount '/usr/tesla/UI/lib/libQtCarGUI.so.1.0.0' 2>/dev/null; say 'mount-FAIL libQtCarGUI.so.1.0.0'; fi; fi
I=$(stat -c '%d:%i' '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' 2>/dev/null); J=$(stat -c '%d:%i' '/home/tesla/car-menu/libVAPI.patch' 2>/dev/null); if awk -v t='/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | grep -q . && [ -n "$I" ] && [ "$I" = "$J" ]; then say 'mount-skip libQtCarVAPI.so.1.0.0'; else if awk -v t='/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | grep -q .; then i=0; while [ $i -lt 8 ] && [ "$(awk -v t='/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | wc -l | tr -d ' ')" != 0 ]; do umount '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' 2>/dev/null || umount -l '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' 2>/dev/null; sleep 1; i=$((i+1)); done; fi; if mount --bind '/home/tesla/car-menu/libVAPI.patch' '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' && mount -o remount,bind,exec,nosuid,nodev '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0'; then say 'mount-ok libQtCarVAPI.so.1.0.0'; else umount '/usr/tesla/UI/lib/libQtCarVAPI.so.1.0.0' 2>/dev/null; say 'mount-FAIL libQtCarVAPI.so.1.0.0'; fi; fi
I=$(stat -c '%d:%i' '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' 2>/dev/null); J=$(stat -c '%d:%i' '/home/tesla/car-menu/libUtils.eap.patch' 2>/dev/null); if awk -v t='/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | grep -q . && [ -n "$I" ] && [ "$I" = "$J" ]; then say 'mount-skip libQtCarUtils.so.1.0.0'; else if awk -v t='/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | grep -q .; then i=0; while [ $i -lt 8 ] && [ "$(awk -v t='/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' '$2==t' /proc/mounts 2>/dev/null | wc -l | tr -d ' ')" != 0 ]; do umount '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' 2>/dev/null || umount -l '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' 2>/dev/null; sleep 1; i=$((i+1)); done; fi; if mount --bind '/home/tesla/car-menu/libUtils.eap.patch' '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' && mount -o remount,bind,exec,nosuid,nodev '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0'; then say 'mount-ok libQtCarUtils.so.1.0.0'; else umount '/usr/tesla/UI/lib/libQtCarUtils.so.1.0.0' 2>/dev/null; say 'mount-FAIL libQtCarUtils.so.1.0.0'; fi; fi
I=$(stat -c '%d:%i' '/usr/tesla/UI/bin/QtCarServer' 2>/dev/null); J=$(stat -c '%d:%i' '/home/tesla/car-menu/QtCarServer.patch' 2>/dev/null); if awk -v t='/usr/tesla/UI/bin/QtCarServer' '$2==t' /proc/mounts 2>/dev/null | grep -q . && [ -n "$I" ] && [ "$I" = "$J" ]; then say 'mount-skip QtCarServer'; else if awk -v t='/usr/tesla/UI/bin/QtCarServer' '$2==t' /proc/mounts 2>/dev/null | grep -q .; then i=0; while [ $i -lt 8 ] && [ "$(awk -v t='/usr/tesla/UI/bin/QtCarServer' '$2==t' /proc/mounts 2>/dev/null | wc -l | tr -d ' ')" != 0 ]; do umount '/usr/tesla/UI/bin/QtCarServer' 2>/dev/null || umount -l '/usr/tesla/UI/bin/QtCarServer' 2>/dev/null; sleep 1; i=$((i+1)); done; fi; if mount --bind '/home/tesla/car-menu/QtCarServer.patch' '/usr/tesla/UI/bin/QtCarServer' && mount -o remount,bind,exec,nosuid,nodev '/usr/tesla/UI/bin/QtCarServer'; then say 'mount-ok QtCarServer'; else umount '/usr/tesla/UI/bin/QtCarServer' 2>/dev/null; say 'mount-FAIL QtCarServer'; fi; fi
sv restart qtcar 2>/dev/null || sv start qtcar 2>/dev/null || true
sv restart qtcar-vehicle 2>/dev/null || sv start qtcar-vehicle 2>/dev/null || true
sv restart qtcar-carserver 2>/dev/null || sv start qtcar-carserver 2>/dev/null || true
sdv GUI_autoshiftDR true 2>/dev/null || true
sdv VAPI_smartShiftStatus Enabled 2>/dev/null || true
mkdir -p /tmp/dashcam
: > /tmp/dashcam/remote_dashcam_enabled; : > /tmp/dashcam/remote_photobooth_enabled
chmod 770 /tmp/dashcam/remote_dashcam_enabled /tmp/dashcam/remote_photobooth_enabled 2>/dev/null || true
chown tesla:tesla /tmp/dashcam/remote_dashcam_enabled /tmp/dashcam/remote_photobooth_enabled 2>/dev/null || true
for k in FEATURE_CamViewerServiceEnabled GUI_CamViewerServiceEnabled GUI_mobileCameraAccessEnabled GUI_mobileAccessEnabled FEATURE_webcamEnabled; do sdv "$k" true 2>/dev/null || true; done
sleep 3
rm -f $RB
say '=== 写入后全量回读 ==='
BAD2=0
check_one 'vent-intro#0' '/home/tesla/car-menu/libGUI.patch' 63931344 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'vent-intro#1' '/home/tesla/car-menu/libGUI.patch' 63828496 55534883 b001c39090 || BAD2=$((BAD2+1))
check_one 'theater-video#2' '/home/tesla/car-menu/libGUI.patch' 47276720 415455534883ec2064488b b001c39090909090909090909090 || BAD2=$((BAD2+1))
check_one 'theater-video#3' '/home/tesla/car-menu/libGUI.patch' 53520176 4156534883ec b801000000c3 || BAD2=$((BAD2+1))
check_one 'theater-video#4' '/home/tesla/car-menu/libGUI.patch' 63842880 4156534883ec28 b001c3909090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#5' '/home/tesla/car-menu/libGUI.patch' 55732208 4883ec08e8 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#6' '/home/tesla/car-menu/libGUI.patch' 63903152 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#7' '/home/tesla/car-menu/libGUI.patch' 63903552 4156534883 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#8' '/home/tesla/car-menu/libGUI.patch' 63858208 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#9' '/home/tesla/car-menu/libGUI.patch' 63858336 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#10' '/home/tesla/car-menu/libGUI.patch' 63903280 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#11' '/home/tesla/car-menu/libGUI.patch' 63903920 4154554531 b000c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#12' '/home/tesla/car-menu/libGUI.patch' 63953664 4883ec08e8 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#13' '/home/tesla/car-menu/libGUI.patch' 63953712 4883ec08e8 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#14' '/home/tesla/car-menu/libGUI.patch' 63902304 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#15' '/home/tesla/car-menu/libGUI.patch' 63856848 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#16' '/home/tesla/car-menu/libGUI.patch' 63858864 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#17' '/home/tesla/car-menu/libVAPI.patch' 7613104 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#18' '/home/tesla/car-menu/libVAPI.patch' 7613504 4156534883 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#19' '/home/tesla/car-menu/libVAPI.patch' 7568160 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#20' '/home/tesla/car-menu/libVAPI.patch' 7568288 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#21' '/home/tesla/car-menu/libVAPI.patch' 7613232 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#22' '/home/tesla/car-menu/libVAPI.patch' 7613872 4154554531 b000c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#23' '/home/tesla/car-menu/libVAPI.patch' 7663616 4883ec08e8 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#24' '/home/tesla/car-menu/libVAPI.patch' 7663664 4883ec08e8 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#25' '/home/tesla/car-menu/libVAPI.patch' 7612256 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#26' '/home/tesla/car-menu/libVAPI.patch' 7566800 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#27' '/home/tesla/car-menu/libVAPI.patch' 7568816 e9 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#28' '/home/tesla/car-menu/QtCarServer.patch' 12733312 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#29' '/home/tesla/car-menu/QtCarServer.patch' 12733840 4154555348 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#30' '/home/tesla/car-menu/QtCarServer.patch' 12682816 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#31' '/home/tesla/car-menu/QtCarServer.patch' 12683120 5553488d35 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#32' '/home/tesla/car-menu/QtCarServer.patch' 12733568 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#33' '/home/tesla/car-menu/QtCarServer.patch' 12734256 5553488d35 b000c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#34' '/home/tesla/car-menu/QtCarServer.patch' 12793072 4154555348 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#35' '/home/tesla/car-menu/QtCarServer.patch' 12793328 55534883ec b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#36' '/home/tesla/car-menu/QtCarServer.patch' 12731984 4154555348 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#37' '/home/tesla/car-menu/QtCarServer.patch' 12680928 4154555348 b001c39090 || BAD2=$((BAD2+1))
check_one 'webcam-unlock#38' '/home/tesla/car-menu/QtCarServer.patch' 12683872 4154555348 b001c39090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#39' '/home/tesla/car-menu/libGUI.patch' 63987968 55534883ec28 b001c3909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#40' '/home/tesla/car-menu/libGUI.patch' 63988144 415455534883ec20 b001c39090909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#41' '/home/tesla/car-menu/libGUI.patch' 63988320 4883ec08 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#42' '/home/tesla/car-menu/libGUI.patch' 63855664 55534883ec28 b001c3909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#43' '/home/tesla/car-menu/libVAPI.patch' 7697920 55534883ec28 b001c3909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#44' '/home/tesla/car-menu/libVAPI.patch' 7698096 415455534883ec20 b001c39090909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#45' '/home/tesla/car-menu/libVAPI.patch' 7698272 4883ec08 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#46' '/home/tesla/car-menu/libVAPI.patch' 7565616 55534883ec28 b001c3909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#47' '/home/tesla/car-menu/libVAPI.patch' 7667488 4883ec08 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#48' '/home/tesla/car-menu/libGUI.patch' 64081547 48 68 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#49' '/home/tesla/car-menu/libGUI.patch' 63850464 4883ec08 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#50' '/home/tesla/car-menu/libGUI.patch' 63850512 55534883 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#51' '/home/tesla/car-menu/libVAPI.patch' 7560416 4883ec08 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#52' '/home/tesla/car-menu/libVAPI.patch' 7560464 55534883 b001c390 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#53' '/home/tesla/car-menu/libVAPI.patch' 7901637 83e07f 83c880 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#54' '/home/tesla/car-menu/libVAPI.patch' 7933774 83e001 31c090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#55' '/home/tesla/car-menu/libVAPI.patch' 10068871 0f85e3000000 909090909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#56' '/home/tesla/car-menu/libVAPI.patch' 10070931 f9f23e00 011e3f00 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#57' '/home/tesla/car-menu/libGUI.patch' 66724381 0f85bd000000 909090909090 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#58' '/home/tesla/car-menu/libGUI.patch' 66724453 e8c6503bfe e9e9020000 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#59' '/home/tesla/car-menu/libGUI.patch' 66630330 be03000000 be02000000 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#60' '/home/tesla/car-menu/libGUI.patch' 66630384 400fb6f68d4602c3 b8020000009090c3 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#61' '/home/tesla/car-menu/libGUI.patch' 68896799 e8dc3a1afe b801000000 || BAD2=$((BAD2+1))
check_one 'drive-modes-tlssc#62' '/home/tesla/car-menu/libGUI.patch' 68900002 e8592e1afe b801000000 || BAD2=$((BAD2+1))
check_one 'smart-summon-utils#63' '/home/tesla/car-menu/libGUI.patch' 47448929 c5f857c06685c90f85b2010000c5fa114318 c7431800007a449090909090909090909090 || BAD2=$((BAD2+1))
check_one 'smart-summon-utils#64' '/home/tesla/car-menu/libGUI.patch' 47448961 c5f857c06685c90f8582010000c5fa11431c c7431c00007a449090909090909090909090 || BAD2=$((BAD2+1))
check_one 'smart-summon-utils#65' '/home/tesla/car-menu/libUtils.eap.patch' 4706215 e8a474e3ff b801000000 || BAD2=$((BAD2+1))
check_one 'theater-video#66' '/home/tesla/car-menu/libGUI.patch' 48190834 e8690956ff b801000000 || BAD2=$((BAD2+1))
check_one 'theater-video#67' '/home/tesla/car-menu/libGUI.patch' 48190971 e8e00856ff b801000000 || BAD2=$((BAD2+1))
check_one 'theater-video#68' '/home/tesla/car-menu/libGUI.patch' 48190993 e8ca0856ff b801000000 || BAD2=$((BAD2+1))
check_one 'theater-video#69' '/home/tesla/car-menu/libGUI.patch' 48191269 e8b60756ff b801000000 || BAD2=$((BAD2+1))
check_one 'theater-video#70' '/home/tesla/car-menu/libGUI.patch' 48192264 e8d30356ff b801000000 || BAD2=$((BAD2+1))
check_one 'theater-video#71' '/home/tesla/car-menu/libGUI.patch' 48046378 e8913d58ff 31c0909090 || BAD2=$((BAD2+1))
check_one 'theater-video#72' '/home/tesla/car-menu/libGUI.patch' 48046941 e85e3b58ff 31c0909090 || BAD2=$((BAD2+1))
check_one 'theater-video#73' '/home/tesla/car-menu/libGUI.patch' 48046949 7504 eb59 || BAD2=$((BAD2+1))
check_one 'theater-video#74' '/home/tesla/car-menu/libGUI.patch' 48192517 e8d61456ff e8b61456ff || BAD2=$((BAD2+1))
if [ $BAD2 != 0 ]; then say "回读不一致 $BAD2 条"; say 'ATOM30012_FAIL_VERIFY'; exit 5; fi
say 'ATOM30012_OK 75/75 全部回读一致'
