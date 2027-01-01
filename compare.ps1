# หน้าต่างเทียบภาพต้นฉบับกับไฟล์ใหม่ เฟรมเดียวกันซ้อนกัน ลากเส้นแบ่งดูทีละฝั่ง
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Windows.Forms;
public class CompareView : Control {
    Bitmap oldPicture, newPicture;
    double zoom; PointF corner; bool fit = true;
    float split = 0.5f; bool moveSplit, movePicture; Point last;
    public string OldName = "", NewName = "";
    public event EventHandler ZoomChanged;
    public double Zoom { get { return zoom; } }
    // ภาพในไฟล์วางคู่กัน: ซ้ายต้นฉบับ ขวาไฟล์ใหม่
    public CompareView() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
        BackColor = Color.FromArgb(20, 20, 20);
    }
    // ภาพขนาดเท่าเดิมคงซูม ตำแหน่ง และเส้นแบ่งไว้ จะได้เทียบจุดเดียวกันต่อได้
    public void Open(Image pair) {
        bool same = oldPicture != null && oldPicture.Width == pair.Width / 2 && oldPicture.Height == pair.Height;
        Free();
        oldPicture = Half(pair, 0); newPicture = Half(pair, pair.Width / 2);
        if (!same) fit = true;
        Settle();
    }
    void Free() { if (oldPicture != null) { oldPicture.Dispose(); newPicture.Dispose(); oldPicture = newPicture = null; } }
    static Bitmap Half(Image pair, int x) {
        Bitmap b = new Bitmap(pair.Width / 2, pair.Height, PixelFormat.Format32bppPArgb);
        using (Graphics g = Graphics.FromImage(b)) g.DrawImage(pair, new Rectangle(0, 0, b.Width, b.Height), x, 0, b.Width, b.Height, GraphicsUnit.Pixel);
        return b;
    }
    double FitZoom() { return Math.Min((double)Width / oldPicture.Width, (double)Height / oldPicture.Height); }
    public void Fit() { fit = true; Settle(); }
    public void StepZoom(bool closer) { SetZoom(zoom * (closer ? 1.25 : 0.8)); }
    public void SetZoom(double value) { ZoomAt(value, new Point(Width / 2, Height / 2)); }
    void ZoomAt(double value, Point at) {
        value = Math.Min(8, value);
        if (value <= FitZoom()) { Fit(); return; }
        fit = false;
        corner = new PointF((float)(at.X - (at.X - corner.X) * value / zoom), (float)(at.Y - (at.Y - corner.Y) * value / zoom));
        zoom = value; Settle();
    }
    // ภาพไม่หลุดออกนอกจอ และอยู่กลางเมื่อเล็กกว่าจอ
    void Settle() {
        if (Width < 1 || Height < 1 || oldPicture == null) return;
        if (fit) zoom = FitZoom();
        corner = new PointF(Keep(corner.X, Width, oldPicture.Width * zoom), Keep(corner.Y, Height, oldPicture.Height * zoom));
        Invalidate();
        if (ZoomChanged != null) ZoomChanged(this, EventArgs.Empty);
    }
    static float Keep(float at, double room, double size) { return (float)(size <= room ? (room - size) / 2 : Math.Max(room - size, Math.Min(0, at))); }
    int SplitX { get { return (int)(Width * split); } }
    void SetSplit(float value) { split = Math.Max(0, Math.Min(1, value)); Invalidate(); }
    protected override void OnResize(EventArgs e) { base.OnResize(e); Settle(); }
    protected override void OnPaint(PaintEventArgs e) {
        if (oldPicture == null) return;
        Graphics g = e.Graphics;
        g.InterpolationMode = zoom >= 2 ? InterpolationMode.NearestNeighbor : InterpolationMode.Bilinear;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        RectangleF area = new RectangleF(corner.X, corner.Y, (float)(oldPicture.Width * zoom), (float)(oldPicture.Height * zoom));
        g.SetClip(new Rectangle(0, 0, SplitX, Height)); g.DrawImage(oldPicture, area);
        g.SetClip(new Rectangle(SplitX, 0, Width - SplitX, Height)); g.DrawImage(newPicture, area);
        Badge(g, OldName, false); Badge(g, NewName, true);
        g.ResetClip();
        using (Pen dark = new Pen(Color.FromArgb(150, 0, 0, 0), 4)) g.DrawLine(dark, SplitX, 0, SplitX, Height);
        using (Pen light = new Pen(Color.White, 2)) g.DrawLine(light, SplitX, 0, SplitX, Height);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        int y = Height / 2;
        g.FillEllipse(Brushes.White, SplitX - 18, y - 18, 36, 36);
        g.FillPolygon(Brushes.Black, new[] { new Point(SplitX - 12, y), new Point(SplitX - 4, y - 6), new Point(SplitX - 4, y + 6) });
        g.FillPolygon(Brushes.Black, new[] { new Point(SplitX + 12, y), new Point(SplitX + 4, y - 6), new Point(SplitX + 4, y + 6) });
    }
    void Badge(Graphics g, string text, bool right) {
        Size size = TextRenderer.MeasureText(text, Font) + new Size(16, 8);
        Rectangle box = new Rectangle(right ? Width - size.Width - 12 : 12, 12, size.Width, size.Height);
        g.SetClip(right ? new Rectangle(SplitX, 0, Width - SplitX, Height) : new Rectangle(0, 0, SplitX, Height));
        using (SolidBrush back = new SolidBrush(Color.FromArgb(190, 0, 0, 0))) g.FillRectangle(back, box);
        TextRenderer.DrawText(g, text, Font, box, Color.White, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.PreserveGraphicsClipping);
    }
    bool OnSplit(Point p) { return Math.Abs(p.X - SplitX) <= 18; }
    protected override void OnMouseDown(MouseEventArgs e) {
        Focus(); last = e.Location;
        if (e.Button != MouseButtons.Left) return;
        // ภาพเต็มจออยู่แล้วเลื่อนไม่ได้ กดตรงไหนก็ย้ายเส้นแบ่งไปตรงนั้น
        if (OnSplit(e.Location) || fit) { moveSplit = true; SetSplit((float)e.X / Width); } else movePicture = true;
    }
    protected override void OnMouseMove(MouseEventArgs e) {
        if (moveSplit) SetSplit((float)e.X / Width);
        else if (movePicture) { corner = new PointF(corner.X + e.X - last.X, corner.Y + e.Y - last.Y); Settle(); }
        last = e.Location;
        Cursor = moveSplit || (!movePicture && (OnSplit(e.Location) || fit)) ? Cursors.SizeWE : Cursors.SizeAll;
    }
    protected override void OnMouseUp(MouseEventArgs e) { moveSplit = movePicture = false; }
    protected override void OnMouseWheel(MouseEventArgs e) { ZoomAt(zoom * (e.Delta > 0 ? 1.25 : 0.8), e.Location); }
    protected override bool IsInputKey(Keys key) { return key == Keys.Left || key == Keys.Right || base.IsInputKey(key); }
    protected override void OnKeyDown(KeyEventArgs e) {
        if (e.KeyCode == Keys.Left) SetSplit(split - 0.02f);
        else if (e.KeyCode == Keys.Right) SetSplit(split + 0.02f);
        else base.OnKeyDown(e);
    }
    protected override void Dispose(bool all) { if (all) Free(); base.Dispose(all); }
}
'@

