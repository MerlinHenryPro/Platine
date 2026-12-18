using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;

namespace PlatineBarre
{
    internal static class Program
    {
        private const string MutexName = @"Local\PlatineBarre";
        private const string QuitEventName = @"Local\PlatineBarre.Quit";
        private const string ShowEventName = @"Local\PlatineBarre.Show";

        [STAThread]
        private static void Main(string[] args)
        {
            // « --quit » : demande à l'instance en cours de se fermer (utilisé par Platine et sa mise à jour).
            if (args.Contains("--quit"))
            {
                try { using (var ev = EventWaitHandle.OpenExisting(QuitEventName)) ev.Set(); } catch { }
                return;
            }

            using (var mutex = new Mutex(true, MutexName, out var first))
            {
                if (!first)
                {
                    // Déjà lancé : on ouvre simplement son panneau (sauf au démarrage de Windows).
                    if (!args.Contains("--background"))
                        try { using (var ev = EventWaitHandle.OpenExisting(ShowEventName)) ev.Set(); } catch { }
                    return;
                }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                SynchronizationContext.SetSynchronizationContext(new WindowsFormsSynchronizationContext());
                using (var quit = new EventWaitHandle(false, EventResetMode.AutoReset, QuitEventName))
                using (var show = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName))
                using (var app = new BarApp(quit, show, !args.Contains("--background")))
                {
                    Application.Run(app);
                }
            }
        }
    }

    /// <summary>
    /// L'appli en arrière-plan : icône de notification, widget dans la barre des tâches,
    /// panneau de contrôle, visualiseur.
    /// </summary>
    internal sealed class BarApp : ApplicationContext
    {
        private readonly SynchronizationContext _ui;
        private readonly MediaWatcher _media;
        private readonly Visualizer _viz = new Visualizer();
        private readonly NotifyIcon _tray;
        private readonly ContextMenuStrip _menu;
        private readonly Flyout _flyout;
        private TaskbarWidget _widget;
        private readonly System.Windows.Forms.Timer _frame = new System.Windows.Forms.Timer { Interval = 33 };
        private readonly System.Windows.Forms.Timer _watch = new System.Windows.Forms.Timer { Interval = 1500 };
        private readonly RegisteredWaitHandle _quitWait, _showWait;
        private DateTime _idleSince = DateTime.Now;

        public BarApp(EventWaitHandle quit, EventWaitHandle show, bool openPanel)
        {
            _ui = SynchronizationContext.Current;
            _media = new MediaWatcher(_ui);
            _media.Changed += OnMediaChanged;
            _flyout = new Flyout(_media, n => _viz.Levels(n), OpenPlatine);

            _menu = BuildMenu();
            _tray = new NotifyIcon
            {
                Icon = MakeIcon(),
                Text = "Platine",
                Visible = true,
                ContextMenuStrip = _menu,
            };
            _tray.MouseClick += (s, e) => { if (e.Button == MouseButtons.Left) ToggleFlyout(fromTray: true); };

            _frame.Tick += (s, e) => OnFrame();
            _watch.Tick += (s, e) => Watchdog();
            _watch.Start();

            _quitWait = ThreadPool.RegisterWaitForSingleObject(quit, (o, t) => _ui.Post(_ => ExitThread(), null), null, -1, false);
            _showWait = ThreadPool.RegisterWaitForSingleObject(show, (o, t) => _ui.Post(_ => ToggleFlyout(fromTray: true), null), null, -1, false);

            _ = _media.StartAsync();
            Watchdog();
            if (openPanel) _ui.Post(_ => ToggleFlyout(fromTray: true), null);
        }

        // ---------- Menu de l'icône de notification ----------

        private ToolStripMenuItem _miWidget, _miLeft, _miRight, _miViz, _miStartup;

        private ContextMenuStrip BuildMenu()
        {
            var m = new ContextMenuStrip { ShowImageMargin = false, ShowCheckMargin = true };
            m.Items.Add(new ToolStripMenuItem("Ouvrir Platine", null, (s, e) => OpenPlatine()) { Font = new Font(SystemFonts.MenuFont, FontStyle.Bold) });
            m.Items.Add(new ToolStripMenuItem("Panneau de lecture", null, (s, e) => ToggleFlyout(fromTray: true)));
            m.Items.Add(new ToolStripSeparator());
            // Réglage gardé dans le registre : le widget reste masqué après un redémarrage du PC.
            _miWidget = new ToolStripMenuItem("Afficher le widget dans la barre", null, (s, e) =>
            {
                Settings.WidgetEnabled = !Settings.WidgetEnabled;
                Watchdog();
                if (!Settings.WidgetEnabled)
                    _tray.ShowBalloonTip(4000, "Widget masqué",
                        "Il le restera, même après un redémarrage. Clic droit sur l'icône vinyle pour le réafficher.", ToolTipIcon.None);
            });
            var pos = new ToolStripMenuItem("Position du widget");
            _miRight = new ToolStripMenuItem("À côté de l'horloge", null, (s, e) => { Settings.Position = "right"; Watchdog(); });
            _miLeft = new ToolStripMenuItem("À gauche de la barre", null, (s, e) => { Settings.Position = "left"; Watchdog(); });
            pos.DropDownItems.Add(_miRight);
            pos.DropDownItems.Add(_miLeft);
            _miViz = new ToolStripMenuItem("Visualiseur audio", null, (s, e) => { Settings.Visualizer = !Settings.Visualizer; Redraw(); });
            _miStartup = new ToolStripMenuItem("Lancer au démarrage de Windows", null, (s, e) => Settings.StartWithWindows = !Settings.StartWithWindows);
            m.Items.Add(_miWidget);
            m.Items.Add(pos);
            m.Items.Add(_miViz);
            m.Items.Add(_miStartup);
            m.Items.Add(new ToolStripSeparator());
            // Quitter depuis le menu = on ne le relance plus (ni au démarrage de Windows, ni à
            // l'ouverture de Platine) jusqu'à ce qu'on le réactive dans Platine > Réglages.
            m.Items.Add(new ToolStripMenuItem("Quitter (ne plus lancer au démarrage)", null, (s, e) =>
            {
                Settings.StartWithWindows = false;
                ExitThread();
            }));
            m.Opening += (s, e) =>
            {
                _miWidget.Checked = Settings.WidgetEnabled;
                _miRight.Checked = Settings.Position != "left";
                _miLeft.Checked = Settings.Position == "left";
                _miViz.Checked = Settings.Visualizer;
                _miStartup.Checked = Settings.StartWithWindows;
            };
            return m;
        }

        /// <summary>Icône de notification : un petit vinyle à étiquette ambrée.</summary>
        private static Icon MakeIcon()
        {
            using (var bmp = new Bitmap(32, 32))
            {
                using (var g = Graphics.FromImage(bmp))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.Clear(Color.Transparent);
                    using (var b = new SolidBrush(Theme.Vinyl)) g.FillEllipse(b, 1, 1, 30, 30);
                    using (var p = new Pen(Color.FromArgb(0x5A, 0x4A, 0x40), 1)) { g.DrawEllipse(p, 5, 5, 22, 22); g.DrawEllipse(p, 8.5f, 8.5f, 15, 15); }
                    using (var b = new SolidBrush(Theme.Accent)) g.FillEllipse(b, 11, 11, 10, 10);
                    using (var b = new SolidBrush(Theme.Vinyl)) g.FillEllipse(b, 15, 15, 2, 2);
                }
                return Icon.FromHandle(bmp.GetHicon());
            }
        }

        // ---------- Widget ----------

        private void Watchdog()
        {
            var want = Settings.WidgetEnabled && _media.HasSession;
            if (!Settings.WidgetEnabled)
            {
                DropWidget();
            }
            else if (_widget == null || !_widget.Created || !Native.IsWindow(_widget.Taskbar))
            {
                DropWidget();
                _widget = TaskbarWidget.Attach(_media, n => _viz.Levels(n));
                if (_widget != null)
                {
                    _widget.Clicked += () => ToggleFlyout(fromTray: false);
                    _widget.RightClicked += p => _menu.Show(Cursor.Position);
                    var w = _widget;
                    _widget.Destroyed += () => { if (ReferenceEquals(_widget, w)) _widget = null; };
                }
            }
            if (_widget != null)
            {
                if (!_widget.Reposition()) { DropWidget(); return; }
                if (want && !_widget.Visible) { _widget.Render(); _widget.Show(false); }
                else if (!want && _widget.Visible) _widget.Hide();
            }
            UpdateAnimation();
        }

        private void DropWidget()
        {
            if (_widget == null) return;
            var w = _widget;
            _widget = null;
            try { w.Dispose(); } catch { }
        }

        private void OnMediaChanged()
        {
            _tray.Text = Truncate(_media.HasSession ? $"{_media.Title} — {_media.Artist}".Trim(' ', '—') : "Platine", 60);
            if (_media.IsPlaying) _idleSince = DateTime.Now;
            var want = Settings.WidgetEnabled && _media.HasSession;
            if (_widget != null && want != _widget.Visible) Watchdog();
            Redraw();
            UpdateAnimation();
        }

        private static string Truncate(string s, int n) => s.Length <= n ? s : s.Substring(0, n - 1) + "…";

        private void Redraw()
        {
            if (_widget != null && _widget.Visible) _widget.Render();
            if (_flyout.Visible) _flyout.Render();
        }

        /// <summary>
        /// Animation (visualiseur, progression) seulement quand quelque chose joue et qu'on voit le
        /// widget ou le panneau ; la capture audio s'arrête quelques secondes après la pause.
        /// </summary>
        private void UpdateAnimation()
        {
            var visible = (_widget != null && _widget.Visible) || _flyout.Visible;
            var vizWanted = Settings.Visualizer && visible && (_media.IsPlaying || (DateTime.Now - _idleSince).TotalSeconds < 3);
            if (vizWanted) _viz.Start(); else if (_viz.Running && _viz.AtRest) _viz.Stop();
            var animate = visible && (vizWanted || !_viz.AtRest || (_flyout.Visible && _media.IsPlaying));
            if (animate && !_frame.Enabled) _frame.Start();
            if (!animate && _frame.Enabled) { _frame.Stop(); Redraw(); }
        }

        private int _frameCount;

        private void OnFrame()
        {
            _frameCount++;
            var vizOn = Settings.Visualizer && _viz.Running;
            // Sans visualiseur, la progression du panneau n'a besoin que de 4 images par seconde.
            if (vizOn || _frameCount % 8 == 0) Redraw();
            if (_frameCount % 15 == 0) UpdateAnimation();
        }

        // ---------- Panneau ----------

        private void ToggleFlyout(bool fromTray)
        {
            if (_flyout.Visible) { _flyout.Hide(); UpdateAnimation(); return; }
            if (!fromTray && _flyout.JustHidden) return;
            Rectangle anchor;
            float scale;
            bool below;
            if (_widget != null && _widget.Visible && !fromTray)
            {
                anchor = _widget.ScreenBounds;
                scale = _widget.Scale;
                below = _widget.TaskbarAtTop;
            }
            else
            {
                var p = Cursor.Position;
                anchor = new Rectangle(p.X - 1, p.Y - 1, 2, 2);
                var tray = Native.FindWindow("Shell_TrayWnd", null);
                scale = 1;
                below = false;
                if (tray != IntPtr.Zero)
                {
                    try { scale = Native.GetDpiForWindow(tray) / 96f; } catch { }
                    if (Native.GetWindowRect(tray, out var r)) below = r.Top <= 0 && r.Bottom < Screen.PrimaryScreen.Bounds.Height / 2;
                }
                if (scale <= 0) scale = 1;
            }
            _media.Refresh();
            _flyout.ShowAt(anchor, scale, below);
            UpdateAnimation();
        }

        /// <summary>Ramène Platine au premier plan, ou le lance (il est dans le dossier parent).</summary>
        private void OpenPlatine()
        {
            _flyout.Hide();
            try
            {
                var running = Process.GetProcessesByName("platine").FirstOrDefault(p => p.MainWindowHandle != IntPtr.Zero);
                if (running != null)
                {
                    Native.ShowWindow(running.MainWindowHandle, 9); // SW_RESTORE
                    Native.SetForegroundWindow(running.MainWindowHandle);
                    return;
                }
                var dir = Path.GetDirectoryName(Application.ExecutablePath);
                foreach (var candidate in new[] { Path.Combine(dir, "..", "platine.exe"), Path.Combine(dir, "platine.exe") })
                {
                    var full = Path.GetFullPath(candidate);
                    if (!File.Exists(full)) continue;
                    Process.Start(new ProcessStartInfo(full) { WorkingDirectory = Path.GetDirectoryName(full), UseShellExecute = true });
                    return;
                }
            }
            catch { }
        }

        protected override void ExitThreadCore()
        {
            _frame.Stop();
            _watch.Stop();
            _tray.Visible = false;
            DropWidget();
            _flyout.Dispose();
            _viz.Dispose();
            base.ExitThreadCore();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                _quitWait?.Unregister(null);
                _showWait?.Unregister(null);
                _tray.Dispose();
                _menu.Dispose();
                _frame.Dispose();
                _watch.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}
