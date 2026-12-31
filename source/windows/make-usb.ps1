#requires -Version 5.1
<#
  Tesla 离线安装盘制作工具（Windows 网页版本 · 免 Python）
  只用 Windows 自带 PowerShell 5.1：
    启动本地网页 http://127.0.0.1:8799/ -> 网页选 U 盘 -> diskpart 格式化 MBR+FAT32（尾部留未分配）
    -> 拷贝离线负载并逐文件 SHA-256 校验 -> 写入 N-2 触发扇区并回读校验 -> 一键弹出
  参数（一般不用手动传，网页会自动以 -Worker 方式拉起后台任务）：
    -Worker         后台制作进程模式（由网页服务启动）
    -DeviceId N     目标磁盘编号（Get-Disk 的 Number）
    -StatusFile P   任务状态 JSON 路径
#>
param(
    [switch]$Worker,
    [int]$DeviceId = -1,
    [string]$StatusFile = '',
    [string]$Mode = 'n2'
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { $Host.UI.RawUI.WindowTitle = 'Tesla 离线安装盘制作工具' } catch {}

$ScriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$PayloadDir   = Join-Path $ScriptDir 'payload'
$ManifestPath = Join-Path $ScriptDir 'payload_manifest.json'
$PayloadFile  = Join-Path $ScriptDir 'n2_payload.bin'
$LvmDir0      = Join-Path $ScriptDir 'lvm'
$BackupRoot   = Join-Path $ScriptDir 'backups'
$TmpRoot      = $env:TEMP
if (-not $TmpRoot) { $TmpRoot = [System.IO.Path]::GetTempPath() }
$StateDir     = Join-Path $TmpRoot 'tesla-usb-maker'
if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
if (-not $StatusFile) { $StatusFile = Join-Path $StateDir 'job.json' }
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Format-Human([int64]$b) {
    if ($b -ge 1GB) { return ('{0:N1} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N0} MB' -f ($b / 1MB)) }
    return ('{0:N0} KB' -f ($b / 1KB))
}

function Pause-Exit([int]$code) {
    Write-Host ''
    Read-Host '按回车键退出' | Out-Null
    exit $code
}

# ============================================================
# 后台制作进程（-Worker）
# ============================================================
function Invoke-Worker {
    if ($Mode -eq 'lvm') { Invoke-WorkerLvm; return }
    $started = Get-Date
    $script:jobLogs = New-Object System.Collections.ArrayList
    $script:job = [ordered]@{
        state     = 'running'
        mode      = 'n2'
        stage     = 'precheck'
        message   = '正在校验工具文件与负载清单…'
        logs      = @()
        elapsed   = 0
        device_id = ('disk' + $DeviceId)
        result    = $null
        error     = $null
    }

    function Save-Job {
        $script:job.elapsed = [int]((Get-Date) - $started).TotalSeconds
        $script:job.logs = @($script:jobLogs)
        $json = $script:job | ConvertTo-Json -Depth 6
        $tmp = $StatusFile + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, $Utf8NoBom)
        try { Move-Item -LiteralPath $tmp -Destination $StatusFile -Force }
        catch { try { [System.IO.File]::WriteAllText($StatusFile, $json, $Utf8NoBom) } catch {} }
    }

    function Set-Stage([string]$stage, [string]$msg, [string]$logLine) {
        if ($stage) { $script:job.stage = $stage }
        if ($msg) { $script:job.message = $msg }
        if ($logLine) { [void]$script:jobLogs.Add($logLine) }
        Save-Job
    }

    function Add-Log([string]$line) {
        [void]$script:jobLogs.Add($line)
        Save-Job
    }

    try {
        # ---------- 校验工具文件 ----------
        foreach ($p in @($PayloadDir, $ManifestPath, $PayloadFile)) {
            if (-not (Test-Path -LiteralPath $p)) { throw ('缺少文件：' + $p) }
        }
        $payloadBytes = [System.IO.File]::ReadAllBytes($PayloadFile)
        if ($payloadBytes.Length -ne 512) { throw ('n2_payload.bin 必须为 512 字节，实际 ' + $payloadBytes.Length) }
        $manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $fileList = @($manifest.files.PSObject.Properties)
        if ($fileList.Count -lt 3) { throw '负载清单异常（payload_manifest.json）' }
        Add-Log ('负载清单：' + $fileList.Count + ' 个文件 / ' + (Format-Human ([int64]$manifest.total_bytes)) + '，清单时间 ' + [string]$manifest.created_at)

        # ---------- 复核目标磁盘 ----------
        $diskObj = Get-Disk -Number $DeviceId -ErrorAction Stop
        if ($diskObj.BusType -ne 'USB' -or $diskObj.IsSystem -or $diskObj.IsBoot) { throw '所选磁盘不是可用的 USB 外置盘，已拒绝' }
        $totalBytes = [int64]$diskObj.Size
        $sectorSize = [int]$diskObj.LogicalSectorSize
        if ($sectorSize -ne 512) { throw ('该 U 盘逻辑扇区为 ' + $sectorSize + ' 字节，需要 512 字节，已拒绝') }
        if ($totalBytes -lt 256MB -or $totalBytes -gt 512GB) { throw ('该盘容量 ' + (Format-Human $totalBytes) + ' 不在允许范围（256MB~512GB），已拒绝') }
        $totalMb = [int64][math]::Floor($totalBytes / 1MB)
        $partMb = [int64][math]::Min($totalMb - 64, 32000)
        if ($partMb -lt 256) { throw 'U 盘容量过小' }
        Add-Log ('目标磁盘：磁盘 ' + $DeviceId + ' 「' + [string]$diskObj.FriendlyName + '」 ' + (Format-Human $totalBytes))
        Add-Log ('分区方案：MBR + FAT32 ' + $partMb + ' MB，卷标 TESLA，尾部留 ' + ($totalMb - $partMb) + ' MB 未分配（给 N-2 触发扇区）')

        # ---------- 格式化（diskpart） ----------
        Set-Stage 'format' '正在格式化 U 盘（diskpart，约 10~60 秒）…' '开始 diskpart：clean / convert mbr / create partition / format fs=fat32 / assign'
        $dpLines = @(
            ('select disk ' + $DeviceId),
            'clean',
            'convert mbr',
            ('create partition primary size=' + $partMb),
            'format fs=fat32 quick label=TESLA',
            'assign',
            'exit'
        )
        $dpPath = Join-Path $TmpRoot ('tesla_dp_' + [guid]::NewGuid().ToString('N') + '.txt')
        [System.IO.File]::WriteAllText($dpPath, (($dpLines -join "`r`n") + "`r`n"), [System.Text.Encoding]::ASCII)
        $dpCode = 1
        $dpOut = ''
        $oldEap = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $dpOut = (& diskpart /s $dpPath 2>&1 | Out-String)
            $dpCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $oldEap
            Remove-Item -LiteralPath $dpPath -Force -ErrorAction SilentlyContinue
        }
        if ($dpCode -ne 0) {
            if ($dpOut -and $dpOut.Trim()) { Add-Log ($dpOut.Trim()) }
            throw ('diskpart 格式化失败（退出码 ' + $dpCode + '）')
        }
        Add-Log 'diskpart 格式化完成'

        # ---------- 等待盘符 ----------
        Set-Stage 'mount' '等待 U 盘挂载…' ''
        $letter = ''
        $partNo = 1
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Seconds 1
            $p = @(Get-Partition -DiskNumber $DeviceId -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | Sort-Object PartitionNumber)
            if ($p.Count -gt 0) {
                $letter = [string]$p[0].DriveLetter
                $partNo = [int]$p[0].PartitionNumber
                break
            }
        }
        if (-not $letter) { throw '格式化后未找到盘符，请重新插拔 U 盘后再试' }
        $mount = $letter + ':\'
        Add-Log ('U 盘已挂载：' + $mount)

        # ---------- 拷贝负载并逐文件校验 ----------
        Set-Stage 'copy' ('正在复制安装负载并逐文件 SHA-256 校验（' + $fileList.Count + ' 个文件 / ' + (Format-Human ([int64]$manifest.total_bytes)) + '）…') ''
        $idx = 0
        foreach ($prop in $fileList) {
            $idx = $idx + 1
            $rel  = [string]$prop.Name
            $meta = $prop.Value
            $relWin = $rel -replace '/', '\'
            $src = Join-Path $PayloadDir $relWin
            $dst = Join-Path $mount $relWin
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw ('缺少负载文件：' + $rel) }
            $script:job.message = ('正在复制 [' + $idx + '/' + $fileList.Count + '] ' + $rel)
            Save-Job
            $dstDir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }
            Copy-Item -LiteralPath $src -Destination $dst -Force
            $h = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash.ToLower()
            $want = ([string]$meta.sha256).ToLower()
            if ($h -ne $want) { throw ('校验失败：' + $rel + '（复制不完整或 U 盘有问题）') }
            Add-Log ('  [' + $idx + '/' + $fileList.Count + '] ' + $rel + '  OK')
        }

        # ---------- 卸载盘符，写 N-2 扇区 ----------
        Set-Stage 'write_n2' '正在写入 N-2 触发扇区并回读校验…' ''
        try { Remove-PartitionAccessPath -DiskNumber $DeviceId -PartitionNumber $partNo -AccessPath $mount -ErrorAction SilentlyContinue } catch {}
        Start-Sleep -Seconds 2
        $rawPath = '\\.\PhysicalDrive' + $DeviceId
        $fs = $null
        $bdir = ''
        $sector = 0
        $lastErr = ''
        $ok = $false
        for ($attempt = 1; $attempt -le 3 -and -not $ok; $attempt++) {
            try {
                # 缓冲区必须是 512：FileStream 默认 4KB 缓冲，读取磁盘末尾 1024 字节时会多读越界，
                # 报 "The drive cannot find the sector requested"（ERROR_SECTOR_NOT_FOUND）
                $fs = [System.IO.FileStream]::new($rawPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None, 512)
                $totalSectors = [int64][math]::Floor($totalBytes / 512)
                $sector = $totalSectors - 2
                $offset = [int64]($sector * 512)
                Add-Log ('准备写入 N-2 扇区 ' + $sector + '（总扇区 ' + $totalSectors + '，偏移 ' + $offset + '，第 ' + $attempt + ' 次尝试）')

                $orig = New-Object byte[] 512
                [void]$fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
                $read = 0
                while ($read -lt 512) {
                    $n = $fs.Read($orig, $read, 512 - $read)
                    if ($n -le 0) { break }
                    $read = $read + $n
                }
                if ($read -ne 512) { throw ('读取原扇区失败（读到 ' + $read + ' 字节）') }

                $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
                $bdir = Join-Path $BackupRoot ($stamp + '_disk' + $DeviceId)
                if (-not (Test-Path -LiteralPath $bdir)) { New-Item -ItemType Directory -Path $bdir -Force | Out-Null }
                [System.IO.File]::WriteAllBytes((Join-Path $bdir 'original_sector.bin'), $orig)

                [void]$fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
                $fs.Write($payloadBytes, 0, 512)
                $fs.Flush($true)

                $check = New-Object byte[] 512
                [void]$fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
                $read = 0
                while ($read -lt 512) {
                    $n = $fs.Read($check, $read, 512 - $read)
                    if ($n -le 0) { break }
                    $read = $read + $n
                }
                if ($read -ne 512) { throw '回读失败' }
                for ($j = 0; $j -lt 512; $j++) {
                    if ($check[$j] -ne $payloadBytes[$j]) { throw ('回读校验不一致（偏移 ' + $j + '）') }
                }
                $fs.Close()
                $fs = $null
                $ok = $true
            } catch {
                $lastErr = $_.Exception.Message
                if ($fs) { try { $fs.Close() } catch {}; $fs = $null }
                if ($attempt -lt 3) {
                    Add-Log ('第 ' + $attempt + ' 次写入失败：' + $lastErr + '，1.5 秒后重试…')
                    Start-Sleep -Milliseconds 1500
                }
            }
        }
        if (-not $ok) {
            try { Add-PartitionAccessPath -DiskNumber $DeviceId -PartitionNumber $partNo -AssignDriveLetter -ErrorAction SilentlyContinue } catch {}
            throw ('写入 N-2 扇区失败（扇区 ' + $sector + '，共尝试 3 次）：' + $lastErr + '；请关闭资源管理器/杀毒软件的 U 盘扫描，重新插拔 U 盘后再试一次')
        }
        Add-Log ('N-2 触发扇区已写入：扇区 ' + $sector + '（偏移 ' + ($sector * 512) + '），回读 512 字节逐字节一致')
        Add-Log ('原 N-2 扇区已备份：' + $bdir)

        # ---------- 重新挂载 ----------
        Set-Stage 'remount' '重新挂载 U 盘…' ''
        $newMount = $mount
        try {
            Add-PartitionAccessPath -DiskNumber $DeviceId -PartitionNumber $partNo -AssignDriveLetter -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
            $p2 = @(Get-Partition -DiskNumber $DeviceId -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | Sort-Object PartitionNumber)
            if ($p2.Count -gt 0) { $newMount = [string]$p2[0].DriveLetter + ':\' }
        } catch {}
        Add-Log ('U 盘挂载点：' + $newMount)

        $payloadHash = (Get-FileHash -LiteralPath $PayloadFile -Algorithm SHA256).Hash.ToLower()
        $script:job.result = [ordered]@{
            device         = ('disk' + $DeviceId)
            files_copied   = $fileList.Count
            bytes_copied   = [int64]$manifest.total_bytes
            target_sector  = $sector
            backup_file    = $bdir
            mount_point    = $newMount
            payload_sha256 = $payloadHash
        }
        $script:job.state = 'done'
        $script:job.stage = 'done'
        $script:job.message = '制作完成'
        Add-Log '制作完成：MBR + FAT32 分区 + 安装负载（已逐文件校验）+ N-2 触发扇区（已回读校验）'
    } catch {
        $script:job.state = 'error'
        $script:job.error = $_.Exception.Message
        $script:job.message = ('制作失败：' + $_.Exception.Message)
        [void]$script:jobLogs.Add('ERROR: ' + $_.Exception.Message)
        Save-Job
    }
}

