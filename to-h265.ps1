<#
แปลงวิดีโอเป็น H.265 10-bit (.mkv) เก็บ chapter ไว้ครบ เสียงและซับเก็บทุกแทร็กหรือตามที่เลือก ไม่แตะไฟล์ต้นฉบับ
ใช้ผ่านหน้าต่างโปรแกรม: H265-Converter.bat หรือพิมพ์คำสั่ง:
  .\to-h265.ps1 "D:\movie.mkv"            แปลงไฟล์เดียว (ใส่หลายไฟล์หรือทั้งโฟลเดอร์ก็ได้)
  .\to-h265.ps1 "D:\movie.mkv" -Sample    ลองแค่ 60 วินาทีจากกลางเรื่อง
  -SizeGB 14    กำหนดขนาดไฟล์ปลายทางโดยประมาณ (ใช้แทน -Quality, ใช้การ์ดจอเท่านั้น)
  -Quality 26   เลขมาก = ไฟล์เล็กลง คุณภาพลดลง (แนะนำ 22-30)
  -Cpu          ใช้ CPU แทนการ์ดจอ: ช้ากว่ามาก แต่มักได้ไฟล์เล็กกว่าที่คุณภาพเท่ากัน
  -Lines 1440   ย่อภาพที่ใหญ่กว่านี้: 1440 = 2K, 1080 = Full HD (ไม่ขยายภาพเล็ก)
  -Audio "1,3"  เก็บเฉพาะเสียงแทร็กที่ระบุ นับจาก 1 ตามลำดับเสียงในไฟล์ (ไม่ระบุ = เก็บทุกแทร็ก)
  -Subs "1,3"   เก็บเฉพาะซับแทร็กที่ระบุ หรือ -Subs none เพื่อเอาซับออกหมด (ไม่ระบุ = เก็บทุกแทร็ก)
  -Force        แปลงแม้ต้นฉบับเป็น H.265/AV1 หรือ Dolby Vision
  -OutDir       โฟลเดอร์ปลายทาง (ปกติวางข้างต้นฉบับ)
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory, Position = 0, ValueFromRemainingArguments)][string[]]$Path,
    [ValidateRange(1, 51)][int]$Quality = 26,
    [ValidateRange(0, 1000)][double]$SizeGB = 0,
    [switch]$Cpu, [switch]$Force, [switch]$Sample,
    [ValidateSet(0, 1440, 1080)][int]$Lines = 0,
    [string]$Audio = '', [string]$Subs = '',
    [string]$OutDir,
    [string]$StatusDir  # ให้หน้าต่างโปรแกรมอ่านความคืบหน้าและผล
)
. (Join-Path $PSScriptRoot 'h265-common.ps1')
if (-not $ffmpeg -or -not $ffprobe) { throw "ไม่พบ ffmpeg/ffprobe ทั้งใน PATH และ $HOME\Tools" }

$ErrorActionPreference = 'Stop'
$sampleSeconds = 60
$spotCount = 12; $spotSeconds = 10  # วัดกับหนัง 69 นาที: 12 จุดได้ค่าเฉลี่ยห่างจากทั้งเรื่องไม่เกิน 1 คะแนน จุดเดียวห่างได้ถึง 5
$encoderMargin = 0.97  # ตัวเข้ารหัสใช้เกินเป้า 3.4% เมื่อแปลงหนังเต็มเรื่อง

function Write-Status($name, $data) {
    if ($StatusDir) { $data | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $StatusDir $name) -Encoding UTF8 }
}

