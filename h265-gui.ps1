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
. (Join-Path $PSScriptRoot 'reader.ps1')
. (Join-Path $PSScriptRoot 'compare.ps1')
. (Join-Path $PSScriptRoot 'tracks.ps1')
$engine = Join-Path $PSScriptRoot 'to-h265.ps1'
$common = @{ BySize = $false; GB = 14.0; Quality = 1 }  # ค่าที่ใช้กับทุกไฟล์ที่ไม่ได้ตั้งแยก
# File = ไฟล์ที่ช่องตัวเลือกกำลังแสดง Waiting = รอวาดหลังเลือกแถว
$ui = @{ File = $null; Loading = $false; Waiting = $false }
$qualities = @(
    [pscustomobject]@{ Value = 22; Name = 'สูง (ไฟล์ใหญ่)'; Note = 'สูง: ภาพใกล้ต้นฉบับที่สุด แต่ไฟล์ใหญ่ และอาจไม่เล็กลงเลย' }
    [pscustomobject]@{ Value = 26; Name = 'กลาง'; Note = 'กลาง: ภาพดี ไฟล์มักเล็กลง เหมาะเมื่อไม่แน่ใจจะเลือกอะไร' }
    [pscustomobject]@{ Value = 30; Name = 'ประหยัดพื้นที่ (ไฟล์เล็ก)'; Note = 'ประหยัดพื้นที่: ไฟล์เล็กที่สุด ภาพเสียรายละเอียดบ้าง เห็นได้ในฉากมืดหรือเคลื่อนไหวเร็ว' }
)
$job = @{ Queue = New-Object System.Collections.Queue; Row = $null; Process = $null; Dir = $null; Clock = $null; Sample = $false; Stop = $false
    Rows = @(); Total = $null }  # Rows = ทุกไฟล์ของรอบนี้ Total = นาฬิกาของทั้งรอบ

function Show-Error($text) { [void][Windows.Forms.MessageBox]::Show($form, $text, 'H.265 Converter', 'OK', 'Warning') }
function Confirm-User($text) { [Windows.Forms.MessageBox]::Show($form, $text, 'H.265 Converter', 'YesNo', 'Question') -eq 'Yes' }

# ---------- หน้าจอ ----------
$form = New-Object Windows.Forms.Form
$form.SuspendLayout()
$form.AutoScaleDimensions = New-Object Drawing.SizeF 96, 96
$form.AutoScaleMode = 'Dpi'
$form.Text = 'H.265 Converter'
$form.Font = New-Object Drawing.Font 'Segoe UI', 10
$form.ClientSize = New-Object Drawing.Size 1060, 896
$form.MinimumSize = New-Object Drawing.Size 1076, 896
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
$countLabel = Add-Control Label '' 864 21 180 24 'Top,Right'
$countLabel.TextAlign = 'TopRight'

$list = Add-Control ListView '' 16 58 1028 130 'Top,Bottom,Left,Right'
$list.View = 'Details'; $list.FullRowSelect = $true; $list.HideSelection = $false; $list.ShowItemToolTips = $true
foreach ($col in @('ไฟล์', 215), @('ขนาด', 72), @('ความยาว', 74), @('ชนิดเดิม', 70), @('สถานะ', 180), @('ที่', 36), @('แปลงเป็น', 120), @('เก็บเสียง', 130), @('เก็บซับ', 110)) { [void]$list.Columns.Add($col[0], $col[1]) }
$cell = @{ Length = 2; Codec = 3; Status = 4; Number = 5; Plan = 6; Audio = 7; Sub = 8 }
# เลขแถวเก็บเป็นช่องสุดท้ายแต่แสดงหน้าสุด ชื่อไฟล์จึงยังเป็นข้อความหลักของแถว
$list.Columns[$cell.Number].DisplayIndex = 0; $list.Columns[$cell.Number].TextAlign = 'Right'
$list.Columns[$cell.Plan].DisplayIndex = 5; $list.Columns[$cell.Audio].DisplayIndex = 6; $list.Columns[$cell.Sub].DisplayIndex = 7

$bySize = Add-Control RadioButton 'กำหนดขนาดต่อไฟล์' 16 196 170 28 'Bottom,Left'
$sizeBox = Add-Control NumericUpDown '' 190 196 80 28 'Bottom,Left'
$sizeBox.DecimalPlaces = 1; $sizeBox.Minimum = 0.1; $sizeBox.Maximum = 500; $sizeBox.Value = $common.GB
[void](Add-Control Label 'GB' 276 199 40 24 'Bottom,Left')
$byQuality = Add-Control RadioButton 'กำหนดคุณภาพ' 340 196 140 28 'Bottom,Left'
$qualityBox = Add-Control ComboBox '' 484 195 250 28 'Bottom,Left'
$qualityBox.DropDownStyle = 'DropDownList'
[void]$qualityBox.Items.AddRange(@($qualities.Name))
$qualityBox.SelectedIndex = $common.Quality
$ownBox = Add-Control CheckBox '' 16 226 1028 26 'Bottom,Left,Right'
$ownBox.UseMnemonic = $false; $ownBox.AutoEllipsis = $true
$noteLabel = Add-Control Label '' 16 256 1028 82 'Bottom,Left,Right'
$noteLabel.Padding = New-Object Windows.Forms.Padding 8, 6, 8, 4
$byQuality.Checked = $true; $sizeBox.Enabled = $false
$bySize.Add_CheckedChanged({ Save-Plan })
$sizeBox.Add_ValueChanged({ Save-Plan })
$qualityBox.Add_SelectedIndexChanged({ Save-Plan })
$ownBox.Add_CheckedChanged({ Save-Plan $true })

[void](Add-Control Label 'ความละเอียด' 16 347 100 24 'Bottom,Left')
$resBox = Add-Control ComboBox '' 120 344 190 28 'Bottom,Left'
$resBox.DropDownStyle = 'DropDownList'
[void]$resBox.Items.AddRange(@($resolutions.Name))
$resBox.SelectedIndex = 0
$resLabel = Add-Control Label '' 320 340 724 40 'Bottom,Left,Right'

