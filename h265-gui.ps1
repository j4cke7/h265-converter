# หน้าต่างโปรแกรมของ to-h265.ps1 เปิดด้วย H265-Converter.bat
param([switch]$NoShow)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Native -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);
'@
[void][Native.Win]::SetProcessDPIAware()
[Windows.Forms.Application]::EnableVisualStyles()
. (Join-Path $PSScriptRoot 'h265-common.ps1')
. (Join-Path $PSScriptRoot 'theme.ps1')
$engine = Join-Path $PSScriptRoot 'to-h265.ps1'
$ui = @{ File = $null; Loading = $false }  # ข้อมูลไฟล์ที่ช่องตัวเลือกกำลังแสดง
$qualities = @(
    [pscustomobject]@{ Value = 22; Name = 'สูง (ไฟล์ใหญ่)'; Note = 'สูง: ภาพใกล้ต้นฉบับที่สุด แต่ไฟล์ใหญ่ และอาจไม่เล็กลงเลย' }
    [pscustomobject]@{ Value = 26; Name = 'กลาง'; Note = 'กลาง: ภาพดี ไฟล์มักเล็กลง เหมาะเมื่อไม่แน่ใจจะเลือกอะไร' }
    [pscustomobject]@{ Value = 30; Name = 'ประหยัดพื้นที่ (ไฟล์เล็ก)'; Note = 'ประหยัดพื้นที่: ไฟล์เล็กที่สุด ภาพเสียรายละเอียดบ้าง เห็นได้ในฉากมืดหรือเคลื่อนไหวเร็ว' }
)
$languages = @{}
foreach ($l in @('tha th', 'ไทย', 'Thai'), @('eng en', 'อังกฤษ', 'English'), @('jpn ja', 'ญี่ปุ่น', 'Japanese'), @('kor ko', 'เกาหลี', 'Korean'), @('chi zho zh', 'จีน', 'Chinese'), @('und', 'ไม่ระบุภาษา', 'Undetermined')) {
    foreach ($code in $l[0].Split(' ')) { $languages[$code] = $l[1], $l[2] }
}
$job = @{ Queue = New-Object System.Collections.Queue; Row = $null; Process = $null; Dir = $null; Clock = $null; Sample = $false; Last = $null; Stop = $false }

function Show-Error($text) { [void][Windows.Forms.MessageBox]::Show($form, $text, 'H.265 Converter', 'OK', 'Warning') }
function Confirm-User($text) { [Windows.Forms.MessageBox]::Show($form, $text, 'H.265 Converter', 'YesNo', 'Question') -eq 'Yes' }

# ---------- หน้าจอ ----------
$form = New-Object Windows.Forms.Form
$form.SuspendLayout()
$form.AutoScaleDimensions = New-Object Drawing.SizeF 96, 96
$form.AutoScaleMode = 'Dpi'
$form.Text = 'H.265 Converter'
$form.Font = New-Object Drawing.Font 'Segoe UI', 10
$form.ClientSize = New-Object Drawing.Size 860, 800
$form.MinimumSize = New-Object Drawing.Size 876, 800
$form.StartPosition = 'CenterScreen'
$form.AllowDrop = $true

function Add-Control($type, $text, $x, $y, $w, $h, $anchor = 'Top,Left') {
    $c = New-Object "Windows.Forms.$type"
    $c.Text = $text; $c.SetBounds($x, $y, $w, $h); $c.Anchor = $anchor
    $form.Controls.Add($c); $c
}
$addButton = Add-Control Button 'เพิ่มไฟล์...' 16 14 120 34
$removeButton = Add-Control Button 'เอาออก' 144 14 100 34
$hint = Add-Control Label 'หรือลากไฟล์/โฟลเดอร์มาวางที่นี่ได้เลย' 258 21 400 24
$countLabel = Add-Control Label '' 664 21 180 24 'Top,Right'
$countLabel.TextAlign = 'TopRight'

$list = Add-Control ListView '' 16 58 828 130 'Top,Bottom,Left,Right'
$list.View = 'Details'; $list.FullRowSelect = $true; $list.HideSelection = $false; $list.ShowItemToolTips = $true
foreach ($col in @('ไฟล์', 278), @('ขนาด', 80), @('ความยาว', 80), @('ชนิดเดิม', 90), @('สถานะ', 235), @('ที่', 40)) { [void]$list.Columns.Add($col[0], $col[1]) }
# เลขแถวเก็บเป็นช่องสุดท้ายแต่แสดงหน้าสุด ชื่อไฟล์จึงยังเป็นข้อความหลักของแถว
$list.Columns[5].DisplayIndex = 0; $list.Columns[5].TextAlign = 'Right'