# คะแนนความเหมือนต้นฉบับ (VMAF เต็ม 100) ของคลิปที่แปลงจากวินาทีที่ $at
# คืน Score กับ Frame (เฟรมที่คะแนนอยู่กลางๆ ของคลิป) หรือ $null ถ้าวัดไม่ได้
function Measure-Clip($clip, $file, $at, $info) {
    $model = if ($info.Width -ge 2560) { 'vmaf_4k_v0.6.1' } else { 'vmaf_v0.6.1' }
    # ภาพที่ย่อไว้ถูกขยายกลับเท่าต้นฉบับก่อนเทียบ
    # นับเวลาหน่วยเดียวกันทั้งสองฝั่ง ไม่งั้น mkv กับ mp4 จับคู่ผิดเฟรม
    $graph = "[0:V:0]settb=1/24,setpts=N,scale=$($info.Width):$($info.Height):flags=bicubic,format=yuv420p10le[a];[1:V:0]settb=1/24,setpts=N,format=yuv420p10le[b];[a][b]libvmaf=model=version=${model}:n_threads=8:n_subsample=5:log_fmt=json:log_path=vmaf.json"
    $folder = Split-Path $clip
    Remove-Item -LiteralPath "$folder\vmaf.json" -ErrorAction SilentlyContinue
    Push-Location -LiteralPath $folder  # ใส่ที่อยู่เต็มของ log ในคำสั่งกรองภาพไม่ได้ เพราะ : มีความหมายอื่น
    try { & $ffmpeg -v quiet -i $clip -ss $at -t $spotSeconds -i $file.FullName -lavfi $graph -an -sn -f null - }
    finally { Pop-Location }
    if (-not (Test-Path -LiteralPath "$folder\vmaf.json")) { return $null }
    $frames = @((Get-Content -LiteralPath "$folder\vmaf.json" -Raw | ConvertFrom-Json).frames | Sort-Object { $_.metrics.vmaf })
    if (-not $frames) { return $null }
    @{ Score = ($frames | ForEach-Object { $_.metrics.vmaf } | Measure-Object -Average).Average; Frame = $frames[[int][math]::Floor($frames.Count / 2)].frameNum }
}

