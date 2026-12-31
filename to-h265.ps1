<#
แปลงวิดีโอเป็น H.265 10-bit (.mkv) เก็บซับและ chapter ไว้ครบ เสียงเก็บทุกแทร็กหรือตามที่เลือก ไม่แตะไฟล์ต้นฉบับ
ใช้ผ่านหน้าต่างโปรแกรม: H265-Converter.bat หรือพิมพ์คำสั่ง:
  .\to-h265.ps1 "D:\movie.mkv"            แปลงไฟล์เดียว (ใส่หลายไฟล์หรือทั้งโฟลเดอร์ก็ได้)
  .\to-h265.ps1 "D:\movie.mkv" -Sample    ลองแค่ 60 วินาทีจากกลางเรื่อง
  -SizeGB 14    กำหนดขนาดไฟล์ปลายทางโดยประมาณ (ใช้แทน -Quality, ใช้การ์ดจอเท่านั้น)
  -Quality 26   เลขมาก = ไฟล์เล็กลง คุณภาพลดลง (แนะนำ 22-30)
  -Cpu          ใช้ CPU แทนการ์ดจอ: ช้ากว่ามาก แต่มักได้ไฟล์เล็กกว่าที่คุณภาพเท่ากัน
  -Lines 1440   ย่อภาพที่ใหญ่กว่านี้: 1440 = 2K, 1080 = Full HD (ไม่ขยายภาพเล็ก)
  -Audio "1,3"  เก็บเฉพาะเสียงแทร็กที่ระบุ นับจาก 1 ตามลำดับเสียงในไฟล์ (ไม่ระบุ = เก็บทุกแทร็ก)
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
    [string]$Audio = '',
    [string]$OutDir,
    [string]$StatusDir  # ให้หน้าต่างโปรแกรมอ่านความคืบหน้าและผล
)
. (Join-Path $PSScriptRoot 'h265-common.ps1')
if (-not $ffmpeg -or -not $ffprobe) { throw "ไม่พบ ffmpeg/ffprobe ทั้งใน PATH และ $HOME\Tools" }

$ErrorActionPreference = 'Stop'
$sampleSeconds = 60
$encoderMargin = 0.97  # ตัวเข้ารหัสใช้เกินเป้า 3.4% เมื่อแปลงหนังเต็มเรื่อง

function Write-Status($name, $data) {
    if ($StatusDir) { $data | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $StatusDir $name) -Encoding UTF8 }
}

