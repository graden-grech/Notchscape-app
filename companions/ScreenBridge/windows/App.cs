using System.Drawing.Drawing2D;
using System.ComponentModel;
using Microsoft.Win32;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text.Json;

namespace ScreenBridge;

enum AppearanceMode { System, Light, Dark, Autumn, Winter, Holiday }

sealed record ThemePalette(
    Color Window, Color Surface, Color SurfaceRaised, Color SurfaceHover, Color Input,
    Color Border, Color BorderSoft, Color Text, Color Muted, Color Subtle,
    Color Blue, Color Teal, Color Green, Color Amber, Color Red) {
    public Color[] Colors => [Window, Surface, SurfaceRaised, SurfaceHover, Input, Border, BorderSoft,
        Text, Muted, Subtle, Blue, Teal, Green, Amber, Red];
}

static class Theme {
    static readonly ThemePalette DarkPalette = new(
        Color.FromArgb(32, 32, 32), Color.FromArgb(43, 43, 43), Color.FromArgb(50, 50, 50), Color.FromArgb(61, 61, 61),
        Color.FromArgb(30, 30, 30), Color.FromArgb(88, 88, 88), Color.FromArgb(57, 57, 57), Color.FromArgb(248, 248, 248),
        Color.FromArgb(198, 198, 198), Color.FromArgb(151, 151, 151), Color.FromArgb(96, 205, 255), Color.FromArgb(55, 211, 193),
        Color.FromArgb(86, 220, 156), Color.FromArgb(247, 190, 87), Color.FromArgb(247, 112, 128));
    static readonly ThemePalette LightPalette = new(
        Color.FromArgb(243, 243, 243), Color.FromArgb(255, 255, 255), Color.FromArgb(249, 249, 249), Color.FromArgb(232, 232, 232),
        Color.FromArgb(252, 252, 252), Color.FromArgb(170, 170, 170), Color.FromArgb(224, 224, 224), Color.FromArgb(29, 29, 29),
        Color.FromArgb(76, 76, 76), Color.FromArgb(105, 105, 105), Color.FromArgb(0, 95, 184), Color.FromArgb(0, 137, 129),
        Color.FromArgb(23, 145, 91), Color.FromArgb(165, 106, 12), Color.FromArgb(202, 61, 79));
    static readonly ThemePalette AutumnPalette = DarkPalette with {
        Window = Color.FromArgb(18, 15, 19), Surface = Color.FromArgb(27, 23, 28), SurfaceRaised = Color.FromArgb(37, 31, 37),
        SurfaceHover = Color.FromArgb(49, 40, 45), Input = Color.FromArgb(19, 17, 21), Border = Color.FromArgb(75, 58, 62), BorderSoft = Color.FromArgb(49, 41, 45),
        Blue = Color.FromArgb(210, 139, 78), Teal = Color.FromArgb(222, 164, 91),
        Green = Color.FromArgb(131, 190, 119), Amber = Color.FromArgb(239, 177, 96), Red = Color.FromArgb(222, 115, 93)
    };
    static readonly ThemePalette WinterPalette = DarkPalette with {
        Window = Color.FromArgb(10, 18, 29), Surface = Color.FromArgb(17, 28, 42), SurfaceRaised = Color.FromArgb(25, 40, 57),
        SurfaceHover = Color.FromArgb(33, 53, 71), Input = Color.FromArgb(12, 22, 36), Border = Color.FromArgb(55, 78, 101), BorderSoft = Color.FromArgb(38, 58, 78),
        Blue = Color.FromArgb(119, 171, 231), Teal = Color.FromArgb(123, 197, 215),
        Green = Color.FromArgb(125, 205, 177), Amber = Color.FromArgb(225, 203, 151), Red = Color.FromArgb(214, 133, 145)
    };
    static readonly ThemePalette HolidayPalette = DarkPalette with {
        Window = Color.FromArgb(15, 20, 21), Surface = Color.FromArgb(21, 29, 29), SurfaceRaised = Color.FromArgb(29, 40, 39),
        SurfaceHover = Color.FromArgb(39, 52, 48), Input = Color.FromArgb(15, 23, 22), Border = Color.FromArgb(55, 76, 67), BorderSoft = Color.FromArgb(38, 54, 48),
        Blue = Color.FromArgb(151, 187, 143), Teal = Color.FromArgb(189, 74, 82),
        Green = Color.FromArgb(113, 186, 128), Amber = Color.FromArgb(236, 196, 114), Red = Color.FromArgb(218, 91, 99)
    };

    static AppearanceMode mode = AppearanceMode.System;
    static ThemePalette current = Resolve(mode);
    static ThemePalette previous = current;
    public static event Action? Changed;
    public static AppearanceMode Mode => mode;
    public static Color Window => current.Window;
    public static Color Surface => current.Surface;
    public static Color SurfaceRaised => current.SurfaceRaised;
    public static Color SurfaceHover => current.SurfaceHover;
    public static Color Input => current.Input;
    public static Color Border => current.Border;
    public static Color BorderSoft => current.BorderSoft;
    public static Color Text => current.Text;
    public static Color Muted => current.Muted;
    public static Color Subtle => current.Subtle;
    public static Color Blue => current.Blue;
    public static Color Teal => current.Teal;
    public static Color Green => current.Green;
    public static Color Amber => current.Amber;
    public static Color Red => current.Red;
    public static Color PrimaryText => current.Blue.GetBrightness() > .55f ? Color.FromArgb(16, 24, 32) : Color.White;

    public static void SetMode(AppearanceMode next) {
        if (mode == next && current == Resolve(next)) return;
        previous = current;
        mode = next;
        current = Resolve(next);
        Changed?.Invoke();
    }

    public static void RefreshSystem() { if (mode == AppearanceMode.System) SetMode(AppearanceMode.System); }

    static ThemePalette Resolve(AppearanceMode value) => value switch {
        AppearanceMode.Light => LightPalette,
        AppearanceMode.Dark => DarkPalette,
        AppearanceMode.Autumn => AutumnPalette,
        AppearanceMode.Winter => WinterPalette,
        AppearanceMode.Holiday => HolidayPalette,
        _ => IsWindowsDarkMode() ? DarkPalette : LightPalette
    };

    static bool IsWindowsDarkMode() {
        try {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return Convert.ToInt32(key?.GetValue("AppsUseLightTheme", 1)) == 0;
        } catch { return false; }
    }

    public static Color Map(Color value) {
        var old = previous.Colors;
        var next = current.Colors;
        for (var i = 0; i < old.Length; i++) if (value.ToArgb() == old[i].ToArgb()) return next[i];
        return value;
    }

    public static void ApplyTo(Control control) {
        if (control.BackColor != Color.Transparent) control.BackColor = Map(control.BackColor);
        if (control.ForeColor != Color.Transparent) control.ForeColor = Map(control.ForeColor);
        control.Invalidate();
        foreach (Control child in control.Controls) ApplyTo(child);
    }

    public static GraphicsPath Rounded(RectangleF rect, float radius) {
        var path = new GraphicsPath();
        var diameter = Math.Min(radius * 2, Math.Min(rect.Width, rect.Height));
        var arc = new RectangleF(rect.X, rect.Y, diameter, diameter);
        path.AddArc(arc, 180, 90);
        arc.X = rect.Right - diameter;
        path.AddArc(arc, 270, 90);
        arc.Y = rect.Bottom - diameter;
        path.AddArc(arc, 0, 90);
        arc.X = rect.Left;
        path.AddArc(arc, 90, 90);
        path.CloseFigure();
        return path;
    }

    public static Color Mix(Color from, Color to, float amount) {
        amount = Math.Clamp(amount, 0, 1);
        return Color.FromArgb(
            (int)(from.A + (to.A - from.A) * amount),
            (int)(from.R + (to.R - from.R) * amount),
            (int)(from.G + (to.G - from.G) * amount),
            (int)(from.B + (to.B - from.B) * amount));
    }
}

sealed class AppearancePicker : ComboBox {
    public Action<AppearanceMode>? Changed;

    public AppearancePicker() {
        DropDownStyle = ComboBoxStyle.DropDownList;
        FlatStyle = FlatStyle.Flat;
        DrawMode = DrawMode.OwnerDrawFixed;
        AccessibleName = "App theme";
        Items.AddRange(Enum.GetNames<AppearanceMode>());
        SelectionChangeCommitted += (_, _) => Changed?.Invoke((AppearanceMode)SelectedIndex);
    }

    public void RefreshTheme() {
        SelectedIndex = (int)Theme.Mode;
        BackColor = Theme.Input;
        ForeColor = Theme.Text;
    }

    protected override void OnDrawItem(DrawItemEventArgs e) {
        if (e.Index < 0) return;
        var selected = (e.State & DrawItemState.Selected) != 0 && (e.State & DrawItemState.ComboBoxEdit) == 0;
        var background = SystemInformation.HighContrast
            ? (selected ? SystemColors.Highlight : SystemColors.Window)
            : (selected ? Theme.SurfaceHover : Theme.Input);
        var foreground = SystemInformation.HighContrast
            ? (selected ? SystemColors.HighlightText : SystemColors.WindowText) : Theme.Text;
        using var brush = new SolidBrush(background);
        e.Graphics.FillRectangle(brush, e.Bounds);
        TextRenderer.DrawText(e.Graphics, GetItemText(Items[e.Index]), e.Font ?? Font, e.Bounds, foreground,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
        e.DrawFocusRectangle();
    }

}

sealed class ThemeMenuRenderer : ToolStripProfessionalRenderer {
    public ThemeMenuRenderer() : base(new ThemeMenuColors()) { RoundedEdges = true; }
    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e) {
        e.TextColor = e.Item.Selected ? Theme.Text : Theme.Muted;
        base.OnRenderItemText(e);
    }
}

sealed class ThemeMenuColors : ProfessionalColorTable {
    public override Color MenuItemSelected => Theme.SurfaceHover;
    public override Color MenuItemBorder => Theme.BorderSoft;
    public override Color MenuBorder => Theme.BorderSoft;
    public override Color ToolStripDropDownBackground => Theme.Surface;
    public override Color ImageMarginGradientBegin => Theme.Surface;
    public override Color ImageMarginGradientMiddle => Theme.Surface;
    public override Color ImageMarginGradientEnd => Theme.Surface;
}

sealed class BrandMark : Control {
    static readonly Lazy<Image?> Logo = new(LoadLogo);

    public BrandMark() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
    }

    protected override void OnPaint(PaintEventArgs e) {
        if (Logo.Value != null) {
            e.Graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
            e.Graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
            e.Graphics.DrawImage(Logo.Value, new Rectangle(0, 0, Width, Height));
            return;
        }
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var rect = new RectangleF(1, 1, Width - 2, Height - 2);
        using var path = Theme.Rounded(rect, 5);
        using var gradient = new LinearGradientBrush(rect, Theme.Blue, Theme.Teal, 35f);
        e.Graphics.FillPath(gradient, path);
        using var arrow = new Pen(Color.White, 3) { StartCap = LineCap.Round, EndCap = LineCap.ArrowAnchor };
        e.Graphics.DrawLine(arrow, rect.Left + 10, rect.Top + rect.Height / 2, rect.Right - 10, rect.Top + rect.Height / 2);
    }

    static Image? LoadLogo() {
        try {
            var assembly = typeof(BrandMark).Assembly;
            var name = assembly.GetManifestResourceNames().FirstOrDefault(value => value.EndsWith("logo-128.png", StringComparison.Ordinal));
            if (name == null) return null;
            using var stream = assembly.GetManifestResourceStream(name);
            if (stream == null) return null;
            using var loaded = new Bitmap(stream);
            return new Bitmap(loaded);
        } catch { return null; }
    }
}

enum ButtonKind { Primary, Secondary, Navigation }

sealed class ModernButton : Button {
    bool hot;
    bool pressed;
    [DefaultValue(ButtonKind.Secondary)]
    public ButtonKind Kind { get; set; } = ButtonKind.Secondary;

    [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public string? NavigationIcon { get; init; }
    [DefaultValue(false)]
    public bool IsCurrentPage { get; set; }

    public ModernButton() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        UseVisualStyleBackColor = false;
        Cursor = Cursors.Hand;
        Font = new Font("Segoe UI", 9.5f);
        ForeColor = Theme.Text;
        TabStop = true;
    }

    protected override void OnMouseEnter(EventArgs e) { hot = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hot = pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { if (e.Button == MouseButtons.Left) pressed = true; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

    protected override void OnPaint(PaintEventArgs e) {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        e.Graphics.Clear(Parent?.BackColor ?? Theme.Window);
        var rect = new RectangleF(1, 1, Width - 3, Height - 3);
        using var path = Theme.Rounded(rect, 6);

        Color fill;
        Color border;
        if (Kind == ButtonKind.Primary) {
            fill = Theme.Blue;
            border = Theme.Blue;
        } else if (Kind == ButtonKind.Navigation) {
            fill = hot || IsCurrentPage ? Theme.SurfaceHover : Theme.Window;
            border = fill;
        } else {
            fill = Theme.SurfaceRaised;
            border = Theme.Border;
        }
        if (hot) fill = Theme.Mix(fill, Color.White, .08f);
        if (pressed) fill = Theme.Mix(fill, Color.Black, .13f);
        if (!Enabled) { fill = Theme.Mix(fill, Theme.Window, .45f); border = Theme.BorderSoft; }

        using var brush = new SolidBrush(fill);
        e.Graphics.FillPath(brush, path);
        using var pen = new Pen(Focused ? Theme.Blue : border, Focused ? 1.6f : 1f);
        e.Graphics.DrawPath(pen, path);

        var textColor = Enabled ? (Kind == ButtonKind.Primary ? Theme.PrimaryText : Theme.Text) : Theme.Subtle;
        var textBounds = ClientRectangle;
        var alignment = TextFormatFlags.HorizontalCenter;
        if (NavigationIcon is not null) {
            if (IsCurrentPage) {
                using var indicator = new SolidBrush(Theme.Blue);
                e.Graphics.FillRectangle(indicator, 2, (Height - 16) / 2, 3, 16);
            }
            using var iconFont = new Font("Segoe MDL2 Assets", 11f);
            TextRenderer.DrawText(e.Graphics, NavigationIcon, iconFont, new Rectangle(12, 0, 24, Height), textColor,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
            textBounds = new Rectangle(43, 0, Math.Max(1, Width - 51), Height);
            alignment = TextFormatFlags.Left;
        }
        TextRenderer.DrawText(e.Graphics, Text, Font, textBounds, textColor,
            alignment | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
    }
}

sealed class RoundedPanel : Panel {
    [DefaultValue(16)]
    public int Radius { get; set; } = 16;

    public RoundedPanel() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Theme.Surface;
    }

    protected override void OnResize(EventArgs eventargs) {
        base.OnResize(eventargs);
        if (Width <= 1 || Height <= 1) return;
        using var path = Theme.Rounded(new RectangleF(0, 0, Width, Height), Radius);
        Region?.Dispose();
        Region = new Region(path);
    }

    protected override void OnPaintBackground(PaintEventArgs e) {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        e.Graphics.Clear(Parent?.BackColor ?? Theme.Window);
        using var path = Theme.Rounded(new RectangleF(.5f, .5f, Width - 1, Height - 1), Radius);
        using var fill = new SolidBrush(BackColor);
        e.Graphics.FillPath(fill, path);
    }

    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        using var path = Theme.Rounded(new RectangleF(.5f, .5f, Width - 1, Height - 1), Radius);
        using var border = new Pen(Theme.BorderSoft, 1);
        e.Graphics.DrawPath(border, path);
    }
}

sealed class ReadonlyField : Panel {
    readonly TextBox inner = new();

    [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public string Value {
        get => inner.Text;
        set => inner.Text = value;
    }

    public ReadonlyField() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        BackColor = Theme.Input;
        inner.ReadOnly = true;
        inner.BorderStyle = BorderStyle.None;
        inner.BackColor = Theme.Input;
        inner.ForeColor = Theme.Text;
        inner.Font = new Font("Segoe UI Semibold", 11f, FontStyle.Regular);
        inner.TabStop = true;
        Controls.Add(inner);
    }

    protected override void OnResize(EventArgs eventargs) {
        base.OnResize(eventargs);
        inner.Bounds = new Rectangle(15, Math.Max(8, (Height - inner.PreferredHeight) / 2), Math.Max(10, Width - 30), inner.PreferredHeight);
        using var path = Theme.Rounded(new RectangleF(0, 0, Width, Height), 10);
        Region?.Dispose();
        Region = new Region(path);
    }

    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        using var path = Theme.Rounded(new RectangleF(.5f, .5f, Width - 1, Height - 1), 10);
        using var pen = new Pen(Theme.Border, 1);
        e.Graphics.DrawPath(pen, path);
    }
}

sealed class StatusPill : Control {
    string caption = "STARTING";
    Color tone = Theme.Subtle;