# แปลงคลิปสั้นๆ ทั่วเรื่องด้วยค่าเดียวกันแล้ววัด คืนค่าเฉลี่ย ช่วงที่แย่สุด และภาพเทียบของช่วงนั้น
# HDR ไม่วัดเพราะ VMAF ไม่ได้ออกแบบมาให้
function Measure-Quality($file, $info, $target, $rate) {
    if ($info.Hdr) { return $null }
    $folder = Join-Path $(if ($StatusDir) { $StatusDir } else { $env:TEMP }) ('h265-spots-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory $folder)
    try {
        # 8% ท้ายเรื่องมักเป็นเครดิต ซึ่งได้คะแนนเกือบเต็มและทำให้ค่าเฉลี่ยสูงเกินจริง
        $count = [int][math]::Max(1, [math]::Min($spotCount, [math]::Floor($info.Seconds * 0.92 / $spotSeconds)))
        $picture = Get-PictureOptions $info $target $rate
        $spots = @(for ($i = 0; $i -lt $count; $i++) {
                Write-Status 'check.json' @{ spot = $i + 1; count = $count }
                $at = [int][math]::Floor([math]::Max(0, $info.Seconds * 0.92 * ($i + 0.5) / $count - $spotSeconds / 2))
                $clip = "$folder\$i.mkv"
                & $ffmpeg -v error -y @($picture.Decode) -ss $at -t $spotSeconds -i $file.FullName -map 0:V:0 @($picture.Encode) -fps_mode passthrough $clip
                $got = if ($LASTEXITCODE -eq 0) { Measure-Clip $clip $file $at $info }
                if ($got) { [pscustomobject]@{ At = $at; Clip = $clip; Score = $got.Score; Frame = $got.Frame } }
            })
        # ขาดไปจุดหนึ่งอาจเป็นจุดที่แย่สุด จึงไม่รายงานผลครึ่งๆ
        if ($spots.Count -lt $count) { return $null }
        $worst = $spots | Sort-Object Score | Select-Object -First 1
        $image = $false
        if ($StatusDir) {
            $pick = "select=eq(n\,$($worst.Frame)),setpts=0,scale=$($info.Width):$($info.Height):flags=bicubic"
            & $ffmpeg -v error -y -ss $worst.At -t $spotSeconds -i $file.FullName -i $worst.Clip -filter_complex "[0:V:0]$pick[a];[1:V:0]$pick[b];[a][b]hstack" -frames:v 1 (Join-Path $StatusDir 'compare.png')
            $image = $LASTEXITCODE -eq 0
        }
        @{
            Score = [math]::Round(($spots | Measure-Object Score -Average).Average, 1); Spots = $count
            Worst = [math]::Round($worst.Score, 1); WorstAt = $worst.At + $worst.Frame / $info.Fps
            Image = $image  # compare.png ใน StatusDir ซ้ายต้นฉบับ ขวาไฟล์ใหม่
        }
    }
    finally { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue }
}

# ตัวเลือกเข้ารหัส; $rate = บิตต่อวินาทีของภาพ หรือ 0 เมื่อใช้ -Quality
# p4 + qres + split วัดกับ 4K บน RTX 5070 Ti: ใช้เวลาน้อยกว่า p5 ราว 18% VMAF ต่างกันไม่เกิน 0.1; ตัวจำกัดความเร็วคือชิปเข้ารหัส
# โหมด -Quality ต้องบอกเพดานเอง ไม่งั้น NVENC จำกัดภาพ 4K ไว้ราว 22-35 Mbps; ตั้ง 100M แล้วไฟล์ที่ได้ยังเป็น level 5.0
function Get-EncodeOptions($rate) {
    if ($Cpu) { return '-c:v', 'libx265', '-preset', 'medium', '-pix_fmt', 'yuv420p10le', '-crf', "$Quality" }
    $amount = if ($rate) { '-b:v', "$rate", '-maxrate', "$($rate * 2)", '-bufsize', "$($rate * 4)" } else { '-cq', "$Quality", '-b:v', '0', '-maxrate', '100M', '-bufsize', '100M' }
    @('-c:v', 'hevc_nvenc', '-preset', 'p4', '-tune', 'hq', '-multipass', 'qres', '-rc', 'vbr') + $amount +
        @('-rc-lookahead', '32', '-spatial-aq', '1', '-temporal-aq', '1', '-profile:v', 'main10') + $split
}

# เลขแทร็กที่จะเก็บตาม -Audio หรือ -Subs ($text) ไม่ระบุ = ทุกแทร็ก
function Select-Tracks($tracks, $text, $noun) {
    $valid = @($tracks | ForEach-Object { "$($_.Number)" })
    if (-not $text) { return [int[]]$valid }
    # รับช่องว่างด้วย เพราะ -Audio 1,2 ที่ไม่ใส่เครื่องหมายคำพูดจะมาเป็น "1 2"
    $asked = @($text -split '[,\s]+' | Where-Object { $_ })
    if (-not $asked -or @($asked | Where-Object { $valid -notcontains $_ })) { throw "เลขแทร็ก${noun}ไม่ถูกต้อง: $text (ไฟล์นี้มี$noun $($valid.Count) แทร็ก)" }
    [int[]]@($valid | Where-Object { $asked -contains $_ })
}
# 1,2,3,5 เป็น 1-3+5 หนังที่มีซับหลายสิบแทร็กจะได้ไม่ทำให้ชื่อไฟล์ยาวเกินที่ Windows รับได้
function Get-NumberTag($numbers) {
    if (-not $numbers) { return '0' }
    $runs = @(); $from = $last = $numbers[0]
    foreach ($n in @($numbers | Select-Object -Skip 1) + 0) {
        if ($n -eq $last + 1) { $last = $n; continue }
        $runs += $(if ($from -eq $last) { "$from" } else { "$from-$last" })
        $from = $last = $n
    }
    $runs -join '+'
}

# ที่อยู่ไฟล์ปลายทาง (ไม่รวม .mkv); ชื่อตัวอย่างบอกค่าที่ใช้ ค่าต่างกันจึงไม่ทับกัน
function Get-OutputBase($file, $info, $keep, $target) {
    $folder = if ($OutDir) { (New-Item -ItemType Directory -Force $OutDir).FullName } else { $file.DirectoryName }
    $tag = ''
    if ($Sample) {
        $tag = if ($SizeGB) { ".sample-${SizeGB}GB" } else { ".sample-q$Quality" }
        if ($target.Scaled) { $tag += "-${Lines}p" }
        if ($keep.Audio.Count -lt $info.AudioTracks.Count) { $tag += '-a' + (Get-NumberTag $keep.Audio) }
        if ($keep.Sub.Count -lt $info.SubtitleTracks.Count) { $tag += '-s' + (Get-NumberTag $keep.Sub) }
    }
    elseif ($target.Scaled) { $tag = ".${Lines}p" }
    Join-Path $folder "$($file.BaseName)$tag.h265"
}

function Assert-FreeSpace($folder, $need) {
    if ($folder -notmatch '^[A-Za-z]:') { return }
    $free = (New-Object IO.DriveInfo $folder.Substring(0, 1)).AvailableFreeSpace
    if ($free -lt $need * 1.05) { throw ('พื้นที่ว่างไม่พอ: ต้องการราว {0:n1} GB เหลือ {1:n1} GB' -f ($need / 1e9), ($free / 1e9)) }
}

# ตัวเลือกของ ffmpeg สำหรับภาพ: Decode ใส่ก่อน -i และ Encode ใส่หลัง
function Get-PictureOptions($info, $target, $rate) {
    # ภาพ 4:2:0 10-bit ค้างอยู่ในการ์ดจอได้ตลอดทาง; แบบอื่นต้องแปลงเป็น 10-bit ในแรมก่อน
    # ภาพที่ต้องหมุนก็ใช้ทางนี้ไม่ได้ เพราะ ffmpeg ไม่หมุนภาพที่ค้างอยู่ในการ์ดจอ
    $onCard = -not $Cpu -and -not $info.Turned -and $info.CodecName -in 'hevc', 'av1' -and $info.PixelFormat -eq 'yuv420p10le'
    $decode = @(); $format = @(); $filter = @()
    if (-not $Cpu) { $decode = '-hwaccel', 'cuda' }
    if ($onCard) { $decode += '-hwaccel_output_format', 'cuda' } elseif (-not $Cpu) { $format = '-pix_fmt', 'p010le' }
    if ($target.Scaled) {
        $filter = '-vf', $(if ($onCard) { "scale_cuda=$($target.Width):$($target.Height):interp_algo=lanczos" } else { "scale=$($target.Width):$($target.Height):flags=lanczos" })
    }
    @{ Decode = $decode; Encode = $filter + (Get-EncodeOptions $rate) + $format }
}

function Get-FfmpegArguments($file, $info, $keep, $target, $cut, $rate, $partial) {
    $default = @(); $trim = @()
    $picture = Get-PictureOptions $info $target $rate
    # เสียงกับซับที่คัดลอกจะเริ่มจากคีย์เฟรมก่อนหน้า ซึ่งห่างได้เกิน 10 วินาที ต้องสั่งให้ตัดส่วนก่อนจุดเริ่มทิ้ง
    # ซับที่แปลงเป็น srt ไม่ฟัง -copypriorss จึงต้องกรองเอง
    if ($cut) { $trim = '-copypriorss', '0', '-bsf:s', 'noise=drop=lt(pts\,0)' }
    $maps = @(foreach ($n in $keep.Audio) { '-map'; "0:a:$($n - 1)" }) + @(foreach ($n in $keep.Sub) { '-map'; "0:s:$($n - 1)" })
    # ไฟล์แนบคือฟอนต์ของซับ ไม่มีซับเหลือก็ไม่ต้องใช้
    if ($keep.Sub -or -not $info.SubtitleTracks) { $maps += '-map', '0:t?' }
    if ($keep.Audio -and -not ($info.AudioTracks | Where-Object { $_.Default -and $keep.Audio -contains $_.Number })) { $default = '-disposition:a:0', 'default' }
    # ซับแบบ mp4 ใส่ใน mkv ตรงๆ ไม่ได้ ต้องแปลงเป็น srt; $i = ลำดับในไฟล์ใหม่
    $subs = @(for ($i = 0; $i -lt $keep.Sub.Count; $i++) { if ($info.SubtitleTracks[$keep.Sub[$i] - 1].CodecName -eq 'mov_text') { "-c:s:$i"; 'srt' } })
    $report = if ($StatusDir) { '-nostats', '-progress', (Join-Path $StatusDir 'progress.txt') } else { , '-stats' }
    @('-hide_banner', '-v', 'error', '-y') + $report + $picture.Decode + $cut + @('-i', $file.FullName, '-map', '0:V') + $maps +
        @('-c', 'copy') + $picture.Encode + $subs + $default + $trim +
        @('-fps_mode', 'passthrough', $partial)
}

# ข้อความบอกว่าไฟล์ที่ได้ผิดจากที่ตั้งใจตรงไหน หรือ $null ถ้าแทร็ก ขนาดภาพ และความยาวถูกต้อง
function Get-OutputProblem($partial, $info, $keep, $target, $length) {
    $done = Read-Video $partial
    if (-not $done) { return "อ่านไฟล์ที่ได้ไม่ออก (ffprobe รหัส $LASTEXITCODE)" }
    $got = "วิดีโอ $($done.Pictures) เสียง $($done.AudioTracks.Count) ซับ $($done.SubtitleTracks.Count)"
    $want = "วิดีโอ $($info.Pictures) เสียง $($keep.Audio.Count) ซับ $($keep.Sub.Count)"
    if ($got -ne $want) { return "แทร็กไม่ตรง: ได้ $got ต้องเป็น $want" }
    if ($done.Width -ne $target.Width -or $done.Height -ne $target.Height) { return "ขนาดภาพผิด: $($done.Width)x$($done.Height) ต้องเป็น $($target.Width)x$($target.Height)" }
    $end = Get-PictureEnd $partial $done
    if ($null -eq $end) { return "อ่านความยาวภาพของไฟล์ที่ได้ไม่ออก (ffprobe รหัส $LASTEXITCODE)" }
    $off = [math]::Abs($end - $length)
    if ($off -gt 2) { return 'ความยาวภาพต่างจากต้นฉบับ {0:n1} วินาที' -f $off }
}
# เคยเจอ ffprobe อ่านไฟล์ที่ดีอยู่ไม่ออกชั่วคราว จึงตรวจซ้ำก่อนทิ้งไฟล์ที่อาจแปลงมานาน
function Assert-Output($partial, $info, $keep, $target, $length) {
    foreach ($wait in 0, 1, 3, 6) {
        Start-Sleep -Seconds $wait
        $problem = Get-OutputProblem $partial $info $keep $target $length
        if (-not $problem) { return }
    }
    throw $problem
}

# แปลงหนึ่งไฟล์ คืนผลเป็น hashtable (message, out, ตัวเลขเทียบ); ทำไม่ได้ให้ throw ข้อความที่ผู้ใช้อ่านรู้เรื่อง
function Convert-File($file) {
    $info = Read-Video $file.FullName
    if (-not $info) { throw 'อ่านไม่ได้ หรือไม่มีวิดีโอ' }
    if ($info.Warning -and -not $Force) { return @{ skipped = $true; message = "ข้าม: $($info.Warning) (ใส่ -Force ถ้าต้องการแปลง)" } }
    $keep = @{ Audio = @(Select-Tracks $info.AudioTracks $Audio 'เสียง'); Sub = @(if ($Subs -ne 'none') { Select-Tracks $info.SubtitleTracks $Subs 'ซับ' }) }
    $target = Get-TargetSize $info $Lines
    $base = Get-OutputBase $file $info $keep $target
    $out = "$base.mkv"; $partial = "$base.partial.mkv"
    $length = $info.Seconds; $seek = @(); $limit = @()
    if ($Sample -and $length -gt $sampleSeconds) {
        $seek = '-ss', "$([int](($length - $sampleSeconds) / 2))"; $limit = '-t', "$sampleSeconds"
        $length = $sampleSeconds
    }

    # ตัวอย่างที่เคยทำด้วยค่าเดียวกันใช้ซ้ำได้ แค่วัดผลใหม่
    $ready = Test-Path -LiteralPath $out
    if ($ready -and -not $Sample) { return @{ skipped = $true; out = $out; message = "มีไฟล์ปลายทางแล้ว ข้าม: $out" } }
    $rate = 0
    if ($SizeGB) {
        $rate = [int64]($encoderMargin * (Get-PictureRate $info (Measure-Tracks $file.FullName $info) $keep $SizeGB))
        if ($rate -lt 500000) { throw "$SizeGB GB เล็กเกินไปสำหรับวิดีโอนี้" }
    }
    if (-not $ready) {
        Assert-FreeSpace (Split-Path $out) ($(if ($SizeGB) { $SizeGB * 1e9 } else { $file.Length }) * $length / $info.Seconds)
        $ffargs = Get-FfmpegArguments $file $info $keep $target ($seek + $limit) $rate $partial
        Write-Status 'job.json' @{ frames = $length * $info.Fps; partial = $partial }
        try {
            & $ffmpeg @ffargs | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'ffmpeg ทำงานไม่สำเร็จ' }
            $pictureLength = if ($seek) { $length } else { Get-PictureEnd $file.FullName $info }
            if ($null -eq $pictureLength) { $pictureLength = $length }
            Assert-Output $partial $info $keep $target $pictureLength
            Move-Item -LiteralPath $partial -Destination $out
        }
        finally { if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial } }
    }

    $size = (Get-Item -LiteralPath $out).Length
    $result = @{ out = $out; old = $file.Length; new = $size; score = $null; worst = $null; worstAt = $null; spots = 0; image = $false; sample = [bool]$Sample; width = $target.Width; height = $target.Height; audio = $keep.Audio.Count; subs = $keep.Sub.Count }
    if ($Sample) {
        $result.new = $size / $length * $info.Seconds
        $quality = Measure-Quality $file $info $target $rate
        $scores = ''
        if ($quality) {
            $result.score = $quality.Score; $result.worst = $quality.Worst; $result.worstAt = $quality.WorstAt; $result.spots = $quality.Spots; $result.image = $quality.Image
            $scores = " คะแนนภาพเฉลี่ย $($quality.Score) แย่สุด $($quality.Worst) ที่ $(Format-Time $quality.WorstAt)"
        }
        $result.message = 'ทั้งเรื่องน่าจะราว {0:n1} GB จากเดิม {1:n1} GB{2}' -f ($result.new / 1e9), ($file.Length / 1e9), $scores
    }
    else {
        $result.message = '{0:n2} GB -> {1:n2} GB ({2:p0} ของเดิม)' -f ($file.Length / 1e9), ($size / 1e9), ($size / $file.Length)
        if ($size -ge $file.Length) { $result.message += ' ไฟล์ใหม่ไม่ได้เล็กลง ใช้ต้นฉบับดีกว่า' }
    }
    $result
}

