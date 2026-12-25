# ============================================================
# USB・リムーバブルディスクの統合バックアップ
# Windows PowerShell 5.1対応
# PS1は直下のみ・5フォルダはサブフォルダもコピー・ドライブ選択
# ============================================================

# ------------------------------------------------------------
# コピー元のファイル・フォルダ設定（ここを編集）
# ------------------------------------------------------------

# ドライブ直下のファイルの拡張子（再帰検索なし）
$scriptExtension = ".ps1"

# バックアップ対象フォルダ（選択したコピー元ドライブの直下）
# サブフォルダも含めてコピーする。追加・削除はこの一覧を編集。
$folderNames = @(
    "images_for_slide_show",
    "ecobiz-youtube-github",
    "ecobiz-youtube-uploader",
    #"【エコビズ】",
    "save-gmail-ecobiz"
) | Sort-Object

# USB接続の外付けHDD・SSDを含めてドライブ文字を検出
$usbLetters = @()
try {
    $usbLetters = @(
        Get-Disk -ErrorAction Stop |
            Where-Object { $_.BusType -eq "USB" } |
            Get-Partition -ErrorAction Stop |
            Where-Object { $_.DriveLetter -match '^[A-Z]$' } |
            ForEach-Object { "$($_.DriveLetter):" }
    )
}
catch {
    Write-Warning "USB接続情報を一部または全部取得できませんでした: $_"
}

# リムーバブルディスク（DriveType=2）も含める
try {
    $disks = @(
        Get-CimInstance Win32_LogicalDisk -ErrorAction Stop |
            Where-Object {
                $_.DeviceID -match '^[A-Z]:$' -and
                ($_.DriveType -eq 2 -or $usbLetters -contains $_.DeviceID)
            } |
            Sort-Object VolumeName, DeviceID -Unique
    )
}
catch {
    Write-Error "ドライブ一覧の取得に失敗しました: $_"
    exit 1
}

# 検出できない場合は安全のため中止
if ($disks.Count -eq 0) {
    Write-Warning "USBまたはリムーバブルディスクが見つかりません。"
    Write-Host "接続とドライブ文字を確認してください。"
    Get-CimInstance Win32_LogicalDisk |
        Format-Table DeviceID, VolumeName, DriveType -AutoSize
    exit 1
}

# コピー元と保存先を別々に選択する
function Select-BackupDisk {
    param (
        [string]$Prompt
    )

    while ($true) {
        Write-Host ""
        Write-Host "検出されたディスク:"
        for ($i = 0; $i -lt $disks.Count; $i++) {
            $label = $disks[$i].VolumeName
            if (-not $label) { $label = "(ラベルなし)" }
            Write-Host ("[{0}] {1}  {2}" -f ($i + 1), $disks[$i].DeviceID, $label)
        }

        $choice = Read-Host $Prompt
        $number = 0
        if ([int]::TryParse($choice, [ref]$number)) {
            if ($number -eq 0) { return $null }
            if ($number -ge 1 -and $number -le $disks.Count) {
                return $disks[$number - 1]
            }
        }

        Write-Warning "有効な番号を入力してください。"
    }
}

$sourceDisk = Select-BackupDisk -Prompt "コピー元ディスクの番号（0で中止）"
if ($null -eq $sourceDisk) {
    Write-Host "処理を中止しました。"
    exit 0
}

$destinationDisk = Select-BackupDisk -Prompt "保存先ディスクの番号（0で中止）"
if ($null -eq $destinationDisk) {
    Write-Host "処理を中止しました。"
    exit 0
}

if ($sourceDisk.DeviceID -eq $destinationDisk.DeviceID) {
    Write-Warning "コピー元と保存先は同じドライブです。ディスク故障への備えにはなりません。"
    $confirm = Read-Host "同じドライブに保存しますか？ (Y/N)"
    if ($confirm -ine "Y") {
        Write-Host "処理を中止しました。"
        exit 0
    }
}

$source = "$($sourceDisk.DeviceID)\"
$destinationRoot = "$($destinationDisk.DeviceID)\"
$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$scriptDestination = Join-Path $destinationRoot "backup-ps1\$timestamp-script"
$logFile = Join-Path $destinationRoot "backup-log-$timestamp.txt"

# 6ジョブを定義（PS1 + 5フォルダ）
$jobs = @(
    [PSCustomObject]@{
        Name = "PS1ファイル"
        Kind = "Script"
        Source = $source
        Destination = $scriptDestination
    }
)
foreach ($name in $folderNames) {
    $jobs += [PSCustomObject]@{
        Name = $name
        Kind = "Folder"
        Source = Join-Path $source $name
        Destination = Join-Path $destinationRoot "backup-$name-190-$timestamp"
    }
}

function Format-ElapsedTime {
    param ([TimeSpan]$Elapsed)
    $clock = "{0:00}:{1:00}:{2:00}" -f $Elapsed.Hours, $Elapsed.Minutes, $Elapsed.Seconds
    if ($Elapsed.Days -gt 0) { return "$($Elapsed.Days)日 $clock" }
    return $clock
}

function Write-BackupLog {
    param ([string]$Message)
    Write-Host $Message
    try {
        Add-Content -LiteralPath $logFile -Value $Message -Encoding Unicode -ErrorAction Stop
    }
    catch {
        Write-Warning "ログ保存に失敗しました: $_"
        $script:logFailed = $true
    }
}