$bySize = Add-Control RadioButton 'กำหนดขนาดต่อไฟล์' 16 196 170 28 'Bottom,Left'
$sizeBox = Add-Control NumericUpDown '' 190 196 80 28 'Bottom,Left'
$sizeBox.DecimalPlaces = 1; $sizeBox.Minimum = 0.1; $sizeBox.Maximum = 500; $sizeBox.Value = 14
[void](Add-Control Label 'GB' 276 199 40 24 'Bottom,Left')
$byQuality = Add-Control RadioButton 'กำหนดคุณภาพ' 340 196 140 28 'Bottom,Left'
$qualityBox = Add-Control ComboBox '' 484 195 250 28 'Bottom,Left'
$qualityBox.DropDownStyle = 'DropDownList'
[void]$qualityBox.Items.AddRange(@($qualities.Name))
$qualityBox.SelectedIndex = 1
$noteLabel = Add-Control Label '' 16 228 828 82 'Bottom,Left,Right'
$noteLabel.Padding = New-Object Windows.Forms.Padding 8, 6, 8, 4
$byQuality.Checked = $true; $sizeBox.Enabled = $false
$bySize.Add_CheckedChanged({ $sizeBox.Enabled = $bySize.Checked; $qualityBox.Enabled = -not $bySize.Checked; Reset-Results })
$sizeBox.Add_ValueChanged({ Reset-Results })
$qualityBox.Add_SelectedIndexChanged({ Reset-Results })

[void](Add-Control Label 'ความละเอียด' 16 319 100 24 'Bottom,Left')
$resBox = Add-Control ComboBox '' 120 316 190 28 'Bottom,Left'
$resBox.DropDownStyle = 'DropDownList'
[void]$resBox.Items.AddRange(@($resolutions.Name))
$resBox.SelectedIndex = 0
$resLabel = Add-Control Label '' 320 312 524 40 'Bottom,Left,Right'

[void](Add-Control Label 'แทร็กเสียง' 16 359 100 24 'Bottom,Left')
$audioList = Add-Control CheckedListBox '' 120 357 380 112 'Bottom,Left'
$audioList.CheckOnClick = $true; $audioList.IntegralHeight = $false; $audioList.HorizontalScrollbar = $true
$audioHint = Add-Control Label '' 508 357 336 112 'Bottom,Left,Right'

[void](Add-Control Label 'เก็บไฟล์ใหม่ที่' 16 483 100 24 'Bottom,Left')
$outBox = Add-Control TextBox '' 120 480 580 28 'Bottom,Left,Right'
$outBox.ReadOnly = $true; $outBox.Text = 'ข้างไฟล์ต้นฉบับ'
$outButton = Add-Control Button 'เปลี่ยน...' 708 478 136 32 'Bottom,Right'

$keep = Add-Control Label 'ไฟล์เดิมไม่ถูกลบหรือแก้ไข ไฟล์ใหม่ชื่อลงท้าย .h265.mkv เก็บเสียงแทร็กที่ติ๊กไว้และซับทั้งหมด ดูไฟล์ใหม่ให้พอใจก่อน แล้วค่อยลบไฟล์เดิมเอง' 16 516 828 22 'Bottom,Left,Right'
$table = Add-Control ListView '' 16 540 828 144 'Bottom,Left,Right'
$table.View = 'Details'; $table.FullRowSelect = $true; $table.HeaderStyle = 'Nonclickable'
foreach ($col in @('เทียบผล', 240), @('ต้นฉบับ', 150), @('ไฟล์ใหม่', 190), @('ต่างกัน', 235)) { [void]$table.Columns.Add($col[0], $col[1]) }
$bar = Add-Control ProgressBar '' 16 694 828 16 'Bottom,Left,Right'
$bar.Maximum = 1000
$status = Add-Control Label 'พร้อมใช้งาน' 16 716 828 22 'Bottom,Left,Right'
$status.AutoEllipsis = $true

