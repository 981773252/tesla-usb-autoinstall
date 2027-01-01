阿童木 · 2026.26.300.12 完整补丁盘
====================================

本栏 = 「300.12 LVM 完整离线安装负载」+「阿童木 75 条 300.12 字节补丁」。

包含内容（与「新固件 · 2026.26.300.12 / LVM 触发方式」完全一致，再叠加补丁）：
  1. PlaidBox（Box 商店）官方离线安装包 v2.9.9（保留 ECDSA P-256 验签）
  2. 6 个商店离线应用包 + 自定义车模 / SR 显示增强 + 图标同步
  3. AllPlay 无线 CarPlay（taylorosie13 upstream v2026.26.300.12-wired.1，含根 cgroup 逃逸）
  4. 标准功能补丁（自动换挡 / 召唤 / 哨兵 / 观影 / 喇叭 / 远光灯 / 实时摄像头等）
  5. 阿童木 75 条 300.12 功能补丁（cos003 移植表：
     drive-modes-tlssc / webcam-unlock / theater-video / smart-summon-utils / vent-intro）

工作流程：
  - 车机 P 档驻车、屏幕亮着 → 插上做好的 U 盘并保持插着（不用拔）
  - 阶段 01：释放离线负载；阶段 02：安装 Box 商店与离线应用包
  - 阶段 03：标准功能补丁（自动重定位偏移）
  - 阶段 03.5：执行 atom_patches.sh，逐条 od 校验 → dd 写入 /var/car-menu/*.patch → 回读；
    若某条偏移与标准补丁重叠（old/new 均不匹配），记 CONFLICT 跳过该条，不中止安装
  - 阶段 05：AllPlay 300.12 官方预编译包就位
  - 最后 autorestore.sh 统一 bind 挂载 4 个库/程序 + 只重启一次 UI（不反复转 T 标）
  - 根 cgroup 逃逸（v2 + v1）在 run.sh / autorestore.sh / restart_media.sh 顶部执行，
    避免 U 盘触发链继承 /udevd 200MB 内存上限导致 CarPlay 黑屏

日志与校验：
  - 车机安装日志：/home/tesla/u/install.log、/tmp/atom30012.log
  - 阿童木补丁完成标记：ATOM30012_DONE applied=N already=N conflict=N verify_fail=0 total=75
  - U 盘插回电脑，在本栏点「读取车机安装结果」/「校验 U 盘镜像」

补丁表来源：cos003/tesla-infoz-300.12-mod（patches_300_12.json，sha256
32563a32d52401362f75cb6a74ef048ee75621b46ae264408eedff14c7ceedc9）；
机制参考：aa8673045-lang/tesla-infoz-30012-revive。

镜像约 480MB（128MiB LVM PV 基底 + 约 347MB 离线负载），建议 1GB 以上 U 盘。