# ============================================================
# 新固件（2026.26.300.12）「LVM PV」离线模式
#   整盘 raw 布局（无分区表）：
#     LBA 0       512B loader（lvm pvscan 解析 PV 时由 udev 以 root 执行）
#     LBA 1..20   B_66030 伪造 LVM2 PV 元数据（基底镜像）
#     LBA 131072  agent 脚本（16 扇区，≤8KiB）
#     LBA 131328  车机安装结果状态扇区（agent 回写）
#     LBA 131584  车机安装日志（最多 64KiB，agent 回写）
#     LBA 262144  离线负载 tar（install.sh/bundle(签名) + tesla-autoinstall/…）
# ============================================================
$LvmDir        = Join-Path $ScriptDir 'lvm'
$LvmBaseGz     = Join-Path $LvmDir 'base_128m.img.gz'
$LvmPbDir      = Join-Path $LvmDir 'pb'
$LvmAgentLba   = 131072
$LvmAgentMax   = 8192
$LvmStatusLba  = 131328
$LvmMarkerLba  = 131329
$LvmLogLba     = 131584
$LvmLogMax     = 65536
$LvmPayloadLba = 262144
$LvmOtherRcLba = 262272
$LvmBaseBytes  = 134217728
$LvmPvBlobSha256 = '35b9c58a419de0c1e46089c35027f77d004e9cc3b4de5a1d05a4d6332e19b117'

function Find-TarExe {
    if ($env:OS -eq 'Windows_NT') {
        $t = Join-Path $env:SystemRoot 'System32\tar.exe'
        if (Test-Path -LiteralPath $t) { return $t }
    }
    return 'tar'
}

function Get-LvmLoaderScript([int]$agentBytes) {
    $t = @'
#!/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
D="$0"
[ -b "$D" ] || D=/dev/sda
export D
printf L | dd of="$D" bs=512 seek=131329 conv=notrunc,sync,fsync 2>/dev/null
if [ -x /usr/bin/setsid ];then
  ( dd if="$D" bs=512 skip=131072 count=16 2>/dev/null|head -c @AGENT_BYTES@|/usr/bin/setsid /bin/sh ) </dev/null >/dev/null 2>&1&
else
  ( dd if="$D" bs=512 skip=131072 count=16 2>/dev/null|head -c @AGENT_BYTES@|/bin/sh ) </dev/null >/dev/null 2>&1&
fi
exit 0
'@
    $t = $t.Replace("`r`n", "`n")
    if (-not $t.EndsWith("`n")) { $t += "`n" }
    return $t.Replace('@AGENT_BYTES@', [string]$agentBytes)
}

function Get-LvmAgentScript([int64]$payloadBytes) {
    $t = @'
#!/bin/sh
# TESLA-LVM-USB-AGENT  (Tesla 2026.26.300.12 offline installer: PlaidBox first, then tesla-autoinstall)
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
D="${D:-/dev/sda}"
LOG=/tmp/tesla-lvm-agent.log
STATUS_LBA=@STATUS_LBA@
LOG_LBA=@LOG_LBA@
PAYLOAD_LBA=@PAYLOAD_LBA@
PAYLOAD_BYTES=@PAYLOAD_BYTES@
T=/tmp/tesla-lvm-pb

: > "$LOG"
{
  echo "=== TESLA LVM USB AGENT $(date 2>/dev/null) ==="
  echo "D=$D"
  id 2>&1
  uname -a 2>&1
  echo "firmware=$(cat /etc/customer-version 2>/dev/null)"
  echo "platform=$(cat /etc/product-platform 2>/dev/null)"
} >> "$LOG"

# Save progress: status sector (LBA @STATUS_LBA@) + log (LBA @LOG_LBA@) on the USB
put_status() {
  rc=$1; s1=$2; s2=$3; st=$4
  {
    echo "TESLA_LVM_USB_RESULT rc=$rc stage1=$s1 stage2=$s2 stage=$st"
    echo "time=$(date 2>/dev/null)"
    echo "D=$D"
    id 2>&1
    echo "firmware=$(cat /etc/customer-version 2>/dev/null)"
    tail -n 12 "$LOG" 2>/dev/null
  } > /tmp/.tesla_lvm_status 2>/dev/null
  dd if=/tmp/.tesla_lvm_status of="$D" bs=512 seek=$STATUS_LBA conv=notrunc,sync,fsync 2>/dev/null
  head -c @LOG_MAX@ "$LOG" 2>/dev/null | dd of="$D" bs=512 seek=$LOG_LBA conv=notrunc,sync,fsync 2>/dev/null
  sync
}

# Make sure D is our USB (agent marker at LBA @AGENT_LBA@); otherwise scan /dev/sd?
if ! dd if="$D" bs=512 skip=@AGENT_LBA@ count=1 2>/dev/null | grep -q "TESLA-LVM-USB-AGENT"; then
  for cand in /dev/sd?; do
    [ -b "$cand" ] || continue
    if dd if="$cand" bs=512 skip=@AGENT_LBA@ count=1 2>/dev/null | grep -q "TESLA-LVM-USB-AGENT"; then
      D="$cand"
      break
    fi
  done
fi
echo "D_resolved=$D" >> "$LOG"

# Read the payload tar straight from the USB (1MiB blocks, no 365MB temp copy)
SKIP_MB=$(( PAYLOAD_LBA / 2048 ))
BLK=$(( (PAYLOAD_BYTES + 1048575) / 1048576 ))
read_payload() { dd if="$D" bs=1048576 skip=$SKIP_MB count=$BLK 2>/dev/null | head -c "$PAYLOAD_BYTES"; }

put_status 99 pending pending agent-start

# stage1: PlaidBox (already installed -> quick reactivate popup; else offline official install)
CTL=/opt/games/usr/appstore/bin/appstore-ctl.sh
HOOK=/opt/games/usr/appstore/bin/plaidbox-boot-hook.sh
rc1=0
if [ -f "$CTL" ]; then
  echo "--- stage1 skipped (PlaidBox already installed) ---" >> "$LOG"
  if [ -f "$HOOK" ]; then
    echo "--- stage1: reactivate PlaidBox popup ---" >> "$LOG"
    /bin/bash "$HOOK" --popup >> "$LOG" 2>&1
    echo "boot-hook rc=$?" >> "$LOG"
  fi
else
  put_status 99 pending pending stage1
  rm -rf "$T"
  mkdir -p "$T"
  echo "--- stage1: extract offline PlaidBox installer ---" >> "$LOG"
  read_payload | tar -xf - -C "$T" install.sh bundle.tar.gz bundle.tar.gz.sig >> "$LOG" 2>&1
  if [ -f "$T/install.sh" ]; then
    echo "--- stage1: offline PlaidBox install ---" >> "$LOG"
    ( cd "$T" && PLAIDBOX_OFFLINE_DIR="$T" PLAIDBOX_NO_CF_PREFER=1 /bin/bash "$T/install.sh" --popup ) >> "$LOG" 2>&1
    rc1=$?
  else
    echo "stage1 failed: installer not found in payload" >> "$LOG"
    rc1=1
  fi
  echo "stage1 rc=$rc1" >> "$LOG"
fi

# stage2: extract tesla-autoinstall payload to /home/tesla/u and run run.sh
rc2=0
if [ "$rc1" = 0 ]; then
  put_status 99 "$rc1" pending stage2
  echo "--- stage2: tesla-autoinstall ---" >> "$LOG"
  mkdir -p /home/tesla/u
  read_payload | tar -xf - -C /home/tesla/u README.txt run.sh config core.tar.gz apviz-models.tar.gz pkgs packs >> "$LOG" 2>&1
  chmod 755 /home/tesla/u/run.sh 2>/dev/null
  put_status 99 "$rc1" running stage2-run
  /bin/sh /home/tesla/u/run.sh >> "$LOG" 2>&1
  rc2=$?
  echo "stage2 rc=$rc2" >> "$LOG"
  tail -n 40 /home/tesla/u/install.log >> "$LOG" 2>/dev/null
else
  echo "--- stage2 skipped (PlaidBox not installed) ---" >> "$LOG"
  rc2=1
fi
rm -rf "$T"

rc=$rc1
[ "$rc" = 0 ] && rc=$rc2
put_status "$rc" "$rc1" "$rc2" done
exit 0
'@
    $t = $t.Replace("`r`n", "`n")
    if (-not $t.EndsWith("`n")) { $t += "`n" }
    return $t.Replace('@STATUS_LBA@', [string]$LvmStatusLba).Replace('@LOG_LBA@', [string]$LvmLogLba).Replace('@PAYLOAD_LBA@', [string]$LvmPayloadLba).Replace('@PAYLOAD_BYTES@', [string]$payloadBytes).Replace('@AGENT_LBA@', [string]$LvmAgentLba).Replace('@LOG_MAX@', [string]$LvmLogMax)
}

function New-LvmPayloadTar([string]$pbDir, [string]$payloadDir, [string]$workDir) {
    $src = [System.IO.File]::ReadAllText((Join-Path $pbDir 'install.sh'), [System.Text.Encoding]::UTF8)
    $src = $src.Replace("`r`n", "`n")
    $old = (@(
        '    plaidbox_download_resumable "$BUNDLE_URL" "$BUNDLE_TGZ" 1 "$BASE_URL"',
        '    plaidbox_download_resumable "$SIG_URL" "$SIG_B64" 0 "$BASE_URL"'
    ) -join "`n")
    $new = (@(
        '    cp "${PLAIDBOX_OFFLINE_DIR:-/tmp/plaidbox-usb-offline}/bundle.tar.gz" "$BUNDLE_TGZ"',
        '    cp "${PLAIDBOX_OFFLINE_DIR:-/tmp/plaidbox-usb-offline}/bundle.tar.gz.sig" "$SIG_B64"'
    ) -join "`n")
    $cnt = 0; $idx = 0
    while (($idx = $src.IndexOf($old, $idx)) -ge 0) { $cnt++; $idx += $old.Length }
    if ($cnt -ne 1) { throw ('PlaidBox install.sh 结构与预期不符（匹配 ' + $cnt + ' 处），无法生成本地离线版本') }
    $patched = $src.Replace($old, $new)

    $stage = Join-Path $workDir 'stage'
    if (-not (Test-Path -LiteralPath $stage)) { New-Item -ItemType Directory -Path $stage -Force | Out-Null }
    [System.IO.File]::WriteAllText((Join-Path $stage 'install.sh'), $patched, $Utf8NoBom)
    Copy-Item -LiteralPath (Join-Path $pbDir 'pb_bundle.tar.gz') -Destination (Join-Path $stage 'bundle.tar.gz') -Force
    Copy-Item -LiteralPath (Join-Path $pbDir 'pb_bundle.tar.gz.sig') -Destination (Join-Path $stage 'bundle.tar.gz.sig') -Force

    $auto = Join-Path $payloadDir 'tesla-autoinstall'
    if (-not (Test-Path -LiteralPath (Join-Path $auto 'run.sh'))) { throw 'payload\tesla-autoinstall 负载不完整（缺少 run.sh）' }
    if (-not (Test-Path -LiteralPath (Join-Path $payloadDir 'README.txt'))) { throw 'payload\README.txt 缺失' }

    $tarExe = Find-TarExe
    $outTar = Join-Path $workDir 'payload.tar'
    $tarArgs = @('-cf', $outTar,
                 '-C', $stage, 'install.sh', 'bundle.tar.gz', 'bundle.tar.gz.sig',
                 '-C', $payloadDir, 'README.txt',
                 '-C', $auto, 'run.sh', 'config', 'core.tar.gz', 'apviz-models.tar.gz', 'pkgs', 'packs')
    $oldEap = $ErrorActionPreference
    $tarOut = ''
    $code = 1
    try {
        $ErrorActionPreference = 'Continue'
        $tarOut = (& $tarExe @tarArgs 2>&1 | Out-String)
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldEap
    }
    if ($code -ne 0) { throw ('打包离线负载失败（tar 退出码 ' + $code + '）：' + $tarOut.Trim()) }
    $len = [int64](Get-Item -LiteralPath $outTar).Length
    if ($len -lt 100MB) { throw ('离线负载 tar 异常（仅 ' + $len + ' 字节）') }
    return $len
}

