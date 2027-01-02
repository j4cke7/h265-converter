# กฎการเลือกแทร็กเสียงและซับ ไม่ยุ่งกับหน้าจอ
# ไฟล์หนึ่ง = @{ Info = ผลจาก Read-Video; Keep = เลขแทร็กที่เก็บ; Layout = ลักษณะของทั้งชุด; Missing } สามอันหลังแยกตามชนิด Audio กับ Sub
$kinds = @{
    Audio = @{ Tracks = 'AudioTracks'; Noun = 'เสียง' }
    Sub = @{ Tracks = 'SubtitleTracks'; Noun = 'ซับ' }
}
$languages = @{}
foreach ($l in @('tha th', 'ไทย', 'Thai'), @('eng en', 'อังกฤษ', 'English'), @('jpn ja', 'ญี่ปุ่น', 'Japanese'), @('kor ko', 'เกาหลี', 'Korean'), @('chi zho zh', 'จีน', 'Chinese'),
    @('fre fra fr', 'ฝรั่งเศส', 'French'), @('spa es', 'สเปน', 'Spanish'), @('ger deu de', 'เยอรมัน', 'German'), @('ita it', 'อิตาลี', 'Italian'), @('por pt', 'โปรตุเกส', 'Portuguese'), @('rus ru', 'รัสเซีย', 'Russian'), @('und', 'ไม่ระบุภาษา', 'Undetermined')) {
    foreach ($code in $l[0].Split(' ')) { $languages[$code] = $l[1], $l[2] }
}

function Get-LanguageName($code) {
    if (-not $code) { $code = 'und' }
    if ($languages[$code]) { $languages[$code][0] } else { $code }
}
function Get-Tracks($info, $kind) { $info.($kinds[$kind].Tracks) }
# แทร็กที่เก็บแบบสั้น
function Get-KeptNames($f, $kind) {
    $all = @(Get-Tracks $f.Info $kind)
    $noun = $kinds[$kind].Noun
    if (-not $all) { return "ไม่มี$noun" }
    $groups = @($all | Where-Object { $f.Keep[$kind] -contains $_.Number } | Group-Object { Get-LanguageName $_.Language })
    if (-not $groups) { 'เอาออกหมด' }
    elseif ($groups.Count -gt 2) { "$($f.Keep[$kind].Count) จาก $($all.Count) $noun" }
    else { ($groups | ForEach-Object { if ($_.Count -gt 1) { "$($_.Name) x$($_.Count)" } else { $_.Name } }) -join ' + ' }
}
function Get-KeptText($f, $kind) {
    $names = Get-KeptNames $f $kind
    if (-not $f.Missing[$kind]) { $names } elseif ($f.Keep[$kind]) { "$($f.Missing[$kind]) เก็บ$names" } else { "$($f.Missing[$kind]) $names" }
}
# ถ้าให้ $to เลือกแบบเดียวกับ $from จะได้แทร็กไหน
# Missing = ข้อความบอกสิ่งที่ $to ไม่มี หรือ $null ถ้าได้ครบ
function Get-TrackChoice($from, $to, $kind) {
    $chosen = @($from.Keep[$kind]); $source = @(Get-Tracks $from.Info $kind); $tracks = @(Get-Tracks $to.Info $kind)
    if ($chosen.Count -eq $source.Count) { return @{ Keep = @($tracks | ForEach-Object { $_.Number }); Missing = $null } }
    if (-not $chosen.Count -or $from.Layout[$kind] -eq $to.Layout[$kind]) { return @{ Keep = $chosen; Missing = $null } }
    # คนละชุด ลำดับแทร็กเทียบกันไม่ได้ ต้องดูที่ภาษา แทร็กที่ไม่ระบุภาษาจึงจับคู่ไม่ได้
    $unknown = Get-LanguageName 'und'
    $wanted = @($source | Where-Object { $chosen -contains $_.Number } | ForEach-Object { Get-LanguageName $_.Language } | Select-Object -Unique)
    $names = @($wanted | Where-Object { $_ -ne $unknown })
    $kept = @($tracks | Where-Object { $names -contains (Get-LanguageName $_.Language) })
    $found = @($kept | ForEach-Object { Get-LanguageName $_.Language })
    $lost = @($names | Where-Object { $found -notcontains $_ })
    @{
        Keep = @(if ($kept) { $kept | ForEach-Object { $_.Number } } else { $to.Keep[$kind] })
        Missing = $(if ($lost) { 'ไม่มี' + ($lost -join ', ') } elseif ($wanted -contains $unknown) { 'จับคู่ได้ไม่ครบ' })
    }
}
# ค่าเท่ากัน = แทร็กชุดเดียวกัน ใช้เลขแทร็กร่วมกันได้
function Get-Layout($info, $kind) { @(Get-Tracks $info $kind | ForEach-Object { $_.Language, $_.Codec, $_.Channels, $_.Title -join '|' }) -join "`n" }