    public void Set(string text, Color color) {
        caption = text;
        tone = color;
        Invalidate();
    }

    public void ApplyTheme() { tone = Theme.Map(tone); Invalidate(); }

    public StatusPill() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
        Font = new Font("Segoe UI", 8.5f, FontStyle.Bold);
    }

    protected override void OnPaint(PaintEventArgs e) {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var rect = new RectangleF(1, 1, Width - 3, Height - 3);
        using var path = Theme.Rounded(rect, Height / 2f);
        var currentTone = Theme.Map(tone);
        using var fill = new SolidBrush(Color.FromArgb(24, currentTone));
        using var border = new Pen(Color.FromArgb(95, currentTone), 1);
        using var dot = new SolidBrush(currentTone);
        e.Graphics.FillEllipse(dot, 13, Height / 2f - 3, 6, 6);
        TextRenderer.DrawText(e.Graphics, caption, Font, new Rectangle(26, 0, Width - 34, Height), Theme.Text,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
    }
}

sealed class StatusBanner : Control {
    string message = "Starting Computer Connect…";
    Color tone = Theme.Subtle;

    public void Set(string text, Color color) {
        message = text;
        AccessibleName = text;
        tone = color;
        Invalidate();
    }

    public void ApplyTheme() { tone = Theme.Map(tone); Invalidate(); }

    public StatusBanner() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        BackColor = Theme.Surface;
        Font = new Font("Segoe UI", 9.25f, FontStyle.Bold);
    }

    protected override void OnPaint(PaintEventArgs e) {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var rect = new RectangleF(.5f, .5f, Width - 1, Height - 1);
        using var path = Theme.Rounded(rect, 11);
        using var fill = new SolidBrush(Theme.Surface);
        using var border = new Pen(Theme.BorderSoft, 1);
        e.Graphics.FillPath(fill, path);
        e.Graphics.DrawPath(border, path);
        using var accent = new SolidBrush(tone);
        e.Graphics.FillEllipse(accent, 13, (Height - 8) / 2, 8, 8);
        TextRenderer.DrawText(e.Graphics, message, Font, new Rectangle(27, 0, Width - 42, Height), Theme.Text,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
    }
}

sealed class SidePicker : Control {
    static readonly Side[] Options = [Side.left, Side.right, Side.above, Side.below];
    static readonly string[] Names = ["Left", "Right", "Above", "Below"];
    int hot = -1;
    Side selected = Side.right;
    public Action<Side>? Changed;

    [DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public Side SelectedSide {
        get => selected;
        set { selected = value; Invalidate(); }
    }

    public SidePicker() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
        BackColor = Theme.Surface;
        Font = new Font("Segoe UI", 8f, FontStyle.Bold);
        Cursor = Cursors.Hand;
        TabStop = true;
    }