function New-LvmImage([string]$baseGz, [string]$payloadTar, [string]$outImage) {
    $gz = [System.IO.File]::OpenRead($baseGz)
    $gzStream = New-Object System.IO.Compression.GZipStream($gz, [System.IO.Compression.CompressionMode]::Decompress)
    $ms = New-Object System.IO.MemoryStream
    try { $gzStream.CopyTo($ms) } finally { $gzStream.Close(); $gz.Close() }
    $base = $ms.ToArray()
    $ms.Close()
    if ($base.Length -ne $LvmBaseBytes) { throw ('LVM 基底镜像大小异常：' + $base.Length + ' != ' + $LvmBaseBytes) }
    $payloadSize = [int64](Get-Item -LiteralPath $payloadTar).Length
    if ($payloadSize -le 0) { throw '离线负载为空' }
    $agent = [System.Text.Encoding]::ASCII.GetBytes((Get-LvmAgentScript $payloadSize))
    if ($agent.Length -gt $LvmAgentMax) { throw ('agent 脚本过长：' + $agent.Length + ' > ' + $LvmAgentMax + ' 字节') }
    $loader = [System.Text.Encoding]::ASCII.GetBytes((Get-LvmLoaderScript $agent.Length))
    if ($loader.Length -gt 512) { throw ('loader 脚本过长：' + $loader.Length + ' > 512 字节') }

    for ($i = 0; $i -lt 512; $i++) { $base[$i] = 0 }
    [Array]::Copy($loader, 0, $base, 0, $loader.Length)
    $agentOff = [int]($LvmAgentLba * 512)
    for ($i = 0; $i -lt $LvmAgentMax; $i++) { $base[$agentOff + $i] = 0 }
    [Array]::Copy($agent, 0, $base, $agentOff, $agent.Length)

    $out = [System.IO.File]::Create($outImage)
    try {
        $out.Write($base, 0, $base.Length)
        $src = [System.IO.File]::OpenRead($payloadTar)
        try {
            $buf = New-Object byte[] 4194304
            while (($n = $src.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n) }
        } finally { $src.Close() }
        $pad = [int]((512 - ($payloadSize % 512)) % 512)
        if ($pad -gt 0) {
            $z = New-Object byte[] $pad
            $out.Write($z, 0, $pad)
        }
        $out.Flush($true)
    } finally { $out.Close() }
    $imgBytes = [int64](Get-Item -LiteralPath $outImage).Length
    return [ordered]@{
        image_bytes = $imgBytes; payload_bytes = $payloadSize
        agent_bytes = [int]$agent.Length; loader_bytes = [int]$loader.Length
        payload_lba = $LvmPayloadLba; status_lba = $LvmStatusLba; log_lba = $LvmLogLba
    }
}

function Get-LvmInfo {
    $missing = New-Object System.Collections.ArrayList
    foreach ($f in @($LvmBaseGz, (Join-Path $LvmPbDir 'install.sh'), (Join-Path $LvmPbDir 'pb_bundle.tar.gz'), (Join-Path $LvmPbDir 'pb_bundle.tar.gz.sig'))) {
        if (-not (Test-Path -LiteralPath $f)) { [void]$missing.Add((Split-Path -Leaf $f)) }
    }
    if ($missing.Count -gt 0) {
        return [ordered]@{ ok = $false; error = ('缺少 LVM 模式资产：' + ($missing -join '、')); need_human = '?' }
    }
    $est = [int64]$LvmBaseBytes + [int64]$manifest.total_bytes + 4MB
    return [ordered]@{ ok = $true; error = ''; need_human = (Format-Human $est); est_bytes = $est }
}

function Read-LvmResult([int]$diskNum) {
    $rawPath = '\\.\PhysicalDrive' + $diskNum
    $fs = $null
    try {
        $fs = [System.IO.FileStream]::new($rawPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite, 65536)
        $st = New-Object byte[] 512
        [void]$fs.Seek([int64]($LvmStatusLba * 512), [System.IO.SeekOrigin]::Begin)
        $r = 0
        while ($r -lt 512) { $n = $fs.Read($st, $r, 512 - $r); if ($n -le 0) { break }; $r += $n }
        $status = ([System.Text.Encoding]::UTF8.GetString($st)).TrimEnd([char]0)
        $lg = New-Object byte[] 65536
        [void]$fs.Seek([int64]($LvmLogLba * 512), [System.IO.SeekOrigin]::Begin)
        $r = 0
        while ($r -lt 65536) { $n = $fs.Read($lg, $r, 65536 - $r); if ($n -le 0) { break }; $r += $n }
        $logText = ([System.Text.Encoding]::UTF8.GetString($lg)).TrimEnd([char]0)
        # 兼容第三方 128MiB 在线版镜像（plaidbox_install_usb.img）：rc 在 LBA 262272、日志在 LBA 262144
        if ([string]::IsNullOrWhiteSpace($status) -and [string]::IsNullOrWhiteSpace($logText)) {
            $rcBuf = Read-DiskBytes $fs ([int64]($LvmOtherRcLba * 512)) 512
            $rcText = ([System.Text.Encoding]::UTF8.GetString($rcBuf)).TrimEnd([char]0).Trim()
            if ($rcText.StartsWith('rc=')) {
                $status = $rcText
                $flBuf = Read-DiskBytes $fs ([int64]($LvmPayloadLba * 512)) 65536
                $logText = ([System.Text.Encoding]::UTF8.GetString($flBuf)).TrimEnd([char]0)
            }
        }
        return [ordered]@{ ok = $true; status = $status; log = $logText }
    } catch {
        return [ordered]@{ ok = $false; error = ('读取失败：' + $_.Exception.Message) }
    } finally {
        if ($fs) { try { $fs.Close() } catch {} }
    }
}

function Read-DiskBytes([System.IO.FileStream]$fs, [int64]$offset, [int]$count) {
    $buf = New-Object byte[] $count
    [void]$fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
    $r = 0
    while ($r -lt $count) {
        $n = $fs.Read($buf, $r, $count - $r)
        if ($n -le 0) { break }
        $r += $n
    }
    return ,$buf
}