# ช่องเลือกแทร็กของแต่ละชนิด Others = ไฟล์ที่ปุ่ม All จะเปลี่ยน Lacking = ไฟล์ที่ไม่มีภาษาที่เลือกครบ
function New-Picker($kind, $y, $height) {
    $p = @{ Kind = $kind; Others = 0; Lacking = 0 }
    $p.Label = Add-Control Label '' 16 ($y + 2) 100 ($height - 24) 'Bottom,Left'
    $p.List = Add-Control CheckedListBox '' 120 $y 420 $height 'Bottom,Left'
    $p.List.CheckOnClick = $true; $p.List.IntegralHeight = $false; $p.List.HorizontalScrollbar = $true; $p.List.Tag = $kind
    $p.Hint = Add-Control Label '' 548 $y 496 ($height - 29) 'Bottom,Left,Right'
    $p.All = Add-Control Button '' 548 ($y + $height - 28) 496 30 'Bottom,Left,Right'
    $p.All.UseMnemonic = $false; $p.All.Tag = $kind
    $p
}
$pickers = [ordered]@{ Audio = New-Picker 'Audio' 385 84; Sub = New-Picker 'Sub' 477 70 }
$subAll = $pickers.Sub.All
$subAll.SetBounds(704, $subAll.Top, 340, 30)
$subToggle = Add-Control Button '' 548 $subAll.Top 148 30 'Bottom,Left'

[void](Add-Control Label 'เก็บไฟล์ใหม่ที่' 16 559 100 24 'Bottom,Left')
$outBox = Add-Control TextBox '' 120 556 780 28 'Bottom,Left,Right'
$outBox.ReadOnly = $true; $outBox.Text = 'ข้างไฟล์ต้นฉบับ'
$outButton = Add-Control Button 'เปลี่ยน...' 908 554 136 32 'Bottom,Right'

$keep = Add-Control Label 'ไฟล์เดิมไม่ถูกลบหรือแก้ไข ไฟล์ใหม่ชื่อลงท้าย .h265.mkv เก็บเฉพาะเสียงและซับที่ติ๊กไว้ ดูไฟล์ใหม่ให้พอใจก่อน แล้วค่อยลบไฟล์เดิมเอง' 16 592 1028 22 'Bottom,Left,Right'
$table = Add-Control ListView '' 16 616 1028 164 'Bottom,Left,Right'
$table.View = 'Details'; $table.FullRowSelect = $true; $table.HeaderStyle = 'Nonclickable'
foreach ($col in @('เทียบผล', 240), @('ต้นฉบับ', 150), @('ไฟล์ใหม่', 190), @('ต่างกัน', 435)) { [void]$table.Columns.Add($col[0], $col[1]) }
$bar = Add-Control ProgressBar '' 16 790 1028 16 'Bottom,Left,Right'
$bar.Maximum = 1000
$status = Add-Control Label 'พร้อมใช้งาน' 16 812 1028 22 'Bottom,Left,Right'
$status.AutoEllipsis = $true

$sampleButton = Add-Control Button 'ลองตัวอย่าง 60 วินาที' 16 844 190 40 'Bottom,Left'
$openButton = Add-Control Button 'เปิดดูผลลัพธ์' 214 844 140 40 'Bottom,Left'
$openButton.Enabled = $false
$imageButton = Add-Control Button 'ดูภาพเทียบ' 362 844 140 40 'Bottom,Left'
$stopButton = Add-Control Button 'หยุด' 778 844 110 40 'Bottom,Right'
$stopButton.Enabled = $false
$startButton = Add-Control Button 'เริ่มแปลง' 896 844 148 40 'Bottom,Right'
$startButton.Font = New-Object Drawing.Font 'Segoe UI', 10, ([Drawing.FontStyle]::Bold)

$tips = New-Object Windows.Forms.ToolTip
$tips.AutoPopDelay = 20000
$tips.SetToolTip($sampleButton, 'แปลงแค่ 1 นาทีจากกลางเรื่องของไฟล์ที่เลือกให้ลองดู แล้ววัดคะแนนภาพจากหลายจุดทั่วเรื่อง ก่อนแปลงทั้งเรื่อง (F5) เลือกหลายไฟล์ได้')
$tips.SetToolTip($addButton, 'เพิ่มไฟล์วิดีโอ (Ctrl+O)')
$tips.SetToolTip($ownBox, 'ติ๊กแล้วค่าด้านบนใช้กับไฟล์ที่เลือกเท่านั้น เอาติ๊กออกเพื่อกลับไปใช้ค่ารวม เลือกหลายไฟล์พร้อมกันได้ด้วย Ctrl หรือ Shift')
foreach ($p in $pickers.Values) { $noun = $kinds[$p.Kind].Noun; $tips.SetToolTip($p.All, "ไฟล์ที่มี${noun}ชุดเดียวกันจะเลือกแทร็กตรงกัน ไฟล์ที่${noun}ต่างออกไปจับคู่ตามภาษา ไฟล์ที่ไม่มีภาษานั้นคง${noun}เดิมไว้ ดูผลได้ในช่องเก็บ$noun") }
$tips.SetToolTip($subToggle, 'มีผลกับไฟล์ที่แสดงอยู่เท่านั้น ถ้าอยากใช้กับทุกไฟล์ กดปุ่มข้างๆ ต่อ')
$tips.SetToolTip($imageButton, 'ภาพจากช่วงที่คะแนนแย่สุดที่วัดเจอ ซ้ายคือต้นฉบับ ขวาคือไฟล์ใหม่ ขยายดูใกล้ๆ และสลับไฟล์ได้ (F6)')
$tips.SetToolTip($openButton, 'เปิดโฟลเดอร์ที่เก็บผลของไฟล์ที่เลือก')
$tips.SetToolTip($startButton, 'แปลงทุกไฟล์ในรายการ ทีละไฟล์ (Ctrl+Enter)')
$tips.SetToolTip($stopButton, 'หยุดและลบไฟล์ใหม่ที่ยังทำไม่เสร็จ ไฟล์เดิมไม่ถูกแตะ (Esc)')
$tips.SetToolTip($removeButton, 'เอาไฟล์ที่เลือกออกจากรายการ (ไม่ได้ลบไฟล์จริง) (Delete) เลือกทั้งหมดด้วย Ctrl+A')

# ---------- ความละเอียด แทร็กเสียง และซับ ----------
# แถวที่เลือกอยู่ ไม่งั้นแถวที่กำลังแปลงหรือเพิ่งแปลง ไม่งั้นไฟล์แรกที่ใช้ได้
function Get-ShownRow {
    if ($list.SelectedItems.Count) { $list.SelectedItems[0] }
    elseif ($job.Row -and $job.Row.ListView) { $job.Row }
    else { $list.Items | Where-Object { $_.Tag.Info } | Sort-Object { [bool]$_.Tag.Own }, Index | Select-Object -First 1 }
}