$sampleButton = Add-Control Button 'ลองตัวอย่าง 60 วินาที' 16 748 190 40 'Bottom,Left'
$openButton = Add-Control Button 'เปิดดูผลลัพธ์' 214 748 140 40 'Bottom,Left'
$openButton.Enabled = $false
$stopButton = Add-Control Button 'หยุด' 578 748 110 40 'Bottom,Right'
$stopButton.Enabled = $false
$startButton = Add-Control Button 'เริ่มแปลง' 696 748 148 40 'Bottom,Right'
$startButton.Font = New-Object Drawing.Font 'Segoe UI', 10, ([Drawing.FontStyle]::Bold)

$tips = New-Object Windows.Forms.ToolTip
$tips.AutoPopDelay = 20000
$tips.SetToolTip($sampleButton, 'แปลงแค่ 1 นาทีจากกลางเรื่องของไฟล์ที่เลือก เพื่อดูว่าภาพโอเคไหมและไฟล์จะใหญ่แค่ไหน ก่อนแปลงทั้งเรื่อง')
$tips.SetToolTip($openButton, 'เปิดโฟลเดอร์ของไฟล์ล่าสุดที่แปลงเสร็จ')
$tips.SetToolTip($startButton, 'แปลงทุกไฟล์ในรายการ ทีละไฟล์')
$tips.SetToolTip($stopButton, 'หยุดและลบไฟล์ใหม่ที่ยังทำไม่เสร็จ ไฟล์เดิมไม่ถูกแตะ')
$tips.SetToolTip($removeButton, 'เอาไฟล์ที่เลือกออกจากรายการ (ไม่ได้ลบไฟล์จริง)')

# ---------- ความละเอียดและแทร็กเสียง ----------
# แถวที่เลือกอยู่ ไม่งั้นแถวที่กำลังแปลงหรือเพิ่งแปลง ไม่งั้นไฟล์แรกที่ใช้ได้
function Get-ShownRow {
    if ($list.SelectedItems.Count) { $list.SelectedItems[0] }
    elseif ($job.Row -and $job.Row.ListView) { $job.Row }
    else { $list.Items | Where-Object { $_.Tag.Info } | Select-Object -First 1 }
}
function Get-ChosenLines { $resolutions[$resBox.SelectedIndex].Lines }
function Get-LanguageName($code) {
    if (-not $code) { $code = 'und' }
    if ($languages[$code]) { $languages[$code][0] } else { $code }
}
function Format-Size($bytes) { if ($bytes -ge 1e8) { '{0:n2} GB' -f ($bytes / 1e9) } else { '{0:n0} MB' -f ($bytes / 1e6) } }
function Get-TrackText($f, $t) {
    $name = Get-LanguageName $t.Language
    $known = @($t.Language, $name) + $languages["$($t.Language)"]
    $text = "$name  $($t.Codec) $($t.Channels)"
    if ($f.Rates[$t.Index]) { $text += '  ราว ' + (Format-Size ($f.Rates[$t.Index] * $f.Info.Seconds / 8)) }
    if ($t.Default) { $text += '  (แทร็กหลัก)' }
    # ชื่อแทร็กอยู่ท้ายสุด ชื่อยาวจะได้ไม่ดันขนาดหลุดขอบ
    if ($t.Title -and $known -notcontains $t.Title.Trim()) { $text += "  - $($t.Title)" }
    $text
}
# เติมรายการเสียงของไฟล์ที่แสดง โดยไม่ให้นับเป็นการเลือกของผู้ใช้
function Update-AudioList {
    $ui.Loading = $true
    $audioList.Items.Clear()
    if ($ui.File) {
        foreach ($t in $ui.File.Info.AudioTracks) { [void]$audioList.Items.Add((Get-TrackText $ui.File $t), ($ui.File.Audio -contains $t.Number)) }
    }
    $ui.Loading = $false
}
function Get-ResolutionName($i) {
    if ($i.Width -ge 3800 -or $i.Height -ge 2100) { '4K' }
    elseif ($i.Width -ge 2500 -or $i.Height -ge 1400) { '2K' }
    elseif ($i.Width -gt 1920 -or $i.Height -gt 1080) { 'ใหญ่กว่า Full HD' }
    elseif ($i.Width -ge 1900 -or $i.Height -ge 1060) { 'Full HD' }
    elseif ($i.Width -ge 1260 -or $i.Height -ge 700) { 'HD' }
    else { 'SD' }
}
function Get-ResolutionHint($f) {
    $i = $f.Info
    $smaller = $resolutions | Where-Object { (Get-TargetSize $i $_.Lines).Scaled } | Select-Object -First 1
    $advice = if (-not $smaller) { 'ไม่มีอะไรต้องลด ภาพไม่เกิน Full HD อยู่แล้ว' }
    elseif (-not $bySize.Checked) { 'แนะนำ: เท่าต้นฉบับ ถ้าเน้นภาพดีสุด (ยิ่งลดไฟล์ยิ่งเล็ก เหมาะจอเล็กหรือนั่งไกล)' }
    # วัดกับหนัง 4K: ต่ำกว่าราว 0.010 บิตต่อพิกเซล (2 Mbps) ย่อแล้วได้ภาพดีกว่า; 2K กับ Full HD ต่างกันไม่ถึง 1 คะแนน
    elseif ((Get-PictureRate $i $f.Rates $f.Audio $sizeBox.Value) / ($i.Width * $i.Height * $i.Fps) -lt 0.010) { "แนะนำ: $($smaller.Name) ขนาดที่ตั้งไว้น้อยไปสำหรับภาพใหญ่" }
    else { 'แนะนำ: เท่าต้นฉบับ ขนาดที่ตั้งไว้พอสำหรับภาพเดิม' }
    "ต้นฉบับ $($i.Width)x$($i.Height) ($(Get-ResolutionName $i))`n$advice"
}
function Get-AudioHint($f) {
    $tracks = $f.Info.AudioTracks
    if (-not $tracks) { return 'ไฟล์นี้ไม่มีเสียง' }
    if ($tracks.Count -eq 1) { return 'แนะนำ: มีเสียงแทร็กเดียว เก็บไว้' }
    $big = $tracks | Sort-Object { $f.Rates[$_.Index] } -Descending | Select-Object -First 1
    $gain = Format-Size ($f.Rates[$big.Index] * $f.Info.Seconds / 8)
    $effect = if ($bySize.Checked) { 'ถ้าตัดออก ขนาดไฟล์เท่าเดิม แต่ภาพได้พื้นที่นี้แทน' } else { 'ถ้าตัดออก ไฟล์ใหม่จะเล็กลงราวเท่านี้' }
    "แนะนำ: เก็บเฉพาะภาษาที่คุณฟัง`nใหญ่สุดคือ $(Get-LanguageName $big.Language) $($big.Codec) ราว $gain`n$effect"
}