function Test-LvmUsb([int]$diskNum) {
    $rawPath = '\\.\PhysicalDrive' + $diskNum
    $enc = [System.Text.Encoding]::ASCII
    $checks = New-Object System.Collections.ArrayList
    $fs = $null
    try {
        $fs = [System.IO.FileStream]::new($rawPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite, 65536)
        $lba0 = Read-DiskBytes $fs 0 512
        $pv = Read-DiskBytes $fs 512 (20 * 512)
        $ag = Read-DiskBytes $fs ([int64]($LvmAgentLba * 512)) (16 * 512)
        $stRaw = Read-DiskBytes $fs ([int64]($LvmStatusLba * 512)) 512
        $mkRaw = Read-DiskBytes $fs ([int64]($LvmMarkerLba * 512)) 512
        $rcRaw = Read-DiskBytes $fs ([int64]($LvmOtherRcLba * 512)) 512
        $flRaw = Read-DiskBytes $fs ([int64]($LvmPayloadLba * 512)) $LvmLogMax
        $logRaw = Read-DiskBytes $fs ([int64]($LvmLogLba * 512)) $LvmLogMax
        $pl = Read-DiskBytes $fs ([int64]($LvmPayloadLba * 512)) 512
        $devBytes = [int64]0
        try { $devBytes = [int64]$fs.Seek(0, [System.IO.SeekOrigin]::End) } catch { }
    } catch {
        return [ordered]@{ ok = $false; error = ('校验失败：' + $_.Exception.Message) }
    } finally {
        if ($fs) { try { $fs.Close() } catch { } }
    }

    # 1) loader (LBA 0)
    $loader = $enc.GetString($lba0)
    $i = $loader.IndexOf([char]0); if ($i -ge 0) { $loader = $loader.Substring(0, $i) }
    $mAgent = [regex]::Match($loader, 'head -c (\d+)')
    $agentExpected = 0
    if ($mAgent.Success) { $agentExpected = [int]$mAgent.Groups[1].Value }
    $loaderBasic = $loader.StartsWith('#!/bin/sh') -and $loader.Contains('skip=131072')
    $loaderOk = $loaderBasic -and $agentExpected -gt 0

    # 2) PV metadata (LBA 1..20)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $pvSha = ([BitConverter]::ToString($sha.ComputeHash($pv))).Replace('-', '').ToLower() } finally { $sha.Dispose() }
    $pvHasLabel = $enc.GetString($pv, 0, 512).Contains('LABELONE')
    $pvOk = $pvHasLabel -and ($pvSha -eq $LvmPvBlobSha256)
    if ($pvOk) {
        $pvDetail = 'B_66030 PV 元数据校验一致（sha256 ' + $pvSha.Substring(0, 16) + '…）'
    } else {
        $pvDetail = 'PV 元数据不符：LABELONE=' + $(if ($pvHasLabel) { '有' } else { '无' }) + '，sha256 ' + $pvSha.Substring(0, 16) + '…（应为 ' + $LvmPvBlobSha256.Substring(0, 16) + '…）'
    }

    # 3) agent (LBA 131072)
    $agentText = $enc.GetString($ag)
    $i = $agentText.IndexOf([char]0); if ($i -ge 0) { $agentText = $agentText.Substring(0, $i) }
    $agentLen = $agentText.Length
    $mPb = [regex]::Match($agentText, 'PAYLOAD_BYTES=(\d+)')
    $payloadBytes = [int64]0
    if ($mPb.Success) { $payloadBytes = [int64]$mPb.Groups[1].Value }
    $agentMarker = $agentText.Contains('TESLA-LVM-USB-AGENT')
    $agentOk = $agentMarker -and $payloadBytes -gt 0 -and ($agentExpected -eq 0 -or $agentLen -eq $agentExpected)
    # 其他工具做的 LVM 镜像（同一个 B_66030 PV + 同一个 loader/stage-2 位置，但没有本工具的 agent 标记）：
    #   * 128MiB 在线版（plaidbox_install_usb.img）：curl 在线装/重激活 PlaidBox，rc 写 LBA 262272、日志写 LBA 262144
    #   * Bruce-Ming 官方离线镜像：gzip 负载，状态写 LBA 131328（PLAIDBOX_USB_RESULT）
    $foreign = $pvOk -and $loaderBasic -and (-not $agentMarker)

    # 4) payload (LBA 262144)
    $firstName = $enc.GetString($pl, 0, 100)
    $i = $firstName.IndexOf([char]0); if ($i -ge 0) { $firstName = $firstName.Substring(0, $i) }
    $ustar = $enc.GetString($pl, 257, 5)
    $payloadOk = ($ustar -eq 'ustar') -and ($firstName -eq 'install.sh') -and $payloadBytes -gt 0
    $needEnd = [int64]([int64]$LvmPayloadLba * 512 + $payloadBytes)
    $sizeOk = ($devBytes -le 0) -or ($payloadBytes -gt 0 -and $devBytes -ge $needEnd)

    # 5) car execution record: loader marker (LBA 131329 'L') + install result
    $status = [System.Text.Encoding]::UTF8.GetString($stRaw).TrimEnd([char]0).Trim()
    $logText = [System.Text.Encoding]::UTF8.GetString($logRaw).TrimEnd([char]0).Trim()
    $loaderRan = ($mkRaw.Length -gt 0) -and ($mkRaw[0] -eq 76)
    $triggered = $status.StartsWith('TESLA_LVM_USB_RESULT')
    $rcText = ([System.Text.Encoding]::UTF8.GetString($rcRaw)).TrimEnd([char]0).Trim()
    $flText = ([System.Text.Encoding]::UTF8.GetString($flRaw)).TrimEnd([char]0).Trim()

    if ($foreign) {
        $gzPayload = ($pl[0] -eq 0x1F) -and ($pl[1] -eq 0x8B)
        if ($gzPayload) {
            $kind = '第三方离线版 LVM 镜像（Bruce-Ming 官方预构建镜像：仅离线装 PlaidBox，不含本工具的功能负载）'
            $triggered = $status.StartsWith('PLAIDBOX_USB_RESULT')
            $payloadDetail = 'gzip 离线负载（第三方 PlaidBox 安装包）'
            $agentDetail = '第三方 stage-2（' + $agentLen + ' 字节）：离线装 PlaidBox（PLAIDBOX-USB-AGENT），不含本工具功能'
        } else {
            $kind = '第三方 128MiB 在线版 LVM 镜像（在线安装/重激活 PlaidBox，需要车机联网，不含离线负载与功能）'
            $triggered = $rcText.StartsWith('rc=')
            $status = $rcText
            $logText = $flText
            $payloadDetail = '无（128MiB 在线版镜像，需要车机联网）'
            $agentDetail = '第三方 stage-2（' + $agentLen + ' 字节）：已装 PlaidBox 时重激活，否则 curl 在线安装；不含本工具功能'
        }
        if ($loaderRan) { $markerOk = $true; $markerDetail = '有（车机已执行 loader）' }
        elseif ($triggered) { $markerOk = $true; $markerDetail = '无（该版本 loader 不写此标记，但车机已执行）' }
        else { $markerOk = $false; $markerDetail = '无：车机没有执行 loader' }
        [void]$checks.Add([ordered]@{ name = '引导脚本（LBA 0）'; ok = $true; detail = ('第三方 LVM loader（' + $enc.GetByteCount($loader) + ' 字节，从 LBA 131072 读 stage-2 交给 sh 执行）') })
        [void]$checks.Add([ordered]@{ name = 'LVM2 PV 元数据（LBA 1~20）'; ok = $pvOk; detail = $pvDetail })
        [void]$checks.Add([ordered]@{ name = 'root 代理脚本（LBA 131072）'; ok = $true; detail = $agentDetail })
        [void]$checks.Add([ordered]@{ name = '离线负载（LBA 262144）'; ok = $true; detail = $payloadDetail })
        [void]$checks.Add([ordered]@{ name = '车机触发标记（LBA 131329）'; ok = $markerOk; detail = $markerDetail })
        if ($triggered) {
            $stFirst = ($status -split "`n")[0].Trim()
            [void]$checks.Add([ordered]@{ name = '车机执行记录'; ok = $true; detail = $stFirst })
            if ([regex]::IsMatch($stFirst, 'rc=0\b')) {
                $verdict = '这是' + $kind + '：车机已触发并执行成功（' + $stFirst + '）。它不含本工具的离线功能负载；要装车模/SR/应用等功能，请用本工具 300.12 栏制作的离线镜像。'
            } else {
                $verdict = '这是' + $kind + '：车机已触发但返回非 0（' + $stFirst + '），请看下方日志。'
            }
        } else {
            [void]$checks.Add([ordered]@{ name = '车机执行记录'; ok = $false; detail = '空：车机还没有回写结果' })
            if ($loaderRan) {
                $verdict = '这是' + $kind + '：车机已执行 loader（已拿到 root，LBA 131329 有 ''L'' 标记），但还没有写回结果 —— 可能还在安装（保持 U 盘插着再等 1~2 分钟再读取）。'
            } else {
                $verdict = '这是' + $kind + '：镜像结构正常，但车机端没有任何执行记录 —— 是车机没有触发。请确认：① 车机固件是 2026.26.300.12；② P 档驻车、屏幕亮着；③ U 盘直接插车机 USB 口（不要用 HUB），插上等 2 分钟。'
            }
        }
        return [ordered]@{
            ok = $true; stage = 'done'; device = $diskNum
            image_ok = $false; foreign = $true; triggered = $triggered; loader_ran = $loaderRan
            verdict = $verdict; checks = @($checks.ToArray())
            status = $status; log = $logText
        }
    }

    if ($loaderOk) {
        $loaderDetail = 'loader ' + $enc.GetByteCount($loader) + ' 字节，读取 LBA 131072 的 agent ' + $agentExpected + ' 字节'
    } else {
        $loaderDetail = '不是 LVM 引导脚本（扇区开头：' + $loader.Substring(0, [Math]::Min(48, $loader.Length)) + '）'
    }
    if ($agentOk) {
        $agentDetail = 'agent ' + $agentLen + ' 字节，声明负载 ' + $payloadBytes + ' 字节'
    } else {
        $agentDetail = 'agent 异常：标记=' + $(if ($agentMarker) { '有' } else { '无' }) + '，长度 ' + $agentLen + '（loader 期望 ' + $agentExpected + '），PAYLOAD_BYTES=' + $payloadBytes
    }
    if ($payloadOk -and $sizeOk) {
        $payloadDetail = 'tar 头正常（首个条目 install.sh），负载 ' + $payloadBytes + ' 字节，结束于 ' + $needEnd + ' 字节'
    } elseif (-not $payloadOk) {
        $payloadDetail = 'tar 头异常：ustar=' + $ustar + '，首个条目 ' + $firstName.Substring(0, [Math]::Min(40, $firstName.Length))
    } else {
        $payloadDetail = 'U 盘容量不足：负载结束于 ' + $needEnd + ' 字节，U 盘只有 ' + $devBytes + ' 字节'
    }

    if ($loaderRan) { $markerOk = $true; $markerDetail = '有（车机已执行 loader）' }
    elseif ($triggered) { $markerOk = $true; $markerDetail = '无（标记被结果覆盖，但车机已执行）' }
    else { $markerOk = $false; $markerDetail = '无：车机没有执行 loader' }
    [void]$checks.Add([ordered]@{ name = '引导脚本（LBA 0）'; ok = $loaderOk; detail = $loaderDetail })
    [void]$checks.Add([ordered]@{ name = 'LVM2 PV 元数据（LBA 1~20）'; ok = $pvOk; detail = $pvDetail })
    [void]$checks.Add([ordered]@{ name = 'root 代理脚本（LBA 131072）'; ok = $agentOk; detail = $agentDetail })
    [void]$checks.Add([ordered]@{ name = '离线负载（LBA 262144）'; ok = ($payloadOk -and $sizeOk); detail = $payloadDetail })
    if ($triggered) {
        $stFirst = ($status -split "`n")[0].Trim()
        [void]$checks.Add([ordered]@{ name = '车机执行记录（LBA 131328）'; ok = $true; detail = $stFirst })
    } else {
        [void]$checks.Add([ordered]@{ name = '车机执行记录（LBA 131328）'; ok = $false; detail = '空：车机还没有回写安装结果' })
    }
    [void]$checks.Add([ordered]@{ name = '车机触发标记（LBA 131329）'; ok = $markerOk; detail = $markerDetail })
    $imageOk = $loaderOk -and $pvOk -and $agentOk -and $payloadOk -and $sizeOk

    if (-not $imageOk) {
        $looksFat = (($lba0[510] -eq 0x55) -and ($lba0[511] -eq 0xAA)) -or $enc.GetString($lba0).Contains('FAT')
        if ($looksFat -and (-not $loaderOk) -and (-not $pvOk)) {
            $verdict = '这支 U 盘是普通 FAT32/MBR 盘（或旧固件 N-2 安装盘），不是 300.12 LVM 镜像 —— 可能选错了盘，或用的是旧固件栏制作。'
        } else {
            $verdict = '镜像不完整（上面的 ✗ 项有问题）：这支 U 盘不是有效的 2026.26.300.12 LVM 安装盘，请重新制作。'
        }
    } elseif ($triggered) {
        $first = ($status -split "`n")[0].Trim()
        if ([regex]::IsMatch($first, 'rc=0\b')) {
            $verdict = '镜像完整，车机已执行成功（' + $first + '）。'
        } elseif (($first -match 'stage=') -and ($first -notmatch 'stage=done')) {
            $verdict = '镜像完整，车机已触发，安装进行中（' + $first + '）—— root 已拿到，代理正在装；保持 U 盘插着，等 3~8 分钟后再点「校验 U 盘镜像」看结果。'
        } else {
            $verdict = '镜像完整，车机已执行但返回非 0（' + $first + '），请看下方日志。'
        }
    } elseif ($loaderRan) {
        $verdict = '镜像完整，车机已执行引导脚本（已拿到 root，LBA 131329 有 ''L'' 标记），但安装代理还没有写回结果 —— 可能还在安装（离线装 PlaidBox + 功能约 3~8 分钟）：保持 U 盘插着再等几分钟；若很久仍只有 ''L'' 标记，说明代理脚本中途失败，请把 U 盘插回电脑点「读取车机安装结果」保存日志反馈。'
    } else {
        $verdict = '镜像完整无误，但车机端没有任何执行记录 —— U 盘没问题，是车机没有触发。请确认：① 车机固件是 2026.26.300.12（200.x 旧固件没有 69-dm-lvm.rules，插上不会有任何反应）；② P 档驻车、屏幕亮着；③ U 盘直接插车机 USB 口（不要用 HUB），插上等 2 分钟。'
    }

    return [ordered]@{
        ok = $true; stage = 'done'; device = $diskNum
        image_ok = $imageOk; foreign = $false; triggered = $triggered; loader_ran = $loaderRan
        verdict = $verdict; checks = @($checks.ToArray())
        status = $status; log = $logText
    }
}
function Invoke-WorkerLvm {
    $started = Get-Date
    $script:jobLogs = New-Object System.Collections.ArrayList
    $script:job = [ordered]@{
        state     = 'running'
        mode      = 'lvm'
        stage     = 'payload'
        message   = '正在校验 LVM 模式资产与离线负载…'
        logs      = @()
        elapsed   = 0
        device_id = ('disk' + $DeviceId)
        result    = $null
        error     = $null
    }

    function Save-Job {
        $script:job.elapsed = [int]((Get-Date) - $started).TotalSeconds
        $script:job.logs = @($script:jobLogs)
        $json = $script:job | ConvertTo-Json -Depth 6
        $tmp = $StatusFile + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, $Utf8NoBom)
        try { Move-Item -LiteralPath $tmp -Destination $StatusFile -Force }
        catch { try { [System.IO.File]::WriteAllText($StatusFile, $json, $Utf8NoBom) } catch {} }
    }

    function Set-Stage([string]$stage, [string]$msg, [string]$logLine) {
        if ($stage) { $script:job.stage = $stage }
        if ($msg) { $script:job.message = $msg }
        if ($logLine) { [void]$script:jobLogs.Add($logLine) }
        Save-Job
    }

    function Add-Log([string]$line) {
        [void]$script:jobLogs.Add($line)
        Save-Job
    }

    $work = ''
    try {
        foreach ($p in @($LvmBaseGz, (Join-Path $LvmPbDir 'install.sh'), (Join-Path $LvmPbDir 'pb_bundle.tar.gz'), (Join-Path $LvmPbDir 'pb_bundle.tar.gz.sig'), $PayloadDir, (Join-Path $PayloadDir 'README.txt'), (Join-Path $PayloadDir 'tesla-autoinstall\run.sh'))) {
            if (-not (Test-Path -LiteralPath $p)) { throw ('缺少文件：' + $p + '（请保持工具目录完整：payload、lvm 与脚本同级）') }
        }

        $diskObj = Get-Disk -Number $DeviceId -ErrorAction Stop
        if ($diskObj.BusType -ne 'USB' -or $diskObj.IsSystem -or $diskObj.IsBoot) { throw '所选磁盘不是可用的 USB 外置盘，已拒绝' }
        $totalBytes = [int64]$diskObj.Size
        if ([int]$diskObj.LogicalSectorSize -ne 512) { throw ('该 U 盘逻辑扇区为 ' + [int]$diskObj.LogicalSectorSize + ' 字节，需要 512 字节，已拒绝') }
        if ($totalBytes -lt 512MB -or $totalBytes -gt 512GB) { throw ('该盘容量 ' + (Format-Human $totalBytes) + ' 不在允许范围（512MB~512GB），已拒绝') }
        Add-Log ('目标磁盘：磁盘 ' + $DeviceId + ' 「' + [string]$diskObj.FriendlyName + '」 ' + (Format-Human $totalBytes))

        $work = Join-Path $TmpRoot ('tesla-lvm-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        $tarPath = Join-Path $work 'payload.tar'
        $imgPath = Join-Path $work 'lvm_image.img'

        Set-Stage 'payload' '正在打包离线安装负载（PlaidBox 离线包 + 车机功能负载，约 350MB）…' ''
        $payloadBytes = [int64](New-LvmPayloadTar $LvmPbDir $PayloadDir $work)
        Add-Log ('离线负载 tar：' + $payloadBytes + ' 字节（install.sh[本地离线] + bundle.tar.gz(.sig) + tesla-autoinstall/）')

        Set-Stage 'image' '正在组装 LVM 触发镜像（128MiB PV 基底 + loader + agent + 负载）…' ''
        $meta = New-LvmImage $LvmBaseGz $tarPath $imgPath
        $imgSize = [int64]$meta.image_bytes
        Add-Log ('LVM 镜像：' + $imgSize + ' 字节（基底 128MiB + loader ' + $meta.loader_bytes + 'B + agent ' + $meta.agent_bytes + 'B + 负载落点 LBA ' + $meta.payload_lba + '）')
        if ($totalBytes -lt ($imgSize + 16MB)) { throw ('U 盘容量不足：镜像需要 ' + (Format-Human $imgSize) + '，该盘只有 ' + (Format-Human $totalBytes)) }

        Set-Stage 'precheck' '正在清理 U 盘分区（diskpart clean）…' ''
        $dpPath = Join-Path $work 'dp_lvm.txt'
        [System.IO.File]::WriteAllText($dpPath, ('select disk ' + $DeviceId + "`r`nclean`r`nexit`r`n"), [System.Text.Encoding]::ASCII)
        $oldEap = $ErrorActionPreference
        $dpOut = ''
        $dpCode = 1
        try {
            $ErrorActionPreference = 'Continue'
            $dpOut = (& diskpart /s $dpPath 2>&1 | Out-String)
            $dpCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $oldEap
        }
        if ($dpCode -ne 0) {
            if ($dpOut -and $dpOut.Trim()) { Add-Log ($dpOut.Trim()) }
            throw ('diskpart 清理 U 盘失败（退出码 ' + $dpCode + '）')
        }
        Add-Log 'diskpart clean 完成（U 盘分区已清空）'
        Start-Sleep -Milliseconds 1500

        Set-Stage 'write' '正在整盘写入 U 盘（raw，约 480MB，请勿拔盘、不要关闭窗口）…' ''
        $rawPath = '\\.\PhysicalDrive' + $DeviceId
        $ok = $false
        $lastErr = ''
        for ($attempt = 1; $attempt -le 3 -and -not $ok; $attempt++) {
            $fs = $null
            try {
                # 缓冲区 1MB：Raw 设备写入按块顺序写，注意不能读过磁盘末尾
                $fs = [System.IO.FileStream]::new($rawPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None, 1048576)
                $src = [System.IO.File]::OpenRead($imgPath)
                try {
                    $buf = New-Object byte[] 4194304
                    while (($n = $src.Read($buf, 0, $buf.Length)) -gt 0) { $fs.Write($buf, 0, $n) }
                } finally { $src.Close() }
                $fs.Flush($true)
                $fs.Close()
                $fs = $null
                $ok = $true
            } catch {
                $lastErr = $_.Exception.Message
                if ($fs) { try { $fs.Close() } catch {}; $fs = $null }
                if ($attempt -lt 3) {
                    Add-Log ('第 ' + $attempt + ' 次写入失败：' + $lastErr + '，1.5 秒后重试…')
                    Start-Sleep -Milliseconds 1500
                }
            }
        }
        if (-not $ok) { throw ('写入 U 盘失败（共尝试 3 次）：' + $lastErr + '；请关闭资源管理器/杀毒软件对 U 盘的占用，重新插拔后再试') }
        Add-Log '整盘写入完成，开始回读校验'

        Set-Stage 'verify' '正在回读校验写入内容（SHA-256）…' ''
        $localHash = (Get-FileHash -LiteralPath $imgPath -Algorithm SHA256).Hash.ToLower()
        $devHash = ''
        $remain = $imgSize
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $fsr = $null
            try {
                $fsr = [System.IO.FileStream]::new($rawPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite, 1048576)
                $sha = [System.Security.Cryptography.SHA256]::Create()
                $buf = New-Object byte[] 4194304
                $remain = $imgSize
                while ($remain -gt 0) {
                    $want = [int]([math]::Min([int64]$buf.Length, $remain))
                    $n = $fsr.Read($buf, 0, $want)
                    if ($n -le 0) { break }
                    [void]$sha.TransformBlock($buf, 0, $n, $null, 0)
                    $remain -= $n
                }
                if ($remain -le 0) {
                    [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
                    $devHash = ([BitConverter]::ToString($sha.Hash)).Replace('-', '').ToLower()
                }
                $sha.Dispose()
                $fsr.Close()
                $fsr = $null
                if ($remain -le 0) { break }
            } catch {
                $lastErr = $_.Exception.Message
            } finally {
                if ($fsr) { try { $fsr.Close() } catch {} }
            }
            Start-Sleep -Milliseconds 1000
        }
        if ($remain -gt 0) { throw ('回读失败：读取不完整（' + $lastErr + '）') }
        if ($devHash -ne $localHash) { throw '回读校验失败：U 盘内容与镜像不一致，请重新插拔 U 盘后再试' }
        Add-Log ('回读校验通过：' + $imgSize + ' 字节逐字节一致，SHA-256 ' + $localHash.Substring(0, 16) + '…')

        $script:job.result = [ordered]@{
            device         = ('disk' + $DeviceId)
            mode           = 'lvm'
            image_bytes    = $imgSize
            payload_bytes  = $payloadBytes
            agent_bytes    = $meta.agent_bytes
            loader_bytes   = $meta.loader_bytes
            payload_lba    = $LvmPayloadLba
            status_lba     = $LvmStatusLba
            log_lba        = $LvmLogLba
            image_sha256   = $localHash
            readback_ok    = $true
        }
        $script:job.state = 'done'
        $script:job.stage = 'done'
        $script:job.message = '制作完成'
        Add-Log '制作完成：2026.26.300.12 LVM 离线安装盘（已回读校验）。车机 P 档插上等 1~2 分钟自动安装'
    } catch {
        $script:job.state = 'error'
        $script:job.error = $_.Exception.Message
        $script:job.message = ('制作失败：' + $_.Exception.Message)
        [void]$script:jobLogs.Add('ERROR: ' + $_.Exception.Message)
        Save-Job
    } finally {
        if ($work -and (Test-Path -LiteralPath $work)) { try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue } catch {} }
    }
}