# คะแนนความเหมือนต้นฉบับ (VMAF เต็ม 100) จาก 15 วินาทีแรกของตัวอย่าง; HDR ไม่วัดเพราะ VMAF ไม่ได้ออกแบบมาให้
function Measure-Quality($new, $old, $seek, $info) {
    if ($info.Hdr) { return $null }
    $model = if ($info.Width -ge 2560) { 'vmaf_4k_v0.6.1' } else { 'vmaf_v0.6.1' }
    # ภาพที่ย่อไว้ถูกขยายกลับเท่าต้นฉบับก่อนเทียบ
    # นับเวลาหน่วยเดียวกันทั้งสองฝั่ง ไม่งั้น mkv กับ mp4 จับคู่ผิดเฟรม
    $graph = "[0:V:0]settb=1/24,setpts=N,scale=$($info.Width):$($info.Height):flags=bicubic,format=yuv420p10le[a];[1:V:0]settb=1/24,setpts=N,format=yuv420p10le[b];[a][b]libvmaf=model=version=${model}:n_threads=8:n_subsample=5"
    # ffmpeg พิมพ์คะแนนออกทาง stderr ซึ่ง PowerShell นับเป็น error
    $ErrorActionPreference = 'Continue'
    $lines = & $ffmpeg -hide_banner -nostats -t 15 -i $new @seek -t 15 -i $old -lavfi $graph -an -sn -f null - 2>&1 | ForEach-Object { "$_" }
    $hit = $lines | Select-String 'VMAF score: ([\d.]+)' | Select-Object -Last 1
    if ($hit) { return [math]::Round([double]$hit.Matches[0].Groups[1].Value, 1) }
    $null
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

# แทร็กเสียงที่จะเก็บตาม -Audio
function Select-AudioTracks($info) {
    if (-not $Audio) { return $info.AudioTracks }
    # รับช่องว่างด้วย เพราะ -Audio 1,2 ที่ไม่ใส่เครื่องหมายคำพูดจะมาเป็น "1 2"
    $asked = @($Audio -split '[,\s]+' | Where-Object { $_ })
    $valid = @($info.AudioTracks | ForEach-Object { "$($_.Number)" })
    if (-not $asked -or @($asked | Where-Object { $valid -notcontains $_ })) { throw "เลขแทร็กเสียงไม่ถูกต้อง: -Audio $Audio (ไฟล์นี้มีเสียง $($valid.Count) แทร็ก)" }
    $info.AudioTracks | Where-Object { $asked -contains "$($_.Number)" }
}

# ที่อยู่ไฟล์ปลายทาง (ไม่รวม .mkv); ชื่อตัวอย่างบอกค่าที่ใช้ ค่าต่างกันจึงไม่ทับกัน
function Get-OutputBase($file, $info, $kept, $target) {
    $folder = if ($OutDir) { (New-Item -ItemType Directory -Force $OutDir).FullName } else { $file.DirectoryName }
    $tag = ''
    if ($Sample) {
        $tag = if ($SizeGB) { ".sample-${SizeGB}GB" } else { ".sample-q$Quality" }
        if ($target.Scaled) { $tag += "-${Lines}p" }
        if ($kept.Count -lt $info.AudioTracks.Count) { $tag += '-a' + (($kept | ForEach-Object { $_.Number }) -join '+') }
    }
    elseif ($target.Scaled) { $tag = ".${Lines}p" }
    Join-Path $folder "$($file.BaseName)$tag.h265"
}

function Assert-FreeSpace($folder, $need) {
    if ($folder -notmatch '^[A-Za-z]:') { return }
    $free = (New-Object IO.DriveInfo $folder.Substring(0, 1)).AvailableFreeSpace
    if ($free -lt $need * 1.05) { throw ('พื้นที่ว่างไม่พอ: ต้องการราว {0:n1} GB เหลือ {1:n1} GB' -f ($need / 1e9), ($free / 1e9)) }
}

function Get-FfmpegArguments($file, $info, $kept, $target, $cut, $rate, $partial) {
    # ภาพ 4:2:0 10-bit ค้างอยู่ในการ์ดจอได้ตลอดทาง; แบบอื่นต้องแปลงเป็น 10-bit ในแรมก่อน
    # ภาพที่ต้องหมุนก็ใช้ทางนี้ไม่ได้ เพราะ ffmpeg ไม่หมุนภาพที่ค้างอยู่ในการ์ดจอ
    $onCard = -not $Cpu -and -not $info.Turned -and $info.CodecName -in 'hevc', 'av1' -and $info.PixelFormat -eq 'yuv420p10le'
    $decode = @(); $format = @(); $filter = @(); $default = @(); $trim = @()
    if (-not $Cpu) { $decode = '-hwaccel', 'cuda' }
    if ($onCard) { $decode += '-hwaccel_output_format', 'cuda' } elseif (-not $Cpu) { $format = '-pix_fmt', 'p010le' }
    if ($target.Scaled) {
        $filter = '-vf', $(if ($onCard) { "scale_cuda=$($target.Width):$($target.Height):interp_algo=lanczos" } else { "scale=$($target.Width):$($target.Height):flags=lanczos" })
    }
    # เสียงกับซับที่คัดลอกจะเริ่มจากคีย์เฟรมก่อนหน้า ซึ่งห่างได้เกิน 10 วินาที ต้องสั่งให้ตัดส่วนก่อนจุดเริ่มทิ้ง
    # ซับที่แปลงเป็น srt ไม่ฟัง -copypriorss จึงต้องกรองเอง
    if ($cut) { $trim = '-copypriorss', '0', '-bsf:s', 'noise=drop=lt(pts\,0)' }
    $maps = @($kept | ForEach-Object { '-map'; "0:a:$($_.Number - 1)" })
    if ($kept -and -not ($kept | Where-Object { $_.Default })) { $default = '-disposition:a:0', 'default' }
    # ซับแบบ mp4 ใส่ใน mkv ตรงๆ ไม่ได้ ต้องแปลงเป็น srt
    $subs = @(for ($i = 0; $i -lt $info.SubtitleCodecs.Count; $i++) { if ($info.SubtitleCodecs[$i] -eq 'mov_text') { "-c:s:$i"; 'srt' } })
    $report = if ($StatusDir) { '-nostats', '-progress', (Join-Path $StatusDir 'progress.txt') } else { , '-stats' }
    @('-hide_banner', '-v', 'error', '-y') + $report + $decode + $cut + @('-i', $file.FullName, '-map', '0:V') + $maps +
        @('-map', '0:s?', '-map', '0:t?', '-c', 'copy') + $filter + (Get-EncodeOptions $rate) + $format + $subs + $default + $trim +
        @('-fps_mode', 'passthrough', $partial)
}

# ไฟล์ที่ได้ต้องมีแทร็ก ขนาดภาพ และความยาวตามที่ตั้งใจ
function Assert-Output($partial, $info, $kept, $target, $length) {
    $done = Read-Video $partial
    if (-not $done) { throw 'อ่านไฟล์ที่ได้ไม่ออก' }
    $got = "วิดีโอ $($done.Pictures) เสียง $($done.AudioTracks.Count) ซับ $($done.SubtitleCodecs.Count)"
    $want = "วิดีโอ $($info.Pictures) เสียง $($kept.Count) ซับ $($info.SubtitleCodecs.Count)"
    if ($got -ne $want) { throw "แทร็กไม่ครบ: $got จาก $want" }
    if ($done.Width -ne $target.Width -or $done.Height -ne $target.Height) { throw "ขนาดภาพผิด: $($done.Width)x$($done.Height) ต้องเป็น $($target.Width)x$($target.Height)" }
    $end = Get-PictureEnd $partial $done
    if ($null -eq $end) { throw 'อ่านความยาวภาพของไฟล์ที่ได้ไม่ออก' }
    $off = [math]::Abs($end - $length)
    if ($off -gt 2) { throw ('ความยาวภาพต่างจากต้นฉบับ {0:n1} วินาที' -f $off) }
}

# แปลงหนึ่งไฟล์ คืนผลเป็น hashtable (message, out, ตัวเลขเทียบ); ทำไม่ได้ให้ throw ข้อความที่ผู้ใช้อ่านรู้เรื่อง
function Convert-File($file) {
    $info = Read-Video $file.FullName
    if (-not $info) { throw 'อ่านไม่ได้ หรือไม่มีวิดีโอ' }
    if ($info.Warning -and -not $Force) { return @{ skipped = $true; message = "ข้าม: $($info.Warning) (ใส่ -Force ถ้าต้องการแปลง)" } }
    $kept = @(Select-AudioTracks $info)
    $target = Get-TargetSize $info $Lines
    $base = Get-OutputBase $file $info $kept $target
    $out = "$base.mkv"; $partial = "$base.partial.mkv"
    $length = $info.Seconds; $seek = @(); $limit = @()
    if ($Sample -and $length -gt $sampleSeconds) {
        $seek = '-ss', "$([int](($length - $sampleSeconds) / 2))"; $limit = '-t', "$sampleSeconds"
        $length = $sampleSeconds
    }

    # ตัวอย่างที่เคยทำด้วยค่าเดียวกันใช้ซ้ำได้ แค่วัดผลใหม่
    $ready = Test-Path -LiteralPath $out
    if ($ready -and -not $Sample) { return @{ skipped = $true; out = $out; message = "มีไฟล์ปลายทางแล้ว ข้าม: $out" } }
    if (-not $ready) {
        $rate = 0
        if ($SizeGB) {
            $rate = [int64]($encoderMargin * (Get-PictureRate $info (Measure-Tracks $file.FullName $info) @($kept | ForEach-Object { $_.Number }) $SizeGB))
            if ($rate -lt 500000) { throw "$SizeGB GB เล็กเกินไปสำหรับวิดีโอนี้" }
        }
        Assert-FreeSpace (Split-Path $out) ($(if ($SizeGB) { $SizeGB * 1e9 } else { $file.Length }) * $length / $info.Seconds)
        $ffargs = Get-FfmpegArguments $file $info $kept $target ($seek + $limit) $rate $partial
        Write-Status 'job.json' @{ frames = $length * $info.Fps; partial = $partial }
        try {
            & $ffmpeg @ffargs | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'ffmpeg ทำงานไม่สำเร็จ' }
            $pictureLength = if ($seek) { $length } else { Get-PictureEnd $file.FullName $info }
            if ($null -eq $pictureLength) { $pictureLength = $length }
            Assert-Output $partial $info $kept $target $pictureLength
            Move-Item -LiteralPath $partial -Destination $out
        }
        finally { if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial } }
    }

    $size = (Get-Item -LiteralPath $out).Length
    $result = @{ out = $out; old = $file.Length; new = $size; score = $null; sample = [bool]$Sample; width = $target.Width; height = $target.Height; audio = $kept.Count }
    if ($Sample) {
        $result.new = $size / $length * $info.Seconds
        $result.score = Measure-Quality $out $file.FullName $seek $info
        $result.message = 'ทั้งเรื่องน่าจะราว {0:n1} GB จากเดิม {1:n1} GB{2}' -f ($result.new / 1e9), ($file.Length / 1e9), $(if ($null -ne $result.score) { " คะแนนภาพ $($result.score)" })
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
