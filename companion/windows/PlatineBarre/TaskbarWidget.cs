using System;
using System.Drawing;
using System.Drawing.Drawing2D;

namespace PlatineBarre
{
    /// <summary>
    /// Le widget posé dans la barre des tâches : pochette, titre, artiste et petit visualiseur.
    /// Il est inséré dans la barre elle-même (fenêtre enfant de Shell_TrayWnd), comme le font
    /// FluentFlyout ou TrafficMonitor ; à défaut, il flotte au-dessus d'elle.
    /// </summary>
    internal sealed class TaskbarWidget : LayeredWindow
    {
        private readonly MediaWatcher _media;
        private readonly Func<int, float[]> _levels;
        public event Action Clicked;
        public event Action<Point> RightClicked;
        public event Action Destroyed;

        public IntPtr Taskbar { get; private set; }
        public float Scale { get; private set; } = 1;
        public Rectangle ScreenBounds { get; private set; }
        public bool Embedded { get; private set; }
        public bool TaskbarAtTop { get; private set; }
        private bool _light;

        private TaskbarWidget(bool embedded, MediaWatcher media, Func<int, float[]> levels) : base(embedded)
        {
            Embedded = embedded;
            _media = media;
            _levels = levels;
        }

        /// <summary>Crée le widget dans la barre des tâches principale (null si elle est introuvable).</summary>
        public static TaskbarWidget Attach(MediaWatcher media, Func<int, float[]> levels)
        {
            var tray = Native.FindWindow("Shell_TrayWnd", null);
            if (tray == IntPtr.Zero) return null;
            var place = Placement(tray, out var scale, out var atTop);
            if (place.IsEmpty) return null;

            // 1. Dans la barre des tâches (fenêtre enfant).
            var w = new TaskbarWidget(true, media, levels) { Taskbar = tray, Scale = scale, TaskbarAtTop = atTop };
            Native.GetWindowRect(tray, out var tr);
            var local = new Rectangle(place.X - tr.Left, place.Y - tr.Top, place.Width, place.Height);
            try
            {
                w.Create(tray, local, Native.WS_CHILD | Native.WS_CLIPSIBLINGS, Native.WS_EX_TOOLWINDOW);
            }
            catch { }
            if (!w.Created)
            {
                // 2. Sinon, une petite fenêtre toujours au premier plan posée sur la barre.
                w = new TaskbarWidget(false, media, levels) { Taskbar = tray, Scale = scale, TaskbarAtTop = atTop };
                try
                {
                    w.Create(IntPtr.Zero, place, Native.WS_POPUP,
                        Native.WS_EX_TOOLWINDOW | Native.WS_EX_TOPMOST | Native.WS_EX_NOACTIVATE);
                }
                catch { return null; }
                if (!w.Created) return null;
            }
            w.ScreenBounds = place;
            w._light = Theme.TaskbarIsLight();
            return w;
        }

        /// <summary>Où poser le widget (coordonnées écran), selon le réglage « Position ».</summary>
        private static Rectangle Placement(IntPtr tray, out float scale, out bool atTop)
        {
            scale = 1;
            atTop = false;
            if (!Native.GetWindowRect(tray, out var r)) return Rectangle.Empty;
            var bar = r.ToRectangle();
            // Barre verticale : pas de place pour un widget horizontal.
            if (bar.Height > bar.Width) return Rectangle.Empty;
            try { scale = Native.GetDpiForWindow(tray) / 96f; } catch { scale = 1; }
            if (scale <= 0) scale = 1;
            atTop = bar.Top <= 0 && bar.Height < 200 && Screen0Bottom(bar) > bar.Bottom + 200;

            var margin = (int)Math.Round(4 * scale);
            var h = Math.Max(24, bar.Height - margin * 2);
            var w = (int)Math.Round(236 * scale);
            int x;
            if (Settings.Position == "left")
            {
                x = bar.Left + (int)Math.Round(10 * scale);
            }
            else
            {
                var notify = Native.FindWindowEx(tray, IntPtr.Zero, "TrayNotifyWnd", null);
                if (notify != IntPtr.Zero && Native.GetWindowRect(notify, out var nr) && nr.Right > nr.Left)
                    x = nr.Left - w - (int)Math.Round(8 * scale);
                else
                    x = bar.Right - w - (int)Math.Round(320 * scale);
            }
            return new Rectangle(x, bar.Top + margin, w, h);
        }

        private static int Screen0Bottom(Rectangle bar)
        {
            var mon = Native.MonitorFromPoint(new Native.POINT(bar.Left + 1, bar.Top + 1), 2);
            var info = new Native.MONITORINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf(typeof(Native.MONITORINFO)) };
            return Native.GetMonitorInfo(mon, ref info) ? info.rcMonitor.Bottom : bar.Bottom;
        }