# ============================================================
# 网页服务辅助函数
# ============================================================
function Send-Bytes($ctx, [int]$code, [byte[]]$bytes, [string]$ctype) {
    $r = $ctx.Response
    $r.StatusCode = $code
    $r.ContentType = $ctype
    try { $r.Headers['Cache-Control'] = 'no-store' } catch {}
    try { $r.KeepAlive = $false } catch {}
    $r.ContentLength64 = $bytes.Length
    $s = $r.OutputStream
    $s.Write($bytes, 0, $bytes.Length)
    $s.Close()
    $r.Close()
}

function Send-Json($ctx, $obj) {
    $json = $obj | ConvertTo-Json -Depth 8 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-Bytes $ctx 200 $bytes 'application/json; charset=utf-8'
}

function Read-BodyJson($req) {
    try {
        $len = [int64]$req.ContentLength64
        if ($len -le 0 -or $len -gt 1000000) { return $null }
        $sr = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd()
        $sr.Close()
        if (-not $txt) { return $null }
        return ($txt | ConvertFrom-Json)
    } catch { return $null }
}

function Get-DiskNumberFromId([string]$id, $num) {
    if ($null -ne $num -and [string]$num -ne '') {
        $n = 0
        if ([int]::TryParse([string]$num, [ref]$n)) { return $n }
    }
    if ($id -match '(\d+)\s*$') { return [int]$Matches[1] }
    return -1
}

