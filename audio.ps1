# กฎการเลือกแทร็กเสียง ไม่ยุ่งกับหน้าจอ
# ไฟล์หนึ่ง = @{ Info = ผลจาก Read-Video; Audio = เลขแทร็กที่เก็บ; Layout = ลักษณะของเสียงทั้งชุด; Missing }
$languages = @{}
foreach ($l in @('tha th', 'ไทย', 'Thai'), @('eng en', 'อังกฤษ', 'English'), @('jpn ja', 'ญี่ปุ่น', 'Japanese'), @('kor ko', 'เกาหลี', 'Korean'), @('chi zho zh', 'จีน', 'Chinese'), @('und', 'ไม่ระบุภาษา', 'Undetermined')) {
    foreach ($code in $l[0].Split(' ')) { $languages[$code] = $l[1], $l[2] }
}

function Get-LanguageName($code) {
    if (-not $code) { $code = 'und' }
    if ($languages[$code]) { $languages[$code][0] } else { $code }
}
# เสียงที่เก็บแบบสั้น
function Get-KeptNames($f) {
    $all = @($f.Info.AudioTracks)
    if (-not $all) { return 'ไม่มีเสียง' }
    $groups = @($all | Where-Object { $f.Audio -contains $_.Number } | Group-Object { Get-LanguageName $_.Language })
    if ($groups.Count -gt 2) { "$($f.Audio.Count) จาก $($all.Count) เสียง" }
    else { ($groups | ForEach-Object { if ($_.Count -gt 1) { "$($_.Name) x$($_.Count)" } else { $_.Name } }) -join ' + ' }
}
function Get-AudioText($f) { if ($f.Missing) { "$($f.Missing) เก็บ$(Get-KeptNames $f)" } else { Get-KeptNames $f } }
# ถ้าให้ $to เลือกเสียงแบบเดียวกับ $from จะได้แทร็กไหน
# Missing = ข้อความบอกสิ่งที่ $to ไม่มี หรือ $null ถ้าได้ครบ
function Get-AudioChoice($from, $to) {
    $all = @($to.Info.AudioTracks | ForEach-Object { $_.Number })
    if ($from.Audio.Count -eq @($from.Info.AudioTracks).Count) { return @{ Audio = $all; Missing = $null } }
    if ($from.Layout -eq $to.Layout) { return @{ Audio = @($from.Audio); Missing = $null } }
    # เสียงคนละชุด ลำดับแทร็กเทียบกันไม่ได้ ต้องดูที่ภาษา แทร็กที่ไม่ระบุภาษาจึงจับคู่ไม่ได้
    $unknown = Get-LanguageName 'und'
    $wanted = @($from.Info.AudioTracks | Where-Object { $from.Audio -contains $_.Number } | ForEach-Object { Get-LanguageName $_.Language } | Select-Object -Unique)
    $names = @($wanted | Where-Object { $_ -ne $unknown })
    $kept = @($to.Info.AudioTracks | Where-Object { $names -contains (Get-LanguageName $_.Language) })
    $found = @($kept | ForEach-Object { Get-LanguageName $_.Language })
    $lost = @($names | Where-Object { $found -notcontains $_ })
    @{
        Audio = $(if ($kept) { @($kept | ForEach-Object { $_.Number }) } else { @($to.Audio) })
        Missing = $(if ($lost) { 'ไม่มี' + ($lost -join ', ') } elseif ($wanted -contains $unknown) { 'จับคู่ได้ไม่ครบ' })
    }
}
# ค่าเท่ากัน = เสียงชุดเดียวกัน ใช้เลขแทร็กร่วมกันได้
function Get-AudioLayout($info) { @($info.AudioTracks | ForEach-Object { $_.Language, $_.Codec, $_.Channels, $_.Title -join '|' }) -join "`n" }