    int IndexAt(Point p) => p.X < 0 || p.Y < 0 || p.X >= Width || p.Y >= Height ? -1 : Math.Min(3, p.X * 4 / Math.Max(1, Width));
    protected override void OnMouseMove(MouseEventArgs e) { var next = IndexAt(e.Location); if (next != hot) { hot = next; Invalidate(); } base.OnMouseMove(e); }
    protected override void OnMouseLeave(EventArgs e) { hot = -1; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { Focus(); var i = IndexAt(e.Location); if (i >= 0) { selected = Options[i]; Changed?.Invoke(selected); Invalidate(); } base.OnMouseDown(e); }
    protected override void OnKeyDown(KeyEventArgs e) {
        var i = Array.IndexOf(Options, selected);
        if (e.KeyCode is Keys.Left or Keys.Up) i = (i + 3) % 4;
        else if (e.KeyCode is Keys.Right or Keys.Down) i = (i + 1) % 4;
        else { base.OnKeyDown(e); return; }
        selected = Options[i]; Changed?.Invoke(selected); Invalidate(); e.Handled = true;
    }

    protected override void OnPaint(PaintEventArgs e) {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var outer = new RectangleF(.5f, .5f, Width - 1, Height - 1);
        using var outerPath = Theme.Rounded(outer, 10);
        using var fill = new SolidBrush(Theme.Surface);
        using var border = new Pen(Focused ? Theme.Blue : Theme.BorderSoft, 1);
        e.Graphics.FillPath(fill, outerPath);
        e.Graphics.DrawPath(border, outerPath);
        var cell = Width / 4f;
        for (var i = 0; i < 4; i++) {
            var active = Options[i] == selected;
            var r = new RectangleF(i * cell + 3, 3, cell - 6, Height - 6);
            if (active || hot == i) {
                using var itemPath = Theme.Rounded(r, 8);
                using var itemFill = new SolidBrush(active ? Color.FromArgb(35, Theme.Teal) : Theme.SurfaceHover);
                e.Graphics.FillPath(itemFill, itemPath);
                if (active) {
                    using var itemBorder = new Pen(Color.FromArgb(120, Theme.Teal), 1);
                    e.Graphics.DrawPath(itemBorder, itemPath);
                }
            }
            TextRenderer.DrawText(e.Graphics, Names[i], Font, Rectangle.Round(r), active ? Theme.Teal : Theme.Muted,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
        }
    }
}

sealed record BridgeDisplay(string Id, string Name, int X, int Y, int Width, int Height, bool Primary) {
    public Rectangle Bounds => new(X, Y, Width, Height);
}

sealed class LayoutPanel : Panel {
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public Side Side { get; set; } = Side.right;
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public BridgeDisplay[] MacDisplays { get; set; } = [];
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public BridgeDisplay[] WindowsDisplays { get; set; } = [];
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public string? SelectedMacDisplay { get; set; }
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public string? SelectedWindowsDisplay { get; set; }
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public Action<Side, string?, string?, bool>? Changed { get; set; }
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public double Offset { get; set; } = 0.5;
    [Browsable(false), DesignerSerializationVisibility(DesignerSerializationVisibility.Hidden)]
    public bool DualPortal { get; set; }
    bool dragging;
    PointF dragCenter;
    float scale = 1;
    RectangleF macRect;
    readonly Dictionary<string, RectangleF> windowsHits = new();
    readonly Dictionary<string, RectangleF> macHits = new();
    public LayoutPanel() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        BackColor = Theme.Surface;
    }
    // Offset is the Mac center along the selected Windows edge, in Windows-edge units.
    public static (double Start, double End, double MacStart, double MacEnd) Span(double offset, int winLength, int macLength) {
        var ratio = Math.Clamp(macLength / (double)Math.Max(1, winLength), .01, 100);
        var left = Math.Clamp(offset - ratio / 2, -ratio + Math.Min(.1, ratio / 2), 1 - Math.Min(.1, ratio / 2));
        var start = Math.Max(0, left); var end = Math.Min(1, left + ratio);
        return (start, end, (start-left)/ratio, (end-left)/ratio);
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        var g=e.Graphics; g.SmoothingMode=SmoothingMode.AntiAlias; g.Clear(Theme.Surface);
        using var outline = new Pen(Theme.BorderSoft);
        using(var card=Theme.Rounded(new RectangleF(1,1,Width-3,Height-3),22)){using var glass=new LinearGradientBrush(ClientRectangle,Theme.SurfaceRaised,Theme.Surface,90f);g.FillPath(glass,card);g.DrawPath(outline,card);}
        TextRenderer.DrawText(g,"Drag Mac to a monitor edge",Font,new Rectangle(16,8,Width-32,24),Theme.Muted);
        windowsHits.Clear(); macHits.Clear();
        if (WindowsDisplays.Length==0) return;
        var win=WindowsDisplays.FirstOrDefault(d=>d.Id==SelectedWindowsDisplay) ?? WindowsDisplays[0];
        var mac=MacDisplays.FirstOrDefault(d=>d.Id==SelectedMacDisplay) ?? MacDisplays.FirstOrDefault();
        var mw=mac?.Width ?? 1440; var mh=mac?.Height ?? 900;
        var wb=WindowsDisplays.Select(d=>d.Bounds).Aggregate(Rectangle.Union);
        var horizontal=Side is Side.above or Side.below;
        var overlap=DualPortal ? (Start:0d,End:.5d,MacStart:0d,MacEnd:1d) : Span(Offset,horizontal?win.Width:win.Height,horizontal?mw:mh);
        var alongOffset=overlap.Start*(horizontal?win.Width:win.Height)-overlap.MacStart*(horizontal?mw:mh);
        var virtualMac=Side switch {
            Side.above=>new RectangleF(win.X+(float)alongOffset,win.Bounds.Bottom,mw,mh),
            Side.below=>new RectangleF(win.X+(float)alongOffset,win.Y-mh,mw,mh),
            Side.left=>new RectangleF(win.Bounds.Right,win.Y+(float)alongOffset,mw,mh),
            _=>new RectangleF(win.X-mw,win.Y+(float)alongOffset,mw,mh)
        };
        var total=RectangleF.Union(wb,virtualMac);
        scale=Math.Min((Width-48f)/Math.Max(1,total.Width),(Height-76f)/Math.Max(1,total.Height));
        var origin=new PointF(Width/2f-(total.Left+total.Width/2f)*scale, Height/2f-(total.Top+total.Height/2f)*scale);
        RectangleF Map(float x,float y,float w,float h)=>new(origin.X+x*scale,origin.Y+y*scale,w*scale,h*scale);
        foreach(var d in WindowsDisplays) windowsHits[d.Id]=Map(d.X,d.Y,d.Width,d.Height);
        var wr=windowsHits[win.Id]; var w=mw*scale; var h=mh*scale;
        var along=horizontal ? wr.Left+(float)alongOffset*scale+w/2 : wr.Top+(float)alongOffset*scale+h/2;
        macRect=Side switch {
            Side.above=>new(along-w/2,wr.Bottom+3,w,h),
            Side.below=>new(along-w/2,wr.Top-h-3,w,h),
            Side.left=>new(wr.Right+3,along-h/2,w,h),
            _=>new(wr.Left-w-3,along-h/2,w,h)
        };
        if(dragging) macRect=new(dragCenter.X-w/2,dragCenter.Y-h/2,w,h);
        for(int i=0;i<WindowsDisplays.Length;i++) {
            var d=WindowsDisplays[i]; var r=windowsHits[d.Id];
            DrawMonitor(g,r,$"Windows {d.Name}",d.Id==win.Id, d.Primary?"Primary":"");
        }
        DrawMonitor(g,macRect,"Mac",true,mac==null?"Connect to detect":mac.Name);
        if(mac!=null) macHits[mac.Id]=macRect;
        if(!dragging) {
            var span=DualPortal ? (Start:0d,End:.5d,MacStart:0d,MacEnd:1d) : Span(Offset,horizontal?win.Width:win.Height,horizontal?mw:mh);
            using var accent=new Pen(Theme.Teal,4){StartCap=LineCap.Round,EndCap=LineCap.Round};
            if(DualPortal) {
                g.DrawLine(accent,wr.Left,wr.Top,wr.Left,wr.Bottom);
                g.DrawLine(accent,wr.Left,wr.Bottom,wr.Left+wr.Width/2,wr.Bottom);
                g.DrawLine(accent,macRect.Left,macRect.Top,macRect.Right,macRect.Top);
                g.DrawLine(accent,macRect.Right,macRect.Top,macRect.Right,macRect.Bottom);
            } else if(horizontal) {
                var y=Side==Side.above?wr.Bottom:wr.Top;
                g.DrawLine(accent,wr.Left+(float)span.Start*wr.Width,y,wr.Left+(float)span.End*wr.Width,y);
            } else {
                var x=Side==Side.left?wr.Right:wr.Left;
                g.DrawLine(accent,x,wr.Top+(float)span.Start*wr.Height,x,wr.Top+(float)span.End*wr.Height);
            }
        }
        TextRenderer.DrawText(g,"Highlighted edge = cursor crossing zone",Font,new Rectangle(16,Height-26,Width-32,20),Theme.Muted);
    }
    static void DrawMonitor(Graphics g,RectangleF r,string title,bool selected,string subtitle) {
        using var path=Theme.Rounded(r,5);
        using var fill=new SolidBrush(selected?Theme.Mix(Theme.SurfaceRaised,Theme.Blue,.15f):Theme.SurfaceRaised);
        using var border=new Pen(selected?Theme.Blue:Theme.Border,selected?2:1);
        g.FillPath(fill,path);g.DrawPath(border,path);
        TextRenderer.DrawText(g,title,new Font("Segoe UI Semibold",10),Rectangle.Round(r),Theme.Text,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis);
        if(r.Height>42) TextRenderer.DrawText(g,subtitle,new Font("Segoe UI",8),new Rectangle((int)r.X+3,(int)r.Bottom-20,(int)r.Width-6,17),Theme.Muted,TextFormatFlags.HorizontalCenter|TextFormatFlags.EndEllipsis);
    }
    protected override void OnMouseDown(MouseEventArgs e) {
        if(e.Button!=MouseButtons.Left)return;
        if(macRect.Contains(e.Location)){dragging=true;dragCenter=new(macRect.X+macRect.Width/2,macRect.Y+macRect.Height/2);Capture=true;Cursor=Cursors.SizeAll;return;}
        var hit=windowsHits.FirstOrDefault(x=>x.Value.Contains(e.Location));
        if(hit.Key!=null){SelectedWindowsDisplay=hit.Key;Changed?.Invoke(Side,SelectedMacDisplay,SelectedWindowsDisplay,false);Invalidate();}
        base.OnMouseDown(e);
    }
    protected override void OnMouseMove(MouseEventArgs e) {
        if(dragging){dragCenter=e.Location;Invalidate();}
        else Cursor=macRect.Contains(e.Location)?Cursors.SizeAll:Cursors.Default;
        base.OnMouseMove(e);
    }
    protected override void OnMouseUp(MouseEventArgs e) {
        if(dragging && windowsHits.Count>0){
            var nearest=windowsHits.Select(kv=>{
                var r=kv.Value; var p=e.Location;
                double dist(float x,float y)=>Math.Pow(x-p.X,2)+Math.Pow(y-p.Y,2);
                var cx=Math.Clamp((float)p.X,r.Left,r.Right);var cy=Math.Clamp((float)p.Y,r.Top,r.Bottom);
                var edges=new[]{(Side.above,dist(cx,r.Bottom)),(Side.below,dist(cx,r.Top)),(Side.left,dist(r.Right,cy)),(Side.right,dist(r.Left,cy))};
                var edge=edges.OrderBy(x=>x.Item2).First();
                return (kv.Key,r,side:edge.Item1,distance:edge.Item2);
            }).OrderBy(x=>x.distance).First();
            DualPortal=false; SelectedWindowsDisplay=nearest.Key;Side=nearest.side;
            var r=nearest.r;
            Offset=Math.Clamp(Side is Side.above or Side.below?(e.X-r.Left)/r.Width:(e.Y-r.Top)/r.Height,0,1);
            // Quarter/half/three-quarter snap with a small tolerance.
            foreach(var snap in new[]{0.25,0.5,0.75}) if(Math.Abs(Offset-snap)<.045){Offset=snap;break;}
            Changed?.Invoke(Side,SelectedMacDisplay,SelectedWindowsDisplay,false);
        }
        dragging=false;Capture=false;Invalidate();base.OnMouseUp(e);
    }

}

sealed class MainForm : Form {
    readonly LayoutPanel layout = new();
    readonly StatusBanner status = new();
    readonly StatusPill statusPill = new();
    readonly AppearancePicker appearance = new();
    readonly ModernButton listen = new(), copy = new();
    readonly SidePicker position = new();
    readonly CheckBox dualZone = new();
    readonly CheckBox clipboardShare = new(), statsShare = new(), filesShare = new(), powerShare = new(), audioShare = new(), notificationShare = new();
    readonly Label notificationStatus = new();
    bool peerNotifications;
    readonly bool notificationPackageSupported = WindowsPackageIdentity.HasIdentity();
    bool notificationPermissionGranted;
    bool notificationPermissionDenied;
    readonly WindowsNotificationRelay notificationRelay=new();
    bool notificationPollBusy;
    int notificationEpoch;
    Task<TemperatureReading[]>? temperatureTask;
    TemperatureReading[] temperatures=[];
    DateTime lastTemperature=DateTime.MinValue;
    void ResetNotifications() {notificationEpoch++;notificationRelay.Reset();}
    string NotificationCapabilityStatus => !notificationPackageSupported ? "unsupported" :
        notificationPermissionGranted && notificationShare.Checked ? "enabled" : notificationPermissionDenied || notificationShare.Checked ? "denied" : "off";
    async Task PollNotifications(Link session) {
        if(notificationPollBusy || !featureReady || !inputActive || sessionLocked || !notificationPackageSupported || !notificationPermissionGranted || !notificationShare.Checked || !peerNotifications)return;
        notificationPollBusy=true;var epoch=notificationEpoch;
        try {
            var result=await notificationRelay.PollAsync(()=>epoch==notificationEpoch && link==session && featureReady && inputActive && !sessionLocked && notificationShare.Checked && peerNotifications);
            if(epoch!=notificationEpoch || link!=session || !inputActive || sessionLocked || !notificationShare.Checked || !peerNotifications)return;
            notificationStatus.Text=result.Status;
            if(result.Status=="Windows notification permission not granted.") {notificationPermissionGranted=false;notificationPermissionDenied=true;SendFeatures();}
            foreach(var n in result.Items) {
                if(epoch!=notificationEpoch || link!=session || !inputActive || sessionLocked || !notificationShare.Checked || !peerNotifications)break;
                await session.Send(new {type="windows-notification",id=n.Id,app=n.App,title=n.Title,body=n.Body});
            }
        } catch {notificationPermissionGranted=false;notificationPermissionDenied=true;notificationStatus.Text="Notification access unavailable.";SendFeatures();} finally {notificationPollBusy=false;}
    }
    async void EnableNotifications() {
        ResetNotifications();
        notificationPermissionGranted=false;
        notificationPermissionDenied=false;
        if(!notificationPackageSupported) {
            notificationStatus.Text="Notification sharing requires a packaged Windows build with notification-listener capability.";
            SaveFeatures();SendFeatures();return;
        }
        if(notificationShare.Checked) {
            notificationStatus.Text="Checking Windows notification permission...";
            notificationPermissionGranted=await WindowsNotificationRelay.RequestAccessAsync();
            if(!notificationPermissionGranted) {
                notificationShare.Checked=false;notificationPermissionDenied=true;notificationStatus.Text="Notification access denied or unavailable.";
            } else notificationStatus.Text="Ready; only new notifications will be shared.";
        } else notificationStatus.Text="Notification sharing off.";
        SaveFeatures();SendFeatures();
    }
    void UpdateTemperatures() {
        if(temperatureTask?.IsCompleted==true) {
            try {temperatures=temperatureTask.GetAwaiter().GetResult();} catch {temperatures=[];}
            temperatureTask=null;
        }
        if(temperatureTask==null && DateTime.UtcNow-lastTemperature>TimeSpan.FromSeconds(15)) {
            lastTemperature=DateTime.UtcNow;temperatureTask=Task.Run(WindowsTemperatures.Read);
        }
    }
    bool peerAudio;
    WindowsAudioRelay? audioRelay;
    DateTime audioRetryAfter=DateTime.MinValue,audioStartedAt=DateTime.MinValue;
    int audioRetryAttempt;
    void StopAudio(bool resetRetry=true) {
        var relay=audioRelay;audioRelay=null;relay?.Dispose();
        if(resetRetry){audioRetryAfter=DateTime.MinValue;audioRetryAttempt=0;audioStartedAt=DateTime.MinValue;}
    }
    void ScheduleAudioRetry() {
        var delay=Math.Min(30,1<<Math.Min(audioRetryAttempt++,5));
        audioRetryAfter=DateTime.UtcNow.AddSeconds(delay);
    }
    void UpdateAudio() {
        if(!featureReady || !inputActive || sessionLocked || !audioShare.Checked || !peerAudio || link is not Link current) {StopAudio();return;}
        if(audioRelay is {IsRunning:true}) {
            if(DateTime.UtcNow-audioStartedAt>TimeSpan.FromSeconds(30))audioRetryAttempt=0;
            return;
        }
        if(audioRelay!=null) {StopAudio(false);ScheduleAudioRetry();}
        if(DateTime.UtcNow<audioRetryAfter)return;
        WindowsAudioRelay? relay=null;
        try {
            relay=new WindowsAudioRelay(current);relay.Start();audioRelay=relay;audioStartedAt=DateTime.UtcNow;
        } catch {
            relay?.Dispose();
            ScheduleAudioRetry();
            _=current.Send(new {type="audio-state",active=false,message="Windows audio output unavailable; retrying"});
        }
    }
    ToolStripMenuItem? nowPlayingItem;
    bool peerNowPlaying;
    string macTrack="";
    double lastNetAt;
    Dictionary<string,(long Rx,long Tx)> lastNet=new();
    IntPtr gpuQuery,gpuCounter;
    [System.Runtime.InteropServices.DllImport("user32.dll",SetLastError=true)]
    static extern bool LockWorkStation();
    [System.Runtime.InteropServices.DllImport("powrprof.dll",SetLastError=true)]
    [return:System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.U1)]
    static extern bool SetSuspendState([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.U1)]bool hibernate,[System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.U1)]bool force,[System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.U1)]bool disableWakeEvent);
    [System.Runtime.InteropServices.DllImport("pdh.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode,ExactSpelling=true)]
    static extern uint PdhOpenQueryW(string? source,IntPtr user,out IntPtr query);
    [System.Runtime.InteropServices.DllImport("pdh.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode,ExactSpelling=true)]
    static extern uint PdhAddEnglishCounterW(IntPtr query,string path,IntPtr user,out IntPtr counter);
    [System.Runtime.InteropServices.DllImport("pdh.dll")]
    static extern uint PdhCollectQueryData(IntPtr query);
    [System.Runtime.InteropServices.DllImport("pdh.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode,ExactSpelling=true)]
    static extern uint PdhGetFormattedCounterArrayW(IntPtr counter,uint format,ref uint bytes,out uint count,IntPtr buffer);
    [System.Runtime.InteropServices.DllImport("pdh.dll")]
    static extern uint PdhCloseQuery(IntPtr query);
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct GpuCounterItem { public IntPtr Name;public uint Status;public double Value; }
    void CloseGpu() {if(gpuQuery!=IntPtr.Zero)PdhCloseQuery(gpuQuery);gpuQuery=gpuCounter=IntPtr.Zero;}
    double? GpuSample() {
        try {
            if(gpuQuery==IntPtr.Zero) {
                if(PdhOpenQueryW(null,IntPtr.Zero,out gpuQuery)!=0)return null;
                if(PdhAddEnglishCounterW(gpuQuery,@"\GPU Engine(*)\Utilization Percentage",IntPtr.Zero,out gpuCounter)!=0){CloseGpu();return null;}
                PdhCollectQueryData(gpuQuery);return null;
            }
            if(PdhCollectQueryData(gpuQuery)!=0)return null;
            uint size=0;
            if(PdhGetFormattedCounterArrayW(gpuCounter,0x200,ref size,out _,IntPtr.Zero)!=0x800007d2u || size==0 || size>4_000_000)return null;
            var buffer=System.Runtime.InteropServices.Marshal.AllocHGlobal((int)size);
            try {
                if(PdhGetFormattedCounterArrayW(gpuCounter,0x200,ref size,out uint count,buffer)!=0)return null;
                var itemSize=System.Runtime.InteropServices.Marshal.SizeOf<GpuCounterItem>();
                if(count>size/itemSize)return null;
                var engines=new Dictionary<string,double>();
                for(int i=0;i<count;i++) {
                    var item=System.Runtime.InteropServices.Marshal.PtrToStructure<GpuCounterItem>(IntPtr.Add(buffer,i*itemSize));
                    if(item.Status>1 || !double.IsFinite(item.Value) || item.Value<0)continue;
                    var name=System.Runtime.InteropServices.Marshal.PtrToStringUni(item.Name)??"";
                    var keyAt=name.IndexOf("_luid_",StringComparison.OrdinalIgnoreCase);
                    if(keyAt<0)continue;
                    var engine=name[keyAt..];
                    engines[engine]=engines.GetValueOrDefault(engine)+item.Value;
                }
                return engines.Count==0?null:Math.Clamp(engines.Values.Max(),0,100);
            } finally {System.Runtime.InteropServices.Marshal.FreeHGlobal(buffer);}
        } catch {CloseGpu();return null;}
    }
    (double? Rx,double? Tx) NetworkSample() {
        var now=System.Diagnostics.Stopwatch.GetTimestamp()/(double)System.Diagnostics.Stopwatch.Frequency;
        var elapsed=now-lastNetAt;double rx=0,tx=0;bool sampled=false;
        var next=new Dictionary<string,(long Rx,long Tx)>();
        try {
            foreach(var nic in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()) {
                if(nic.OperationalStatus!=System.Net.NetworkInformation.OperationalStatus.Up || nic.NetworkInterfaceType==System.Net.NetworkInformation.NetworkInterfaceType.Loopback || nic.NetworkInterfaceType==System.Net.NetworkInformation.NetworkInterfaceType.Tunnel)continue;
                try {
                    var stats=nic.GetIPStatistics();var current=(Rx:stats.BytesReceived,Tx:stats.BytesSent);
                    next[nic.Id]=current;
                    if(elapsed>0 && lastNet.TryGetValue(nic.Id,out var previous) && current.Rx>=previous.Rx && current.Tx>=previous.Tx) {
                        sampled=true;rx+=(current.Rx-previous.Rx)/elapsed;tx+=(current.Tx-previous.Tx)/elapsed;
                    }
                } catch {}
            }
        } catch {}
        lastNet=next;lastNetAt=now;
        return sampled?(rx,tx):(null,null);
    }
    static bool ValidPowerAction(string? action)=>action is "lock" or "sleep" or "restart";
    async Task ReceivePower(Link session,JsonElement message) {
        if(!message.TryGetProperty("id",out var requestId) || requestId.ValueKind!=JsonValueKind.String || requestId.GetString() is not string id || !Guid.TryParse(id,out _))return;
        var action=message.TryGetProperty("action",out var a)&&a.ValueKind==JsonValueKind.String?a.GetString():null;
        var accepted=featureReady && inputActive && link==session && powerShare.Checked && !sessionLocked && ValidPowerAction(action);
        await session.Send(new {type="power-result",id,accepted});
        if(!accepted || link!=session || !inputActive || !powerShare.Checked || sessionLocked)return;
        try {
            if(action=="lock")LockWorkStation();
            else if(action=="sleep")SetSuspendState(false,false,false);
            else if(action=="restart")System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo {FileName=Path.Combine(Environment.SystemDirectory,"shutdown.exe"),Arguments="/r /t 0",UseShellExecute=false,CreateNoWindow=true});
        } catch(Exception e) {Diagnostics.Write("power-request-failed",exception:e);}
    }
    readonly Button sendFileButton = new(), saveFileButton = new(), discardFileButton = new();
    readonly Label transferLabel = new();
    readonly Button prepareDragButton=new(),dragHandle=new();
    string? preparedDragPath;
    Link? preparedDragSession;
    Guid? dragToken;
    void CancelPreparedDrag() {
        preparedDragPath=null;preparedDragSession=null;dragToken=null;input?.CancelFileDrag();
        dragHandle.Text="Drag prepared file across edge";dragHandle.Enabled=false;
    }
    void PrepareDragFile(string path,Link? expectedSession=null) {
        if(!featureReady || !inputActive || !filesShare.Checked || !peerFiles || link is not Link session || expectedSession!=null && session!=expectedSession)return;
        try {
            if(!File.Exists(path) || !ValidFileName(Path.GetFileName(path)) || new FileInfo(path).Length>MaxFileBytes) {UpdateTransfer("Choose a regular file up to 2 MB.");return;}
            preparedDragPath=path;preparedDragSession=session;dragToken=null;dragHandle.Text="Drag: "+Path.GetFileName(path);dragHandle.Enabled=true;
            UpdateTransfer("Hold the drag handle, cross the connected edge, then release.");
        }catch{UpdateTransfer("Could not prepare file.");}
    }
    void ChooseDragFile() {
        if(!prepareDragButton.Enabled || link is not Link session)return;
        using var dialog=new OpenFileDialog{Multiselect=false,CheckFileExists=true,Title="Prepare file for edge drag"};
        if(dialog.ShowDialog(this)==DialogResult.OK && link==session)PrepareDragFile(dialog.FileName,session);
    }
    async void CompleteFileDrag(Guid token) {
        if(dragToken!=token || preparedDragPath is not string path || preparedDragSession is not Link session || link!=session || !inputActive || !filesShare.Checked || !peerFiles)return;
        CancelPreparedDrag();await SendFile(path,session);
    }
    const int MaxFileBytes=2_000_000,MaxImageBytes=45_000;
    bool peerFiles,peerImages,sendingFile;
    volatile bool sessionLocked;
    volatile bool inputActive;
    volatile bool inputModeSpecified;
    void SetInputActive(Link session,bool active) {
        if(link!=session || sessionLocked)return;
        inputModeSpecified=true;inputActive=active;
        input?.SetConnected(active);UpdateTransfer();
        if(!active) {ClearRemoteInputs();ClearTransfers();ResetNotifications();StopAudio();SetStatus("Connected · standby (input stays local)");}
        else {SetStatus("Connected · active PC");_=SendPeerState(session);SendFeatures();}
    }
    string? receivedName;
    byte[]? receivedBytes;
    sealed class IncomingFile(string id,string name,int size) {
        public string Id=id,Name=name; public int Size=size;
        public MemoryStream Data=new(); public DateTime Updated=DateTime.UtcNow;
    }
    IncomingFile? pendingFile;
    static bool ReservedDeviceName(string name) { var stem=name.Split('.')[0].TrimEnd().ToUpperInvariant(); return stem is "CON" or "PRN" or "AUX" or "NUL" or "CONIN$" or "CONOUT$" || (stem.Length==4 && (stem.StartsWith("COM")||stem.StartsWith("LPT")) && "123456789¹²³".Contains(stem[3])); }
    static bool ValidFileName(string name) => !string.IsNullOrWhiteSpace(name) && name!="." && name!=".." &&
        System.Text.Encoding.UTF8.GetByteCount(name)<=180 &&
        !ReservedDeviceName(name) && name.IndexOfAny(Path.GetInvalidFileNameChars())<0 && name==Path.GetFileName(name) && !name.EndsWith('.') && !name.EndsWith(' ');
    static bool ValidPng(byte[] data) {
        if(data.Length<24 || data.Length>MaxImageBytes || !data.AsSpan(0,8).SequenceEqual(new byte[]{137,80,78,71,13,10,26,10}))return false;
        uint w=System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(data.AsSpan(16,4));
        uint h=System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(data.AsSpan(20,4));
        return w is >0 and <=2048 && h is >0 and <=2048;
    }
    void UpdateTransfer(string? status=null) {
        if(status!=null)transferLabel.Text=status;
        sendFileButton.Enabled=featureReady && inputActive && filesShare.Checked && peerFiles && !sendingFile;
        saveFileButton.Enabled=discardFileButton.Enabled=receivedBytes!=null;
        prepareDragButton.Enabled=sendFileButton.Enabled;dragHandle.Enabled=sendFileButton.Enabled && preparedDragPath!=null;
    }
    void ClearTransfers() {
        CancelPreparedDrag();pendingFile?.Data.Dispose();pendingFile=null;receivedName=null;receivedBytes=null;UpdateTransfer("");
    }
    async void ChooseFile() {
        if(!sendFileButton.Enabled || link is not Link session)return;
        using var dialog=new OpenFileDialog {Multiselect=false,CheckFileExists=true,Title="Send file to Mac"};
        if(dialog.ShowDialog(this)==DialogResult.OK && link==session)await SendFile(dialog.FileName,session);
    }
    async Task SendFile(string path,Link? expectedSession=null) {
        if(!featureReady || !inputActive || !filesShare.Checked || !peerFiles || sendingFile || link is not Link session || expectedSession!=null && session!=expectedSession)return;
        var name=Path.GetFileName(path);
        if(!ValidFileName(name))return;
        sendingFile=true;UpdateTransfer("Preparing file...");
        try {
            byte[] data;
            using(var stream=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read)) {
                if(stream.Length>MaxFileBytes) {UpdateTransfer("Choose a file up to 2 MB.");return;}
                data=new byte[(int)stream.Length];await stream.ReadExactlyAsync(data);
            }
            if(link!=session || !featureReady || !inputActive || !filesShare.Checked || !peerFiles)return;
            var id=Guid.NewGuid().ToString();
            await session.Send(new {type="file-start",id,name,size=data.Length});
            for(int offset=0;offset<data.Length;offset+=24000) {
                if(link!=session || !featureReady || !inputActive || !filesShare.Checked || !peerFiles)return;
                await session.Send(new {type="file-chunk",id,offset,data=Convert.ToBase64String(data,offset,Math.Min(24000,data.Length-offset))});
                await Task.Delay(35);
            }
            if(link==session && featureReady && inputActive && filesShare.Checked && peerFiles) {
                await session.Send(new {type="file-end",id});UpdateTransfer("Sent to Mac; awaiting save.");
            }
        } catch {UpdateTransfer("Could not send file.");}
        finally {sendingFile=false;UpdateTransfer();}
    }
    void SaveReceived() {
        if(receivedName==null || receivedBytes==null)return;
        var data=receivedBytes;var session=link;
        using var dialog=new SaveFileDialog {FileName=receivedName,OverwritePrompt=true,Title="Save file received from Mac"};
        if(dialog.ShowDialog(this)!=DialogResult.OK || link!=session || !filesShare.Checked || !ReferenceEquals(data,receivedBytes))return;
        try {File.WriteAllBytes(dialog.FileName,data);receivedName=null;receivedBytes=null;UpdateTransfer("File saved.");}
        catch {UpdateTransfer("Could not save file.");}
    }
    void ReceiveFile(JsonElement message,string type) {
        if(!filesShare.Checked || !peerFiles || !message.TryGetProperty("id",out var i) || i.ValueKind!=JsonValueKind.String || i.GetString() is not string id || !Guid.TryParse(id,out _))return;
        if(type=="file-start") {
            if(pendingFile!=null || receivedBytes!=null || !message.TryGetProperty("name",out var n) || n.ValueKind!=JsonValueKind.String || n.GetString() is not string name || !ValidFileName(name) || !message.TryGetProperty("size",out var z) || z.ValueKind!=JsonValueKind.Number || !z.TryGetInt32(out var size) || size<0 || size>MaxFileBytes)return;
            pendingFile=new(id,name,size);UpdateTransfer("Receiving file...");
        } else if(type=="file-chunk" && pendingFile is IncomingFile f && f.Id==id) {
            if(!message.TryGetProperty("offset",out var o) || o.ValueKind!=JsonValueKind.Number || !o.TryGetInt32(out var offset) || offset!=f.Data.Length || !message.TryGetProperty("data",out var d) || d.ValueKind!=JsonValueKind.String || d.GetString() is not string encoded || encoded.Length>32000)return;
            try {
                var data=Convert.FromBase64String(encoded);
                if(data.Length==0 || data.Length>24000 || f.Data.Length+data.Length>f.Size)return;
                f.Data.Write(data);f.Updated=DateTime.UtcNow;
            }catch {}
        } else if(type=="file-end" && pendingFile is IncomingFile complete && complete.Id==id) {
            pendingFile=null;
            using(complete.Data) {
                if(complete.Data.Length!=complete.Size){UpdateTransfer("Incomplete file discarded.");return;}
                receivedBytes=complete.Data.ToArray();receivedName=complete.Name;UpdateTransfer("Received: "+complete.Name);
            }
        }
    }
    readonly System.Windows.Forms.Timer featureTimer = new() { Interval=1000 };
    bool featureReady, peerClipboard, clipboardBaseline, peerBattery;
    int? macBattery;
    NotifyIcon? connectionTray;
    uint lastClipboardSequence;
    ulong lastIdle,lastKernel,lastUser;
    int featureTicks;
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetClipboardSequenceNumber();
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern bool GetSystemTimes(out long idle,out long kernel,out long user);
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct MemoryStatus {
        public uint Length,Load;
        public ulong TotalPhysical,AvailablePhysical,TotalPage,AvailablePage,TotalVirtual,AvailableVirtual,AvailableExtended;
    }
    [System.Runtime.InteropServices.DllImport("kernel32.dll",SetLastError=true)]
    static extern bool GlobalMemoryStatusEx(ref MemoryStatus status);
    string FeatureFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ScreenBridge","features.json");
    static void WriteSettings(string path,string value){var temp=path+".tmp";File.WriteAllText(temp,value);File.Move(temp,path,true);}
    void SaveFeatures() {
        try { Directory.CreateDirectory(Path.GetDirectoryName(FeatureFile)!); WriteSettings(FeatureFile,JsonSerializer.Serialize(new {clipboard=clipboardShare.Checked,stats=statsShare.Checked,files=filesShare.Checked,power=powerShare.Checked,audio=audioShare.Checked,notifications=notificationShare.Checked})); } catch {}
    }
    void LoadFeatures() {
        try { using var doc=JsonDocument.Parse(File.ReadAllText(FeatureFile)); clipboardShare.Checked=doc.RootElement.TryGetProperty("clipboard",out var c)&&c.ValueKind==JsonValueKind.True; statsShare.Checked=doc.RootElement.TryGetProperty("stats",out var t)&&t.ValueKind==JsonValueKind.True; filesShare.Checked=doc.RootElement.TryGetProperty("files",out var f)&&f.ValueKind==JsonValueKind.True;powerShare.Checked=doc.RootElement.TryGetProperty("power",out var pw)&&pw.ValueKind==JsonValueKind.True;audioShare.Checked=doc.RootElement.TryGetProperty("audio",out var au)&&au.ValueKind==JsonValueKind.True;notificationShare.Checked=doc.RootElement.TryGetProperty("notifications",out var no)&&no.ValueKind==JsonValueKind.True; } catch {}
    }
    void SendFeatures() {
        if(featureReady && link is Link current) SendFeatures(current);
    }
    void SendFeatures(Link target) {
        if(target==link) _=target.Send(new {type="features",clipboard=clipboardShare.Checked,stats=statsShare.Checked,images=clipboardShare.Checked,files=filesShare.Checked,power=powerShare.Checked,audio=audioShare.Checked,workspace=true,presentation=true,presentationDesktop=true,notifications=notificationShare.Checked && notificationPackageSupported && notificationPermissionGranted,notificationsStatus=NotificationCapabilityStatus});
    }
    void ResetFeatures() {
        ClosePresentation("Connection ended",false);
        inputActive=false;inputModeSpecified=false;peerNotifications=false;peerPresentation=false;peerPresentationDesktop=false;ResetNotifications();temperatures=[];lastTemperature=DateTime.MinValue;StopAudio();peerAudio=false;CloseGpu();lastNet.Clear();lastNetAt=0;peerNowPlaying=false;macTrack="";featureReady=false; peerFiles=false;peerImages=false;ClearTransfers(); peerClipboard=false; peerBattery=false; macBattery=null; clipboardBaseline=false; featureTicks=0; lastIdle=lastKernel=lastUser=0; UpdateTray();
    }
    void UpdateTray() {
        if(nowPlayingItem!=null){nowPlayingItem.Visible=featureReady && peerNowPlaying;nowPlayingItem.Text=string.IsNullOrEmpty(macTrack)?"Mac: Not playing":macTrack;}
        if(connectionTray!=null) connectionTray.Text=featureReady ? (macBattery.HasValue ? $"Computer Connect: Connected | Mac battery {macBattery.Value}%" : "Computer Connect: Connected") : "Computer Connect: Waiting for Mac";
    }
    void FeatureTick() {
        if(!featureReady || !inputActive || link is not Link current)return;
        UpdateAudio();
        if(notificationPackageSupported && notificationPermissionGranted && notificationShare.Checked && peerNotifications)_=PollNotifications(current);
        if(pendingFile is IncomingFile file && DateTime.UtcNow-file.Updated>TimeSpan.FromSeconds(15)){file.Data.Dispose();pendingFile=null;UpdateTransfer("Incomplete file discarded.");}
        if(clipboardShare.Checked && peerClipboard) {
            try {
                var sequence=GetClipboardSequenceNumber();
                if(!clipboardBaseline) { lastClipboardSequence=sequence; clipboardBaseline=true; }
                else if(sequence!=lastClipboardSequence) {
                    lastClipboardSequence=sequence;
                    var data=Clipboard.GetDataObject();
                    if(data!=null && !data.GetDataPresent(DataFormats.FileDrop) && !data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing") && !data.GetDataPresent("CanIncludeInClipboardHistory") && !data.GetDataPresent("CanUploadToCloudClipboard")) {
                        if(peerImages && Clipboard.ContainsImage()) {
                            using var image=Clipboard.GetImage();
                            if(image!=null && image.Width<=2048 && image.Height<=2048) {
                                using var png=new MemoryStream();image.Save(png,System.Drawing.Imaging.ImageFormat.Png);
                                if(png.Length<=MaxImageBytes)_=current.Send(new {type="clipboard-image",data=Convert.ToBase64String(png.ToArray())});
                            }
                        } else if(data.GetDataPresent(DataFormats.UnicodeText) && data.GetData(DataFormats.UnicodeText) is string text && !string.IsNullOrEmpty(text) && System.Text.Encoding.UTF8.GetByteCount(text)<=8000)
                            _=current.Send(new {type="clipboard-text",text});
                    }
                }
            } catch {}
        } else clipboardBaseline=false;
        if(statsShare.Checked && ++featureTicks%3==0) {
            try {
                if(!GetSystemTimes(out var idle,out var kernel,out var user))return;
                var i=(ulong)idle;var k=(ulong)kernel;var u=(ulong)user;
                var total=(k-lastKernel)+(u-lastUser);
                var cpu=lastKernel==0||total==0 ? 0 : 100*Math.Clamp(1-(i-lastIdle)/(double)total,0,1);
                lastIdle=i;lastKernel=k;lastUser=u;
                var memory=new MemoryStatus{Length=(uint)System.Runtime.InteropServices.Marshal.SizeOf<MemoryStatus>()};
                if(GlobalMemoryStatusEx(ref memory)) {var net=NetworkSample();var gpu=GpuSample();UpdateTemperatures();_=current.Send(new {type="computer-stats",cpu,ram=memory.Load,rx=net.Rx,tx=net.Tx,gpu,temperatures});}
            } catch {}
        }
    }
    void ReceiveFeature(Link session,JsonElement message) {
        if(link!=session || !featureReady || sessionLocked)return;
        var type=message.GetProperty("type").GetString();
        if(type=="input-active") {
            if(message.TryGetProperty("active",out var active) && active.ValueKind is JsonValueKind.True or JsonValueKind.False)SetInputActive(session,active.GetBoolean());
            return;
        }
        if(!inputActive && type!="features")return;
        if(type=="features") {
            peerClipboard=message.TryGetProperty("clipboard",out var c)&&c.ValueKind==JsonValueKind.True;
            var wantNotifications=message.TryGetProperty("notifications",out var n)&&n.ValueKind==JsonValueKind.True;
            if(wantNotifications!=peerNotifications){peerNotifications=wantNotifications;ResetNotifications();}
            peerAudio=message.TryGetProperty("audio",out var au)&&au.ValueKind==JsonValueKind.True;
            UpdateAudio();
            peerNowPlaying=message.TryGetProperty("nowPlaying",out var np)&&np.ValueKind==JsonValueKind.True;
            if(!peerNowPlaying)macTrack="";
            peerImages=message.TryGetProperty("images",out var im)&&im.ValueKind==JsonValueKind.True;
            peerFiles=message.TryGetProperty("files",out var f)&&f.ValueKind==JsonValueKind.True;
            if(!peerFiles)ClearTransfers();
            UpdateTransfer();
            peerBattery=message.TryGetProperty("battery",out var b)&&b.ValueKind==JsonValueKind.True;
            peerPresentation=message.TryGetProperty("presentation",out var presentationFlag)&&presentationFlag.ValueKind==JsonValueKind.True;
            peerPresentationDesktop=message.TryGetProperty("presentationDesktop",out var desktopPresentationFlag)&&desktopPresentationFlag.ValueKind==JsonValueKind.True;
            if(peerPresentation && link==session) _=session.Send(new {type="presentation-displays",ids=windowsDisplays.Select(display=>display.Id).ToArray()});
            if(!peerPresentation){peerPresentationDesktop=false;ClosePresentation("Presentation is unavailable",false);}
            if(!peerBattery)macBattery=null;
            UpdateTray();
            clipboardBaseline=false;
        } else if(type=="power-request") {
            _=ReceivePower(session,message);
        } else if(type=="mac-now-playing" && peerNowPlaying) {
            if(message.TryGetProperty("title",out var t1)&&t1.ValueKind==JsonValueKind.String && t1.GetString() is string title && title.Length<=200 &&
               message.TryGetProperty("artist",out var a1)&&a1.ValueKind==JsonValueKind.String && a1.GetString() is string artist && artist.Length<=200) {
                macTrack=string.IsNullOrWhiteSpace(title)?"":("Mac: "+title.Replace("&","&&")+(string.IsNullOrWhiteSpace(artist)?"":" - "+artist.Replace("&","&&")));
                UpdateTray();
            }
        } else if(type is "file-start" or "file-chunk" or "file-end") {
            ReceiveFile(message,type);
        } else if(type=="clipboard-image" && clipboardShare.Checked && peerClipboard && peerImages && message.TryGetProperty("data",out var img) && img.ValueKind==JsonValueKind.String && img.GetString() is string encoded && encoded.Length<=60000) {
            try {
                var bytes=Convert.FromBase64String(encoded);
                if(!ValidPng(bytes))return;
                using var stream=new MemoryStream(bytes);using var image=Image.FromStream(stream,true,true);using var bitmap=new Bitmap(image);
                Clipboard.SetImage(bitmap);lastClipboardSequence=GetClipboardSequenceNumber();clipboardBaseline=true;
            } catch {}
        } else if(type=="mac-battery" && peerBattery && message.TryGetProperty("percent",out var p) && p.TryGetInt32(out var percent) && percent is >=0 and <=100) {
            macBattery=percent;UpdateTray();
        } else if(type=="clipboard-text" && clipboardShare.Checked && peerClipboard &&
                  message.TryGetProperty("text",out var t)&&t.ValueKind==JsonValueKind.String && t.GetString() is string text &&
                  text.Length>0 && System.Text.Encoding.UTF8.GetByteCount(text)<=8000) {
            try { Clipboard.SetText(text,TextDataFormat.UnicodeText); lastClipboardSequence=GetClipboardSequenceNumber(); clipboardBaseline=true; } catch {}
        }
    }
    void ReceivePresentationOffer(Link session,JsonElement message) {
        if(link!=session || !featureReady || sessionLocked || !peerPresentation || presentationViewers.Count>=8) {
            _=session.Send(new {type="presentation-close",id=message.TryGetProperty("id",out var rejectedId)?rejectedId.GetString():""});
            return;
        }
        var offer=PresentationOffer.Parse(message);
        if(offer==null) {
            if(message.TryGetProperty("id",out var badId) && badId.ValueKind==JsonValueKind.String)_=session.Send(new {type="presentation-close",id=badId.GetString()});
            SetStatus("A shared screen offer was invalid.",true);return;
        }
        string? targetMonitor=offer.Mode=="display" ? (windowsDisplays.Any(d=>d.Id==offer.Monitor)?offer.Monitor:Screen.PrimaryScreen?.DeviceName) : null;
        if(offer.Mode=="display" && presentationViewers.Values.Any(v=>v.Mode=="display" && v.Monitor==targetMonitor)) {
            _=session.Send(new {type="presentation-close",id=offer.Id});CryptographicOperations.ZeroMemory(offer.Key);
            SetStatus("That Windows display already has a shared screen open.",true);return;
        }
        var prompt=offer.Input
            ? $"Open \"{offer.Name}\" from your Mac?\n\nYes: view and control it\nNo: view only\nCancel: decline"
            : $"Open \"{offer.Name}\" from your Mac?\n\nYou can view this screen, but control is disabled.";
        var choice=MessageBox.Show(this,prompt,"Computer Connect",MessageBoxButtons.YesNoCancel,MessageBoxIcon.Question,MessageBoxDefaultButton.Button3);
        if(choice==DialogResult.Cancel || choice==DialogResult.None) {
            _=session.Send(new {type="presentation-close",id=offer.Id});
            CryptographicOperations.ZeroMemory(offer.Key);
            return;
        }
        bool allowInput=offer.Input && choice==DialogResult.Yes;
        var viewer=new PresentationViewerForm(offer with {Monitor=targetMonitor},allowInput,payload=>{if(link==session)_=session.Send(payload);});
        if(!presentation.Register(offer,viewer.ShowFrame,reason=>UI(()=>{
            if(presentationViewers.Remove(offer.Id,out var entry))entry.Viewer.CloseFromPeer();
        }))) {
            viewer.Dispose();CryptographicOperations.ZeroMemory(offer.Key);
            _=session.Send(new {type="presentation-close",id=offer.Id});
            return;
        }
        presentationViewers[offer.Id]=(viewer,session,offer.Mode,targetMonitor);
        viewer.UserClosed+=()=>{
            if(!presentationViewers.Remove(offer.Id))return;
            _=session.Send(new {type="presentation-close",id=offer.Id});
            presentation.Close(offer.Id,"Viewer closed");
        };
        viewer.Show(this);
        _=session.Send(new {type="presentation-ready",id=offer.Id,input=allowInput});
    }
    void ClosePresentation(string reason,bool notifyPeer) {
        var entries=presentationViewers.ToArray();presentationViewers.Clear();
        foreach(var pair in entries) {
            pair.Value.Viewer.CloseFromPeer();
            if(notifyPeer && link==pair.Value.Session)_=pair.Value.Session.Send(new {type="presentation-close",id=pair.Key});
            presentation.Close(pair.Key,reason);
        }
        if(entries.Length==0)presentation.CloseAll(reason);
        CloseOutgoingPresentations(reason,notifyPeer);
    }
    void ReceivePresentationClose(Link session,JsonElement message) {
        if(link!=session || !message.TryGetProperty("id",out var idValue) || idValue.ValueKind!=JsonValueKind.String)return;
        var id=idValue.GetString();if(id==null)return;
        if(presentationViewers.Remove(id,out var entry)) {
            entry.Viewer.CloseFromPeer();presentation.Close(id,"Mac closed the shared screen");
        }
        CloseOutgoingPresentation(id,"Mac closed the shared window",false);
    }

    async void ShareWindowToMac() {
        if(link is not Link session || !featureReady || !peerPresentation || sessionLocked) {
            MessageBox.Show(this,"Connect to your Mac first, then try again.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return;
        }
        if(pairedPeerAddress==null || outgoingPresentations.Count>=4) {
            MessageBox.Show(this,pairedPeerAddress==null?"The paired Mac address is unavailable. Reconnect first.":"You can share up to four windows at once.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return;
        }
        var selected=WindowPickerDialog.Pick(this);if(selected==null)return;
        var choice=MessageBox.Show(this,$"Share \"{selected.Title}\" with your Mac?\n\nYes: allow mouse and keyboard control\nNo: share view only\nCancel: stop\n\nSome protected or accelerated apps may appear blank.","Computer Connect",MessageBoxButtons.YesNoCancel,MessageBoxIcon.Question,MessageBoxDefaultButton.Button3);
        if(choice is DialogResult.Cancel or DialogResult.None)return;
        bool requestInput=choice==DialogResult.Yes;
        // Modal dialogs pump messages; the peer may disconnect or the Mac may lock while consent is open.
        if(link!=session || !featureReady || !peerPresentation || sessionLocked || pairedPeerAddress is not IPAddress peer) {
            SetStatus("The Mac connection changed before sharing could start.",true);return;
        }
        var capture=new PresentationCaptureSession(peer,selected);
        await BeginOutgoingPresentation(capture,session,capture.OfferMessage(requestInput));
    }
    async void ShareDisplaysToMac() {
        if(link is not Link session || !featureReady || !peerPresentation || sessionLocked) {
            MessageBox.Show(this,"Connect to your Mac first, then try again.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return;
        }
        if(!peerPresentationDesktop) {
            MessageBox.Show(this,"Full-display sharing needs a newer Notchscape connection. Update Notchscape, reconnect, and try again.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return;
        }
        var selected=DisplayPickerDialog.Pick(this);if(selected is null)return;
        if(pairedPeerAddress is null || outgoingPresentations.Count+selected.Count>4) {
            MessageBox.Show(this,pairedPeerAddress is null?"The paired Mac address is unavailable. Reconnect first.":"You can share up to four windows or displays at once.","Computer Connect",MessageBoxButtons.OK,MessageBoxIcon.Information);return;
        }
        string names=string.Join("\n",selected.Select((item,index)=>$"{index+1}. {item.Screen.DeviceName} ({item.Screen.Bounds.Width} × {item.Screen.Bounds.Height})"));
        var choice=MessageBox.Show(this,$"Share these display(s) with your Mac?\n\n{names}\n\nYes: allow mouse and keyboard control\nNo: share view only\nCancel: stop","Computer Connect",MessageBoxButtons.YesNoCancel,MessageBoxIcon.Question,MessageBoxDefaultButton.Button3);
        if(choice is DialogResult.Cancel or DialogResult.None)return;
        bool requestInput=choice==DialogResult.Yes;
        if(link!=session || !featureReady || !peerPresentation || !peerPresentationDesktop || sessionLocked || pairedPeerAddress is not IPAddress peer) {
            SetStatus("The Mac connection changed before sharing could start.",true);return;
        }
        string? group=selected.Count==2?Guid.NewGuid().ToString("D"):null;
        for(int index=0;index<selected.Count;index++) {
            var capture=new PresentationCaptureSession(peer,selected[index].Screen,index,group,selected.Count);
            await BeginOutgoingPresentation(capture,session,capture.DesktopOfferMessage(requestInput));
        }
    }
    async Task BeginOutgoingPresentation(PresentationCaptureSession capture,Link session,object offer) {
        outgoingPresentations[capture.Id]=capture;
        capture.Ended+=(ended,reason)=>UI(()=>{
            if(outgoingPresentations.TryGetValue(ended.Id,out var current) && ReferenceEquals(current,ended))
                CloseOutgoingPresentation(ended.Id,reason,true);
        });
        try {await session.Send(offer);_ = ExpirePendingPresentation(capture,session);}
        catch {CloseOutgoingPresentation(capture.Id,"Could not offer window",false);SetStatus("Could not share that window.",true);}
    }
    async Task ExpirePendingPresentation(PresentationCaptureSession capture,Link session) {
        await Task.Delay(TimeSpan.FromSeconds(20));
        UI(()=>{
            if(link==session && outgoingPresentations.TryGetValue(capture.Id,out var current) && ReferenceEquals(current,capture) && !capture.IsStreaming) {
                CloseOutgoingPresentation(capture.Id,"No response from Mac",true);
                SetStatus("The Mac did not accept the shared window.",true);
            }
        });
    }
    void ReceivePresentationReady(Link session,JsonElement message) {
        if(link!=session || !message.TryGetProperty("id",out var idValue) || idValue.ValueKind!=JsonValueKind.String)return;
        var id=idValue.GetString();if(id==null || !outgoingPresentations.TryGetValue(id,out var capture))return;
        bool allowInput=capture.InputPermitted;
        if(message.TryGetProperty("input",out var inputValue))allowInput=inputValue.ValueKind==JsonValueKind.True && capture.InputPermitted;
        capture.Start(allowInput);
    }
    void ReceivePresentationInput(Link session,JsonElement message) {
        if(link!=session || !message.TryGetProperty("id",out var idValue) || idValue.ValueKind!=JsonValueKind.String)return;
        var id=idValue.GetString();if(id!=null && outgoingPresentations.TryGetValue(id,out var capture))capture.HandleInput(message);
    }
    void CloseOutgoingPresentation(string id,string reason,bool notifyPeer) {
        if(!outgoingPresentations.Remove(id,out var capture))return;
        capture.Dispose();
        if(notifyPeer && link is Link session)_=session.Send(new {type="presentation-close",id});
        Diagnostics.Write("presentation-capture-closed",$"id={id};reason={reason}");
    }
    void CloseOutgoingPresentations(string reason,bool notifyPeer) {
        foreach(var id in outgoingPresentations.Keys.ToArray())CloseOutgoingPresentation(id,reason,notifyPeer);
    }

    readonly ReadonlyField pairing = new();
    readonly RemoteInputBuffer<Link> remoteInputBuffer = new();
    readonly SemaphoreSlim remoteInputSerial = new(1, 1);
    readonly BridgeDisplay[] windowsDisplays = EnumerateLocalDisplays();
    BridgeDisplay[] macDisplays = [];
    readonly PresentationStreamListener presentation = new();
    readonly Dictionary<string,(PresentationViewerForm Viewer,Link Session,string Mode,string? Monitor)> presentationViewers=new(StringComparer.Ordinal);
    readonly Dictionary<string,PresentationCaptureSession> outgoingPresentations=new(StringComparer.Ordinal);
    bool peerPresentation,peerPresentationDesktop;
    IPAddress? pairedPeerAddress;
    InputBridge? input;
    TcpListener? listener;
    volatile Link? link;
    string pairingCode = PairingCode.Create();
    int failedPairingAttempts;
    DateTime cooldownUntilUtc = DateTime.MinValue;
    bool listening;
    UdpClient? discovery;
    byte[]? trustedKey;
    string TrustFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScreenBridge", "trusted.key");
    byte[] LoadTrust() {
        try {
            if (File.Exists(TrustFile)) {
                var saved = TrustProtection.Transform(File.ReadAllBytes(TrustFile), false);
                if (saved.Length == 32) return saved;
            }
        } catch (Exception e) { Diagnostics.Write("trust-load", exception:e); }
        var key = RandomNumberGenerator.GetBytes(32);
        Directory.CreateDirectory(Path.GetDirectoryName(TrustFile)!);
        File.WriteAllBytes(TrustFile, TrustProtection.Transform(key, true));
        return key;
    }
    async Task Discover(UdpClient socket) {
        try {
            while (listening && discovery == socket) {
                var packet = await socket.ReceiveAsync();
                if (System.Text.Encoding.ASCII.GetString(packet.Buffer) != "ScreenBridge-discover-v1") continue;
                var response = System.Text.Encoding.UTF8.GetBytes("ScreenBridge-v1|" + Environment.MachineName);
                await socket.SendAsync(response, response.Length, packet.RemoteEndPoint);
            }
        } catch (ObjectDisposedException) {} catch (Exception e) { Diagnostics.Write("discovery", exception:e); }
    }
    string StateFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScreenBridge", "layout.txt");
    string AppearanceFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScreenBridge", "appearance.txt");

    [System.Runtime.InteropServices.DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd,int attribute,ref int value,int size); public MainForm() {
        Theme.SetMode(ReadAppearanceMode());
        Theme.Changed += ApplyAppearance;
        SystemEvents.UserPreferenceChanged += OnSystemPreferenceChanged;
        SystemEvents.SessionSwitch += OnSessionSwitch;
        FormClosed += (_, _) => {
            Theme.Changed -= ApplyAppearance;
            SystemEvents.UserPreferenceChanged -= OnSystemPreferenceChanged;
            SystemEvents.SessionSwitch -= OnSessionSwitch;
        };
        SuspendLayout();
        Text = "Notchscape - Computer Connect";
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }
        ClientSize = new Size(948, 682);
        MinimumSize = new Size(964, 540);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Theme.Window;
        ForeColor = Theme.Text;
        Font = new Font("Segoe UI", 9.5f);
        FormBorderStyle = FormBorderStyle.Sizable;
        Shown += (_, _) => ApplyWindowAppearance();
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        DoubleBuffered = true;
        KeyPreview = true;
        ShowInTaskbar = false;
        var trayMenu = new ContextMenuStrip {Renderer=new ThemeMenuRenderer()};
        var tray = new NotifyIcon { Icon = Icon ?? SystemIcons.Application, Text = "Notchscape Computer Connect", Visible = true, ContextMenuStrip = trayMenu };
        connectionTray=tray; UpdateTray();
        bool exiting = false;
        void OpenWindow() { Show(); WindowState = FormWindowState.Normal; Activate(); }
        trayMenu.Items.Add("Open Computer Connect", null, (_, _) => OpenWindow());
        trayMenu.Items.Add("Return control to Windows",null,(_,_)=>input?.ReturnLocal(true));
        trayMenu.Items.Add("Pause / resume connection",null,(_,_)=>{if(listening)Stop();else Start();});
        nowPlayingItem=new ToolStripMenuItem("Mac: Not playing"){Enabled=false,Visible=false};
        trayMenu.Items.Add(nowPlayingItem);
        trayMenu.Items.Add("Quit Computer Connect", null, (_, _) => { exiting = true; Close(); });
        tray.DoubleClick += (_, _) => OpenWindow();
        Resize += (_, _) => { if (WindowState == FormWindowState.Minimized) Hide(); };
        FormClosing += (_, e) => { if (!exiting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); } };
        FormClosed += (_, _) => { tray.Visible = false; tray.Dispose(); trayMenu.Dispose(); };


        var sidebar = new Panel {
            Bounds = new Rectangle(12, 8, 184, 656), BackColor = Theme.Window,
            Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Bottom
        };
        Controls.Add(sidebar);
        sidebar.Controls.Add(new BrandMark { Bounds = new Rectangle(14, 20, 26, 26) });
        sidebar.Controls.Add(NewLabel("Notchscape", 12f, FontStyle.Bold, new Rectangle(49, 15, 125, 34), Theme.Text));
        var pages = new Panel[4];
        var nav = new ModernButton[4];
        string[] pageNames = ["Devices", "Connection", "Appearance", "Settings"];
        string[] glyphs = ["\uE7F4", "\uE968", "\uE790", "\uE713"];
        for (int i = 0; i < pages.Length; i++) {
            int index = i;
            pages[i] = new Panel {
                Bounds = new Rectangle(196, 0, 752, 616), BackColor = Theme.Window, Visible = false,
                Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Bottom | AnchorStyles.Right,
                AutoScroll = true
            };
            Controls.Add(pages[i]);
            nav[i] = new ModernButton {
                Text = pageNames[i], Bounds = new Rectangle(4, 72 + i * 43, 172, 39),
                Kind = ButtonKind.Navigation, NavigationIcon = glyphs[i]
            };
            nav[i].Click += (_, _) => ShowPage(index);
            sidebar.Controls.Add(nav[i]);
        }
        void ShowPage(int index) {
            for (int i = 0; i < pages.Length; i++) {
                pages[i].Visible = i == index;
                nav[i].IsCurrentPage = i == index;
                nav[i].AccessibleDescription = i == index ? "Current page" : null;
                nav[i].Invalidate();
            }
        }
        void LabelAt(Panel page, string label, float size, Rectangle bounds, bool bold = false) =>
            page.Controls.Add(NewLabel(label, size, bold ? FontStyle.Bold : FontStyle.Regular, bounds, bold ? Theme.Text : Theme.Muted));
        void Heading(Panel page, string title, string subtitle) {
            LabelAt(page, title, 23f, new Rectangle(30, 21, 680, 43), true);
            LabelAt(page, subtitle, 10f, new Rectangle(32, 65, 680, 30));
        }
        void GroupSettings(Panel page, int top, int height, params Control[] controls) {
            var card = new RoundedPanel { Bounds = new Rectangle(24, top, 704, height), Radius = 8 };
            foreach (var control in controls) {
                var location = control.Location;
                control.Location = new Point(location.X - card.Left, location.Y - card.Top);
                if (control.BackColor == Theme.Window) control.BackColor = Theme.Surface;
                card.Controls.Add(control);
            }
            page.Controls.Add(card);
        }
        statusPill.Bounds = new Rectangle(4, 614, 165, 32);
        statusPill.Anchor = AnchorStyles.Left | AnchorStyles.Bottom;
        sidebar.Controls.Add(statusPill);

        var devices = pages[0];
        Heading(devices, "Devices", "Arrange your displays and choose where the pointer crosses.");
        layout.Bounds = new Rectangle(32, 112, 688, 320);
        layout.WindowsDisplays = windowsDisplays;
        layout.SelectedWindowsDisplay = DefaultDisplay(windowsDisplays, Opposite(layout.Side));
        layout.Changed = (side, macDisplay, windowsDisplay, resetDefaults) =>
            SetBridgeLayout(side, macDisplay, windowsDisplay, true, false, resetDefaults);
        devices.Controls.Add(layout);
        LabelAt(devices, "Windows position", 11f, new Rectangle(32, 448, 260, 30), true);
        LabelAt(devices, "Choose the edge where your pointer crosses between computers.", 9f, new Rectangle(32, 480, 375, 38));
        position.Bounds = new Rectangle(420, 460, 300, 40);
        position.Changed = side => { layout.DualPortal=false; layout.Offset = .5; SetBridgeLayout(side, null, null, true, false, true); };
        devices.Controls.Add(position);
        dualZone.Text="Bottom-left half + left edge";
        dualZone.Bounds=new Rectangle(300,540,420,38);
        dualZone.ForeColor=Theme.Text;
        dualZone.BackColor=Theme.Window;
        dualZone.CheckedChanged += (_,_) => {
            if(layout.DualPortal==dualZone.Checked)return;
            layout.DualPortal=dualZone.Checked;
            if(layout.DualPortal) layout.Offset=.25;
            SetBridgeLayout(layout.DualPortal?Side.above:layout.Side,layout.SelectedMacDisplay,layout.SelectedWindowsDisplay,true);
        };
        devices.Controls.Add(dualZone);
        var local = new ModernButton { Text = "Return control to this PC", Kind = ButtonKind.Secondary, Bounds = new Rectangle(32, 540, 245, 38) };
        local.Click += (_, _) => input?.ReturnLocal(true);
        devices.Controls.Add(local);

        var connection = pages[1];
        Heading(connection, "Connection", "Pair your Mac with this Windows computer.");
        var addresses = Dns.GetHostAddresses(Dns.GetHostName())
            .Where(address => address.AddressFamily == AddressFamily.InterNetwork && !IPAddress.IsLoopback(address))
            .OrderBy(AddressPriority).Select(address => address.ToString()).Distinct().ToArray();
        LabelAt(connection, "Network address", 12f, new Rectangle(32, 115, 680, 32), true);
        var address = new ReadonlyField { Bounds = new Rectangle(32, 154, 688, 40), Value = addresses.FirstOrDefault() ?? "No local IPv4 address found" };
        connection.Controls.Add(address);
        LabelAt(connection, addresses.Length > 1 ? "Other addresses: " + string.Join("   ", addresses.Skip(1)) : "Use this address in Notchscape on your Mac.", 9f, new Rectangle(32, 199, 688, 40));
        LabelAt(connection, "Pairing code", 12f, new Rectangle(32, 256, 680, 32), true);
        pairing.Bounds = new Rectangle(32, 294, 486, 48);
        pairing.Value = pairingCode;
        connection.Controls.Add(pairing);
        copy.Text = "Copy code";
        copy.Kind = ButtonKind.Primary;
        copy.Bounds = new Rectangle(534, 294, 186, 48);
        copy.Click += (_, _) => {
            try { Clipboard.SetText(pairingCode); SetStatus("Pairing code copied"); }
            catch { SetStatus("Could not access the clipboard", true); }
        };
        connection.Controls.Add(copy);
        LabelAt(connection, "Enter the 10-character code on your Mac to connect securely.", 9f, new Rectangle(32, 350, 680, 32));
        listen.Text = "Stop listening";
        listen.Kind = ButtonKind.Secondary;
        listen.Bounds = new Rectangle(32, 410, 220, 40);
        listen.Click += (_, _) => { if (listening) Stop(); else Start(); };
        connection.Controls.Add(listen);
        var reset = new ModernButton { Text = "Generate new code", Kind = ButtonKind.Secondary, Bounds = new Rectangle(264, 410, 220, 40) };
        reset.Click += (_, _) => {
            link?.Dispose(); input?.ReturnLocal(false); failedPairingAttempts = 0;
            cooldownUntilUtc = DateTime.MinValue; RotatePairingCode();
            SetStatus("New pairing code created");
        };
        connection.Controls.Add(reset);
        var forget = new ModernButton { Text = "Forget trusted Mac", Kind = ButtonKind.Secondary, Bounds = new Rectangle(32, 468, 220, 40) };
        forget.Click += (_, _) => {
            if (MessageBox.Show(this, "Forget saved pairing credentials?", "Computer Connect", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
            link?.Dispose();
            try { File.Delete(TrustFile); trustedKey = LoadTrust(); RotatePairingCode(); SetStatus("Trusted pairing revoked"); }
            catch (Exception e) { SetStatus("Could not revoke pairing: " + e.Message, true); }
        };
        connection.Controls.Add(forget);
        var shareWindowButton=new ModernButton {Text="Share to Mac…",Kind=ButtonKind.Primary,Bounds=new Rectangle(264,468,220,40)};
        var shareMenu=new ContextMenuStrip();
        shareMenu.Items.Add("Share a window…",null,(_,_)=>ShareWindowToMac());
        shareMenu.Items.Add("Share display(s)…",null,(_,_)=>ShareDisplaysToMac());
        shareWindowButton.Click+=(_,_)=>shareMenu.Show(shareWindowButton,new Point(0,shareWindowButton.Height));
        connection.Controls.Add(shareWindowButton);

        GroupSettings(connection, 107, 136, connection.Controls.Cast<Control>().Where(control => control.Top is >= 115 and < 240).ToArray());
        GroupSettings(connection, 248, 144, connection.Controls.Cast<Control>().Where(control => control.Top is >= 256 and < 390).ToArray());
        GroupSettings(connection, 402, 114, listen, reset, forget, shareWindowButton);

        var appearancePage = pages[2];
        Heading(appearancePage, "Appearance", "Choose how Computer Connect looks.");
        LabelAt(appearancePage, "App theme", 11f, new Rectangle(42, 120, 255, 27), true);
        LabelAt(appearancePage, "Choose System to follow Windows, or select a theme.", 9.5f, new Rectangle(42, 149, 385, 28));
        appearance.Bounds = new Rectangle(475, 137, 230, 32);
        appearance.RefreshTheme();
        appearance.Changed = mode => { Theme.SetMode(mode); SaveAppearanceMode(mode); };
        appearancePage.Controls.Add(appearance);
        GroupSettings(appearancePage, 108, 84, appearancePage.Controls.Cast<Control>().Where(control => control.Top >= 108).ToArray());

        var settings = pages[3];
        settings.AutoScroll=true;settings.AutoScrollMinSize=new Size(0,790);
        Heading(settings, "Settings", "Input sharing and application information.");
        LabelAt(settings, "Emergency shortcut", 12f, new Rectangle(32, 115, 680, 30), true);
        LabelAt(settings, "Ctrl + Alt + Escape", 11f, new Rectangle(32, 151, 680, 34));
        LabelAt(settings, "Use this shortcut to return control to Windows immediately.", 9f, new Rectangle(32, 187, 680, 40));
        LabelAt(settings, "Privacy", 12f, new Rectangle(32, 260, 680, 30), true);
        LabelAt(settings, "Optional sharing is encrypted. Enable clipboard text on both computers.", 10f, new Rectangle(32, 298, 680, 40));
        clipboardShare.Text="Share clipboard text and small PNG images";
        clipboardShare.Bounds=new Rectangle(32,346,680,30);
        clipboardShare.ForeColor=Theme.Text;
        clipboardShare.BackColor=Theme.Window;
        statsShare.Text="Share CPU, RAM, GPU, network and available temperatures";
        statsShare.Bounds=new Rectangle(32,378,680,30);
        statsShare.ForeColor=Theme.Text;
        statsShare.BackColor=Theme.Window;
        LoadFeatures();
        clipboardShare.CheckedChanged+=(_,_)=>{clipboardBaseline=false;SaveFeatures();SendFeatures();};
        statsShare.CheckedChanged+=(_,_)=>{if(!statsShare.Checked){CloseGpu();lastNet.Clear();lastNetAt=0;}SaveFeatures();SendFeatures();};
        filesShare.Text="Allow file transfers (up to 2 MB)";
        filesShare.Bounds=new Rectangle(32,410,680,28);
        filesShare.ForeColor=Theme.Text;filesShare.BackColor=Theme.Window;
        filesShare.CheckedChanged+=(_,_)=>{if(!filesShare.Checked)ClearTransfers();SaveFeatures();SendFeatures();UpdateTransfer();};
        sendFileButton.Text="Send File...";saveFileButton.Text="Save Received...";discardFileButton.Text="Discard";
        sendFileButton.Bounds=new Rectangle(32,448,155,32);saveFileButton.Bounds=new Rectangle(197,448,155,32);discardFileButton.Bounds=new Rectangle(362,448,105,32);
        sendFileButton.Click+=(_,_)=>ChooseFile();saveFileButton.Click+=(_,_)=>SaveReceived();
        discardFileButton.Click+=(_,_)=>{receivedBytes=null;receivedName=null;UpdateTransfer("File discarded.");};
        transferLabel.Bounds=new Rectangle(32,484,680,27);transferLabel.ForeColor=Theme.Muted;transferLabel.AutoEllipsis=true;
        settings.Controls.AddRange([clipboardShare,statsShare,filesShare,sendFileButton,saveFileButton,discardFileButton,transferLabel]);
        settings.AllowDrop=true;
        settings.DragEnter+=(_,e)=>{e.Effect=sendFileButton.Enabled && e.Data?.GetDataPresent(DataFormats.FileDrop)==true ? DragDropEffects.Copy : DragDropEffects.None;};
        settings.DragDrop+=async (_,e)=>{if(e.Data?.GetData(DataFormats.FileDrop) is string[] paths && paths.Length==1)await SendFile(paths[0]);};
        UpdateTransfer();
        featureTimer.Tick+=(_,_)=>FeatureTick();featureTimer.Start();
        powerShare.Text="Allow Mac to lock, sleep or restart this Windows PC";
        powerShare.Bounds=new Rectangle(32,520,680,30);powerShare.ForeColor=Theme.Text;powerShare.BackColor=Theme.Window;
        powerShare.CheckedChanged+=(_,_)=>{SaveFeatures();SendFeatures();};
        settings.Controls.Add(powerShare);
        audioShare.Text="Stream Windows speaker audio to Mac (experimental)";
        audioShare.Bounds=new Rectangle(32,552,680,30);audioShare.ForeColor=Theme.Text;audioShare.BackColor=Theme.Window;
        audioShare.CheckedChanged+=(_,_)=>{SaveFeatures();SendFeatures();UpdateAudio();};
        settings.Controls.Add(audioShare);
        notificationShare.Text="Share new Windows notification titles and messages";
        notificationShare.Bounds=new Rectangle(32,584,680,30);notificationShare.ForeColor=Theme.Text;notificationShare.BackColor=Theme.Window;
        notificationShare.Enabled=notificationPackageSupported;
        notificationShare.CheckedChanged+=(_,_)=>EnableNotifications();
        notificationStatus.Bounds=new Rectangle(32,618,650,32);notificationStatus.ForeColor=Theme.Muted;
        notificationStatus.Text=!notificationPackageSupported?"Notification sharing requires a packaged Windows build with notification-listener capability.":notificationPermissionGranted?"Ready; only new notifications will be shared.":notificationShare.Checked?"Notification access is not enabled; toggle off and on to request access.":"Notification sharing off.";
        settings.Controls.AddRange([notificationShare,notificationStatus]);
        prepareDragButton.Text="Prepare File for Edge Drag...";
        prepareDragButton.Bounds=new Rectangle(32,660,230,32);
        prepareDragButton.Click+=(_,_)=>ChooseDragFile();
        prepareDragButton.AllowDrop=true;
        prepareDragButton.DragEnter+=(_,e)=>{e.Effect=prepareDragButton.Enabled && e.Data?.GetDataPresent(DataFormats.FileDrop)==true?DragDropEffects.Copy:DragDropEffects.None;};
        prepareDragButton.DragDrop+=(_,e)=>{if(e.Data?.GetData(DataFormats.FileDrop) is string[] paths && paths.Length==1)PrepareDragFile(paths[0]);};
        dragHandle.Text="Drag prepared file across edge";dragHandle.Bounds=new Rectangle(272,660,385,32);dragHandle.Enabled=false;
        dragHandle.Cursor=Cursors.SizeAll;
        dragHandle.MouseDown+=(_,e)=>{if(e.Button==MouseButtons.Left && preparedDragPath!=null && dragHandle.Enabled){dragToken=Guid.NewGuid();input?.ArmFileDrag(dragToken.Value);}};
        settings.Controls.AddRange([prepareDragButton,dragHandle]);
        UpdateTransfer();
        GroupSettings(settings, 107, 122, settings.Controls.Cast<Control>().Where(control => control.Top is >= 115 and < 228).ToArray());
        GroupSettings(settings, 248, 464, settings.Controls.Cast<Control>().Where(control => control.Top >= 250).ToArray());
        status.Bounds = new Rectangle(208, 628, 728, 42);
        status.Anchor = AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
        Controls.Add(status);
        ShowPage(0);
        Shown += (_, _) => {
            try {
                input = new InputBridge();
                Diagnostics.Write("input-hooks-ready");
                input.Send = message => { var current = link; if (current != null) _ = current.Send(message); };
                input.Status = text => SetStatus(text);
                input.FileDropped=token=>UI(()=>CompleteFileDrag(token));
                ConfigureInput();
                Start();
            } catch (Exception exception) {
                Diagnostics.Write("input-hooks-failed", exception: exception);
                SetStatus(exception.Message, true);
            }
        };
        FormClosing += (_, e) => { if (!e.Cancel) { featureTimer.Stop(); Stop(); presentation.Dispose(); input?.Dispose(); } };
        LoadState();
        ResumeLayout(false);
    }

    static int AddressPriority(IPAddress address) {
        var bytes = address.GetAddressBytes();
        if (bytes[0] == 192 && bytes[1] == 168) return 0;
        if (bytes[0] == 10) return 1;
        if (bytes[0] == 172 && bytes[1] is >= 16 and <= 31) return 2;
        if (bytes[0] == 100 && bytes[1] is >= 64 and <= 127) return 3;
        return 4;
    }

    static BridgeDisplay[] EnumerateLocalDisplays() => Screen.AllScreens
        .Select((screen, index) => new BridgeDisplay(
            screen.DeviceName,
            $"Display {(screen.DeviceName.Split('Y').LastOrDefault() is string number && int.TryParse(number,out var n) ? n : index+1)}",
            screen.Bounds.X,
            screen.Bounds.Y,
            screen.Bounds.Width,
            screen.Bounds.Height,
            screen.Primary))
        .OrderBy(display => display.X)
        .ThenBy(display => display.Y)
        .ToArray();

    static Side Opposite(Side side) => side switch {
        Side.right => Side.left,
        Side.left => Side.right,
        Side.above => Side.below,
        _ => Side.above
    };

    static string? DefaultDisplay(IReadOnlyList<BridgeDisplay> displays, Side exposedEdge) {
        var index = DisplayPortal.SelectExtremeIndex(displays.Select(display => display.Bounds).ToArray(), exposedEdge);
        return index < 0 ? null : displays[index].Id;
    }

    static BridgeDisplay[] ParseDisplays(JsonElement message) {
        if (!message.TryGetProperty("displays", out var value) || value.ValueKind != JsonValueKind.Array) return [];
        var displays = new List<BridgeDisplay>();
        foreach (var item in value.EnumerateArray().Take(16)) {
            try {
                var id = item.GetProperty("id").GetString()?.Trim();
                var name = item.TryGetProperty("name", out var nameValue) ? nameValue.GetString()?.Trim() : null;
                var x = item.GetProperty("x").GetInt32();
                var y = item.GetProperty("y").GetInt32();
                var width = item.GetProperty("width").GetInt32();
                var height = item.GetProperty("height").GetInt32();
                var primary = item.TryGetProperty("primary", out var primaryValue) && primaryValue.GetBoolean();
                if (string.IsNullOrWhiteSpace(id) || id.Length > 128 || width is < 1 or > 32768 || height is < 1 or > 32768) continue;
                displays.Add(new BridgeDisplay(id, string.IsNullOrWhiteSpace(name) ? id : name[..Math.Min(name.Length, 128)], x, y, width, height, primary));
            } catch { }
        }
        return displays.DistinctBy(display => display.Id, StringComparer.Ordinal).ToArray();
    }

    object DisplaysMessage() => new {
        type = "displays",
        displays = windowsDisplays.Select(display => new {
            id = display.Id,
            name = display.Name,
            x = display.X,
            y = display.Y,
            width = display.Width,
            height = display.Height,
            primary = display.Primary
        }).ToArray()
    };

    object LayoutMessage() => new {
        type = "layout",
        side = layout.Side.ToString(),
        macDisplay = layout.SelectedMacDisplay ?? string.Empty,
        windowsDisplay = layout.SelectedWindowsDisplay ?? string.Empty,
        offset = layout.Offset,
        dualPortal = layout.DualPortal
    };

    async Task SendPeerState(Link session) {
        await session.Send(DisplaysMessage());

        if (link == session) await session.Send(LayoutMessage());
        if (link == session) SendFeatures(session);
    }

    void ConfigureInput() => ConfigureInput(layout.Side, layout.SelectedWindowsDisplay);

    void ConfigureInput(Side side, string? selectedDisplay) {
        _ = ConfigureInputAsync(side, selectedDisplay);
    }

    Task ConfigureInputAsync(Side side, string? selectedDisplay) {
        if (input == null) return Task.CompletedTask;
        var selected = windowsDisplays.FirstOrDefault(display => display.Id == selectedDisplay)
            ?? windowsDisplays.FirstOrDefault(display => display.Id == DefaultDisplay(windowsDisplays, Opposite(side)));
        return selected != null
            ? input.ConfigureAsync(side, selected.Bounds, windowsDisplays.Select(display => display.Bounds), PortalSpan(side, selected), layout.DualPortal)
            : Task.CompletedTask;
    }

    (double Start,double End) PortalSpan(Side side, BridgeDisplay win) {
        if(layout.DualPortal)return (0,.5);
        var mac=macDisplays.FirstOrDefault(d=>d.Id==layout.SelectedMacDisplay);
        if(mac==null)return (0,1);
        var horizontal=side is Side.above or Side.below;
        var span=LayoutPanel.Span(layout.Offset,horizontal?win.Width:win.Height,horizontal?mac.Width:mac.Height);
        return (span.Start,span.End);
    }

    void LoadState() {
        try {
            var saved = File.ReadAllText(StateFile);
            if (!saved.TrimStart().StartsWith('{')) {
                if (Enum.TryParse<Side>(saved, out var legacySide)) SetBridgeLayout(legacySide, null, null, false, false, true);
                return;
            }
            using var document = JsonDocument.Parse(saved);
            var root = document.RootElement;
            var side = root.TryGetProperty("side", out var sideValue) && Enum.TryParse<Side>(sideValue.GetString(), out var parsedSide)
                ? parsedSide : Side.right;
            var macDisplay = root.TryGetProperty("macDisplay", out var macValue) ? macValue.GetString() : null;
            var windowsDisplay = root.TryGetProperty("windowsDisplay", out var windowsValue) ? windowsValue.GetString() : null;
            if (!windowsDisplays.Any(display => display.Id == windowsDisplay))
                windowsDisplay = DefaultDisplay(windowsDisplays, Opposite(side));
            if(root.TryGetProperty("offset",out var off) && off.TryGetDouble(out var o) && double.IsFinite(o)) layout.Offset=Math.Clamp(o,0,1);
            layout.DualPortal=root.TryGetProperty("dualPortal",out var dual) && dual.ValueKind==JsonValueKind.True;
            SetBridgeLayout(side, macDisplay, windowsDisplay, false);
        } catch { }
    }

    static Label NewLabel(string text, float size, FontStyle style, Rectangle bounds, Color color, ContentAlignment alignment = ContentAlignment.MiddleLeft) => new() {
        Text = text,
        Bounds = bounds,
        Font = new Font("Segoe UI", size, style),
        ForeColor = color,
        BackColor = Color.Transparent,
        TextAlign = alignment,
        AutoEllipsis = true
    };

    void AddLabel(string text, float size, FontStyle style, Rectangle bounds, Color color, ContentAlignment alignment = ContentAlignment.MiddleLeft) =>
        Controls.Add(NewLabel(text, size, style, bounds, color, alignment));

    AppearanceMode ReadAppearanceMode() {
        try {
            var saved = File.ReadAllText(AppearanceFile).Trim();
            if (Enum.TryParse<AppearanceMode>(saved, ignoreCase: true, out var mode) && Enum.IsDefined(mode)) return mode;
        } catch { }
        return AppearanceMode.System;
    }

    void SaveAppearanceMode(AppearanceMode mode) {
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(AppearanceFile)!);
            WriteSettings(AppearanceFile, mode.ToString());
        } catch { }
    }

    void ApplyAppearance() {
        if (IsDisposed || !IsHandleCreated) return;
        Theme.ApplyTo(this);
        ApplyWindowAppearance();
        appearance.RefreshTheme();
        status.ApplyTheme();
        statusPill.ApplyTheme();
        layout.Invalidate();
    }

    void ApplyWindowAppearance() {
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000)) return;
        const int useImmersiveDarkMode = 20, cornerPreference = 33, captionColor = 35, captionTextColor = 36, backdropType = 38;
        var contrast = SystemInformation.HighContrast;
        var dark = !contrast && Theme.Window.GetBrightness() < .5f ? 1 : 0;
        var rounded = 2;
        var mica = contrast ? 1 : 2;
        var caption = contrast ? -1 : ColorTranslator.ToWin32(Theme.Window);
        var captionText = contrast ? -1 : ColorTranslator.ToWin32(Theme.Text);
        DwmSetWindowAttribute(Handle, useImmersiveDarkMode, ref dark, sizeof(int));
        DwmSetWindowAttribute(Handle, cornerPreference, ref rounded, sizeof(int));
        DwmSetWindowAttribute(Handle, captionColor, ref caption, sizeof(int));
        DwmSetWindowAttribute(Handle, captionTextColor, ref captionText, sizeof(int));
        DwmSetWindowAttribute(Handle, backdropType, ref mica, sizeof(int));
    }

    void OnSystemPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e) {
        if (Theme.Mode != AppearanceMode.System || IsDisposed || !IsHandleCreated) return;
        try { BeginInvoke((Action)Theme.RefreshSystem); } catch (InvalidOperationException) { }
    }

    void SetStatus(string text, bool attention = false) {
        if (InvokeRequired) { UI(() => SetStatus(text, attention)); return; }
        var lower = text.ToLowerInvariant();
        var tone = attention || lower.Contains("could not") || lower.Contains("blocked") || lower.Contains("ended")
            ? Theme.Red
            : lower.StartsWith("connected") ? Theme.Green
            : listening || lower.Contains("listening") || lower.Contains("pairing code") ? Theme.Teal
            : Theme.Subtle;
        var pill = tone == Theme.Red ? "Attention" : lower.StartsWith("connected") ? "Connected" : listening ? "Listening" : "Paused";
        status.Set(text, tone);
        statusPill.Set(pill, tone);
        listen.Text = listening ? "Stop listening" : "Start listening";
        listen.Invalidate();
    }

    void RotatePairingCode() {
        pairingCode = PairingCode.Create();
        pairing.Value = pairingCode;
        Diagnostics.Write("pairing-code-rotated");
    }

    void RecordPairingFailure() {
        failedPairingAttempts++;
        Diagnostics.Write("pairing-proof-failed", $"attempt={failedPairingAttempts}");
        if (failedPairingAttempts < 5) {
            SetStatus($"Pairing failed · {5 - failedPairingAttempts} attempts remain before the code changes", true);
            return;
        }
        failedPairingAttempts = 0;
        cooldownUntilUtc = DateTime.UtcNow.AddSeconds(30);
        RotatePairingCode();
        SetStatus("Too many wrong codes · new code created, pairing paused for 30 seconds", true);
    }

    void QueueRemoteInput(Link session, JsonElement message) {
        try {
            var result = remoteInputBuffer.Enqueue(session, message, out var scheduleDrain);
            if (result == RemoteEnqueueResult.Queued) {
                if (scheduleDrain) _ = Task.Run(DrainRemoteInputs);
                return;
            }
        } catch (Exception exception) {
            Diagnostics.Write("queue-remote-input", exception: exception);
            session.Dispose();
            return;
        }
        Diagnostics.Write("remote-input-overflow", "limit=256");
        UI(() => {
            input?.ReturnLocal(false);
            SetStatus("Remote input queue overflow · control returned locally", true);
        });
        session.Dispose();
    }

    async Task DrainRemoteInputs() {
        await remoteInputSerial.WaitAsync().ConfigureAwait(false);
        try {
            while (remoteInputBuffer.TryDequeue(out var item, out _) && item != null) {
                if (link != item.Session || !inputActive || sessionLocked) continue;
                try {
                    var message = item.Message;
                    if (item.IsMove) {
                        message = item.SessionEpoch is long epoch
                            ? JsonSerializer.SerializeToElement(new { type = "move", dx = item.Dx, dy = item.Dy, sessionEpoch = epoch })
                            : JsonSerializer.SerializeToElement(new { type = "move", dx = item.Dx, dy = item.Dy });
                    }
                    var messageType = message.GetProperty("type").GetString();
                    if (messageType == "displays") {
                        var displays = ParseDisplays(message);
                        UI(() => SetMacDisplays(displays));
                    } else if (messageType == "layout" &&
                        Enum.TryParse<Side>(message.GetProperty("side").GetString(), out var side)) {
                        var macDisplay = message.TryGetProperty("macDisplay", out var macValue) ? macValue.GetString() : null;
                        var windowsDisplay = message.TryGetProperty("windowsDisplay", out var windowsValue) ? windowsValue.GetString() : null;
                        var effectiveWindowsDisplay = windowsDisplays.Any(display => display.Id == windowsDisplay)
                            ? windowsDisplay
                            : windowsDisplays.Any(display => display.Id == layout.SelectedWindowsDisplay)
                                ? layout.SelectedWindowsDisplay
                                : DefaultDisplay(windowsDisplays, Opposite(side));
                        var offset=message.TryGetProperty("offset",out var off) && off.TryGetDouble(out var o) && double.IsFinite(o) ? Math.Clamp(o,0,1) : (double?)null;
                        bool? dual=message.TryGetProperty("dualPortal",out var d) && d.ValueKind is JsonValueKind.True or JsonValueKind.False ? d.GetBoolean() : null;
                        UI(() => { if(offset.HasValue) layout.Offset=offset.Value; if(dual.HasValue) layout.DualPortal=dual.Value; SetBridgeLayout(side, macDisplay, effectiveWindowsDisplay, false); });
                    } else if (input != null) await input.ReceiveAsync(message).ConfigureAwait(false);
                } catch (Exception exception) {
                    var type = item.IsMove ? "move" : item.Message.TryGetProperty("type", out var value) ? value.GetString() ?? "unknown" : "missing";
                    Diagnostics.Write("session-message-failed", $"type={type}", exception);
                    ClearRemoteInputs();
                    input?.ReturnLocal(false);
                    item.Session.Dispose();
                    break;
                }
            }
        } finally {
            remoteInputSerial.Release();
        }
    }

    void ClearRemoteInputs() => remoteInputBuffer.Clear();

    void SetMacDisplays(BridgeDisplay[] displays) {
        macDisplays = displays;
        layout.MacDisplays = displays;
        var selected = layout.SelectedMacDisplay;
        if (string.IsNullOrWhiteSpace(selected) || !displays.Any(display => display.Id == selected))
            selected = DefaultDisplay(displays, layout.Side);
        var changed = selected != layout.SelectedMacDisplay;
        layout.SelectedMacDisplay = selected;
        layout.Invalidate();
        SetBridgeLayout(layout.Side, selected, layout.SelectedWindowsDisplay, true);
    }

    void SetBridgeLayout(Side side, string? macDisplay, string? windowsDisplay, bool sync,
        bool inputAlreadyConfigured = false, bool resetDefaults = false) {
        if(layout.DualPortal) { side=Side.above; layout.Offset=.25; }
        var selectedWindows = !resetDefaults && windowsDisplays.Any(display => display.Id == windowsDisplay)
            ? windowsDisplay
            : !resetDefaults && windowsDisplays.Any(display => display.Id == layout.SelectedWindowsDisplay)
                ? layout.SelectedWindowsDisplay
                : DefaultDisplay(windowsDisplays, Opposite(side));
        var selectedMac = !resetDefaults && !string.IsNullOrWhiteSpace(macDisplay) &&
            (macDisplays.Length == 0 || macDisplays.Any(display => display.Id == macDisplay))
                ? macDisplay
                : !resetDefaults && (macDisplays.Length == 0 || macDisplays.Any(display => display.Id == layout.SelectedMacDisplay))
                    ? layout.SelectedMacDisplay
                    : DefaultDisplay(macDisplays, side);
        var changed = resetDefaults || layout.Side != side || layout.SelectedMacDisplay != selectedMac || layout.SelectedWindowsDisplay != selectedWindows;
        if (!inputAlreadyConfigured && changed && link != null) input?.ReturnLocal(sync);
        layout.Side = side;
        layout.SelectedMacDisplay = selectedMac;
        layout.SelectedWindowsDisplay = selectedWindows;
        layout.Invalidate();
        position.SelectedSide = side;
        dualZone.Checked=layout.DualPortal;
        if (!inputAlreadyConfigured) ConfigureInput(side, selectedWindows);
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(StateFile)!);
            WriteSettings(StateFile, JsonSerializer.Serialize(new {
                side = side.ToString(),
                macDisplay = selectedMac ?? string.Empty,
                windowsDisplay = selectedWindows ?? string.Empty,
                offset = layout.Offset,
                dualPortal = layout.DualPortal
            }));
        } catch { }
        if (sync && link != null) _ = link.Send(LayoutMessage());
    }

    void UI(Action action) {
        if (!IsDisposed && IsHandleCreated) {
            try { BeginInvoke(action); } catch { }
        }
    }

    void Start() {
        if (listening || input == null) return;
        try {
            presentation.ExpectedPeerAddress=()=>pairedPeerAddress;
            try { presentation.Start(); Diagnostics.Write("presentation-listener-started","port=24873/tcp"); }
            catch(Exception e) { Diagnostics.Write("presentation-listener-failed",exception:e); }
            listener = new TcpListener(IPAddress.Any, 24872);
            listener.Start(4);
            listening = true;
            Diagnostics.Write("listener-started", "port=24872");
            SetStatus("Listening on TCP 24872 · ready for your Mac");
            _ = Accept(listener);
            try { trustedKey = LoadTrust(); } catch (Exception e) { Diagnostics.Write("trust-unavailable", exception:e); }
            try { discovery = new UdpClient(24873); _ = Discover(discovery); } catch (Exception e) { Diagnostics.Write("discovery-unavailable", exception:e); }
        } catch (Exception exception) {
            listening = false;
            Diagnostics.Write("listener-failed", exception: exception);
            SetStatus("Could not listen: " + exception.Message, true);
        }
    }

    async Task Accept(TcpListener server) {
        while (listening && listener == server) {
            TcpClient client;
            try { client = await server.AcceptTcpClientAsync(); } catch { return; }
            var cooldownRemaining = cooldownUntilUtc - DateTime.UtcNow;
            if (cooldownRemaining > TimeSpan.Zero) {
                Diagnostics.Write("connection-rejected", "reason=cooldown");
                client.Close();
                SetStatus($"Pairing paused after wrong codes · try again in {Math.Ceiling(cooldownRemaining.TotalSeconds)} seconds", true);
                continue;
            }
            if (sessionLocked || link != null) { client.Close(); continue; }
            Diagnostics.Write("connection-accepted");
            pairedPeerAddress=(client.Client.RemoteEndPoint as IPEndPoint)?.Address;
            var session = new Link(client);
            ClearRemoteInputs();
            link = session;
            var codeForAttempt = pairingCode;
            var secretForAttempt = await Task.Run(() => PairingCode.Derive(codeForAttempt));
            session.AuthenticationFailed += () => UI(RecordPairingFailure);
            session.Ready += () => {
                if(sessionLocked || link!=session){session.Dispose();return;}
                inputActive=false;inputModeSpecified=false;
                input?.SetConnected(false);
                _ = SendPeerState(session);
                UI(() => {
                    if (link != session) return;
                    featureReady=true; clipboardBaseline=false; SendFeatures(); UpdateTray(); UpdateTransfer();
                    failedPairingAttempts = 0;
                    cooldownUntilUtc = DateTime.MinValue;
                    RotatePairingCode();
                    Diagnostics.Write("session-ready");
                    SetStatus("Connected · controlling this Windows PC");
                });
            };
            session.Message += message => {
                var type=message.GetProperty("type").GetString();
                if(type=="presentation-offer") UI(()=>ReceivePresentationOffer(session,message));
                else if(type=="presentation-ready") UI(()=>ReceivePresentationReady(session,message));
                else if(type=="presentation-input") UI(()=>ReceivePresentationInput(session,message));
                else if(type=="presentation-close") UI(()=>ReceivePresentationClose(session,message));
                else if(type is "input-active" or "features" or "clipboard-text" or "clipboard-image" or "mac-battery" or "file-start" or "file-chunk" or "file-end" or "power-request" or "mac-now-playing") UI(()=>ReceiveFeature(session,message));
                else if(type=="displays") {
                    UI(()=>{if(link!=session)return;if(!inputModeSpecified)SetInputActive(session,true);if(inputActive)QueueRemoteInput(session,message);});
                } else if(inputActive) QueueRemoteInput(session,message);
            };
            session.Closed += text => {
                if(link!=session)return;
                ClearRemoteInputs();
                input?.SetConnected(false);
                UI(() => {
                    if (link != session) return;
                    Diagnostics.Write("session-closed", text);
                    link = null; pairedPeerAddress=null; ResetFeatures();
                    var coolingDown = cooldownUntilUtc > DateTime.UtcNow;
                    if (coolingDown) SetStatus("Too many wrong codes · pairing paused for 30 seconds", true);
                    else if (text.Contains("Pairing failed", StringComparison.OrdinalIgnoreCase))
                        SetStatus($"Pairing failed · {5 - failedPairingAttempts} attempts remain before the code changes", true);
                    else SetStatus(text + " · waiting for reconnect", text.Contains("ended", StringComparison.OrdinalIgnoreCase));
                });
            };
            _ = RunSession(session, secretForAttempt, trustedKey?.ToArray());
        }
    }

    static async Task RunSession(Link session, byte[] secret, byte[]? trusted) {
        try { await Task.Run(() => session.Run(secret, trusted)).ConfigureAwait(false); }
        finally { CryptographicOperations.ZeroMemory(secret); if (trusted != null) CryptographicOperations.ZeroMemory(trusted); }
    }

    void OnSessionSwitch(object sender,SessionSwitchEventArgs e) {
        if(e.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.SessionLogoff) {
            sessionLocked=true;
            UI(()=>{link?.Dispose();input?.SetConnected(false);ResetFeatures();});
        } else if(e.Reason is SessionSwitchReason.SessionUnlock or SessionSwitchReason.SessionLogon) sessionLocked=false;
    }
    void Stop() {
        ClosePresentation("Disconnected",false);
        ResetFeatures();
        listening = false;
        discovery?.Dispose(); discovery = null;
        listener?.Stop();
        listener = null;
        link?.Dispose();
        link = null; pairedPeerAddress=null;
        input?.SetConnected(false);
        Diagnostics.Write("listener-stopped");
        SetStatus("Not listening");
    }

}

