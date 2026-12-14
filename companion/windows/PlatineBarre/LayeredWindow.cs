using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Windows.Forms;

namespace PlatineBarre
{
    /// <summary>
    /// Fenêtre dessinée à la main avec transparence par pixel (UpdateLayeredWindow) :
    /// coins arrondis nets, texte lissé, et fond transparent dans la barre des tâches.
    /// </summary>
    internal abstract class LayeredWindow : NativeWindow, IDisposable
    {
        protected Size ClientSize;
        private bool _tracking;
        protected bool Hovered;
        protected Point Mouse = new Point(-1, -1);

        /// <summary>Position à l'écran (fenêtre principale) ou dans le parent (fenêtre enfant).</summary>
        protected Point Location;
        protected readonly bool IsChild;

        protected LayeredWindow(bool child) { IsChild = child; }

        public bool Created => Handle != IntPtr.Zero && Native.IsWindow(Handle);

        public void Create(IntPtr parent, Rectangle bounds, int style, int exStyle)
        {
            Location = bounds.Location;
            ClientSize = bounds.Size;
            var cp = new CreateParams
            {
                Caption = "Platine",
                X = bounds.X,
                Y = bounds.Y,
                Width = bounds.Width,
                Height = bounds.Height,
                Style = style,
                ExStyle = exStyle | Native.WS_EX_LAYERED,
                Parent = parent,
            };
            CreateHandle(cp);
        }

        public void SetBounds(Rectangle r)
        {
            Location = r.Location;
            ClientSize = r.Size;
            if (Created)
                Native.SetWindowPos(Handle, IntPtr.Zero, r.X, r.Y, r.Width, r.Height,
                    Native.SWP_NOZORDER | Native.SWP_NOACTIVATE);
        }

        protected abstract void Paint(Graphics g);

        /// <summary>Redessine la fenêtre entière.</summary>
        public void Render()
        {
            if (!Created || ClientSize.Width <= 0 || ClientSize.Height <= 0) return;
            using (var bmp = new Bitmap(ClientSize.Width, ClientSize.Height, PixelFormat.Format32bppPArgb))
            {
                using (var g = Graphics.FromImage(bmp))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                    g.CompositingQuality = CompositingQuality.HighQuality;
                    g.Clear(Color.Transparent);
                    Paint(g);
                }
                Push(bmp);
            }
        }

        private void Push(Bitmap bmp)
        {
            var screenDc = Native.GetDC(IntPtr.Zero);
            var memDc = Native.CreateCompatibleDC(screenDc);
            var hBmp = IntPtr.Zero;
            var old = IntPtr.Zero;
            try
            {
                hBmp = bmp.GetHbitmap(Color.FromArgb(0));
                old = Native.SelectObject(memDc, hBmp);
                var size = new Native.SIZE(bmp.Width, bmp.Height);
                var src = new Native.POINT(0, 0);
                var blend = new Native.BLENDFUNCTION
                {
                    BlendOp = Native.AC_SRC_OVER,
                    BlendFlags = 0,
                    SourceConstantAlpha = 255,
                    AlphaFormat = Native.AC_SRC_ALPHA,
                };
                if (IsChild)
                {
                    // Fenêtre enfant : la position est gérée par SetWindowPos.
                    Native.UpdateLayeredWindow(Handle, IntPtr.Zero, IntPtr.Zero, ref size, memDc, ref src, 0, ref blend, Native.ULW_ALPHA);
                }
                else
                {
                    var dst = new Native.POINT(Location.X, Location.Y);
                    Native.UpdateLayeredWindow(Handle, screenDc, ref dst, ref size, memDc, ref src, 0, ref blend, Native.ULW_ALPHA);
                }
            }
            finally
            {
                if (old != IntPtr.Zero) Native.SelectObject(memDc, old);
                if (hBmp != IntPtr.Zero) Native.DeleteObject(hBmp);
                Native.DeleteDC(memDc);
                Native.ReleaseDC(IntPtr.Zero, screenDc);
            }
        }

        protected virtual void OnMouseMove(Point p) { }
        protected virtual void OnMouseLeave() { }
        protected virtual void OnMouseDown(Point p) { }
        protected virtual void OnClick(Point p) { }
        protected virtual void OnRightClick(Point p) { }
        protected virtual void OnWheel(int delta) { }
        protected virtual void OnDeactivated() { }
        protected virtual void OnDestroyed() { }

