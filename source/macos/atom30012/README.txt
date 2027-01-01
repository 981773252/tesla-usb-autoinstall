ATOM30012 · Tesla INFOZ 2026.26.300.12 功能补丁离线刷入盘
================================================================

来源与方法
----------
补丁表：cos003/tesla-infoz-300.12-mod 的 patches_300_12.json
方法参考：aa8673045-lang/tesla-infoz-30012-revive
  - scripts/fetch-patches.sh（补丁表 sha256 校验）
  - scripts/apply-30012-patches.py（75 条逐点校验 / 写入 / 回读 / 逆序回滚）
  - scripts/restore-car.sh（sdv 数据值 + /tmp/dashcam 标志）

包含 5 组 75 条补丁（跳过 ota-hide 与有风险的 fsd-control）：
  drive-modes-tlssc 24 条：加速档位 / 牵引力滑块 / TLSSC / 自动换挡 / AP 限速 / USS 十区
  webcam-unlock     34 条：摄像头 / 远程拍照 / 哨兵预览 / 记录仪
  theater-video     12 条：剧场全档视频 / 挡内全屏 / Boombox 9 处
  smart-summon-utils 3 条：召唤 1000m + 配置变化不重启
  vent-intro         2 条：副驾出风关闭 / 欢迎动画

落点（4 个副本 → /usr/tesla/UI 对应文件，bind 挂载后重启 qtcar 三服务）：
  libQtCarGUI.so.1.0.0  → libGUI.patch
  libQtCarVAPI.so.1.0.0 → libVAPI.patch
  libQtCarUtils.so.1.0.0 → libUtils.eap.patch
  QtCarServer           → QtCarServer.patch

使用方法
--------
1. 用「阿童木 · 300.12 补丁盘」栏制作 U 盘（整盘写入 128MiB LVM 触发镜像）。
2. 车机 P 挡驻车、屏幕亮着 → 插入 U 盘保持插着 → 等约 1~2 分钟。
3. U 盘拔出插回电脑 → 点「读取车机安装结果」查看刷入日志：
   看到 ATOM30012_OK 75/75 即全部回读一致。

安全机制
--------
- 写入前全量 od 逐条校验，任一字节不符立即整批中止，不写任何字节；
- 每条写入后立刻回读校验，失败当场还原并按逆序回滚全部已写；
- 写入前自动备份 /home/tesla/car-menu/*.bak.<时间戳>；
- 仅面向 2026.26.300.12（B_66030），其它固件字节不匹配会自动安全中止。

更新补丁表
----------
1. bash scripts/fetch-patches.sh（从 cos003 上游下载并校验 sha256）
2. python3 gen_atom_runsh.py
3. 重新制作 U 盘