# ---------- คำอธิบายตามค่าที่เลือก ----------
function Get-SizeOutlook($f, [double]$gb) {
    if ($gb -ge $f.Bytes / 1e9) { return 'ไม่เล็กลงกว่าเดิม ลองลดเลขลง' }
    $target = Get-TargetSize $f.Info (Get-ChosenLines)
    $pixels = $target.Width * $target.Height
    # เกณฑ์คร่าวๆ: บิตต่อพิกเซลของภาพปลายทาง ปรับให้ภาพเล็กต้องใช้มากกว่า; 4K ที่ราว 11 Mbps วัด VMAF ได้ 95
    $score = (Get-PictureRate $f.Info $f.Rates $f.Audio $gb) / ($pixels * $f.Info.Fps) * [math]::Pow($pixels / 8294400, 0.25)
    if ($score -lt 0.022) { 'เล็กเกินไป ภาพน่าจะแตกหรือเบลอ' }
    elseif ($score -lt 0.05) { 'ภาพน่าจะพอใช้ได้ ฉากมืดหรือเคลื่อนไหวเร็วอาจหยาบ' }
    elseif ($target.Scaled) { 'ภาพน่าจะสะอาด แต่คมน้อยกว่าต้นฉบับ' }
    else { 'ภาพน่าจะยังดีมาก แทบดูไม่ออก' }
}
function Get-ModeNote($f) {
    if ($bySize.Checked) {
        'ไฟล์ใหม่แต่ละไฟล์จะมีขนาดใกล้เคียงเลขนี้ เลขน้อย = ไฟล์เล็ก แต่ภาพหยาบขึ้น เลขมาก = ภาพใกล้ต้นฉบับกว่า'
        if ($f) {
            $name = if ($f.Name.Length -gt 34) { $f.Name.Substring(0, 34) + '...' } else { $f.Name }
            '{0}: {1:n1} GB เหลือ {2:n1} GB - {3} (ประเมินคร่าวๆ)' -f $name, ($f.Bytes / 1e9), $sizeBox.Value, (Get-SizeOutlook $f $sizeBox.Value)
        }
    }
    else {
        "$($qualities[$qualityBox.SelectedIndex].Note) (บอกขนาดล่วงหน้าไม่ได้ ขึ้นกับแต่ละเรื่อง)"
        if ($f -and $f.Info.Warning) { "ไฟล์นี้$($f.Note) แนะนำใช้ ""กำหนดขนาดต่อไฟล์"" แทน จะได้แน่ใจว่าเล็กลง" }
    }
    'ไม่แน่ใจ? กด "ลองตัวอย่าง 60 วินาที" แล้วเปิดดูก่อน'
}