static class Program {
    [STAThread]
    static void Main() {
        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
        Application.ThreadException += (_, args) => Diagnostics.Write("ui-thread-unhandled", exception: args.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, args) => Diagnostics.Write(
            "app-domain-unhandled",
            $"terminating={args.IsTerminating}",
            args.ExceptionObject as Exception);
        TaskScheduler.UnobservedTaskException += (_, args) => {
            Diagnostics.Write("task-unobserved", exception: args.Exception);
            args.SetObserved();
        };
        Diagnostics.Write("app-start", $"version={typeof(Program).Assembly.GetName().Version}");
        ApplicationConfiguration.Initialize();
        using var instance = new Mutex(true,@"Local\Notchscape.ScreenBridge",out bool first); if(!first){MessageBox.Show("Computer Connect is already running in your system tray.","Notchscape");return;} Application.Run(new MainForm());
        Diagnostics.Write("app-exit");
    }
}

static class TrustProtection {
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct Blob { public int Length; public IntPtr Data; }
    [System.Runtime.InteropServices.DllImport("crypt32.dll", SetLastError = true)]
    static extern bool CryptProtectData(ref Blob input, IntPtr desc, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);
    [System.Runtime.InteropServices.DllImport("crypt32.dll", SetLastError = true)]
    static extern bool CryptUnprotectData(ref Blob input, IntPtr desc, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);
    [System.Runtime.InteropServices.DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr handle);
    public static byte[] Transform(byte[] data, bool protect) {
        var input = new Blob { Length = data.Length, Data = System.Runtime.InteropServices.Marshal.AllocHGlobal(data.Length) };
        Blob output = default;
        try {
            System.Runtime.InteropServices.Marshal.Copy(data, 0, input.Data, data.Length);
            bool ok = protect ? CryptProtectData(ref input, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 1, out output)
                              : CryptUnprotectData(ref input, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 1, out output);
            if (!ok) throw new System.ComponentModel.Win32Exception();
            var result = new byte[output.Length]; System.Runtime.InteropServices.Marshal.Copy(output.Data, result, 0, result.Length); return result;
        } finally { System.Runtime.InteropServices.Marshal.FreeHGlobal(input.Data); if (output.Data != IntPtr.Zero) LocalFree(output.Data); }
    }
}