# ---------- ขนาดหรือคุณภาพ: ค่ารวม และค่าแยกของบางไฟล์ ----------
function Get-Plan($f) { if ($f -and $f.Own) { $f.Own } else { $common } }
# แถวที่ช่องตั้งค่ากำลังพูดถึง
function Get-PlanRows { if ($list.SelectedItems.Count) { @($list.SelectedItems) } else { @(Get-ShownRow | Where-Object { $_ }) } }
function Get-PlanText($f) {
    $plan = Get-Plan $f
    $text = if ($plan.BySize) { '{0:n1} GB' -f $plan.GB } else { ($qualities[$plan.Quality].Name -split ' \(')[0] }
    if ($f.Own) { "$text (แยก)" } else { $text }
}
# แสดงค่าของไฟล์ที่เลือกในช่องตั้งค่า โดยไม่ให้นับเป็นการเปลี่ยนของผู้ใช้
function Show-Plan {
    $ui.Loading = $true
    $plan = Get-Plan $ui.File
    $bySize.Checked = $plan.BySize; $byQuality.Checked = -not $plan.BySize
    $sizeBox.Value = $plan.GB; $qualityBox.SelectedIndex = $plan.Quality
    $ownBox.Checked = [bool]($ui.File -and $ui.File.Own)
    $rows = @(Get-PlanRows)
    $ownBox.Text = if ($rows.Count -gt 1) { "ตั้งค่านี้แยกเฉพาะ $($rows.Count) ไฟล์ที่เลือก (ไฟล์อื่นใช้ค่ารวม)" }
    elseif ($ui.File) { "ตั้งค่านี้แยกเฉพาะไฟล์ที่ $($rows[0].Index + 1): $($ui.File.Name)" }
    else { 'ตั้งค่านี้แยกเฉพาะไฟล์ที่เลือก (เพิ่มไฟล์ก่อน)' }
    $ui.Loading = $false
    Update-Enabled
}
# ค่าเปลี่ยน: เก็บเป็นค่าแยกถ้าติ๊กไว้ ไม่งั้นเป็นค่ารวม $scope = เพิ่งติ๊กหรือเอาติ๊กออก
function Save-Plan($scope) {
    if ($ui.Loading) { return }
    $plan = @{ BySize = $bySize.Checked; GB = [double]$sizeBox.Value; Quality = $qualityBox.SelectedIndex }
    if ($scope -or $ownBox.Checked) {
        $rows = @(Get-PlanRows)
        foreach ($row in $rows) { $row.Tag.Own = if ($ownBox.Checked) { $plan.Clone() } }
    }
    else {
        foreach ($key in $plan.Keys) { $common[$key] = $plan[$key] }
        $rows = @($list.Items | Where-Object { -not $_.Tag.Own })
    }
    foreach ($row in $rows) { $row.Tag.Result = $null }
    Update-Plans
    Show-Plan
    Update-Options
}
# ช่องแปลงเป็นของทุกไฟล์
function Update-Plans {
    foreach ($row in $list.Items) {
        $row.SubItems[$cell.Plan].Text = if ($row.Tag.Info) { Get-PlanText $row.Tag } else { '-' }
        Update-RowColor $row
    }
}
function Update-TrackCells($row) {
    foreach ($kind in $pickers.Keys) { $row.SubItems[$cell[$kind]].Text = if ($row.Tag.Info) { Get-KeptText $row.Tag $kind } else { '-' } }
    Update-RowColor $row
}
function Update-Enabled {
    $free = -not $stopButton.Enabled
    foreach ($c in $addButton, $removeButton, $bySize, $byQuality, $outButton, $resBox, $pickers.Audio.List, $pickers.Sub.List) { $c.Enabled = $free }
    # เริ่มก่อนอ่านครบ ไฟล์ที่ยังอ่านไม่เสร็จจะถูกข้าม
    foreach ($c in $sampleButton, $startButton) { $c.Enabled = $free -and -not $reading.Jobs.Count }
    $sizeBox.Enabled = $free -and $bySize.Checked
    $qualityBox.Enabled = $free -and $byQuality.Checked
    $ownBox.Enabled = $free -and $ui.File
    foreach ($p in $pickers.Values) { $p.All.Enabled = $free -and $p.Others }
    $subToggle.Enabled = $free -and $ui.File -and $ui.File.Info.SubtitleTracks
}