# ---------- วาดหน้าจอใหม่ ----------
# ค่าตัวเลือกเปลี่ยน
function Update-Options {
    $f = $ui.File
    $resLabel.Text = if ($f) { Get-ResolutionHint $f } else { '' }
    $audioHint.Text = if ($f) { Get-AudioHint $f } else { '' }
    $noteLabel.Text = @(Get-ModeNote $f) -join "`n"
    Update-Table
}
# ไฟล์ที่แสดงเปลี่ยน
function Update-View {
    $row = Get-ShownRow
    $ui.File = if ($row -and $row.Tag.Info) { $row.Tag }
    Update-AudioList
    Update-Options
}
# ผลเดิมมาจากค่าเก่า ถ้าปล่อยไว้ตารางจะเทียบผิดคู่
function Reset-Results {
    foreach ($row in $list.Items) { $row.Tag.Result = $null }
    Update-Options
}

# ---------- ตารางเทียบผล ----------
function Update-Table {
    $table.Items.Clear()
    $f = $ui.File
    if (-not $f) { return }
    $r = $f.Result
    $mbps = { param($bytes) '{0:n1} Mbps' -f ($bytes * 8 / $f.Info.Seconds / 1e6) }
    $about = if ($r.sample) { 'ราว ' }
    $i = $f.Info
    $size = if ($r) { $r } else { Get-TargetSize $i (Get-ChosenLines) }
    $count = if ($r) { $r.audio } else { $f.Audio.Count }
    $pixelsLeft = $size.width * $size.height / ($i.Width * $i.Height)
    $cut = $i.AudioTracks.Count - $count
    $options = @('ความละเอียด', "$($i.Width)x$($i.Height)", "$($size.width)x$($size.height)", $(if ($pixelsLeft -lt 1) { 'พิกเซลเหลือ {0:p0}' -f $pixelsLeft } else { 'เท่าเดิม' })),
        @('แทร็กเสียง', "$($i.AudioTracks.Count) แทร็ก", "$count แทร็ก", $(if ($cut) { "ตัดออก $cut แทร็ก" } else { 'ครบ' }))
    $lines = if ($r) {
        $change = 1 - $r.new / $r.old
        $diff = if ($change -ge 0) { 'เล็กลง {0:p0}' -f $change } else { 'ใหญ่ขึ้น {0:p0}' -f -$change }
        $look = if ($f.Info.Hdr) { 'วัดกับหนัง HDR ไม่ได้' } elseif ($null -eq $r.score) { 'วัดเฉพาะตอนลองตัวอย่าง' } elseif ($r.score -ge 95) { 'แทบดูไม่ออก' } elseif ($r.score -ge 90) { 'ต่างเล็กน้อย' } elseif ($r.score -ge 80) { 'เริ่มเห็นความต่าง' } else { 'เสียชัดเจน ควรเพิ่มขนาด' }
        , @('ขนาดทั้งเรื่อง', ('{0:n2} GB' -f ($r.old / 1e9)), ('{0}{1:n2} GB' -f $about, ($r.new / 1e9)), $diff)
        , @('ข้อมูลต่อวินาที (บิตเรตรวม)', (& $mbps $r.old), "$about$(& $mbps $r.new)", $diff)
        , @('คะแนนภาพเทียบต้นฉบับ (VMAF)', '100 (เต็ม)', $(if ($null -ne $r.score) { "$($r.score)" } else { '-' }), $look)
    }
    else {
        , @('ขนาดทั้งเรื่อง', ('{0:n2} GB' -f ($f.Bytes / 1e9)), '-', 'กด "ลองตัวอย่าง" เพื่อดูตัวเลข')
        , @('ข้อมูลต่อวินาที (บิตเรตรวม)', (& $mbps $f.Bytes), '-', '')
        , @('คะแนนภาพเทียบต้นฉบับ (VMAF)', '100 (เต็ม)', '-', '')
    }
    foreach ($l in @($lines) + $options) { [void]$table.Items.Add((New-Object Windows.Forms.ListViewItem (, [string[]]$l))) }
}