function Test-Nvenc($extra) {
    & $ffmpeg -v quiet -f lavfi -i color=s=3840x2160:d=0.1 -c:v hevc_nvenc -pix_fmt p010le @extra -f null -
    $LASTEXITCODE -eq 0
}
$split = @('-split_encode_mode', '2')  # แบ่งภาพให้ตัวเข้ารหัสสองตัวในการ์ดช่วยกัน
if (-not $Cpu -and -not (Test-Nvenc $split)) {
    $split = @()
    if (-not (Test-Nvenc $split)) { Write-Host 'การ์ดจอเข้ารหัส H.265 ไม่ได้ จะใช้ CPU แทน' -ForegroundColor Yellow; $Cpu = $true }
}
if ($SizeGB -and $Cpu) { throw '-SizeGB ใช้ได้กับการ์ดจอเท่านั้น' }

$failed = 0
foreach ($p in $Path) {
    $item = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
    if (-not $item) { Write-Host "ไม่พบ: $p" -ForegroundColor Red; $failed++; continue }
    foreach ($file in $(if ($item.PSIsContainer) { Get-FolderVideos $item.FullName } else { $item })) {
        Write-Host "`n$($file.Name)" -ForegroundColor Cyan
        $clock = [Diagnostics.Stopwatch]::StartNew()
        try { $result = Convert-File $file; $color = if ($result.skipped) { 'Yellow' } else { 'Green' } }
        catch { $result = @{ message = $_.Exception.Message }; $color = 'Red'; $failed++ }
        Write-Host ('  {0}  [{1:hh\:mm\:ss}]' -f $result.message, $clock.Elapsed) -ForegroundColor $color
        Write-Status 'result.json' $result
    }
}
exit [int]($failed -gt 0)