$script:devCache = @()
$script:devCacheAt = [datetime]::MinValue
function Get-UsbDevices([switch]$Force) {
    $now = Get-Date
    if (-not $Force -and (($now - $script:devCacheAt).TotalMilliseconds -lt 1500)) { return $script:devCache }
    $list = New-Object System.Collections.ArrayList
    $disks = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsSystem -and -not $_.IsBoot } | Sort-Object Number)
    foreach ($d in $disks) {
        $parts = @(Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | Sort-Object PartitionNumber)
        $mp = @($parts | ForEach-Object { ([string]$_.DriveLetter) + ':\' })
        $totalBytes = [int64]$d.Size
        $sectorSize = [int]$d.LogicalSectorSize
        $reasons = New-Object System.Collections.ArrayList
        if ($sectorSize -ne 512) { [void]$reasons.Add('逻辑扇区需 512 字节（当前 ' + $sectorSize + '）') }
        if ($totalBytes -lt 256MB -or $totalBytes -gt 512GB) { [void]$reasons.Add('容量需 256MB~512GB') }
        $totalMb = [int64][math]::Floor($totalBytes / 1MB)
        $partMb = [int64][math]::Min($totalMb - 64, 32000)
        if ($partMb -lt 256) { [void]$reasons.Add('容量过小') }
        $scheme = ''
        try { $scheme = [string]$d.PartitionStyle } catch {}
        if (-not $scheme -or $scheme -eq 'RAW') { $scheme = '未识别' }
        $item = [ordered]@{
            id           = ('disk' + $d.Number)
            disk_number  = [int]$d.Number
            name         = [string]$d.FriendlyName
            size_bytes   = $totalBytes
            size_human   = (Format-Human $totalBytes)
            bus          = 'USB'
            scheme       = $scheme
            mounted      = ($mp.Count -gt 0)
            mount_points = @($mp)
            sector_size  = $sectorSize
            can_make     = ($reasons.Count -eq 0)
            reasons      = @($reasons.ToArray())
            part_human   = (Format-Human ([int64]($partMb * 1MB)))
        }
        [void]$list.Add($item)
    }
    $script:devCache = @($list.ToArray())
    $script:devCacheAt = Get-Date
    return $script:devCache
}

function Get-JobSnapshot {
    $snap = $null
    if (Test-Path -LiteralPath $StatusFile) {
        try {
            $fs = [System.IO.File]::Open($StatusFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
            $txt = $sr.ReadToEnd()
            $sr.Close()
            $fs.Close()
            if ($txt -and $txt.Trim()) { $snap = $txt | ConvertFrom-Json }
        } catch { $snap = $null }
    }
    if ($null -eq $snap) {
        return [ordered]@{ state = 'idle'; mode = 'n2'; stage = ''; message = ''; logs = @(); elapsed = 0; device_id = ''; result = $null; error = $null }
    }
    if ($script:workerProc -and $script:workerProc.HasExited -and ([string]$snap.state) -eq 'running') {
        return [ordered]@{
            state     = 'error'
            stage     = [string]$snap.stage
            message   = '制作进程意外退出'
            logs      = @($snap.logs)
            elapsed   = [int]$snap.elapsed
            device_id = [string]$snap.device_id
            result    = $null
            error     = '制作进程意外退出（可能被系统或安全软件关闭）。请重新插拔 U 盘后再试一次'
        }
    }
    return $snap
}

$PAGE_HTML = @'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Tesla 离线安装盘制作工具</title>
<style>
  :root {
    --bg: #f4f5f7; --card: #ffffff; --ink: #16181d; --muted: #6b7280; --line: #e5e7eb;
    --accent: #e11d2e; --accent-ink: #fff; --ok: #15803d; --ok-bg: #ecfdf3;
    --warn: #b45309; --warn-bg: #fffbeb; --err: #b91c1c; --err-bg: #fef2f2;
    --blue: #1d4ed8; --blue-bg: #eff6ff;
  }
  * { box-sizing: border-box; }
  html, body { margin: 0; padding: 0; }
  body {
    background: var(--bg); color: var(--ink);
    font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB",
                 "Microsoft YaHei", "Segoe UI", Roboto, sans-serif;
    font-size: 14px; line-height: 1.55; -webkit-font-smoothing: antialiased;
  }
  .wrap { max-width: 1080px; margin: 0 auto; padding: 26px 20px 48px; }
  header { display: flex; align-items: center; gap: 14px; margin-bottom: 6px; }
  .logo { width: 44px; height: 44px; border-radius: 12px; background: #111318; color: #fff;
          display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 22px; letter-spacing: -1px; }
  h1 { font-size: 21px; margin: 0; font-weight: 700; letter-spacing: 0.2px; }
  .sub { color: var(--muted); font-size: 13px; margin-top: 2px; }
  .steps { display: flex; flex-wrap: wrap; gap: 8px; margin: 16px 0 20px; }
  .step { background: var(--card); border: 1px solid var(--line); border-radius: 999px;
          padding: 6px 12px; font-size: 12.5px; color: #374151; display: flex; gap: 7px; align-items: center; }
  .step b { display: inline-flex; width: 18px; height: 18px; border-radius: 50%; background: #111318; color: #fff;
            align-items: center; justify-content: center; font-size: 11px; font-weight: 700; }
  .grid { display: grid; grid-template-columns: 1.08fr 0.92fr; gap: 18px; align-items: start; }
  @media (max-width: 860px) { .grid { grid-template-columns: 1fr; } }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 14px; padding: 18px; box-shadow: 0 1px 2px rgba(16,24,40,.04); }
  .card + .card { margin-top: 16px; }
  .card h2 { font-size: 14.5px; margin: 0 0 12px; display: flex; align-items: center; justify-content: space-between; gap: 10px; }
  .btn { appearance: none; border: 1px solid var(--line); background: #fff; color: var(--ink);
         border-radius: 9px; padding: 8px 14px; font-size: 13.5px; cursor: pointer; font-weight: 600; }
  .btn:hover { background: #f9fafb; }
  .btn:disabled { opacity: .45; cursor: not-allowed; }
  .btn.primary { background: var(--accent); border-color: var(--accent); color: var(--accent-ink); padding: 12px 18px; font-size: 15px; width: 100%; border-radius: 11px; }
  .btn.primary:hover { background: #c8182a; }
  .btn.small { padding: 5px 10px; font-size: 12.5px; font-weight: 500; }
  .devlist { display: flex; flex-direction: column; gap: 10px; }
  .dev { border: 1.5px solid var(--line); border-radius: 12px; padding: 12px 14px; cursor: pointer; transition: border-color .15s, background .15s; display: flex; gap: 12px; align-items: flex-start; }
  .dev:hover { background: #fafafa; }
  .dev.sel { border-color: #111318; background: #fbfbfc; }
  .dev.dis { opacity: .62; cursor: not-allowed; }
  .radio { width: 17px; height: 17px; border-radius: 50%; border: 2px solid #9ca3af; flex: 0 0 auto; margin-top: 2px; position: relative; }
  .dev.sel .radio { border-color: var(--accent); }
  .dev.sel .radio::after { content: ""; position: absolute; inset: 3px; border-radius: 50%; background: var(--accent); }
  .dev .name { font-weight: 650; font-size: 14.5px; word-break: break-all; }
  .dev .meta { color: var(--muted); font-size: 12.5px; margin-top: 3px; }
  .tags { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 7px; }
  .tag { font-size: 11.5px; padding: 2px 8px; border-radius: 999px; background: #f3f4f6; color: #374151; font-weight: 500; }
  .tag.g { background: var(--ok-bg); color: var(--ok); }
  .tag.r { background: var(--err-bg); color: var(--err); }
  .tag.b { background: var(--blue-bg); color: var(--blue); }
  .empty { color: var(--muted); text-align: center; padding: 26px 8px; font-size: 13.5px; }
  .warnbox { background: var(--warn-bg); border: 1px solid #fde68a; color: #78350f; border-radius: 10px; padding: 10px 12px; font-size: 12.8px; margin: 4px 0 12px; }
  .errbox { background: var(--err-bg); border: 1px solid #fecaca; color: var(--err); border-radius: 10px; padding: 10px 12px; font-size: 13px; margin: 10px 0 0; white-space: pre-wrap; word-break: break-word; }
  .okbox { background: var(--ok-bg); border: 1px solid #bbf7d0; color: #14532d; border-radius: 10px; padding: 12px 14px; font-size: 13px; margin-top: 10px; }
  .okbox b { font-size: 14px; }
  .check { display: flex; gap: 9px; align-items: flex-start; font-size: 13px; margin: 8px 0 14px; cursor: pointer; user-select: none; }
  .check input { margin-top: 2px; width: 15px; height: 15px; accent-color: var(--accent); }
  .payload-list { list-style: none; padding: 0; margin: 0; font-size: 13px; }
  .payload-list li { display: flex; gap: 8px; padding: 5px 0; border-bottom: 1px dashed #eef0f2; color: #374151; }
  .payload-list li:last-child { border-bottom: none; }
  .payload-list .dot { color: var(--ok); font-weight: 700; flex: 0 0 auto; }
  .kv { display: flex; justify-content: space-between; gap: 12px; font-size: 12.8px; color: #4b5563; padding: 3px 0; }
  .kv b { color: var(--ink); font-weight: 600; }
  .progress { margin-top: 14px; }
  .stages { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 10px; }
  .st { font-size: 11.8px; padding: 3px 9px; border-radius: 999px; background: #f3f4f6; color: #6b7280; }
  .st.cur { background: #111318; color: #fff; animation: pulse 1.3s infinite; }
  .st.done { background: var(--ok-bg); color: var(--ok); }
  @keyframes pulse { 0%,100% { opacity: 1; } 50% { opacity: .55; } }
  .msg { font-size: 13px; color: #374151; margin: 6px 0; }
  pre.log { background: #0f1115; color: #d1d5db; border-radius: 10px; padding: 10px 12px; font-size: 11.8px;
            line-height: 1.55; max-height: 170px; overflow: auto; margin: 10px 0 0; white-space: pre-wrap; word-break: break-all;
            font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
  .foot { color: var(--muted); font-size: 12.3px; margin-top: 22px; line-height: 1.8; }
  .foot b { color: #374151; }
  .badge { font-size: 11.5px; padding: 2px 8px; border-radius: 999px; font-weight: 600; }
  .badge.run { background: var(--blue-bg); color: var(--blue); }
  .badge.ok { background: var(--ok-bg); color: var(--ok); }
  .badge.err { background: var(--err-bg); color: var(--err); }
  .row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
  .grow { flex: 1; }
  .tabs { display: flex; gap: 10px; margin: 16px 0 18px; flex-wrap: wrap; }
  .tab { appearance: none; border: 1.5px solid var(--line); background: #fff; border-radius: 12px; padding: 10px 16px;
         cursor: pointer; text-align: left; font-family: inherit; color: #374151; line-height: 1.35; }
  .tab b { display: block; font-size: 14.5px; color: var(--ink); font-weight: 700; }
  .tab span { display: block; font-size: 12px; color: var(--muted); margin-top: 2px; }
  .tab.on { border-color: var(--accent); background: #fff7f8; box-shadow: 0 0 0 1px var(--accent) inset; }
  .tab.on b { color: var(--accent); }
  .panel { display: none; }
  .panel.on { display: block; }
  .inspect { margin-top: 14px; padding-top: 12px; border-top: 1px dashed var(--line); }
  .inspect pre.log { max-height: 260px; }
  .support-box { background: #f9fafb; border: 1px solid var(--line); border-radius: 10px; padding: 10px 12px; font-size: 12.5px; color: #4b5563; margin-top: 10px; line-height: 1.7; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div class="logo">T</div>
    <div>
      <h1>Tesla 离线安装盘 · 制作工具</h1>
      <div class="sub">把任意 U 盘做成 Box 改装车机「一键自动安装盘」 · Windows 网页版（免 Python，系统自带 PowerShell）</div>
    </div>
  </header>

  <div class="steps">
    <div class="step"><b>1</b> 插入 U 盘</div>
    <div class="step"><b>2</b> 在下面选中它</div>
    <div class="step"><b>3</b> 勾选确认并点「开始制作」</div>
    <div class="step"><b>4</b> 完成后弹出 U 盘，插到车机</div>
  </div>

  <div class="tabs">
    <button class="tab on" id="tabN2" type="button"><b>旧固件 · 2026.26.200.11</b><span>N-2 扇区方式 · U 盘做成 FAT32 安装盘（已验证）</span></button>
    <button class="tab" id="tabLvm" type="button"><b>新固件 · 2026.26.300.12</b><span>LVM 触发方式 · 整盘镜像（先装 PlaidBox 再装全部功能）</span></button>
  </div>

  <div class="grid">
    <div>
      <div class="card">
        <h2>检测到的 USB 设备
          <button class="btn small" id="refreshBtn">刷新</button>
        </h2>
        <div id="devErr" class="errbox" style="display:none"></div>
        <div class="devlist" id="devlist"><div class="empty">正在检测 U 盘…</div></div>
        <div class="meta" id="platInfo" style="color:var(--muted);font-size:12px;margin-top:10px"></div>
      </div>

      <div class="panel on" id="panelN2">
      <div class="card" id="makeCard">
        <h2>开始制作（旧固件 · N-2 方式）</h2>
        <div class="warnbox">
          制作会把所选 U 盘 <b>整个清空</b> 并重新格式化为 MBR + FAT32，写入离线安装负载（<span id="payloadSize">…</span>）和 N-2 触发指令。
          请确认里面没有重要数据。制作过程约 1~3 分钟，需要管理员授权。
        </div>
        <label class="check" id="confirmWrap">
          <input type="checkbox" id="confirmChk">
          <span>我确认已选中的 U 盘里没有需要保留的数据，同意清空并制作安装盘</span>
        </label>
        <button class="btn primary" id="makeBtn" disabled>开始制作</button>
        <div id="progressWrap" class="progress" style="display:none">
          <div class="stages" id="stages"></div>
          <div class="msg" id="stageMsg"></div>
          <div class="msg" id="elapsed" style="color:var(--muted)"></div>
          <pre class="log" id="logBox"></pre>
        </div>
        <div id="resultWrap"></div>
      </div>
      </div>

      <div class="panel" id="panelLvm">
        <div class="card" id="lvmCard">
          <h2>开始制作（新固件 · 2026.26.300.12 · LVM 方式）</h2>
          <div class="warnbox">
            适配 <b>2026.26.300.12（INFOZ，lvm2 2.03.31 / B_66030）</b>：把 U 盘<b>整盘重写</b>为 LVM2 PV 触发镜像（无分区表）：<br>
            ① 前 128MB 伪造 LVM2 PV 元数据（车机 udev 自动以 root 调 pvscan 时触发并执行 U 盘上的引导脚本）；<br>
            ② 引导脚本 → root 代理 → <b>先离线安装 PlaidBox v2.9.9（官方 ECDSA 签名校验）</b>，再<b>自动装全部功能</b>（自定义车模 / SR / AllPlay / 补丁 / 6 个应用包，即旧固件那套负载）；<br>
            ③ 制作约 1~3 分钟，U 盘需要 ≥ 约 <span id="lvmNeed">…</span> 空间，U 盘原有分区和文件<b>全部消失</b>。
          </div>
          <label class="check" id="lvmConfirmWrap">
            <input type="checkbox" id="lvmConfirmChk">
            <span>我确认已选中的 U 盘里没有需要保留的数据，同意整盘清空并写入 300.12 LVM 安装镜像</span>
          </label>
          <button class="btn primary" id="lvmMakeBtn" disabled>开始制作（300.12 LVM 安装盘）</button>
          <div id="lvmProgressWrap" class="progress" style="display:none">
            <div class="stages" id="lvmStages"></div>
            <div class="msg" id="lvmStageMsg"></div>
            <div class="msg" id="lvmElapsed" style="color:var(--muted)"></div>
            <pre class="log" id="lvmLogBox"></pre>
          </div>
          <div id="lvmResultWrap"></div>
          <div class="inspect">
            <button class="btn small" id="inspectBtn">读取车机安装结果</button>
            <button class="btn small" id="verifyBtn">校验 U 盘镜像</button>
            <div id="inspectWrap"></div>
            <div id="verifyWrap"></div>
          </div>
          <div class="support-box">
            <b>车机上怎么用（300.12）：</b>P 档驻车、屏幕亮着 → 把这支 U 盘<b>插上即可</b>（不用拔出）→ 等 1~2 分钟自动安装，屏幕会弹 PlaidBox 安装进度 → 装完拔下 U 盘插回电脑，点「读取车机安装结果」查看状态与日志。<br>
            <b>仅适配</b> 2026.26.300.12（B_66030 / lvm2 2.03.31 / 内核无 DISKSEQ）；OTA 升级或其它版本请改用旧固件栏或等适配更新。补丁按旧固件字节逐点校验，300.12 上不匹配的会自动跳过，不会刷坏车机。
          </div>
        </div>
      </div>
    </div>

    <div>
      <div class="card">
        <h2>会装进别人车机的内容</h2>
        <ul class="payload-list">
          <li><span class="dot">✓</span><span>PlaidBox 商店启用 + 开机自启，6 个离线应用包：<b>顶栏胶囊 sys.hud</b>、<b>工具箱 tesla.toolbox</b>、<b>Tailscale</b>、<b>ZeroTier</b>、<b>Root Cockpit</b>、<b>车机 WiFi 热点</b></span></li>
          <li><span class="dot">✓</span><span>功能补丁：<b>自动换挡</b>、<b>智能召唤 1000m</b>、<b>车侧实时摄像头 + 远程哨兵直播</b>、<b>哨兵模式</b>、<b>行车观影</b>、<b>喇叭音效</b>、<b>AI 远光灯</b>（按 2026.26.200.11 字节逐点校验，不匹配自动跳过）</span></li>
          <li><span class="dot">✓</span><span><b>车辆模型管理器 + F1 SF-26 等自定义车模</b> + 解除 P 档切换限制 + <b>换档锁定自定义车模</b></span></li>
          <li><span class="dot">✓</span><span><b>AllPlay 无线 CarPlay</b>（重启后自动恢复）</span></li>
          <li><span class="dot">✓</span><span>侧载图标同步，防止图标消失；装完后每次车机重启插拔 U 盘即可离线恢复全部功能</span></li>
          <li style="color:var(--muted)"><span class="dot" style="color:#9ca3af">–</span><span>Grok 默认不装（依赖个人 Mac 后端，已从负载移除）；<b>SR 显示增强</b>补丁产物已随盘安装（默认自定义车模生效），把 config 里 INCLUDE_SR=1 再插拔一次 U 盘即切到 SR</span></li>
        </ul>
      </div>

      <div class="card">
        <h2>制作完成后怎么用（写在 U 盘 README.txt）</h2>
        <div style="font-size:13px;color:#374151;line-height:1.9">
          <b>第一次装（全新 Box 车机）：</b><br>
          ① P 档驻车、屏幕亮着；② U 盘插上车机等 5 秒；③ <b>拔出</b>（这一步触发引导）；④ <b>马上插回去保持插着</b>；⑤ 等 3~6 分钟自动装完（期间黑屏重启属正常）。<br>
          <b>之后每次车机重启恢复：</b>插上 5 秒再拔出，等约 1 分钟（屏幕闪一下重启桌面）即可。
        </div>
        <div class="kv" style="margin-top:10px"><span>只适用于</span><b>PlaidBox（Box 商店）改装车机</b></div>
        <div class="kv"><span>无商店的普通车机</span><b>脚本检测到后直接退出，不会乱改</b></div>
      </div>
      <div class="card">
        <h2>本工具</h2>
        <div class="kv"><span>运行平台</span><b id="kvPlat">-</b></div>
        <div class="kv"><span>管理员授权</span><b id="kvElev">-</b></div>
        <div class="kv"><span>负载文件数 / 大小</span><b id="kvPayload">-</b></div>
        <div class="kv"><span>负载清单生成时间</span><b id="kvBuilt">-</b></div>
        <div class="kv"><span>300.12 LVM 模式</span><b id="kvLvm">-</b></div>
        <div class="row" style="margin-top:12px"><button class="btn small" id="quitBtn">关闭制作工具</button><span id="quitMsg" style="color:var(--muted);font-size:12px"></span></div>
      </div>
    </div>
  </div>

  <div class="foot">
    <b>注意：</b>① 本工具只枚举 USB 外置存储，内置硬盘/系统盘不会出现在列表中，后台也会再次独立复核；② 制作会清空 U 盘，请提前备份；③ 旧固件模式的原 N-2 扇区会备份在本工具目录 backups/ 下；
    ④ 功能补丁与固件版本绑定（旧固件默认面向 2026.26.200.11 INFOZ，新固件栏面向 2026.26.300.12），其它固件逐点校验失败会自动跳过，不会刷坏车机。
  </div>
</div>

<script>
const STAGES = [
  ["precheck", "校验负载"],
  ["format", "格式化 U 盘"],
  ["mount", "等待挂载"],
  ["copy", "拷贝负载并校验"],
  ["write_n2", "写入触发扇区"],
  ["remount", "重新挂载"],
  ["done", "完成"]
];
const LVM_STAGES = [
  ["payload", "打包离线负载"],
  ["image", "组装 LVM 镜像"],
  ["precheck", "复核 U 盘"],
  ["write", "整盘写入 U 盘"],
  ["verify", "回读校验"],
  ["eject", "弹出 U 盘"],
  ["done", "完成"]
];
const $ = (id) => document.getElementById(id);
let selected = null;
let devices = [];
let payload = null;
let lvm = null;
let lvmOk = false;
let jobState = "idle";
let busy = false;
let lastKey = "";

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text !== undefined) e.textContent = text;
  return e;
}

function renderDevices() {
  const box = $("devlist");
  box.innerHTML = "";
  if (!devices.length) {
    box.appendChild(el("div", "empty", "没有检测到 USB 外设。请插好 U 盘后点右上角「刷新」。"));
    return;
  }
  devices.forEach(d => {
    const card = el("div", "dev" + (selected === d.id ? " sel" : "") + (d.can_make ? "" : " dis"));
    card.onclick = () => { if (!d.can_make || busy) return; selected = d.id; renderDevices(); updateMakeBtn(); };
    const radio = el("div", "radio");
    const body = el("div", "grow");
    body.appendChild(el("div", "name", d.name + "  ·  " + d.size_human));
    body.appendChild(el("div", "meta", d.id + " · " + d.bus + " · 分区表 " + (d.scheme || "未识别") +
      (d.mounted ? (" · 已挂载 " + (d.mount_points.join(", ") || "")) : " · 未挂载")));
    const tags = el("div", "tags");
    if (d.can_make) {
      tags.appendChild(el("span", "tag g", "可制作"));
      tags.appendChild(el("span", "tag", "将格式化为 " + d.part_human + " FAT32（尾部留空）"));
    } else {
      tags.appendChild(el("span", "tag r", "不可用"));
      d.reasons.forEach(r => tags.appendChild(el("span", "tag r", r)));
    }
    if (d.sector_size) tags.appendChild(el("span", "tag b", "扇区 " + d.sector_size + "B"));
    body.appendChild(tags);
    card.appendChild(radio);
    card.appendChild(body);
    box.appendChild(card);
  });
  // 自动选中第一个可用设备
  if (selected && !devices.some(d => d.id === selected)) selected = null;
  if (!selected) {
    const first = devices.find(d => d.can_make);
    if (first) { selected = first.id; renderDevices(); }
  }
  updateMakeBtn();
}

function updateMakeBtn() {
  const can = selected && devices.some(d => d.id === selected && d.can_make) && !busy;
  $("makeBtn").disabled = !(can && $("confirmChk").checked);
  $("lvmMakeBtn").disabled = !(can && $("lvmConfirmChk").checked && lvmOk);
  $("inspectBtn").disabled = !(selected && !busy);
  $("verifyBtn").disabled = !(selected && !busy);
}

function jobLogs(job) {
  if (Array.isArray(job.logs)) return job.logs;
  if (job.logs === null || job.logs === undefined || job.logs === "") return [];
  return [String(job.logs)];
}

function renderStageList(wrapId, stages, stage, state) {
  const wrap = $(wrapId);
  wrap.innerHTML = "";
  let curIdx = stages.findIndex(s => s[0] === stage);
  if (state === "done") curIdx = stages.length;
  stages.forEach((s, i) => {
    let cls = "st";
    if (state === "done" || i < curIdx) cls += " done";
    else if (i === curIdx) cls += " cur";
    wrap.appendChild(el("span", cls, (state === "done" || i < curIdx ? "✓ " : "") + s[1]));
  });
}

function renderStages(stage, state) {
  renderStageList("stages", STAGES, stage, state);
}

function renderJobLvm(job) {
  if (job.state !== "idle") $("lvmProgressWrap").style.display = "block";
  if (job.state === "running") {
    renderStageList("lvmStages", LVM_STAGES, job.stage, "running");
    $("lvmStageMsg").textContent = job.message || "制作中…";
    $("lvmElapsed").textContent = "已用时 " + (job.elapsed || 0) + " 秒 · 正在处理 U 盘，请勿拔盘、不要关闭授权窗口";
    $("lvmLogBox").textContent = jobLogs(job).join("\n");
    $("lvmLogBox").scrollTop = $("lvmLogBox").scrollHeight;
    $("lvmResultWrap").innerHTML = "";
    $("lvmMakeBtn").disabled = true;
    $("refreshBtn").disabled = true;
    document.querySelectorAll(".dev").forEach(e => e.classList.add("dis"));
    return;
  }
  $("refreshBtn").disabled = false;
  if (job.state === "done" && job.result) {
    renderStageList("lvmStages", LVM_STAGES, "done", "done");
    $("lvmStageMsg").textContent = "制作完成";
    $("lvmElapsed").textContent = "用时 " + (job.elapsed || 0) + " 秒";
    $("lvmLogBox").textContent = jobLogs(job).join("\n");
    const r = job.result;
    const wrap = $("lvmResultWrap");
    wrap.innerHTML = "";
    const box = el("div", "okbox");
    box.innerHTML = "<b>✓ 2026.26.300.12 LVM 离线安装盘制作完成（已回读校验）</b><br>" +
      "整盘镜像 " + ((r.image_bytes || 0) / 1048576).toFixed(0) + " MB（PV 基底 128MB + 离线负载 " + ((r.payload_bytes || 0) / 1048576).toFixed(0) + " MB）<br>" +
      "负载落点：LBA " + (r.payload_lba ?? "-") + " · 状态扇区 LBA " + (r.status_lba ?? "-") + " · 日志 LBA " + (r.log_lba ?? "-") + "<br>" +
      "镜像 SHA-256：" + String(r.image_sha256 || "").slice(0, 16) + "…（回读一致）<br><br>" +
      "<b>下一步：</b>拔下 U 盘 → 车机 P 档驻车、屏幕亮着 → 直接插上 U 盘（不用拔出）→ 等 1~2 分钟自动安装（屏幕会弹 PlaidBox 安装进度）→ 装完拔下 U 盘插回电脑，点下面「读取车机安装结果」看日志。";
    wrap.appendChild(box);
    const row = el("div", "row");
    row.style.marginTop = "10px";
    const ej = el("button", "btn", "安全弹出 U 盘");
    ej.onclick = async () => {
      ej.disabled = true;
      try {
        const res = await fetch("/api/eject", { method: "POST", headers: {"Content-Type": "application/json"},
          body: JSON.stringify({ device_id: r.device || job.device_id }) }).then(r => r.json());
        ej.textContent = res.ok ? (res.message || "已弹出") : ("弹出失败：" + (res.error || ""));
      } catch (e) { ej.textContent = "弹出失败：" + e; }
    };
    row.appendChild(ej);
    wrap.appendChild(row);
    return;
  }
  if (job.state === "error") {
    renderStageList("lvmStages", LVM_STAGES, job.stage, "error");
    $("lvmStageMsg").textContent = "制作失败";
    $("lvmElapsed").textContent = "用时 " + (job.elapsed || 0) + " 秒";
    $("lvmLogBox").textContent = jobLogs(job).join("\n");
    $("lvmResultWrap").innerHTML = "";
    const box = el("div", "errbox");
    box.textContent = "制作失败：" + (job.error || "未知错误") + "\n重新插拔 U 盘后点「刷新」再试一次。";
    $("lvmResultWrap").appendChild(box);
    return;
  }
}

function renderJob(job) {
  jobState = job.state;
  busy = job.state === "running";
  if (job.mode === "lvm") {
    renderJobLvm(job);
    updateMakeBtn();
    return;
  }
  if (job.state !== "idle") $("progressWrap").style.display = "block";
  if (job.state === "running") {
    renderStages(job.stage, "running");
    $("stageMsg").textContent = job.message || "制作中…";
    $("elapsed").textContent = "已用时 " + (job.elapsed || 0) + " 秒 · 请保持授权窗口/终端打开，不要拔 U 盘";
    $("logBox").textContent = jobLogs(job).join("\n");
    $("logBox").scrollTop = $("logBox").scrollHeight;
    $("resultWrap").innerHTML = "";
    $("makeBtn").disabled = true;
    $("refreshBtn").disabled = true;
    document.querySelectorAll(".dev").forEach(e => e.classList.add("dis"));
    return;
  }
  $("refreshBtn").disabled = false;
  if (job.state === "done" && job.result) {
    renderStages("done", "done");
    $("stageMsg").textContent = "制作完成";
    $("elapsed").textContent = "用时 " + (job.elapsed || 0) + " 秒";
    $("logBox").textContent = jobLogs(job).join("\n");
    const r = job.result;
    const wrap = $("resultWrap");
    wrap.innerHTML = "";
    const box = el("div", "okbox");
    box.innerHTML = "<b>✓ 安装盘制作完成（已回读校验）</b><br>" +
      "文件 " + (r.files_copied ?? "-") + " 个 / " + ((r.bytes_copied || 0) / 1048576).toFixed(1) + " MB 已拷贝到 U 盘<br>" +
      "N-2 触发扇区：" + (r.target_sector ?? "-") + "（SHA-256 回读一致）<br>" +
      "原扇区备份：" + (r.backup_file || "backups/ 下") + "<br>" +
      "挂载点：" + (r.mount_point || "-") + "<br><br>" +
      "<b>下一步：</b>先点下面按钮安全弹出 U 盘 → 拿到 Box 车机上：P 档 → 插 5 秒 → 拔出 → 插回保持插着等 3~6 分钟自动装完。";
    wrap.appendChild(box);
    const row = el("div", "row");
    row.style.marginTop = "10px";
    const ej = el("button", "btn", "安全弹出 U 盘");
    ej.onclick = async () => {
      ej.disabled = true;
      try {
        const res = await fetch("/api/eject", { method: "POST", headers: {"Content-Type": "application/json"},
          body: JSON.stringify({ device_id: r.device || job.device_id }) }).then(r => r.json());
        ej.textContent = res.ok ? (res.message || "已弹出") : ("弹出失败：" + (res.error || ""));
      } catch (e) { ej.textContent = "弹出失败：" + e; }
    };
    row.appendChild(ej);
    wrap.appendChild(row);
    return;
  }
  if (job.state === "error") {
    renderStages(job.stage, "error");
    $("stageMsg").textContent = "制作失败";
    $("elapsed").textContent = "用时 " + (job.elapsed || 0) + " 秒";
    $("logBox").textContent = jobLogs(job).join("\n");
    $("resultWrap").innerHTML = "";
    const box = el("div", "errbox");
    box.textContent = "制作失败：" + (job.error || "未知错误") + "\n可重新插拔 U 盘后点「刷新」再试一次。";
    $("resultWrap").appendChild(box);
    return;
  }
}

async function fetchState() {
  try {
    const s = await fetch("/api/state").then(r => r.json());
    payload = s.payload;
    $("kvPlat").textContent = s.platform || "-";
    $("kvElev").textContent = s.elevation || "-";
    $("payloadSize").textContent = payload.bytes_human;
    $("kvPayload").textContent = payload.files + " 个 / " + payload.bytes_human;
    $("kvBuilt").textContent = payload.created_at || "-";
    lvm = s.lvm || {ok: false};
    lvmOk = !!lvm.ok;
    $("lvmNeed").textContent = lvm.ok ? lvm.need_human : "?";
    $("kvLvm").textContent = lvm.ok ? ("可用 · 镜像约 " + lvm.need_human) : (lvm.error || "不可用");
    $("platInfo").textContent = "本机：" + (s.platform || "") + " · " + (s.elevation || "");
    const key = JSON.stringify(s.devices.map(d => [d.id, d.size_bytes, d.mounted, d.can_make]));
    if (key !== lastKey) {
      lastKey = key;
      devices = s.devices || [];
      renderDevices();
    }
    if (s.device_error) { $("devErr").style.display = "block"; $("devErr").textContent = s.device_error; }
    else { $("devErr").style.display = "none"; }
    renderJob(s.job);
    updateMakeBtn();
  } catch (e) {
    // 服务退出或重启中，静默忽略
  }
}

function setMode(m) {
  $("tabN2").classList.toggle("on", m === "n2");
  $("tabLvm").classList.toggle("on", m === "lvm");
  $("panelN2").classList.toggle("on", m === "n2");
  $("panelLvm").classList.toggle("on", m === "lvm");
}
$("tabN2").onclick = () => setMode("n2");
$("tabLvm").onclick = () => setMode("lvm");
$("refreshBtn").onclick = () => { lastKey = ""; fetchState(); };
$("confirmChk").onchange = updateMakeBtn;
$("lvmConfirmChk").onchange = updateMakeBtn;
$("lvmMakeBtn").onclick = async () => {
  if (!selected) return;
  const dev = devices.find(d => d.id === selected);
  if (!dev) return;
  if (!confirm("即将把整盘清空写入 2026.26.300.12 LVM 安装镜像：\n" + dev.name + "（" + dev.size_human + "，" + dev.id + "）\n\n确定继续制作吗？")) return;
  $("lvmMakeBtn").disabled = true;
  try {
    const res = await fetch("/api/make", { method: "POST", headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ device_id: selected, mode: "lvm", confirm: true, phrase: "FORMAT-USB" }) }).then(r => r.json());
    if (!res.ok) { alert("无法开始：" + (res.error || "")); }
  } catch (e) { alert("请求失败：" + e); }
  fetchState();
};
$("inspectBtn").onclick = async () => {
  if (!selected) return;
  const w = $("inspectWrap");
  w.innerHTML = "";
  w.appendChild(el("div", "msg", "正在读取 U 盘上的车机安装结果（可能弹出管理员授权）…"));
  try {
    const res = await fetch("/api/inspect", { method: "POST", headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ device_id: selected }) }).then(r => r.json());
    w.innerHTML = "";
    if (!res.ok) { w.appendChild(el("div", "errbox", "读取失败：" + (res.error || "未知错误"))); return; }
    const st = String(res.status || "").trim();
    const lg = String(res.log || "").trim();
    if (!st && !lg) {
      w.appendChild(el("div", "msg", "这支 U 盘上还没有车机安装记录：请先按说明在车机上插入安装，再插回电脑读取。"));
      return;
    }
    if (st) {
      const b = el("div", "okbox");
      b.style.whiteSpace = "pre-wrap";
      b.textContent = st;
      w.appendChild(b);
    }
    if (lg) {
      const pre = el("pre", "log", lg);
      pre.style.maxHeight = "260px";
      w.appendChild(pre);
    }
  } catch (e) {
    w.innerHTML = "";
    w.appendChild(el("div", "errbox", "读取失败：" + e));
  }
};
$("verifyBtn").onclick = async () => {
  if (!selected) return;
  const w = $("verifyWrap");
  w.innerHTML = "";
  w.appendChild(el("div", "msg", "正在只读校验 U 盘上的 300.12 LVM 镜像…"));
  try {
    const res = await fetch("/api/verify-lvm", { method: "POST", headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ device_id: selected }) }).then(r => r.json());
    w.innerHTML = "";
    if (!res.ok) { w.appendChild(el("div", "errbox", "校验失败：" + (res.error || "未知错误"))); return; }
    const verdict = String(res.verdict || "");
    let boxCls = "warnbox", prefix = "! ";
    if (!res.image_ok && !res.foreign) { boxCls = "errbox"; prefix = "✗ "; }
    else if (res.triggered) {
      const first = (String(res.status || "").split("\n")[0] || "");
      const okRun = /rc=0\b/.test(first);
      boxCls = okRun ? "okbox" : "errbox";
      prefix = okRun ? "✓ " : "✗ ";
    }
    const vbox = el("div", boxCls);
    vbox.style.whiteSpace = "pre-wrap";
    vbox.textContent = prefix + verdict;
    w.appendChild(vbox);
    const list = el("div", "");
    list.style.marginTop = "8px";
    (res.checks || []).forEach(c => {
      const row = el("div", "");
      row.style.cssText = "display:flex;gap:8px;font-size:12.5px;line-height:1.7;color:#374151";
      const mark = el("span", "", c.ok ? "✓" : "✗");
      mark.style.cssText = "flex:none;font-weight:700;color:" + (c.ok ? "var(--ok)" : "var(--err)");
      const txt = el("span", "", "");
      const nm = el("b", "", c.name + "：");
      txt.appendChild(nm);
      txt.appendChild(document.createTextNode(c.detail || ""));
      row.appendChild(mark);
      row.appendChild(txt);
      list.appendChild(row);
    });
    w.appendChild(list);
    const st = String(res.status || "").trim();
    const lg = String(res.log || "").trim();
    if (st) {
      const b = el("div", "okbox");
      b.style.whiteSpace = "pre-wrap";
      b.style.marginTop = "8px";
      b.textContent = st;
      w.appendChild(b);
    }
    if (lg) {
      const pre = el("pre", "log", lg);
      pre.style.maxHeight = "260px";
      w.appendChild(pre);
    }
  } catch (e) {
    w.innerHTML = "";
    w.appendChild(el("div", "errbox", "校验失败：" + e));
  }
};
$("makeBtn").onclick = async () => {
  if (!selected) return;
  const dev = devices.find(d => d.id === selected);
  if (!dev) return;
  if (!confirm("即将清空并格式化：\n" + dev.name + "（" + dev.size_human + "，" + dev.id + "）\n\n确定继续制作安装盘吗？")) return;
  $("makeBtn").disabled = true;
  try {
    const res = await fetch("/api/make", { method: "POST", headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ device_id: selected, mode: "n2", confirm: true, phrase: "FORMAT-USB" }) }).then(r => r.json());
    if (!res.ok) { alert("无法开始：" + (res.error || "")); }
  } catch (e) { alert("请求失败：" + e); }
  fetchState();
};

$("quitBtn").onclick = async () => {
  $("quitBtn").disabled = true;
  try {
    await fetch("/api/quit", { method: "POST", headers: {"Content-Type": "application/json"}, body: "{}" });
    $("quitMsg").textContent = "服务已停止，可以关闭此页面和黑色窗口了";
  } catch (e) { $("quitMsg").textContent = "服务已停止"; }
};

fetchState();
setInterval(fetchState, 1200);
</script>
</body>
</html>
'@

# ============================================================
# 主入口
# ============================================================
if ($Worker) {
    Invoke-Worker
    exit 0
}

# ---------- 提权到管理员 ----------
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $id
if (-not $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host '需要管理员权限，正在弹出授权窗口（请点“是”）...'
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    } catch {
        Write-Host ('提权失败：' + $_.Exception.Message)
        Pause-Exit 1
    }
    exit 0
}

# ---------- 检查工具文件 ----------
foreach ($p in @($PayloadDir, $ManifestPath, $PayloadFile)) {
    if (-not (Test-Path -LiteralPath $p)) {
        Write-Host ('缺少文件：' + $p)
        Write-Host '请保持工具目录完整（payload 文件夹、payload_manifest.json、n2_payload.bin 与脚本同级）。'
        Pause-Exit 1
    }
}
$payloadBytes = [System.IO.File]::ReadAllBytes($PayloadFile)
if ($payloadBytes.Length -ne 512) {
    Write-Host ('n2_payload.bin 必须为 512 字节，实际 ' + $payloadBytes.Length)
    Pause-Exit 1
}
$manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$fileList = @($manifest.files.PSObject.Properties)
if ($fileList.Count -lt 3) {
    Write-Host '负载清单异常（payload_manifest.json）'
    Pause-Exit 1
}

$payloadInfo = [ordered]@{
    files       = $fileList.Count
    bytes       = [int64]$manifest.total_bytes
    bytes_human = (Format-Human ([int64]$manifest.total_bytes))
    created_at  = [string]$manifest.created_at
}
$platformLabel = 'Windows 10/11 · 网页版（PowerShell 免 Python）'

# 清掉上次残留的任务状态
Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
$script:workerProc = $null
$script:quit = $false

# ---------- 启动本地网页服务 ----------
$listener = $null
$port = 0
foreach ($cand in 8799..8815) {
    $l = $null
    try {
        $l = New-Object System.Net.HttpListener
        $l.Prefixes.Add(('http://127.0.0.1:' + $cand + '/'))
        $l.Start()
        $listener = $l
        $port = $cand
        break
    } catch {
        try { if ($l) { $l.Close() } } catch {}
    }
}
if (-not $listener) {
    Write-Host '无法监听本地端口（8799~8815），请检查是否被安全软件或防火墙拦截。'
    Pause-Exit 1
}

$url = 'http://127.0.0.1:' + $port + '/'
$htmlBytes = [System.Text.Encoding]::UTF8.GetBytes($PAGE_HTML)

Write-Host ''
Write-Host '==============================================' -ForegroundColor DarkGray
Write-Host (' Tesla 离线安装盘制作工具（Windows 网页版）已启动：' + $url) -ForegroundColor Green
Write-Host ' 已在浏览器打开页面；若没自动打开，请手动复制上面的地址到浏览器。' -ForegroundColor Gray
Write-Host ' 请保持本窗口打开（关闭窗口或点网页上的「关闭制作工具」即停止服务）。' -ForegroundColor Gray
Write-Host '==============================================' -ForegroundColor DarkGray
Write-Host ''
try { Start-Process $url } catch {}

while ($true) {
    $ctx = $null
    try { $ctx = $listener.GetContext() } catch { break }
    try {
        $req = $ctx.Request
        $path = $req.Url.AbsolutePath
        $method = $req.HttpMethod

        if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
            Send-Bytes $ctx 200 $htmlBytes 'text/html; charset=utf-8'
        }
        elseif ($method -eq 'GET' -and $path -eq '/api/state') {
            $devices = @()
            $devErr = ''
            try { $devices = @(Get-UsbDevices) } catch { $devErr = $_.Exception.Message }
            Send-Json $ctx ([ordered]@{
                ok           = $true
                platform     = $platformLabel
                elevation    = '已获取管理员权限'
                devices      = $devices
                device_error = $devErr
                payload      = $payloadInfo
                lvm          = (Get-LvmInfo)
                job          = (Get-JobSnapshot)
            })
        }
        elseif ($method -eq 'GET' -and $path -eq '/api/status') {
            Send-Json $ctx ([ordered]@{ ok = $true; job = (Get-JobSnapshot) })
        }
        elseif ($method -eq 'POST' -and $path -eq '/api/make') {
            $body = Read-BodyJson $req
            if ($null -eq $body) { $body = [pscustomobject]@{} }
            if (([string]$body.phrase) -ne 'FORMAT-USB' -or ($body.confirm -ne $true)) {
                Send-Json $ctx ([ordered]@{ ok = $false; error = '缺少确认（需勾选确认并提交 FORMAT-USB）' })
            }
            elseif ($script:workerProc -and -not $script:workerProc.HasExited) {
                Send-Json $ctx ([ordered]@{ ok = $false; error = '已有制作任务在进行中，请等它结束' })
            }
            elseif (([string]$body.mode) -eq 'lvm' -and -not (Get-LvmInfo).ok) {
                Send-Json $ctx ([ordered]@{ ok = $false; error = ((Get-LvmInfo).error + '（请保持工具目录完整：lvm 文件夹与脚本同级）') })
            }
            else {
                $mode = 'n2'
                if (([string]$body.mode) -eq 'lvm') { $mode = 'lvm' }
                $dn = Get-DiskNumberFromId ([string]$body.device_id) $body.disk_number
                $devObj = $null
                try { $devObj = @(Get-UsbDevices -Force) | Where-Object { $_.disk_number -eq $dn } | Select-Object -First 1 } catch {}
                if ($dn -lt 0 -or -not $devObj) {
                    Send-Json $ctx ([ordered]@{ ok = $false; error = '未找到该 USB 磁盘（可能已拔出）' })
                }
                elseif (-not $devObj.can_make) {
                    Send-Json $ctx ([ordered]@{ ok = $false; error = ('该盘不可用：' + (@($devObj.reasons) -join '；')) })
                }
                else {
                    $initMsg = '正在启动制作进程…'
                    if ($mode -eq 'lvm') { $initMsg = '正在启动 300.12 LVM 制作进程…' }
                    $init = [ordered]@{
                        state = 'running'; mode = $mode; stage = 'precheck'; message = $initMsg; logs = @(); elapsed = 0
                        device_id = ('disk' + $dn); result = $null; error = $null
                    } | ConvertTo-Json -Depth 5
                    try { [System.IO.File]::WriteAllText($StatusFile, $init, $Utf8NoBom) } catch {}
                    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'), '-Worker', '-DeviceId', [string]$dn, '-Mode', $mode, '-StatusFile', ('"' + $StatusFile + '"'))
                    try {
                        $spParams = @{ FilePath = 'powershell.exe'; ArgumentList = $argList; PassThru = $true }
                        if ($env:OS -eq 'Windows_NT') { $spParams['WindowStyle'] = 'Hidden' }
                        $script:workerProc = Start-Process @spParams
                        Send-Json $ctx ([ordered]@{ ok = $true })
                    } catch {
                        $errTxt = '启动制作进程失败：' + $_.Exception.Message
                        $errJob = [ordered]@{
                            state = 'error'; mode = $mode; stage = 'precheck'; message = $errTxt; logs = @(); elapsed = 0
                            device_id = ('disk' + $dn); result = $null; error = $errTxt
                        } | ConvertTo-Json -Depth 5
                        try { [System.IO.File]::WriteAllText($StatusFile, $errJob, $Utf8NoBom) } catch {}
                        Send-Json $ctx ([ordered]@{ ok = $false; error = $errTxt })
                    }
                }
            }
        }
        elseif ($method -eq 'POST' -and $path -eq '/api/inspect') {
            $body = Read-BodyJson $req
            if ($null -eq $body) { $body = [pscustomobject]@{} }
            $dn = Get-DiskNumberFromId ([string]$body.device_id) $body.disk_number
            if ($dn -lt 0) {
                Send-Json $ctx ([ordered]@{ ok = $false; error = '未找到该 U 盘，请插好 U 盘后点「刷新」' })
            } else {
                Send-Json $ctx (Read-LvmResult $dn)
            }
        }
        elseif ($method -eq 'POST' -and $path -eq '/api/verify-lvm') {
            $body = Read-BodyJson $req
            if ($null -eq $body) { $body = [pscustomobject]@{} }
            $dn = Get-DiskNumberFromId ([string]$body.device_id) $body.disk_number
            if ($dn -lt 0) {
                Send-Json $ctx ([ordered]@{ ok = $false; error = '未找到该 U 盘，请插好 U 盘后点「刷新」' })
            } else {
                Send-Json $ctx (Test-LvmUsb $dn)
            }
        }
        elseif ($method -eq 'POST' -and $path -eq '/api/eject') {
            $body = Read-BodyJson $req
            if ($null -eq $body) { $body = [pscustomobject]@{} }
            $dn = Get-DiskNumberFromId ([string]$body.device_id) $body.disk_number
            try {
                $part = @(Get-Partition -DiskNumber $dn -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | Sort-Object PartitionNumber | Select-Object -First 1)
                if ($part.Count -eq 0) {
                    Send-Json $ctx ([ordered]@{ ok = $false; error = '该 U 盘当前没有盘符（可能已弹出）' })
                } else {
                    $dl = [string]$part[0].DriveLetter
                    $sh = New-Object -ComObject Shell.Application
                    $item = $sh.Namespace(17).ParseName(($dl + ':\'))
                    if ($item) { $item.InvokeVerb('Eject') }
                    Send-Json $ctx ([ordered]@{ ok = $true; message = ('已请求弹出（盘符 ' + $dl + ':），稍等几秒即可拔下 U 盘') })
                }
            } catch {
                Send-Json $ctx ([ordered]@{ ok = $false; error = ('弹出失败：' + $_.Exception.Message + '（可手动使用系统安全删除硬件）') })
            }
        }
        elseif ($method -eq 'POST' -and $path -eq '/api/quit') {
            Send-Json $ctx ([ordered]@{ ok = $true })
            $script:quit = $true
        }
        else {
            Send-Bytes $ctx 404 ([System.Text.Encoding]::UTF8.GetBytes('not found')) 'text/plain; charset=utf-8'
        }
    } catch {
        try { Send-Json $ctx ([ordered]@{ ok = $false; error = $_.Exception.Message }) } catch {}
    }
    if ($script:quit) { break }
}

try { $listener.Stop() } catch {}
try { $listener.Close() } catch {}
Write-Host '服务已停止，可关闭本窗口。' -ForegroundColor Gray