        /// <summary>Barre des tâches recréée, déplacée, ou réglage changé : on se replace.</summary>
        public bool Reposition()
        {
            if (!Native.IsWindow(Taskbar)) return false;
            var place = Placement(Taskbar, out var scale, out var atTop);
            if (place.IsEmpty) return false;
            Scale = scale;
            TaskbarAtTop = atTop;
            _light = Theme.TaskbarIsLight();
            if (place != ScreenBounds)
            {
                ScreenBounds = place;
                if (Embedded)
                {
                    Native.GetWindowRect(Taskbar, out var tr);
                    SetBounds(new Rectangle(place.X - tr.Left, place.Y - tr.Top, place.Width, place.Height));
                }
                else
                {
                    SetBounds(place);
                }
            }
            // Au-dessus du contenu de la barre (Windows 11 la redessine par-dessus sinon).
            Native.SetWindowPos(Handle, Embedded ? Native.HWND_TOP : Native.HWND_TOPMOST, 0, 0, 0, 0,
                Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE);
            return true;
        }

        protected override void Paint(Graphics g)
        {
            var s = Scale;
            var w = ClientSize.Width;
            var h = ClientSize.Height;
            var fg = _light ? Color.FromArgb(0x1C, 0x15, 0x12) : Color.FromArgb(0xF7, 0xF1, 0xEA);
            var muted = _light ? Color.FromArgb(0x6B, 0x5A, 0x4E) : Color.FromArgb(0xCF, 0xBF, 0xAE);

            // Fond quasi transparent : il faut un pixel non nul pour recevoir les clics.
            using (var b = new SolidBrush(Color.FromArgb(1, 0, 0, 0))) g.FillRectangle(b, 0, 0, w, h);
            if (Hovered)
            {
                using (var path = RoundRect(new RectangleF(0.5f, 0.5f, w - 1, h - 1), 6 * s))
                using (var b = new SolidBrush(_light ? Color.FromArgb(22, 0, 0, 0) : Color.FromArgb(26, 255, 255, 255)))
                    g.FillPath(b, path);
            }

            var pad = 4 * s;
            var cover = h - pad * 2;
            DrawCover(g, _media.Cover, new RectangleF(pad, pad, cover, cover), 4 * s, Theme.Platter, Theme.WithAlpha(Theme.Mortar, 200));

            var vizBands = 5;
            var vizW = Settings.Visualizer ? (vizBands * 3 + (vizBands - 1) * 2) * s : 0;
            var textX = pad + cover + 8 * s;
            var textW = w - textX - (vizW > 0 ? vizW + 10 * s : 4 * s);

            using (var titleFont = Theme.Font(9.5f * s, FontStyle.Bold))
            using (var subFont = Theme.Font(8.5f * s))
            using (var fmt = new StringFormat(StringFormatFlags.NoWrap) { Trimming = StringTrimming.EllipsisCharacter, LineAlignment = StringAlignment.Center })
            using (var fgB = new SolidBrush(fg))
            using (var mutedB = new SolidBrush(muted))
            {
                var title = string.IsNullOrEmpty(_media.Title) ? _media.AppName : _media.Title;
                var sub = string.IsNullOrEmpty(_media.Artist) ? _media.AppName : _media.Artist;
                var lineH = h / 2f - pad;
                g.DrawString(title, titleFont, fgB, new RectangleF(textX, pad + 1 * s, textW, lineH), fmt);
                g.DrawString(sub, subFont, mutedB, new RectangleF(textX, h / 2f - 1 * s, textW, lineH), fmt);
            }

            if (vizW > 0)
            {
                var levels = _levels(vizBands);
                var bx = w - vizW - 8 * s;
                var maxH = h * 0.5f;
                var baseY = h / 2f + maxH / 2;
                for (var i = 0; i < vizBands; i++)
                {
                    var lv = _media.IsPlaying ? levels[i] : 0;
                    var bh = Math.Max(3 * s, lv * maxH);
                    var r = new RectangleF(bx + i * 5 * s, baseY - bh, 3 * s, bh);
                    using (var path = RoundRect(r, 1.5f * s))
                    using (var b = new SolidBrush(_media.IsPlaying ? Theme.Accent : Theme.WithAlpha(muted, 150)))
                        g.FillPath(b, path);
                }
            }
        }

        protected override void OnMouseMove(Point p) => Render();
        protected override void OnMouseLeave() => Render();
        protected override void OnClick(Point p) => Clicked?.Invoke();
        protected override void OnRightClick(Point p) => RightClicked?.Invoke(p);
        protected override void OnDestroyed() => Destroyed?.Invoke();

    }
}