# ---------- รายการไฟล์ ----------
function Update-Numbers {
    foreach ($row in $list.Items) { $row.SubItems[5].Text = "$($row.Index + 1)" }
    $countLabel.Text = "รวม $($list.Items.Count) ไฟล์"
}
function Add-Files($paths) {
    $form.Cursor = 'WaitCursor'
    $files = foreach ($p in $paths) {
        $item = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
        if ($item.PSIsContainer) { Get-FolderVideos $item.FullName } elseif ($item -and $videoTypes -contains $item.Extension) { $item }
    }
    $n = 0
    foreach ($file in $files) {
        $n++; $status.Text = "กำลังอ่านไฟล์ $n/$(@($files).Count): $($file.Name)"; $status.Refresh()
        if ($list.Items | Where-Object { $_.Tag.Path -eq $file.FullName }) { continue }
        $info = Read-Video $file.FullName
        $note = if (-not $info) { 'อ่านไฟล์ไม่ได้' } elseif ($info.Warning) { $info.Warning } else { 'รอ' }
        $time = if ($info) { [TimeSpan]::FromSeconds([int]$info.Seconds).ToString() } else { '-' }
        $row = New-Object Windows.Forms.ListViewItem (, [string[]]($file.Name, ('{0:n1} GB' -f ($file.Length / 1e9)), $time, $(if ($info) { $info.Codec } else { '-' }), $note, ''))
        $row.ToolTipText = $file.FullName
        $row.Tag = @{ Path = $file.FullName; Name = $file.Name; Bytes = $file.Length; Info = $info; Note = $note; Result = $null
            Rates = $(if ($info) { Measure-Tracks $file.FullName $info })
            Audio = @($info.AudioTracks | ForEach-Object { $_.Number })
        }
        [void]$list.Items.Add($row)
    }
    $form.Cursor = 'Default'
    $bar.Value = 0; $status.Text = 'พร้อมใช้งาน'
    Update-Numbers
    Update-View
}