# $items = รายการที่มี Name, About และ Image (ไบต์ของไฟล์ภาพที่วางต้นฉบับกับไฟล์ใหม่คู่กัน) เปิดที่ลำดับ $index
function New-CompareForm($items, [int]$index) {
    $items = @($items)
    $view = New-Object CompareView
    $f = New-Object Windows.Forms.Form
    $f.AutoScaleDimensions = New-Object Drawing.SizeF 96, 96; $f.AutoScaleMode = 'Dpi'
    $f.Text = 'เทียบภาพ'; $f.Font = New-Object Drawing.Font 'Segoe UI', 10
    $f.ClientSize = New-Object Drawing.Size 1200, 772; $f.MinimumSize = New-Object Drawing.Size 860, 460
    $f.StartPosition = 'CenterScreen'; $f.KeyPreview = $true; $f.ShowInTaskbar = $false; $f.MinimizeBox = $false
    $view.OldName = 'ต้นฉบับ'; $view.NewName = 'ไฟล์ใหม่'
    $view.SetBounds(0, 0, 1200, 672); $view.Anchor = 'Top,Bottom,Left,Right'
    $f.Controls.Add($view)
    $add = {
        param($type, $text, $x, $y, $w, $h, $anchor)
        $c = New-Object "Windows.Forms.$type"; $c.Text = $text; $c.SetBounds($x, $y, $w, $h); $c.Anchor = $anchor
        $f.Controls.Add($c); $c
    }
    $backButton = & $add Button '<' 16 682 44 34 'Bottom,Left'
    $nameBox = & $add ComboBox '' 68 685 560 28 'Bottom,Left,Right'
    $nameBox.DropDownStyle = 'DropDownList'
    for ($n = 0; $n -lt $items.Count; $n++) { [void]$nameBox.Items.Add("$($n + 1)/$($items.Count)  $($items[$n].Name)") }
    $nextButton = & $add Button '>' 636 682 44 34 'Bottom,Right'
    $line = & $add Label '' 16 722 1168 22 'Bottom,Left,Right'
    $line.AutoEllipsis = $true; $line.UseMnemonic = $false
    $keys = & $add Label 'ลากเส้นแบ่งเพื่อเทียบ  หมุนล้อเมาส์เพื่อซูม  ซูมแล้วลากภาพเพื่อเลื่อน  PageUp/PageDown สลับไฟล์' 16 745 1168 22 'Bottom,Left,Right'
    $keys.AutoEllipsis = $true
    $shown = & $add Label '' 728 688 76 24 'Bottom,Right'
    $shown.TextAlign = 'MiddleRight'
    $fitButton = & $add Button 'พอดีจอ' 816 682 110 34 'Bottom,Right'
    $oneButton = & $add Button '100%' 934 682 80 34 'Bottom,Right'
    $threeButton = & $add Button '300%' 1022 682 80 34 'Bottom,Right'
    $closeButton = & $add Button 'ปิด' 1110 682 74 34 'Bottom,Right'
    $closeButton.DialogResult = 'Cancel'; $f.CancelButton = $closeButton
    $tips = New-Object Windows.Forms.ToolTip
    $tips.SetToolTip($backButton, 'ไฟล์ก่อนหน้า (PageUp)'); $tips.SetToolTip($nextButton, 'ไฟล์ถัดไป (PageDown)')
    $tips.SetToolTip($fitButton, 'เห็นทั้งภาพ (0) ซูมเข้าออกด้วย + และ -'); $tips.SetToolTip($oneButton, 'ขนาดจริงของภาพ (1)')
    $tips.SetToolTip($threeButton, 'ขยายดูเกรนและรายละเอียด (3)'); $tips.SetToolTip($closeButton, 'ปิดหน้าต่างนี้ (Esc)')
    $view.Add_ZoomChanged({ $shown.Text = '{0:p0}' -f $view.Zoom }.GetNewClosure())
    $nameBox.Add_SelectedIndexChanged({
            $item = $items[$nameBox.SelectedIndex]
            $stream = New-Object IO.MemoryStream (, [byte[]]$item.Image)
            $picture = [Drawing.Image]::FromStream($stream)
            $view.Open($picture)
            $picture.Dispose(); $stream.Dispose()
            $line.Text = $item.About
            $backButton.Enabled = $nameBox.SelectedIndex -gt 0; $nextButton.Enabled = $nameBox.SelectedIndex -lt $items.Count - 1
        }.GetNewClosure())
    $move = { param($by) $to = $nameBox.SelectedIndex + $by; if ($to -ge 0 -and $to -lt $items.Count) { $nameBox.SelectedIndex = $to }; [void]$view.Focus() }.GetNewClosure()
    $backButton.Add_Click({ & $move -1 }.GetNewClosure())
    $nextButton.Add_Click({ & $move 1 }.GetNewClosure())
    $nameBox.Add_DropDownClosed({ [void]$view.Focus() }.GetNewClosure())
    $fitButton.Add_Click({ $view.Fit() }.GetNewClosure())
    $oneButton.Add_Click({ $view.SetZoom(1) }.GetNewClosure())
    $threeButton.Add_Click({ $view.SetZoom(3) }.GetNewClosure())
    $f.Add_KeyDown({
            $known = $true
            switch ("$($_.KeyCode)") {
                'PageUp' { & $move -1 }
                'Next' { & $move 1 }
                { $_ -in 'Oemplus', 'Add' } { $view.StepZoom($true) }
                { $_ -in 'OemMinus', 'Subtract' } { $view.StepZoom($false) }
                { $_ -in 'D0', 'NumPad0' } { $view.Fit() }
                { $_ -in 'D1', 'NumPad1' } { $view.SetZoom(1) }
                { $_ -in 'D3', 'NumPad3' } { $view.SetZoom(3) }
                default { $known = $false }
            }
            if ($known) { $_.Handled = $true; $_.SuppressKeyPress = $true }
        }.GetNewClosure())
    $f.Add_Shown({ [void]$view.Focus() }.GetNewClosure())
    $nameBox.SelectedIndex = $index
    $f
}
