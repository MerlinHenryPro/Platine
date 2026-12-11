using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace PlatineBarre
{
    /// <summary>
    /// Le panneau qui se déroule au-dessus du widget : pochette, titre, appli source,
    /// barre de progression (cliquable), commandes et grand visualiseur.
    /// </summary>
    internal sealed class Flyout : LayeredWindow
    {
        private readonly MediaWatcher _media;
        private readonly Func<int, float[]> _levels;
        private readonly Action _openPlatine;
        private readonly List<KeyValuePair<RectangleF, Action>> _hits = new List<KeyValuePair<RectangleF, Action>>();
        private float _scale = 1;
        private DateTime _hiddenAt;

        // Dimensions à 100 % (pixels logiques).
        private const float Shadow = 14, CardW = 368, CardH = 224, Pad = 16, CoverSize = 100;

        public Flyout(MediaWatcher media, Func<int, float[]> levels, Action openPlatine) : base(false)
        {
            _media = media;
            _levels = levels;
            _openPlatine = openPlatine;
        }

        /// <summary>Juste refermé (par un clic ailleurs) : évite de le rouvrir aussitôt avec le même clic.</summary>
        public bool JustHidden => (DateTime.Now - _hiddenAt).TotalMilliseconds < 350;

        /// <summary>Ouvre le panneau au-dessus (ou en dessous) de <paramref name="anchor"/>, en coordonnées écran.</summary>
        public void ShowAt(Rectangle anchor, float scale, bool below)
        {
            _scale = scale;
            var w = (int)Math.Round((CardW + Shadow * 2) * scale);
            var h = (int)Math.Round((CardH + Shadow * 2) * scale);
            var mon = Native.MonitorFromPoint(new Native.POINT(anchor.Left + anchor.Width / 2, anchor.Top + anchor.Height / 2), 2);
            var info = new Native.MONITORINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf(typeof(Native.MONITORINFO)) };
            var work = Native.GetMonitorInfo(mon, ref info) ? info.rcWork.ToRectangle() : Screen.PrimaryScreen.WorkingArea;
            var gap = (int)Math.Round(6 * scale);
            var x = anchor.Left + anchor.Width / 2 - w / 2;
            x = Math.Max(work.Left, Math.Min(work.Right - w, x));
            var y = below ? work.Top + gap - (int)(Shadow * scale) : work.Bottom - h + (int)(Shadow * scale) - gap;
            var bounds = new Rectangle(x, y, w, h);
            if (!Created)
                Create(IntPtr.Zero, bounds, Native.WS_POPUP, Native.WS_EX_TOOLWINDOW | Native.WS_EX_TOPMOST);
            else
                SetBounds(bounds);
            Render();
            Native.SetWindowPos(Handle, Native.HWND_TOPMOST, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_SHOWWINDOW);
            Native.SetForegroundWindow(Handle);
        }

        public new void Hide()
        {
            if (!Visible) return;
            base.Hide();
            _hiddenAt = DateTime.Now;
        }

        protected override void OnDeactivated() => Hide();

        protected override void Paint(Graphics g)
        {
            var s = _scale;
            _hits.Clear();
            g.ScaleTransform(s, s);
            var card = new RectangleF(Shadow, Shadow, CardW, CardH);

            // Ombre douce.
            for (var i = 0; i < 7; i++)
            {
                var grow = Shadow * (i + 1) / 7f;
                using (var path = RoundRect(new RectangleF(card.X - grow, card.Y - grow + 3, card.Width + grow * 2, card.Height + grow * 2), 14 + grow))
                using (var b = new SolidBrush(Color.FromArgb((int)(30 * (1 - i / 7f)), 0, 0, 0)))
                    g.FillPath(b, path);
            }
            using (var path = RoundRect(card, 14))
            {
                using (var b = new LinearGradientBrush(card, Color.FromArgb(250, 0x2A, 0x20, 0x1B), Color.FromArgb(250, 0x1C, 0x15, 0x12), 90f))
                    g.FillPath(b, path);
                using (var pen = new Pen(Theme.WithAlpha(Theme.Mortar, 220), 1)) g.DrawPath(pen, path);
            }

            var x0 = card.X + Pad;
            var y0 = card.Y + Pad;
            var coverR = new RectangleF(x0, y0, CoverSize, CoverSize);
            DrawCover(g, _media.Cover, coverR, 9, Theme.Platter, Theme.WithAlpha(Theme.Mortar, 220));
            using (var path = RoundRect(coverR, 9))
            using (var pen = new Pen(Color.FromArgb(40, 255, 255, 255), 1)) g.DrawPath(pen, path);

            var tx = coverR.Right + 14;
            var tw = card.Right - Pad - tx;

            using (var small = Theme.Font(8.25f))
            using (var titleF = Theme.Font(11.5f, FontStyle.Bold))
            using (var artistF = Theme.Font(9.5f))
            using (var icons = Theme.Icons(10f))
            using (var iconsBig = Theme.Icons(12f))
            using (var fmt = new StringFormat(StringFormatFlags.NoWrap) { Trimming = StringTrimming.EllipsisCharacter })
            using (var paper = new SolidBrush(Theme.Paper))
            using (var soft = new SolidBrush(Theme.AccentSoft))
            using (var mutedB = new SolidBrush(Color.FromArgb(0xA8, 0x95, 0x82)))
            {
                // Ligne du haut : appli source (+ changer de source), ouvrir Platine.
                var topY = y0 - 1;
                var rightX = card.Right - Pad;
                var openR = new RectangleF(rightX - 22, topY - 3, 22, 22);
                IconButton(g, openR, Theme.IconOpen, icons, Theme.AccentSoft, _openPlatine, "Platine");
                rightX = openR.Left - 2;
                if (_media.SessionCount > 1)
                {
                    var nextR = new RectangleF(rightX - 20, topY - 3, 20, 22);
                    var prevR = new RectangleF(nextR.Left - 20, topY - 3, 20, 22);
                    IconButton(g, prevR, "", icons, Theme.AccentSoft, () => _media.CycleSession(-1));
                    IconButton(g, nextR, "", icons, Theme.AccentSoft, () => _media.CycleSession(1));
                    rightX = prevR.Left - 4;
                }
                var source = _media.HasSession
                    ? (_media.SessionCount > 1 ? $"{_media.AppName}  ·  {_media.SessionIndex + 1}/{_media.SessionCount}" : _media.AppName)
                    : "Rien en lecture";
                g.DrawString(source.ToUpperInvariant(), small, mutedB, new RectangleF(tx, topY, rightX - tx, 16), fmt);

                var title = _media.HasSession ? (string.IsNullOrEmpty(_media.Title) ? "Sans titre" : _media.Title) : "Platine";
                var artist = _media.HasSession ? _media.Artist : "Lance un morceau dans n'importe quelle appli.";
                g.DrawString(title, titleF, paper, new RectangleF(tx, y0 + 18, tw, 22), fmt);
                g.DrawString(artist, artistF, soft, new RectangleF(tx, y0 + 41, tw, 18), fmt);

                // Commandes.
                var cy = y0 + 64 + 18;
                var playR = new RectangleF(tx + tw / 2 - 19, cy - 19, 38, 38);
                var hoverPlay = playR.Contains(Unscaled(Mouse));
                using (var b = new SolidBrush(_media.CanPlayPause ? (hoverPlay ? Color.FromArgb(0xF0, 0xB8, 0x72) : Theme.Accent) : Theme.Mortar))
                    g.FillEllipse(b, playR);
                using (var b = new SolidBrush(Theme.Background))
                    CenterText(g, _media.IsPlaying ? Theme.IconPause : Theme.IconPlay, iconsBig, b, playR);
                if (_media.CanPlayPause) _hits.Add(new KeyValuePair<RectangleF, Action>(playR, _media.PlayPause));

                var step = 42f;
                IconButton(g, new RectangleF(playR.X - step, cy - 15, 30, 30), Theme.IconPrev, iconsBig,
                    _media.CanPrevious ? Theme.Paper : Theme.Mortar, _media.CanPrevious ? _media.Previous : (Action)null);
                IconButton(g, new RectangleF(playR.Right + step - 30, cy - 15, 30, 30), Theme.IconNext, iconsBig,
                    _media.CanNext ? Theme.Paper : Theme.Mortar, _media.CanNext ? _media.Next : (Action)null);
                if (_media.Shuffle != null)
                    IconButton(g, new RectangleF(playR.X - step * 2, cy - 13, 26, 26), Theme.IconShuffle, icons,
                        _media.Shuffle.Value ? Theme.Accent : Theme.WithAlpha(Theme.AccentSoft, 150), _media.ToggleShuffle);
                if (_media.Repeat != null)
                {
                    var rep = _media.Repeat.Value;
                    IconButton(g, new RectangleF(playR.Right + step * 2 - 26, cy - 13, 26, 26),
                        rep == Windows.Media.MediaPlaybackAutoRepeatMode.Track ? Theme.IconRepeatOne : Theme.IconRepeat, icons,
                        rep != Windows.Media.MediaPlaybackAutoRepeatMode.None ? Theme.Accent : Theme.WithAlpha(Theme.AccentSoft, 150),
                        _media.CycleRepeat);
                }

                // Progression.
                var py = coverR.Bottom + 16;
                var bar = new RectangleF(x0, py, card.Width - Pad * 2, 4);
                var dur = _media.Duration;
                var pos = _media.Position;
                var frac = dur.TotalMilliseconds > 0 ? (float)(pos.TotalMilliseconds / dur.TotalMilliseconds) : 0;
                var hoverBar = new RectangleF(bar.X, bar.Y - 7, bar.Width, bar.Height + 14).Contains(Unscaled(Mouse)) && _media.CanSeek;
                using (var path = RoundRect(bar, 2))
                using (var b = new SolidBrush(Theme.WithAlpha(Theme.Mortar, 230))) g.FillPath(b, path);
                if (frac > 0)
                {
                    var fill = new RectangleF(bar.X, bar.Y, Math.Max(4, bar.Width * Math.Min(1, frac)), bar.Height);
                    using (var path = RoundRect(fill, 2))
                    using (var b = new SolidBrush(Theme.Accent)) g.FillPath(b, path);
                    if (hoverBar)
                        using (var b = new SolidBrush(Theme.Paper))
                            g.FillEllipse(b, fill.Right - 6, bar.Y + 2 - 6, 12, 12);
                }
                if (_media.CanSeek && dur > TimeSpan.Zero)
                {
                    var hitBar = new RectangleF(bar.X, bar.Y - 7, bar.Width, bar.Height + 14);
                    _hits.Add(new KeyValuePair<RectangleF, Action>(hitBar, () =>
                    {
                        var f = (Unscaled(Mouse).X - bar.X) / bar.Width;
                        _media.Seek(TimeSpan.FromMilliseconds(dur.TotalMilliseconds * Math.Max(0, Math.Min(1, f))));
                    }));
                }
                if (dur > TimeSpan.Zero)
                {
                    g.DrawString(Format(pos), small, mutedB, new PointF(x0 - 1, py + 7));
                    var total = Format(dur);
                    var sz = g.MeasureString(total, small);
                    g.DrawString(total, small, mutedB, new PointF(card.Right - Pad - sz.Width + 2, py + 7));
                }

                // Visualiseur.
                if (Settings.Visualizer)
                {
                    const int bands = 44;
                    var levels = _levels(bands);
                    var vTop = py + 26;
                    var vH = card.Bottom - Pad + 2 - vTop;
                    var vW = card.Width - Pad * 2;
                    var gap = 2.4f;
                    var bw = (vW - gap * (bands - 1)) / bands;
                    for (var i = 0; i < bands; i++)
                    {
                        var lv = _media.IsPlaying ? levels[i] : 0;
                        var bh = Math.Max(2.5f, lv * vH);
                        var r = new RectangleF(x0 + i * (bw + gap), vTop + vH - bh, bw, bh);
                        using (var path = RoundRect(r, Math.Min(bw / 2, 2)))
                        using (var b = new LinearGradientBrush(new RectangleF(r.X, vTop - 1, r.Width, vH + 2),
                                   Theme.Accent, Theme.WithAlpha(Theme.Brick, 170), 90f))
                            g.FillPath(b, path);
                    }
                }
            }
        }

        private PointF Unscaled(Point p) => new PointF(p.X / _scale, p.Y / _scale);

        private void IconButton(Graphics g, RectangleF r, string glyph, Font font, Color color, Action onClick, string tooltip = null)
        {
            if (onClick != null && r.Contains(Unscaled(Mouse)))
                using (var b = new SolidBrush(Color.FromArgb(28, 255, 255, 255))) g.FillEllipse(b, r);
            using (var b = new SolidBrush(color)) CenterText(g, glyph, font, b, r);
            if (onClick != null) _hits.Add(new KeyValuePair<RectangleF, Action>(r, onClick));
        }

        private static void CenterText(Graphics g, string text, Font font, Brush brush, RectangleF r)
        {
            using (var f = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
                g.DrawString(text, font, brush, r, f);
        }

        private static string Format(TimeSpan t) =>
            t.TotalHours >= 1 ? t.ToString(@"h\:mm\:ss") : $"{(int)t.TotalMinutes}:{t.Seconds:00}";

        protected override void OnMouseMove(Point p) => Render();
        protected override void OnMouseLeave() => Render();

        protected override void OnClick(Point p)
        {
            var u = Unscaled(p);
            for (var i = _hits.Count - 1; i >= 0; i--)
            {
                if (!_hits[i].Key.Contains(u)) continue;
                _hits[i].Value?.Invoke();
                Render();
                return;
            }
        }
    }
}