        protected override void WndProc(ref Message m)
        {
            switch (m.Msg)
            {
                case Native.WM_MOUSEMOVE:
                    if (!_tracking)
                    {
                        var tme = new Native.TRACKMOUSEEVENT
                        {
                            cbSize = System.Runtime.InteropServices.Marshal.SizeOf(typeof(Native.TRACKMOUSEEVENT)),
                            dwFlags = Native.TME_LEAVE,
                            hwndTrack = Handle,
                        };
                        Native.TrackMouseEvent(ref tme);
                        _tracking = true;
                    }
                    Hovered = true;
                    Mouse = new Point(Native.LoWord(m.LParam), Native.HiWord(m.LParam));
                    OnMouseMove(Mouse);
                    break;
                case Native.WM_MOUSELEAVE:
                    _tracking = false;
                    Hovered = false;
                    Mouse = new Point(-1, -1);
                    OnMouseLeave();
                    break;
                case Native.WM_LBUTTONDOWN:
                    OnMouseDown(new Point(Native.LoWord(m.LParam), Native.HiWord(m.LParam)));
                    break;
                case Native.WM_LBUTTONUP:
                    OnClick(new Point(Native.LoWord(m.LParam), Native.HiWord(m.LParam)));
                    break;
                case Native.WM_RBUTTONUP:
                    OnRightClick(new Point(Native.LoWord(m.LParam), Native.HiWord(m.LParam)));
                    break;
                case Native.WM_MOUSEWHEEL:
                    OnWheel(Native.HiWord(m.WParam));
                    break;
                case Native.WM_ACTIVATE:
                    if (Native.LoWord(m.WParam) == 0) OnDeactivated();
                    break;
                case Native.WM_SETCURSOR:
                    Cursor.Current = Cursors.Hand;
                    m.Result = new IntPtr(1);
                    return;
                case Native.WM_DESTROY:
                    base.WndProc(ref m);
                    OnDestroyed();
                    return;
            }
            base.WndProc(ref m);
        }

        public void Show(bool activate)
        {
            if (Created) Native.ShowWindow(Handle, activate ? Native.SW_SHOW : Native.SW_SHOWNOACTIVATE);
        }

        public void Hide()
        {
            if (Created) Native.ShowWindow(Handle, Native.SW_HIDE);
        }

        public bool Visible => Created && Native.IsWindowVisible(Handle);

        public virtual void Dispose()
        {
            if (Handle != IntPtr.Zero) DestroyHandle();
        }

        // ---- Outils de dessin partagés ----

        public static GraphicsPath RoundRect(RectangleF r, float radius)
        {
            var p = new GraphicsPath();
            var d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
            if (d <= 0.5f) { p.AddRectangle(r); return p; }
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        public static void DrawCover(Graphics g, Image cover, RectangleF r, float radius, Color placeholder, Color groove)
        {
            using (var path = RoundRect(r, radius))
            {
                if (cover != null)
                {
                    var state = g.Save();
                    g.SetClip(path);
                    // Recadrage carré centré.
                    var s = Math.Min(cover.Width, cover.Height);
                    var src = new RectangleF((cover.Width - s) / 2f, (cover.Height - s) / 2f, s, s);
                    g.DrawImage(cover, r, src, GraphicsUnit.Pixel);
                    g.Restore(state);
                }
                else
                {
                    // Pas de pochette : un petit disque, dans l'esprit de Platine.
                    using (var b = new SolidBrush(placeholder)) g.FillPath(b, path);
                    var c = new PointF(r.X + r.Width / 2, r.Y + r.Height / 2);
                    var rad = r.Width * 0.36f;
                    using (var b = new SolidBrush(Theme.Vinyl)) g.FillEllipse(b, c.X - rad, c.Y - rad, rad * 2, rad * 2);
                    using (var pen = new Pen(groove, Math.Max(1f, r.Width / 60f)))
                    {
                        for (var k = 0.55f; k < 0.95f; k += 0.18f)
                            g.DrawEllipse(pen, c.X - rad * k, c.Y - rad * k, rad * 2 * k, rad * 2 * k);
                    }
                    var lab = rad * 0.34f;
                    using (var b = new SolidBrush(Theme.Accent)) g.FillEllipse(b, c.X - lab, c.Y - lab, lab * 2, lab * 2);
                }
            }
        }
    }
}
