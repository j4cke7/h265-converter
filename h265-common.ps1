# ส่วนที่ to-h265.ps1 และ h265-gui.ps1 ใช้ร่วมกัน
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false

$videoTypes = '.mkv', '.mp4', '.m4v', '.mov', '.avi', '.ts', '.m2ts', '.wmv', '.webm', '.mpg', '.mpeg', '.flv'

# เวลาในเรื่องแบบที่โปรแกรมเล่นแสดง
function Format-Time($seconds) { [TimeSpan]::FromSeconds([math]::Floor($seconds)).ToString() }

# จาก PATH ก่อน แล้วค่อย ~/Tools; ไม่พบคืน $null
function Find-Tool($name) {
    $cmd = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    (Get-ChildItem "$HOME\Tools\ffmpeg*\bin\$name.exe" -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1).FullName
}
$ffmpeg = Find-Tool ffmpeg
$ffprobe = Find-Tool ffprobe

# ไฟล์วิดีโอในโฟลเดอร์ ไม่นับไฟล์ที่โปรแกรมนี้สร้าง
function Get-FolderVideos($folder) {
    Get-ChildItem -LiteralPath $folder -File | Where-Object { $videoTypes -contains $_.Extension -and $_.Name -notmatch '\.h265\.(partial\.)?mkv$' }
}

function Get-AudioCodec($stream) {
    if ($stream.codec_name -eq 'dts' -and $stream.profile -like 'DTS*') { return $stream.profile }
    switch -Wildcard ($stream.codec_name) { 'eac3' { 'E-AC3' } 'truehd' { 'TrueHD' } 'opus' { 'Opus' } 'vorbis' { 'Vorbis' } 'pcm*' { 'PCM' } default { "$_".ToUpper() } }
}

function Get-SubtitleCodec($name) {
    switch ($name) { 'subrip' { 'SRT' } 'mov_text' { 'ข้อความ mp4' } 'hdmv_pgs_subtitle' { 'PGS' } 'dvd_subtitle' { 'VobSub' } default { "$_".ToUpper() } }
}

# ข้อมูลวิดีโอที่ต้องใช้ หรือ $null ถ้าอ่านไม่ได้/ไม่มีภาพ
function Read-Video($file) {
    $json = & $ffprobe -v quiet -show_streams -show_format -of json $file
    if ($LASTEXITCODE -ne 0) { return $null }
    $media = ($json -join "`n") | ConvertFrom-Json
    $pictures = @($media.streams | Where-Object { $_.codec_type -eq 'video' -and $_.disposition.attached_pic -ne 1 })
    if (-not $pictures) { return $null }
    $main = $pictures[0]
    $rate = $main.avg_frame_rate.Split('/')
    $audio = @($media.streams | Where-Object { $_.codec_type -eq 'audio' })
    $subs = @($media.streams | Where-Object { $_.codec_type -eq 'subtitle' })
    # ffmpeg หมุนภาพให้เองตอนแปลง ขนาดจึงต้องนับตามด้านที่แสดงจริง
    $turned = $main.side_data_list | Where-Object { [math]::Abs([int]$_.rotation) % 180 -eq 90 }
    $number = 0; $subNumber = 0
    $notes = @()
    $codec = switch ($main.codec_name) { 'hevc' { 'H.265' } 'h264' { 'H.264' } default { $_.ToUpper() } }
    if ($main.codec_name -in 'hevc', 'av1') { $notes += "เป็น $codec อยู่แล้ว" }
    if ($main.side_data_list | Where-Object { $_.side_data_type -like 'DOVI*' }) { $notes += 'มี Dolby Vision ซึ่งอาจหายไป' }
    [pscustomobject]@{
        Seconds = [double]$media.format.duration; Start = [double]$media.format.start_time
        Fps = $(if ([double]$rate[1]) { [double]$rate[0] / [double]$rate[1] } else { 25 })
        Width = $(if ($turned) { [int]$main.height } else { [int]$main.width })
        Height = $(if ($turned) { [int]$main.width } else { [int]$main.height })
        Turned = [bool]$turned
        CodecName = $main.codec_name; Codec = $codec; PixelFormat = $main.pix_fmt
        Hdr = $main.color_transfer -in 'smpte2084', 'arib-std-b67'
        Warning = $notes -join ' / '
        SubtitleTracks = @($subs | ForEach-Object {
                $subNumber++
                [pscustomobject]@{
                    Number = $subNumber; Index = [int]$_.index
                    Language = "$($_.tags.language)"; Title = "$($_.tags.title)"
                    CodecName = $_.codec_name; Codec = Get-SubtitleCodec $_.codec_name
                    Default = $_.disposition.default -eq 1; Forced = $_.disposition.forced -eq 1
                }
            })
        OtherIndexes = @($media.streams | Where-Object { $_.codec_type -ne 'video' } | ForEach-Object { [int]$_.index })
        Pictures = $pictures.Count
        AudioTracks = @($audio | ForEach-Object {
                $number++
                [pscustomobject]@{
                    Number = $number; Index = [int]$_.index
                    Language = "$($_.tags.language)"; Title = "$($_.tags.title)"
                    Codec = Get-AudioCodec $_
                    Channels = $(switch ([int]$_.channels) { 1 { '1.0' } 2 { '2.0' } 6 { '5.1' } 7 { '6.1' } 8 { '7.1' } default { "$_ ช่อง" } })
                    Default = $_.disposition.default -eq 1
                }
            })
    }
}

