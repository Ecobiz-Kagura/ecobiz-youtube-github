# OneDrive直下の画像を外付けドライブにバックアップ
# Windows PowerShell 5.1 / PowerShell 7
$ErrorActionPreference = 'Stop'

# ===== 設定 =====
$Source = 'C:\Users\user\OneDrive'
$DestinationFolder = 'oneDrive-images'
$ImagePatterns = @(
    '*.jpg','*.jpeg','*.jpe','*.jfif','*.png','*.gif','*.bmp',
    '*.tif','*.tiff','*.webp','*.heic','*.heif','*.avif',
    '*.ico','*.svg','*.svgz','*.psd','*.psb','*.tga','*.pcx',
    '*.dng','*.raw','*.cr2','*.cr3','*.nef','*.nrw','*.arw',
    '*.sr2','*.raf','*.orf','*.rw2','*.pef','*.x3f','*.jxl',
    '*.jp2','*.j2k','*.exr','*.hdr'
)

if (-not (Test-Path -LiteralPath $Source -PathType Container)) {
    throw "コピー元が見つかりません: $Source"
}

# USB接続ディスクのドライブ文字を検出
$Letters = @()
try {
    $Letters = @(
        Get-Disk -ErrorAction Stop |
            Where-Object { $_.BusType -eq 'USB' } |
            Get-Partition -ErrorAction Stop |
            Where-Object { $_.DriveLetter -match '^[A-Za-z]$' } |
            ForEach-Object { [string]$_.DriveLetter } |
            Sort-Object -Unique
    )
} catch {
    Write-Warning "USBディスクの自動検出ができませんでした。"
}

$Drives = @(
    foreach ($Letter in $Letters) {
        $Root = "${Letter}:\"
        if ((Test-Path -LiteralPath $Root -PathType Container) -and
            ("${Letter}:" -ne $env:SystemDrive)) {
            $Volume = Get-Volume -DriveLetter $Letter -ErrorAction SilentlyContinue
            [PSCustomObject]@{
                Letter = $Letter
                Label = $Volume.FileSystemLabel
                FreeGB = if ($null -ne $Volume) {
                    [math]::Round($Volume.SizeRemaining / 1GB, 1)
                } else { '?' }
            }
        }
    }
)

Write-Host "=== 外付けディスクの選択 ===" -ForegroundColor Cyan
for ($i = 0; $i -lt $Drives.Count; $i++) {
    $d = $Drives[$i]
    Write-Host ("[{0}] {1}:  {2}  (空き {3} GB)" -f ($i+1),$d.Letter,$d.Label,$d.FreeGB)
}
Write-Host "[0] ドライブ文字を手入力"
Write-Host "[Q] 中止"

while ($true) {
    $Choice = (Read-Host '番号を入力').Trim()
    if ($Choice -eq 'Q') { return }
    if ($Choice -eq '0') {
        $Letter = (Read-Host '外付けドライブ文字 (例 E)').Trim().TrimEnd(':').ToUpperInvariant()
    } elseif ($Choice -match '^\d{1,3}$' -and [int]$Choice -ge 1 -and [int]$Choice -le $Drives.Count) {
        $Letter = $Drives[[int]$Choice-1].Letter
    } else {
        Write-Warning '選択番号が正しくありません。'
        continue
    }
    if ($Letter -notmatch '^[A-Z]$' -or "${Letter}:" -eq $env:SystemDrive) {
        Write-Warning 'システムドライブ以外のドライブ文字を指定してください。'
        continue
    }
    $Root = "${Letter}:\"
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        Write-Warning "ドライブが見つかりません: $Root"
        continue
    }
    break
}

$Now = Get-Date
$Date = $Now.ToString('yyyyMMdd')
$Stamp = $Now.ToString('yyyyMMdd-HHmmss')
$Destination = Join-Path $Root ($DestinationFolder + '-' + $Date)
$Log = Join-Path $Root "oneDrive-images-$Stamp.log"

Write-Host ""
Write-Host "コピー元: $Source"
Write-Host "保存先  : $Destination"
Write-Host "ログ    : $Log"
Write-Host "OneDrive直下の画像のみをコピーします。サブフォルダは対象外です。元データおよび保存先の余分なファイルは削除しません。"
Write-Host "OneDriveのオンライン専用画像はダウンロードされる場合があります。"
Write-Host "画像のデータと更新日時をコピーします。OneDrive側の属性は引き継ぎません。"
if ((Read-Host '開始しますか？ (Y/N)') -ne 'Y') {
    Write-Host '中止しました。'
    return
}

New-Item -ItemType Directory -Path $Destination -Force | Out-Null
$Timer = [System.Diagnostics.Stopwatch]::StartNew()

# サブフォルダは検索しない（/S および /E を指定しない）
# /Z: 再開可能モード、/R:2 /W:3: 再試行制限
# /COPY:DT: データとタイムスタンプのみをコピー（元ファイルの属性は引き継がない）
# /DCOPY:D: コピー元ディレクトリの属性を引き継がない
# /TEE /UNILOG: 画面およびUnicodeログ出力
$RoboArgs = @($Source, $Destination) + $ImagePatterns + @(
    '/Z','/R:2','/W:3','/COPY:DT','/DCOPY:D',
    '/NP','/TEE',"/UNILOG:$Log"
)
# PowerShell 7のネイティブアプリ終了コードの動作を統一
$PSNativeCommandUseErrorActionPreference = $false
& robocopy.exe @RoboArgs
$Code = $LASTEXITCODE
$Timer.Stop()

Write-Host ""
Write-Host "=== 結果 ==="
Write-Host "保存先      : $Destination"
Write-Host "ログ        : $Log"
Write-Host "処理時間    : $($Timer.Elapsed.ToString('hh\:mm\:ss'))"
Write-Host "終了コード  : $Code"
if ($Code -ge 8) {
    Write-Warning 'コピー失敗が発生しました。ログを確認してください。'
} elseif ($Code -ge 4) {
    Write-Warning 'コピー処理が終了しましたが、不一致が報告されています。ログを確認してください。'
} else {
    Write-Host 'コピー処理が正常終了しました。' -ForegroundColor Green
}