# ---------- ทำงาน ----------
function Set-Busy($busy) {
    foreach ($c in $addButton, $removeButton, $bySize, $byQuality, $outButton, $sampleButton, $startButton, $resBox, $audioList) { $c.Enabled = -not $busy }
    $sizeBox.Enabled = -not $busy -and $bySize.Checked
    $qualityBox.Enabled = -not $busy -and $byQuality.Checked
    $stopButton.Enabled = $busy
    # กันเครื่องหลับระหว่างแปลง
    [void][Native.Win]::SetThreadExecutionState($(if ($busy) { [uint32]'0x80000001' } else { [uint32]'0x80000000' }))
}
function Start-Queue($rows, $sample) {
    $rows = @($rows | Where-Object { $_.Tag.Info })
    if (-not $rows) { Show-Error 'ยังไม่มีไฟล์ให้แปลง'; return }
    $warn = @($rows | Where-Object { $_.Tag.Info.Warning })
    if ($warn -and -not $sample) {
        $names = ($warn | ForEach-Object { "- $($_.Text): $($_.Tag.Note)" }) -join "`n"
        if (-not (Confirm-User "$names`n`nแปลงซ้ำช่วยลดขนาดได้ แต่ภาพจะเสียรายละเอียดเพิ่ม (ต้นฉบับยังอยู่ครบ) ทำต่อไหม?")) { return }
    }
    $job.Queue.Clear(); $job.Sample = $sample; $job.Stop = $false
    foreach ($row in $rows) { $job.Queue.Enqueue($row); $row.SubItems[4].Text = 'รอคิว' }
    Set-Busy $true
    Start-Next
}
function Start-Next {
    if ($job.Queue.Count -eq 0) {
        Set-Busy $false; $timer.Stop()
        $status.Text = if ($job.Stop) { 'หยุดแล้ว' } else { 'เสร็จทุกไฟล์แล้ว ดูผลในช่องสถานะ' }
        return
    }
    $row = $job.Row = $job.Queue.Dequeue()
    $job.Dir = (New-Item -ItemType Directory (Join-Path $env:TEMP ('h265-' + [guid]::NewGuid().ToString('N')))).FullName
    $line = "-NoProfile -ExecutionPolicy Bypass -File `"$engine`" `"$($row.Tag.Path)`" -Force -StatusDir `"$($job.Dir)`""
    if ($bySize.Checked) { $line += ' -SizeGB ' + $sizeBox.Value.ToString([Globalization.CultureInfo]::InvariantCulture) }
    else { $line += ' -Quality ' + $qualities[$qualityBox.SelectedIndex].Value }
    if (Get-ChosenLines) { $line += " -Lines $(Get-ChosenLines)" }
    if ($row.Tag.Audio.Count -lt $row.Tag.Info.AudioTracks.Count) { $line += ' -Audio ' + ($row.Tag.Audio -join ',') }
    if ($job.Sample) { $line += ' -Sample' }
    if ($outBox.Tag) { $line += " -OutDir `"$($outBox.Tag.TrimEnd('\'))\.`"" }
    $job.Clock = [Diagnostics.Stopwatch]::StartNew()
    $job.Process = Start-Process powershell -ArgumentList $line -WindowStyle Hidden -PassThru -RedirectStandardOutput "$($job.Dir)\log.txt" -RedirectStandardError "$($job.Dir)\error.txt"
    [void]$job.Process.Handle  # ไม่งั้นอ่าน ExitCode ไม่ได้
    $row.SubItems[4].Text = 'กำลังแปลง'; $bar.Value = 0
    $status.Text = "กำลังเตรียม: $($row.Text)"
    Update-View
    $timer.Start()
}
# $null เมื่อยังไม่มีไฟล์ หรืออีกฝั่งกำลังเขียนอยู่
function Read-Status($name) {
    try { Get-Content -LiteralPath (Join-Path $job.Dir $name) -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
}
function Stop-Conversion {
    $job.Stop = $true
    foreach ($row in $job.Queue) { $row.SubItems[4].Text = $row.Tag.Note }
    $job.Queue.Clear()
    if ($job.Process -and -not $job.Process.HasExited) { & taskkill /T /F /PID $job.Process.Id *> $null; $job.Process.WaitForExit() }
}
function Update-Progress {
    $info = Read-Status 'job.json'
    if (-not $info) { return }
    $tail = @(Get-Content -LiteralPath "$($job.Dir)\progress.txt" -Tail 30 -ErrorAction SilentlyContinue)
    # นับเฟรมภาพ เพราะเวลาที่ ffmpeg บอกอาจเป็นของซับซึ่งวิ่งนำภาพไปไกล
    $frame = $tail | Where-Object { $_ -match '^frame=' } | Select-Object -Last 1
    if (-not $frame) { return }
    $part = [math]::Min(1.0, [double]$frame.Split('=')[1] / $info.frames)
    $bar.Value = [int]($part * 1000)
    $left = if ($part -gt 0.005) { 'เหลืออีกราว ' + [TimeSpan]::FromSeconds([int]($job.Clock.Elapsed.TotalSeconds * (1 - $part) / $part)).ToString() } else { 'กำลังคำนวณเวลา' }
    if ($part -ge 1) { $left = 'กำลังตรวจผล' }
    $status.Text = '{0:p0}  {1}  {2}' -f $part, $left, $job.Row.Text
}
function Remove-Partial($path) {
    # ffmpeg ใช้เวลาครู่หนึ่งกว่าจะปล่อยไฟล์
    for ($n = 0; $n -lt 50 -and (Test-Path -LiteralPath $path); $n++) {
        Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $path) { Start-Sleep -Milliseconds 200 }
    }
    -not (Test-Path -LiteralPath $path)
}
function Complete-Row {
    $row = $job.Row
    $result = Read-Status 'result.json'
    if ($job.Stop) {
        $started = Read-Status 'job.json'
        $text = 'หยุดแล้ว'; $bar.Value = 0
        if ($started -and -not (Remove-Partial $started.partial)) { $text = 'หยุดแล้ว แต่ลบไฟล์ค้างไม่ได้'; $row.ToolTipText = $started.partial }
    }
    elseif ($job.Process.ExitCode -eq 0) {
        $text = $result.message; $bar.Value = 1000
        if ($result.out) { $job.Last = $result.out; $openButton.Enabled = $true }
        if (-not $result.skipped) { $row.Tag.Result = $result }
    }
    else {
        $why = @(Get-Content -LiteralPath "$($job.Dir)\error.txt" -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
        $text = 'ไม่สำเร็จ: ' + $(if ($result) { $result.message } elseif ($why) { $why[0] } else { 'ไม่ทราบสาเหตุ' })
        $row.ToolTipText = (@($row.Tag.Path, $text) + ($why | Select-Object -Last 8)) -join "`n"
    }
    $row.SubItems[4].Text = $text
    Update-Table
    Remove-Item -LiteralPath $job.Dir -Recurse -Force -ErrorAction SilentlyContinue
}

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({
    if ($job.Process.HasExited) { $timer.Stop(); $job.Process.WaitForExit(); Complete-Row; Start-Next } else { Update-Progress }
})
$form.Add_DragEnter({ if ($startButton.Enabled -and $_.Data.GetDataPresent('FileDrop')) { $_.Effect = 'Copy' } })
$form.Add_DragDrop({ Add-Files $_.Data.GetData('FileDrop') })
$addButton.Add_Click({
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Multiselect = $true
    $d.Filter = 'วิดีโอ|' + (($videoTypes | ForEach-Object { "*$_" }) -join ';') + '|ทุกไฟล์|*.*'
    if ($d.ShowDialog($form) -eq 'OK') { Add-Files $d.FileNames }
})
$removeButton.Add_Click({ foreach ($row in @($list.SelectedItems)) { $list.Items.Remove($row) }; Update-Numbers; Update-View })
$list.Add_SelectedIndexChanged({ Update-View })
$resBox.Add_SelectedIndexChanged({ Reset-Results })
$audioList.Add_ItemCheck({
    param($control, $change)
    if ($ui.Loading) { return }
    # ตอนนี้รายการยังเป็นค่าเก่า ต้องคิดค่าใหม่ของข้อที่กดเอง
    $numbers = @(for ($n = 0; $n -lt $control.Items.Count; $n++) {
            $on = if ($n -eq $change.Index) { $change.NewValue -eq 'Checked' } else { $control.GetItemChecked($n) }
            if ($on) { $n + 1 }
        })
    if (-not $numbers) { $change.NewValue = $change.CurrentValue; $audioHint.Text = 'ต้องเหลือเสียงอย่างน้อย 1 แทร็ก จึงเอาออกไม่ได้'; return }
    $ui.File.Audio = $numbers; $ui.File.Result = $null
    Update-Options
})
$outButton.Add_Click({
    $d = New-Object Windows.Forms.FolderBrowserDialog
    if ($d.ShowDialog($form) -eq 'OK') { $outBox.Tag = $d.SelectedPath; $outBox.Text = $d.SelectedPath }
})
$sampleButton.Add_Click({
    $rows = if ($list.SelectedItems.Count) { @($list.SelectedItems) } else { @($list.Items | Select-Object -First 1) }
    Start-Queue $rows $true
})
$startButton.Add_Click({ Start-Queue @($list.Items) $false })
$stopButton.Add_Click({ if (Confirm-User 'หยุดแปลง? ไฟล์ที่ทำค้างอยู่จะถูกลบ (ต้นฉบับไม่ถูกแตะ)') { Stop-Conversion } })
$openButton.Add_Click({ if (Test-Path -LiteralPath $job.Last) { & explorer.exe "/select,`"$($job.Last)`"" } })
$form.Add_FormClosing({
    if ($stopButton.Enabled) {
        if (Confirm-User 'กำลังแปลงอยู่ ปิดโปรแกรมแล้วไฟล์ที่ทำค้างจะถูกลบ ปิดเลยไหม?') { $timer.Stop(); Stop-Conversion; Complete-Row } else { $_.Cancel = $true }
    }
})
function Update-Theme {
    $colors = Set-FormTheme $form
    $noteLabel.BackColor = $colors.Note
    $keep.ForeColor = $colors.Dim
}
$form.ResumeLayout($false)
Update-Theme
$themeWatcher = New-Object ThemeWatcher $form.Handle
$themeWatcher.Add_Changed({ Update-Theme })
Update-Numbers
Update-View
if (-not $ffmpeg -or -not $ffprobe) { Show-Error "ไม่พบ ffmpeg ทั้งใน PATH และ $HOME\Tools"; return }
if (-not $NoShow) { [void]$form.ShowDialog() }