# วินาทีที่ภาพจบ นับจากต้นไฟล์ หรือ $null ถ้าอ่านไม่ได้; ความยาวทั้งไฟล์ใช้แทนไม่ได้ เพราะนับตามแทร็กที่ยาวสุด
function Get-PictureEnd($file, $info) {
    $from = [math]::Max(0, [int]($info.Start + $info.Seconds - 30))
    $end = $null
    foreach ($line in & $ffprobe -v error -select_streams V:0 -read_intervals "$from%" -show_entries packet=pts_time,dts_time -of csv=p=0 $file) {
        $time = $line.Split(',') | Where-Object { $_ -and $_ -ne 'N/A' } | Select-Object -First 1
        if ($time -and ($null -eq $end -or [double]$time -gt $end)) { $end = [double]$time }
    }
    if ($null -ne $end) { $end - $info.Start + 1 / $info.Fps }
}

# บิตต่อวินาทีของแต่ละแทร็กที่ไม่ใช่ภาพ วัดจาก 12 ช่วงทั่วเรื่อง
function Measure-Tracks($file, $info) {
    $count = 12
    $span = [int][math]::Ceiling([math]::Min(5.0, $info.Seconds / $count))
    $parts = (0..($count - 1) | ForEach-Object { "$([int][math]::Floor($info.Seconds * ($_ + 0.5) / $count))%+$span" }) -join ','
    $bytes = @{}; $heard = @{}; $rates = @{}
    foreach ($line in & $ffprobe -v error -read_intervals $parts -show_entries packet=stream_index,duration_time,size -of csv=p=0 $file) {
        $f = $line.Split(',')  # แทร็ก, วินาที, ไบต์
        $bytes[[int]$f[0]] += [double]$f[2]
        if ($f[1] -ne 'N/A') { $heard[[int]$f[0]] += [double]$f[1] }
    }
    $audio = @($info.AudioTracks | ForEach-Object { $_.Index })
    foreach ($i in $info.OtherIndexes) {
        # เสียงหารด้วยเวลาที่อ่านได้จริง ซึ่งมักสั้นกว่าที่ขอ; ซับมาเป็นช่วงๆ จึงหารด้วยเวลาที่ขอ
        $seconds = if ($audio -contains $i -and $heard[$i]) { $heard[$i] } else { $span * $count }
        $rates[$i] = [double]$bytes[$i] * 8 / $seconds
    }
    $rates
}

# บิตต่อวินาทีของเสียงและซับที่เก็บ $keep = @{ Audio = เลขแทร็กเสียง; Sub = เลขแทร็กซับ }
function Get-KeptRate($info, $rates, $keep) {
    $sum = 0.0
    foreach ($t in $info.AudioTracks) { if ($keep.Audio -contains $t.Number) { $sum += $rates[$t.Index] } }
    foreach ($t in $info.SubtitleTracks) { if ($keep.Sub -contains $t.Number) { $sum += $rates[$t.Index] } }
    $sum
}

# บิตต่อวินาทีที่เหลือให้ภาพ เมื่อทั้งไฟล์ต้องมีขนาด $gb
function Get-PictureRate($info, $rates, $keep, [double]$gb) {
    $gb * 1e9 * 8 / $info.Seconds - (Get-KeptRate $info $rates $keep)
}

# ความละเอียดที่เลือกได้ เรียงจากใหญ่ไปเล็ก; Lines = ด้านสั้นของกรอบ 16:9, 0 = ไม่ย่อ
$resolutions = @(
    [pscustomobject]@{ Lines = 0; Name = 'เท่าต้นฉบับ' }
    [pscustomobject]@{ Lines = 1440; Name = '2K (1440p)' }
    [pscustomobject]@{ Lines = 1080; Name = 'Full HD (1080p)' }
)

# ขนาดภาพปลายทาง ย่อให้พอดีกรอบ ไม่ขยาย
function Get-TargetSize($info, [int]$lines) {
    $w = $info.Width; $h = $info.Height
    $factor = [math]::Min($lines * 16 / 9.0 / [math]::Max($w, $h), $lines / 1.0 / [math]::Min($w, $h))
    $scaled = $lines -gt 0 -and $factor -lt 1
    if ($scaled) {
        $w = [int][math]::Round($w * $factor / 2) * 2
        $h = [int][math]::Round($h * $factor / 2) * 2
    }
    [pscustomobject]@{ Width = $w; Height = $h; Scaled = $scaled }
}