function Get-ChosenLines { $resolutions[$resBox.SelectedIndex].Lines }
function Format-Size($bytes) { if ($bytes -ge 1e8) { '{0:n2} GB' -f ($bytes / 1e9) } else { '{0:n0} MB' -f ($bytes / 1e6) } }
function Get-TrackText($f, $t) {
    $name = Get-LanguageName $t.Language
    $known = @($t.Language, $name) + $languages["$($t.Language)"]
    $text = "$name  $($t.Codec) $($t.Channels)".TrimEnd()
    if ($t.Channels -and $f.Rates[$t.Index]) { $text += '  ราว ' + (Format-Size ($f.Rates[$t.Index] * $f.Info.Seconds / 8)) }
    if ($t.Default) { $text += '  (แทร็กหลัก)' }
    if ($t.Forced) { $text += '  (เฉพาะบางฉาก)' }
    # ชื่อแทร็กอยู่ท้ายสุด ชื่อยาวจะได้ไม่ดันขนาดหลุดขอบ
    if ($t.Title -and $known -notcontains $t.Title.Trim()) { $text += "  - $($t.Title)" }
    $text
}
# สิ่งที่ปุ่มใช้กับทุกไฟล์จะเปลี่ยน: ไฟล์ที่เลือกไว้ถ้าเลือกหลายไฟล์ ไม่งั้นทุกไฟล์ ข้ามไฟล์ที่ไม่มีแทร็กชนิดนี้
function Get-TrackChanges($kind) {
    if (-not $ui.File -or -not (Get-Tracks $ui.File.Info $kind)) { return }
    $rows = if ($list.SelectedItems.Count -gt 1) { $list.SelectedItems } else { $list.Items }
    foreach ($row in $rows) {
        $f = $row.Tag
        if (-not $f.Info -or $f -eq $ui.File -or -not (Get-Tracks $f.Info $kind)) { continue }
        $choice = Get-TrackChoice $ui.File $f $kind
        $other = ($choice.Keep -join ',') -ne ($f.Keep[$kind] -join ',')
        # ข้อความเตือนเก่าที่ไม่ตรงกับที่เลือกตอนนี้ก็ต้องกดให้ปรับได้
        [pscustomobject]@{ File = $f; Choice = $choice; Other = $other; Differs = $other -or $choice.Missing -ne $f.Missing[$kind] }
    }
}
# บอกว่ากำลังตั้งแทร็กของไฟล์ไหน และปุ่มใช้กับทุกไฟล์จะทำอะไร
function Update-AllButtons {
    $f = $ui.File
    foreach ($p in $pickers.Values) {
        $kind = $p.Kind; $noun = $kinds[$kind].Noun
        $changes = @(Get-TrackChanges $kind)
        $p.Others = @($changes | Where-Object { $_.Differs }).Count
        $p.Lacking = @($changes | Where-Object { $_.Choice.Missing }).Count
        $p.Label.Text = "แทร็ก$noun" + $(if ($f) { "`nของไฟล์ที่ $((Get-ShownRow).Index + 1)" })
        $p.All.Visible = $changes.Count -gt 0
        $where = if ($list.SelectedItems.Count -gt 1) { "$($changes.Count + 1) ไฟล์ที่เลือก" } else { 'ทุกไฟล์' }
        $p.All.Text = if (-not $p.Others) { "$where เลือก${noun}แบบเดียวกันแล้ว" }
        elseif (-not $f.Keep[$kind]) { "เอา${noun}ออกหมดใน $where" }
        elseif ($f.Keep[$kind].Count -eq @(Get-Tracks $f.Info $kind).Count) { "เก็บ${noun}ครบทุกแทร็กใน $where" }
        else { "เก็บเฉพาะ $(Get-KeptNames $f $kind) ใน $where" }
    }
    $subToggle.Text = if ($f -and $f.Info.SubtitleTracks -and -not $f.Keep.Sub) { 'เก็บซับทั้งหมด' } else { 'เอาซับออกหมด' }
}
function Set-AllTracks($kind) {
    $changes = @(Get-TrackChanges $kind)
    foreach ($c in $changes) {
        $c.File.Keep[$kind] = $c.Choice.Keep; $c.File.Missing[$kind] = $c.Choice.Missing
        if ($c.Other) { $c.File.Result = $null }
    }
    $missing = @($changes | Where-Object { $_.Choice.Missing }).Count
    $noun = $kinds[$kind].Noun
    $status.Text = "ตั้ง${noun}แล้ว $($changes.Count + 1) ไฟล์"
    if ($missing) { $status.Text += "  มี $missing ไฟล์ที่${noun}ไม่ตรงทั้งหมด ดูสีแดงในช่องเก็บ$noun" }
    foreach ($row in $list.Items) { Update-TrackCells $row }
    Update-View
}
# ผู้ใช้เลือกแทร็กของไฟล์ที่แสดงอยู่
function Set-Tracks($kind, $numbers) {
    $ui.File.Keep[$kind] = @($numbers | Where-Object { $_ }); $ui.File.Missing[$kind] = $null; $ui.File.Result = $null
    Update-TrackCells (Get-ShownRow)
    Update-AllButtons
    Update-Enabled
    Update-Options
}
# เติมรายการแทร็กของไฟล์ที่แสดง โดยไม่ให้นับเป็นการเลือกของผู้ใช้
function Update-TrackLists {
    $ui.Loading = $true
    foreach ($p in $pickers.Values) {
        $p.List.Items.Clear()
        if ($ui.File) {
            foreach ($t in Get-Tracks $ui.File.Info $p.Kind) { [void]$p.List.Items.Add((Get-TrackText $ui.File $t), ($ui.File.Keep[$p.Kind] -contains $t.Number)) }
        }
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
    elseif ((Get-PictureRate $i $f.Rates $f.Keep $sizeBox.Value) / ($i.Width * $i.Height * $i.Fps) -lt 0.010) { "แนะนำ: $($smaller.Name) ขนาดที่ตั้งไว้น้อยไปสำหรับภาพใหญ่" }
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
function Get-SubHint($f) {
    $tracks = $f.Info.SubtitleTracks
    if (-not $tracks) { return "ไฟล์นี้ไม่มีซับที่แยกเอาออกได้`nถ้าเห็นซับตอนดู คือซับที่ฝังในภาพหรือเป็นไฟล์แยก" }
    $bytes = ($tracks | ForEach-Object { $f.Rates[$_.Index] } | Measure-Object -Sum).Sum * $f.Info.Seconds / 8
    $size = if ($bytes -lt 1e6) { 'ไม่ถึง 1 MB' } else { 'ราว ' + (Format-Size $bytes) }
    "แนะนำ: เก็บภาษาที่คุณอ่าน ปิดซับตอนดูได้โดยไม่ต้องเอาออก`nซับทั้งหมดรวมกัน$size" + $(if ($bytes -lt $f.Bytes * 0.01) { ' เอาออกแล้วไฟล์แทบไม่เล็กลง' })
}
function Get-TrackHint($p) {
    $noun = $kinds[$p.Kind].Noun
    if ($p.Others) { "อีก $($p.Others) ไฟล์ยังเก็บ${noun}ต่างจากไฟล์นี้ (ดูช่องเก็บ${noun}ด้านบน)`nกดปุ่มด้านล่างถ้าอยากให้เหมือนกัน$(if ($p.Lacking) { " มี $($p.Lacking) ไฟล์ที่ไม่มีภาษานี้ครบ" })" }
    elseif (-not $ui.File) { '' }
    elseif ($p.Kind -eq 'Audio') { Get-AudioHint $ui.File } else { Get-SubHint $ui.File }
}

# ---------- คำอธิบายตามค่าที่เลือก ----------
function Get-SizeOutlook($f, [double]$gb) {
    if ($gb -ge $f.Bytes / 1e9) { return 'ไม่เล็กลงกว่าเดิม ลองลดเลขลง' }
    $target = Get-TargetSize $f.Info (Get-ChosenLines)
    $pixels = $target.Width * $target.Height
    # เกณฑ์คร่าวๆ: บิตต่อพิกเซลของภาพปลายทาง ปรับให้ภาพเล็กต้องใช้มากกว่า; 4K ที่ราว 11 Mbps วัด VMAF ได้ 95
    $score = (Get-PictureRate $f.Info $f.Rates $f.Keep $gb) / ($pixels * $f.Info.Fps) * [math]::Pow($pixels / 8294400, 0.25)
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
    foreach ($p in $pickers.Values) { $p.Hint.Text = Get-TrackHint $p }
    $noteLabel.Text = @(Get-ModeNote $f) -join "`n"
    Update-Table
}
# ไฟล์ที่แสดงเปลี่ยน
function Update-View {
    $row = Get-ShownRow
    $ui.File = if ($row -and $row.Tag.Info) { $row.Tag }
    Update-TrackLists
    Update-AllButtons
    Show-Plan
    Update-Options
}
# ผลเดิมมาจากค่าเก่า ถ้าปล่อยไว้ตารางจะเทียบผิดคู่
function Reset-Results {
    foreach ($row in $list.Items) { $row.Tag.Result = $null }
    Update-Options
}

# ---------- ตารางเทียบผล ----------
function Get-ScoreText($score) {
    if ($score -ge 95) { 'แทบดูไม่ออก' } elseif ($score -ge 90) { 'ต่างเล็กน้อย' } elseif ($score -ge 80) { 'เริ่มเห็นความต่าง' } else { 'เสียชัดเจน ควรเพิ่มขนาด' }
}
# ไฟล์ที่ลองตัวอย่างแล้วและมีภาพเทียบ
function Get-Compared { $list.Items | Where-Object { $_.Tag.Result -and $_.Tag.Result.image } | ForEach-Object { $_.Tag } }
function Update-Table {
    $table.Items.Clear()
    $f = $ui.File
    $ready = @(Get-Compared).Count
    $imageButton.Enabled = $ready -gt 0
    $imageButton.Text = if ($ready -gt 1) { "ดูภาพเทียบ ($ready)" } else { 'ดูภาพเทียบ' }
    $openButton.Enabled = [bool]($f -and $f.Out)
    if (-not $f) { return }
    $r = $f.Result
    $mbps = { param($bytes) '{0:n1} Mbps' -f ($bytes * 8 / $f.Info.Seconds / 1e6) }
    $about = if ($r.sample) { 'ราว ' }
    $i = $f.Info
    $size = if ($r) { $r } else { Get-TargetSize $i (Get-ChosenLines) }
    $left = if ($r) { @{ Audio = $r.audio; Sub = $r.subs } } else { @{ Audio = $f.Keep.Audio.Count; Sub = $f.Keep.Sub.Count } }
    $pixelsLeft = $size.width * $size.height / ($i.Width * $i.Height)
    $cut = @(foreach ($kind in $pickers.Keys) { $n = @(Get-Tracks $i $kind).Count - $left[$kind]; if ($n) { "$n $($kinds[$kind].Noun)" } }) -join ' '
    $options = @('ความละเอียด', "$($i.Width)x$($i.Height)", "$($size.width)x$($size.height)", $(if ($pixelsLeft -lt 1) { 'พิกเซลเหลือ {0:p0}' -f $pixelsLeft } else { 'เท่าเดิม' })),
        @('แทร็กเสียงและซับ', "$($i.AudioTracks.Count) เสียง $($i.SubtitleTracks.Count) ซับ", "$($left.Audio) เสียง $($left.Sub) ซับ", $(if ($cut) { "เอาออก $cut" } else { 'ครบ' }))
    $lines = if ($r) {
        $change = 1 - $r.new / $r.old
        $diff = if ($change -ge 0) { 'เล็กลง {0:p0}' -f $change } else { 'ใหญ่ขึ้น {0:p0}' -f -$change }
        $look = if ($f.Info.Hdr) { 'วัดกับหนัง HDR ไม่ได้' } elseif ($null -eq $r.score) { 'วัดเฉพาะตอนลองตัวอย่าง' } else { Get-ScoreText $r.score }
        , @('ขนาดทั้งเรื่อง', ('{0:n2} GB' -f ($r.old / 1e9)), ('{0}{1:n2} GB' -f $about, ($r.new / 1e9)), $diff)
        , @('ข้อมูลต่อวินาที (บิตเรตรวม)', (& $mbps $r.old), "$about$(& $mbps $r.new)", $diff)
        , @('คะแนนภาพเทียบต้นฉบับ (VMAF)', '100 (เต็ม)', $(if ($null -ne $r.score) { "เฉลี่ย $($r.score) จาก $($r.spots) จุด" } else { '-' }), $look)
        if ($null -ne $r.worst) { , @('ช่วงที่แย่สุดที่วัดเจอ', "เวลา $(Format-Time $r.worstAt)", "$($r.worst)", (Get-ScoreText $r.worst)) }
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
    foreach ($row in $list.Items) { $row.SubItems[$cell.Number].Text = "$($row.Index + 1)" }
    $countLabel.Text = "รวม $($list.Items.Count) ไฟล์"
}
# ใส่ชื่อไฟล์ลงรายการทันที ข้อมูลในไฟล์อ่านอยู่เบื้องหลัง หน้าต่างจึงไม่ค้าง
function Add-Files($paths) {
    $files = foreach ($p in $paths) {
        $item = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
        if ($item.PSIsContainer) { Get-FolderVideos $item.FullName } elseif ($item -and $videoTypes -contains $item.Extension) { $item }
    }
    $known = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $list.Items) { [void]$known.Add($row.Tag.Path) }
    $list.BeginUpdate()
    foreach ($file in $files) {
        if (-not $known.Add($file.FullName)) { continue }
        $row = New-Object Windows.Forms.ListViewItem (, [string[]]($file.Name, ('{0:n1} GB' -f ($file.Length / 1e9)), '', '', '', '', '', '', ''))
        $row.ToolTipText = $file.FullName
        # Info = $null จนกว่าจะอ่านเสร็จ และตลอดไปถ้าอ่านไม่ได้ Own = ขนาดหรือคุณภาพที่ตั้งแยกไว้
        $row.Tag = @{ State = 'Idle'; Image = $null; Out = $null; Own = $null; Path = $file.FullName; Name = $file.Name; Bytes = $file.Length
            Info = $null; Note = ''; Result = $null; Rates = $null; Keep = @{ Audio = @(); Sub = @() }; Missing = @{}; Layout = @{} }
        [void]$list.Items.Add($row)
        Set-Row $row 'Wait' 'กำลังอ่าน'
        Start-Read $row $readVideo @((Join-Path $PSScriptRoot 'h265-common.ps1'), $file.FullName)
    }
    $list.EndUpdate()
    Update-Numbers
    Update-Reading
}

$readVideo = {
    param($common, $path)
    if (-not (Get-Command Read-Video -ErrorAction Ignore)) { . $common }  # ที่เดิมถูกใช้ซ้ำ โหลดครั้งแรกครั้งเดียวพอ
    $info = Read-Video $path
    @{ Info = $info; Rates = $(if ($info) { Measure-Tracks $path $info }) }
}
function Complete-Read($row, $got) {
    $f = $row.Tag
    $info = $f.Info = $got.Info
    if ($info) {
        $f.Rates = $got.Rates
        foreach ($kind in $pickers.Keys) { $f.Layout[$kind] = Get-Layout $info $kind; $f.Keep[$kind] = @(Get-Tracks $info $kind | ForEach-Object { $_.Number }) }
    }
    $f.Note = if (-not $info) { 'อ่านไฟล์ไม่ได้' } elseif ($info.Warning) { $info.Warning } else { 'รอ' }
    $row.SubItems[$cell.Length].Text = if ($info) { Format-Time $info.Seconds } else { '-' }
    $row.SubItems[$cell.Codec].Text = if ($info) { $info.Codec } else { '-' }
    $row.SubItems[$cell.Plan].Text = if ($info) { Get-PlanText $f } else { '-' }
    Update-TrackCells $row
    Set-Row $row $(if ($info) { 'Idle' } else { 'Fail' }) $f.Note
}
# รับไฟล์ที่อ่านเสร็จแล้ว และบอกว่าเหลืออีกเท่าไหร่
function Update-Reading {
    $ready = @(Receive-Reads)
    foreach ($read in $ready) { Complete-Read $read.Row $read.Got }
    $readTimer.Enabled = $reading.Jobs.Count -gt 0
    $status.Text = Get-ReadingText
    if (-not $readTimer.Enabled) { $bar.Value = 0 }
    # ไฟล์ที่แสดงยังเป็นไฟล์เดิม ไม่เติมช่องตั้งค่าใหม่ เลขที่กำลังพิมพ์ค้างอยู่จะได้ไม่หาย
    if (-not $ui.File -or (Get-ShownRow).Tag -ne $ui.File) { Update-View }
    else {
        if (-not $reading.Jobs.Count) { Update-AllButtons; Update-Options }  # คิดจากทุกไฟล์ ทำครั้งเดียวตอนครบก็พอ
        Update-Enabled
    }
}
$readTimer = New-Object Windows.Forms.Timer
$readTimer.Interval = 60
$readTimer.Add_Tick({ Update-Reading })

# ---------- ทำงาน ----------
function Set-Busy($busy) {
    $stopButton.Enabled = $busy
    Update-Enabled
    # กันเครื่องหลับระหว่างแปลง
    [void][Native.Win]::SetThreadExecutionState($(if ($busy) { [uint32]'0x80000001' } else { [uint32]'0x80000000' }))
}
# สถานะของแถว พร้อมสีที่บอกได้จากไกลๆ
function Set-Row($row, $state, $text) {
    if ($row.Tag.State -eq $state -and $row.SubItems[$cell.Status].Text -eq $text) { return }  # ลงค่าเดิมซ้ำทำให้แถวกะพริบ
    $row.Tag.State = $state; $row.SubItems[$cell.Status].Text = $text
    Update-RowColor $row
}
function Update-RowColor($row) {
    $row.UseItemStyleForSubItems = $false
    $row.SubItems[$cell.Status].ForeColor = Get-StateColor $row.Tag.State
    foreach ($n in 0, 1, $cell.Length, $cell.Codec, $cell.Number) { $row.SubItems[$n].ForeColor = $list.ForeColor }
    $row.SubItems[$cell.Plan].ForeColor = if ($row.Tag.Own) { Get-StateColor 'Run' } else { $list.ForeColor }
    foreach ($kind in $pickers.Keys) {
        $row.SubItems[$cell[$kind]].ForeColor = if ($row.Tag.Missing[$kind]) { Get-StateColor 'Fail' }
        elseif ($row.Tag.Info -and $row.Tag.Keep[$kind].Count -lt @(Get-Tracks $row.Tag.Info $kind).Count) { Get-StateColor 'Run' } else { $list.ForeColor }
    }
}
function Update-Queue {
    $n = 0
    foreach ($row in $job.Queue) { $n++; Set-Row $row 'Wait' "รอคิวที่ $n" }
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
    foreach ($row in $rows) { $job.Queue.Enqueue($row) }
    $job.Rows = $rows; $job.Total = [Diagnostics.Stopwatch]::StartNew()
    Set-Busy $true
    Start-Next
}
# ผลรวมของทั้งรอบ
function Get-Summary {
    $done = @($job.Rows | Where-Object { $_.Tag.State -eq 'Done' })
    $failed = @($job.Rows | Where-Object { $_.Tag.State -eq 'Fail' }).Count
    $text = $(if ($job.Stop) { 'หยุดแล้ว' } else { 'เสร็จแล้ว' }) + " $($done.Count) จาก $($job.Rows.Count) ไฟล์"
    $made = @($done | Where-Object { $_.Tag.Result -and -not $_.Tag.Result.sample } | ForEach-Object { $_.Tag.Result })
    if ($made) {
        $old = ($made | Measure-Object old -Sum).Sum / 1e9; $new = ($made | Measure-Object new -Sum).Sum / 1e9
        $text += '  รวม {0:n1} GB เหลือ {1:n1} GB' -f $old, $new
        if ($new -lt $old) { $text += ' ประหยัดได้ {0:n1} GB' -f ($old - $new) }
    }
    if ($failed) { $text += "  ไม่สำเร็จ $failed ไฟล์ (แถวสีแดง ชี้เมาส์เพื่อดูสาเหตุ)" }
    $text + "  ใช้เวลา $(Format-Time $job.Total.Elapsed.TotalSeconds)"
}
function Get-Place { "ไฟล์ $([array]::IndexOf($job.Rows, $job.Row) + 1) จาก $($job.Rows.Count)" }
function Start-Next {
    if ($job.Queue.Count -eq 0) {
        Set-Busy $false; $timer.Stop()
        $status.Text = Get-Summary; $form.Text = 'H.265 Converter'
        return
    }
    $row = $job.Row = $job.Queue.Dequeue()
    $job.Dir = (New-Item -ItemType Directory (Join-Path $env:TEMP ('h265-' + [guid]::NewGuid().ToString('N')))).FullName
    $line = "-NoProfile -ExecutionPolicy Bypass -File `"$engine`" `"$($row.Tag.Path)`" -Force -StatusDir `"$($job.Dir)`""
    $plan = Get-Plan $row.Tag
    if ($plan.BySize) { $line += ' -SizeGB ' + $plan.GB.ToString([Globalization.CultureInfo]::InvariantCulture) }
    else { $line += ' -Quality ' + $qualities[$plan.Quality].Value }
    if (Get-ChosenLines) { $line += " -Lines $(Get-ChosenLines)" }
    $keep = $row.Tag.Keep
    if ($keep.Audio.Count -lt $row.Tag.Info.AudioTracks.Count) { $line += ' -Audio ' + ($keep.Audio -join ',') }
    if ($keep.Sub.Count -lt $row.Tag.Info.SubtitleTracks.Count) { $line += ' -Subs ' + $(if ($keep.Sub) { $keep.Sub -join ',' } else { 'none' }) }
    if ($job.Sample) { $line += ' -Sample' }
    if ($outBox.Tag) { $line += " -OutDir `"$($outBox.Tag.TrimEnd('\'))\.`"" }
    $job.Clock = [Diagnostics.Stopwatch]::StartNew()
    $job.Process = Start-Process powershell -ArgumentList $line -WindowStyle Hidden -PassThru -RedirectStandardOutput "$($job.Dir)\log.txt" -RedirectStandardError "$($job.Dir)\error.txt"
    [void]$job.Process.Handle  # ไม่งั้นอ่าน ExitCode ไม่ได้
    Set-Row $row 'Run' 'กำลังเตรียม'; $row.EnsureVisible(); Update-Queue; $bar.Value = 0
    $status.Text = "$(Get-Place)  กำลังเตรียม  $($row.Text)"
    Update-View
    $timer.Start()
}
# $null เมื่อยังไม่มีไฟล์ หรืออีกฝั่งกำลังเขียนอยู่
function Read-Status($name) {
    try { Get-Content -LiteralPath (Join-Path $job.Dir $name) -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
}
function Stop-Conversion {
    $job.Stop = $true
    foreach ($row in $job.Queue) { Set-Row $row 'Idle' $row.Tag.Note }
    $job.Queue.Clear()
    if ($job.Process -and -not $job.Process.HasExited) { & taskkill /T /F /PID $job.Process.Id *> $null; $job.Process.WaitForExit() }
}
function Update-Progress {
    $check = Read-Status 'check.json'
    if ($check) {
        $bar.Value = [int](1000 * ($check.spot - 1) / $check.count)
        Set-Row $job.Row 'Run' "วัดคะแนนภาพ $($check.spot)/$($check.count)"
        $status.Text = "$(Get-Place)  วัดคะแนนภาพ จุดที่ $($check.spot) จาก $($check.count)  $($job.Row.Text)"
        return
    }
    $info = Read-Status 'job.json'
    if (-not $info) { return }
    $tail = @(Get-Content -LiteralPath "$($job.Dir)\progress.txt" -Tail 30 -ErrorAction SilentlyContinue)
    # นับเฟรมภาพ เพราะเวลาที่ ffmpeg บอกอาจเป็นของซับซึ่งวิ่งนำภาพไปไกล
    $frame = $tail | Where-Object { $_ -match '^frame=' } | Select-Object -Last 1
    if (-not $frame) { return }
    $part = [math]::Min(1.0, [double]$frame.Split('=')[1] / $info.frames)
    $bar.Value = [int]($part * 1000)
    $left = if ($part -gt 0.005) { 'เหลืออีกราว ' + (Format-Time ($job.Clock.Elapsed.TotalSeconds * (1 - $part) / $part)) } else { 'กำลังคำนวณเวลา' }
    if ($part -ge 1) { $left = 'กำลังตรวจผล' }
    elseif ($part -gt 0.005 -and -not $job.Sample -and $job.Queue.Count) {
        # ไฟล์ที่รออยู่คิดจากความเร็วของไฟล์นี้
        $speed = $job.Row.Tag.Info.Seconds * $part / $job.Clock.Elapsed.TotalSeconds
        $rest = $job.Row.Tag.Info.Seconds * (1 - $part)
        foreach ($row in $job.Queue) { $rest += $row.Tag.Info.Seconds }
        $left += "  ทั้งหมดราว $(Format-Time ($rest / $speed))"
    }
    Set-Row $job.Row 'Run' ('กำลังแปลง {0:p0}' -f $part)
    $form.Text = '{0:p0} ({1}) H.265 Converter' -f $part, (Get-Place)
    $status.Text = '{0}  {1:p0}  {2}  {3}' -f (Get-Place), $part, $left, $job.Row.Text
}
function Remove-Leftover($path) {
    # ffmpeg ใช้เวลาครู่หนึ่งกว่าจะปล่อยไฟล์
    for ($n = 0; $n -lt 50 -and (Test-Path -LiteralPath $path); $n++) {
        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $path) { Start-Sleep -Milliseconds 200 }
    }
    -not (Test-Path -LiteralPath $path)
}
function Complete-Row {
    $row = $job.Row
    $result = Read-Status 'result.json'
    if ($job.Stop) {
        $started = Read-Status 'job.json'
        $state = 'Idle'; $text = 'หยุดแล้ว'; $bar.Value = 0
        if ($started -and -not (Remove-Leftover $started.partial)) { $text = 'หยุดแล้ว แต่ลบไฟล์ค้างไม่ได้'; $row.ToolTipText = $started.partial }
    }
    elseif ($job.Process.ExitCode -eq 0) {
        $state = 'Done'; $text = $result.message; $bar.Value = 1000
        $row.ToolTipText = "$($row.Tag.Path)`n$text"
        if ($result.sample) { $text = 'ตัวอย่าง {0:n1} GB{1}' -f ($result.new / 1e9), $(if ($null -ne $result.score) { " คะแนน $($result.score)" }) }
        elseif (-not $result.skipped) { $text = if ($result.new -lt $result.old) { 'เหลือ {0:n2} GB ({1:p0} ของเดิม)' -f ($result.new / 1e9), ($result.new / $result.old) } else { 'ไม่เล็กลง ใช้ต้นฉบับดีกว่า' } }
        if ($result.out) { $row.Tag.Out = $result.out }
        if (-not $result.skipped) {
            $row.Tag.Result = $result
            $row.Tag.Image = if ($result.image) { [IO.File]::ReadAllBytes("$($job.Dir)\compare.png") }
        }
    }
    else {
        $why = @(Get-Content -LiteralPath "$($job.Dir)\error.txt" -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Trim() })
        $state = 'Fail'; $text = 'ไม่สำเร็จ: ' + $(if ($result) { $result.message } elseif ($why) { $why[0] } else { 'ไม่ทราบสาเหตุ' })
        $row.ToolTipText = (@($row.Tag.Path, $text) + ($why | Select-Object -Last 8)) -join "`n"
    }
    Set-Row $row $state $text
    Update-Table
    [void](Remove-Leftover $job.Dir)
}

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({
    if ($job.Process.HasExited) { $timer.Stop(); $job.Process.WaitForExit(); Complete-Row; Start-Next } else { Update-Progress }
})
# คีย์ลัด
$form.KeyPreview = $true
$form.Add_KeyDown({
    $typing = $form.ActiveControl -in $sizeBox, $outBox
    $action = switch ("$($_.KeyData)") {
        'O, Control' { $addButton }
        'F5' { $sampleButton }
        'F6' { $imageButton }
        'Return, Control' { $startButton }
        'Escape' { $stopButton }
        'Delete' { if (-not $typing -and $list.SelectedItems.Count) { $removeButton } }
        'A, Control' { if (-not $typing) { $list } }
    }
    # ปุ่มที่ปิดอยู่ปล่อยคีย์ผ่านไป เช่น Esc ยังปิดรายการที่กางอยู่ได้
    if (-not $action -or -not $action.Enabled) { return }
    $_.Handled = $true; $_.SuppressKeyPress = $true
    if ($action -eq $list) {
        [void]$list.Focus()
        foreach ($row in $list.Items) { $row.Selected = $true }
    } else { $action.PerformClick() }
})
$form.Add_DragEnter({ if ($addButton.Enabled -and $_.Data.GetDataPresent('FileDrop')) { $_.Effect = 'Copy' } })
$form.Add_DragDrop({ Add-Files $_.Data.GetData('FileDrop') })
$addButton.Add_Click({
    $d = New-Object Windows.Forms.OpenFileDialog
    $d.Multiselect = $true
    $d.Filter = 'วิดีโอ|' + (($videoTypes | ForEach-Object { "*$_" }) -join ';') + '|ทุกไฟล์|*.*'
    if ($d.ShowDialog($form) -eq 'OK') { Add-Files $d.FileNames }
})
$removeButton.Add_Click({ foreach ($row in @($list.SelectedItems)) { $list.Items.Remove($row) }; Update-Numbers; Update-View })
# เลือกหลายแถวพร้อมกันเกิดเหตุการณ์ทีละแถว รอให้ครบแล้ววาดครั้งเดียว
$list.Add_SelectedIndexChanged({
    if ($ui.Waiting) { return }
    $ui.Waiting = $true
    [void]$form.BeginInvoke([Action]{ $ui.Waiting = $false; Update-View })
})
foreach ($p in $pickers.Values) {
    $p.All.Add_Click({ param($button) Set-AllTracks $button.Tag })
    $p.List.Add_ItemCheck({
        param($control, $change)
        if ($ui.Loading) { return }
        # ตอนนี้รายการยังเป็นค่าเก่า ต้องคิดค่าใหม่ของข้อที่กดเอง
        $numbers = @(for ($n = 0; $n -lt $control.Items.Count; $n++) {
                $on = if ($n -eq $change.Index) { $change.NewValue -eq 'Checked' } else { $control.GetItemChecked($n) }
                if ($on) { $n + 1 }
            })
        if (-not $numbers -and $control.Tag -eq 'Audio') { $change.NewValue = $change.CurrentValue; $pickers.Audio.Hint.Text = 'ต้องเหลือเสียงอย่างน้อย 1 แทร็ก จึงเอาออกไม่ได้'; return }
        Set-Tracks $control.Tag $numbers
    })
}
$subToggle.Add_Click({
    Set-Tracks 'Sub' $(if (-not $ui.File.Keep.Sub) { $ui.File.Info.SubtitleTracks | ForEach-Object { $_.Number } })
    Update-TrackLists
})
$resBox.Add_SelectedIndexChanged({ Reset-Results })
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
$imageButton.Add_Click({
    $files = @(Get-Compared)
    $items = foreach ($f in $files) {
        $r = $f.Result
        [pscustomobject]@{ Name = "$($f.Name)  (เฉลี่ย $($r.score))"; Image = $f.Image
            About = "แปลงเป็น $(Get-PlanText $f)  ภาพจากช่วงที่แย่สุดที่วัดเจอ เวลา $(Format-Time $r.worstAt)  คะแนนช่วงนี้ $($r.worst)  เฉลี่ย $($r.score) จาก $($r.spots) จุด" }
    }
    $window = New-CompareForm $items ([math]::Max(0, [array]::IndexOf($files, $ui.File)))
    Set-FormTheme $window | Out-Null
    try { [void]$window.ShowDialog($form) } finally { $window.Dispose() }
})
$openButton.Add_Click({ if (Test-Path -LiteralPath $ui.File.Out) { & explorer.exe "/select,`"$($ui.File.Out)`"" } })
$form.Add_FormClosing({
    if ($stopButton.Enabled) {
        if (Confirm-User 'กำลังแปลงอยู่ ปิดโปรแกรมแล้วไฟล์ที่ทำค้างจะถูกลบ ปิดเลยไหม?') { $timer.Stop(); Stop-Conversion; Complete-Row } else { $_.Cancel = $true }
    }
})
function Update-Theme {
    $colors = Set-FormTheme $form
    $noteLabel.BackColor = $colors.Note
    $keep.ForeColor = $colors.Dim
    foreach ($row in $list.Items) { Update-RowColor $row }
}
# จอที่เตี้ยหรือแคบกว่าหน้าต่าง: ย่อให้พอดีจอแล้วเลื่อนดูได้ ไม่งั้นปุ่มล่างสุดตกขอบจอ
function Set-ScreenFit($area) {
    if ($form.Width -le $area.Width -and $form.Height -le $area.Height) { return }
    $form.AutoScrollMinSize = $form.ClientSize; $form.AutoScroll = $true
    $form.MinimumSize = New-Object Drawing.Size ([math]::Min($form.Width + [Windows.Forms.SystemInformation]::VerticalScrollBarWidth, $area.Width)), ([math]::Min($form.Height, $area.Height))
    $form.StartPosition = 'Manual'
    $form.Bounds = New-Object Drawing.Rectangle $area.X, $area.Y, $form.MinimumSize.Width, $form.MinimumSize.Height
}
$form.ResumeLayout($false)
Update-Theme
Set-ScreenFit ([Windows.Forms.Screen]::FromControl($form).WorkingArea)
$themeWatcher = New-Object ThemeWatcher $form.Handle
$themeWatcher.Add_Changed({ Update-Theme })
Update-Numbers
Update-View
if (-not $ffmpeg -or -not $ffprobe) { Show-Error "ไม่พบ ffmpeg ทั้งใน PATH และ $HOME\Tools"; return }
if (-not $NoShow) { [void]$form.ShowDialog() }