# 既存の世代やログへの上書きを防止
try {
    if (-not (Get-Command robocopy.exe -ErrorAction Stop)) {
        throw "robocopy.exeが見つかりません。"
    }
    if (Test-Path -LiteralPath $logFile) {
        throw "同名のログが存在します。時間をおいて再実行してください。"
    }
    foreach ($job in $jobs) {
        if (Test-Path -LiteralPath $job.Destination) {
            throw "同名のバックアップ先が存在します: $($job.Destination)"
        }
    }
    "バックアップ開始: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" |
        Out-File -LiteralPath $logFile -Encoding Unicode -NoClobber -ErrorAction Stop
}
catch {
    Write-Error "開始できません: $_"
    exit 1
}

$overallStart = Get-Date
$successCount = 0
$failureCount = 0
$skipCount = 0
$script:logFailed = $false
$currentJob = 0

Write-BackupLog "コピー元: $source ($($sourceDisk.VolumeName))"
Write-BackupLog "保存先: $destinationRoot ($($destinationDisk.VolumeName))"
Write-BackupLog "対象ジョブ数: $($jobs.Count)"
Write-BackupLog "ログ: $logFile"

foreach ($job in $jobs) {
    $currentJob++
    $jobStart = Get-Date
    $status = "成功"

    Write-BackupLog ""
    Write-BackupLog "============================================================"
    Write-BackupLog "開始 [$currentJob / $($jobs.Count)] $($job.Name)"
    Write-BackupLog "コピー元: $($job.Source)"
    Write-BackupLog "コピー先: $($job.Destination)"

    try {
        if (-not (Test-Path -LiteralPath $job.Source -PathType Container)) {
            $status = "スキップ"
            Write-BackupLog "コピー元フォルダが存在しません。"
        }
        elseif ($job.Kind -eq "Script") {
            # ドライブ直下のPS1だけ（再帰検索しない）
            $files = @(
                Get-ChildItem -LiteralPath $job.Source -Filter "*$scriptExtension" -File -Force -ErrorAction Stop |
                    Where-Object { $_.Extension -ieq $scriptExtension } |
                    Sort-Object Name
            )

            if ($files.Count -eq 0) {
                $status = "スキップ"
                Write-BackupLog "直下にPS1ファイルがありません。"
            }
            else {
                New-Item -ItemType Directory -Path $job.Destination -ErrorAction Stop | Out-Null
                $scriptSuccess = 0
                $scriptFailure = 0
                foreach ($file in $files) {
                    try {
                        Copy-Item -LiteralPath $file.FullName -Destination $job.Destination -ErrorAction Stop
                        Write-BackupLog "成功: $($file.Name)"
                        $scriptSuccess++
                    }
                    catch {
                        Write-BackupLog "失敗: $($file.Name) : $_"
                        $scriptFailure++
                    }
                }
                Write-BackupLog "PS1ファイル: 対象 $($files.Count) / 成功 $scriptSuccess / 失敗 $scriptFailure"
                if ($scriptFailure -gt 0) { $status = "失敗" }
            }
        }
        else {
            # 従来フォルダはRobocopyでサブフォルダを含めコピー
            # ミラー削除なし / ジャンクション除外
            # Unicodeログに追記
            & robocopy.exe $job.Source $job.Destination /E /COPY:DAT /DCOPY:DAT /R:2 /W:2 /V /FP /TS /ETA /TEE /XJ "/UNILOG+:$logFile"
            $exitCode = $LASTEXITCODE
            Write-BackupLog "Robocopy終了コード: $exitCode"
            if ($exitCode -lt 0 -or $exitCode -ge 8) {
                $status = "失敗"
            }
        }
    }
    catch {
        $status = "失敗"
        Write-BackupLog "エラー: $_"
    }

    switch ($status) {
        "成功" { $successCount++ }
        "失敗" { $failureCount++ }
        "スキップ" { $skipCount++ }
    }

    $jobEnd = Get-Date
    Write-BackupLog "結果: $status"
    Write-BackupLog "処理時間: $(Format-ElapsedTime ($jobEnd - $jobStart))"
    Write-BackupLog "累積時間: $(Format-ElapsedTime ($jobEnd - $overallStart))"
}

$overallEnd = Get-Date
Write-BackupLog ""
Write-BackupLog "============================================================"
Write-BackupLog "バックアップ処理終了"
Write-BackupLog "開始時刻: $($overallStart.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-BackupLog "終了時刻: $($overallEnd.ToString('yyyy-MM-dd HH:mm:ss'))"
Write-BackupLog "総処理時間: $(Format-ElapsedTime ($overallEnd - $overallStart))"
Write-BackupLog "成功: $successCount 件"
Write-BackupLog "失敗: $failureCount 件"
Write-BackupLog "スキップ: $skipCount 件"
Write-BackupLog "総対象: $($jobs.Count) 件"
Write-BackupLog "ログ: $logFile"
Write-BackupLog "============================================================"

if ($failureCount -gt 0 -or $script:logFailed) {
    Write-Warning "バックアップまたはログにエラーがあります。"
    exit 1
}
if ($skipCount -gt 0) {
    Write-Warning "スキップされたジョブがあります。"
    exit 2
}
Write-Host "すべてのバックアップが正常に終了しました。"
exit 0
