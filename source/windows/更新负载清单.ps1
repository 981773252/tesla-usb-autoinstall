#requires -Version 5.1
# 改了 payload 里的文件（例如 config）后运行本脚本，重新生成 payload_manifest.json（大小 + SHA-256）
$ErrorActionPreference = 'Stop'
$ScriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$PayloadDir   = Join-Path $ScriptDir 'payload'
$ManifestPath = Join-Path $ScriptDir 'payload_manifest.json'
if (-not (Test-Path -LiteralPath $PayloadDir)) {
    Write-Host 'payload folder not found'
    Read-Host 'Press Enter to exit' | Out-Null
    exit 1
}
$files = [ordered]@{}
$total = [int64]0
$items = @(Get-ChildItem -LiteralPath $PayloadDir -Recurse -File | Where-Object { $_.Name -ne '.DS_Store' -and -not $_.Name.StartsWith('._') } | Sort-Object FullName)
foreach ($f in $items) {
    $rel = $f.FullName.Substring($PayloadDir.Length + 1).Replace('\', '/')
    $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower()
    $files[$rel] = [ordered]@{ size = $f.Length; sha256 = $h }
    $total = $total + $f.Length
}
$manifest = [ordered]@{
    version     = 1
    created_at  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    total_bytes = $total
    files       = $files
}
$json = $manifest | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText($ManifestPath, $json, (New-Object System.Text.UTF8Encoding($false)))
Write-Host ('manifest updated: ' + $items.Count + ' files, ' + [math]::Round($total / 1MB, 1) + ' MB')
Read-Host 'Press Enter to exit' | Out-Null
