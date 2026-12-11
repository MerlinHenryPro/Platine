using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Windows.Media.Control;
using Windows.Storage.Streams;
using WinMedia = Windows.Media;

namespace PlatineBarre
{
    /// <summary>
    /// Suit ce qui est joué sur le PC, quelle que soit l'appli (Platine, Spotify, navigateur…),
    /// via les sessions média de Windows (GlobalSystemMediaTransportControlsSessionManager),
    /// et pilote la session choisie.
    /// Tous les événements sont ramenés sur le fil de l'interface.
    /// </summary>
    internal sealed class MediaWatcher
    {
        private readonly SynchronizationContext _ui;
        private GlobalSystemMediaTransportControlsSessionManager _manager;
        private GlobalSystemMediaTransportControlsSession _session;
        private readonly HashSet<GlobalSystemMediaTransportControlsSession> _hooked =
            new HashSet<GlobalSystemMediaTransportControlsSession>();

        /// <summary>Session choisie à la main dans le panneau (sinon : la session « courante » de Windows).</summary>
        private string _pinnedId;
        private int _refreshToken;

        public event Action Changed;

        public bool HasSession => _session != null;
        public string Title { get; private set; } = "";
        public string Artist { get; private set; } = "";
        public string Album { get; private set; } = "";
        public string AppName { get; private set; } = "";
        public string AppId { get; private set; } = "";
        public Image Cover { get; private set; }
        public bool IsPlaying { get; private set; }
        public bool CanPrevious { get; private set; }
        public bool CanNext { get; private set; }
        public bool CanPlayPause { get; private set; }
        public bool CanSeek { get; private set; }
        public bool? Shuffle { get; private set; }
        public WinMedia.MediaPlaybackAutoRepeatMode? Repeat { get; private set; }
        public int SessionCount { get; private set; }
        public int SessionIndex { get; private set; }

        private TimeSpan _position, _start, _end;
        private DateTimeOffset _positionAt;
        private double _rate = 1;

        public TimeSpan Duration => _end - _start > TimeSpan.Zero ? _end - _start : TimeSpan.Zero;

        /// <summary>Position estimée maintenant (Windows ne la renvoie que de temps en temps).</summary>
        public TimeSpan Position
        {
            get
            {
                var p = _position - _start;
                if (IsPlaying && _positionAt != default(DateTimeOffset))
                {
                    var dt = DateTimeOffset.Now - _positionAt;
                    if (dt > TimeSpan.Zero && dt < TimeSpan.FromHours(6)) p += TimeSpan.FromTicks((long)(dt.Ticks * _rate));
                }
                if (p < TimeSpan.Zero) p = TimeSpan.Zero;
                if (Duration > TimeSpan.Zero && p > Duration) p = Duration;
                return p;
            }
        }

        public bool IsPlatine => AppId.IndexOf("platine", StringComparison.OrdinalIgnoreCase) >= 0
                                 && AppId.IndexOf("barre", StringComparison.OrdinalIgnoreCase) < 0;

        public MediaWatcher(SynchronizationContext ui) { _ui = ui; }

        public async Task StartAsync()
        {
            try
            {
                _manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            }
            catch
            {
                return; // Windows trop ancien : pas de sessions média.
            }
            _manager.SessionsChanged += (s, e) => Post(Refresh);
            _manager.CurrentSessionChanged += (s, e) => Post(Refresh);
            Refresh();
        }

        private void Post(Action a) => _ui.Post(_ => { try { a(); } catch { } }, null);

        private IReadOnlyList<GlobalSystemMediaTransportControlsSession> Sessions()
        {
            try { return _manager?.GetSessions()?.ToList() ?? new List<GlobalSystemMediaTransportControlsSession>(); }
            catch { return new List<GlobalSystemMediaTransportControlsSession>(); }
        }

        /// <summary>Recalcule la session suivie et relit tout.</summary>
        public void Refresh()
        {
            if (_manager == null) return;
            var sessions = Sessions();
            foreach (var s in sessions) Hook(s);

            GlobalSystemMediaTransportControlsSession chosen = null;
            if (_pinnedId != null) chosen = sessions.FirstOrDefault(s => Id(s) == _pinnedId);
            if (chosen == null)
            {
                _pinnedId = null;
                try { chosen = _manager.GetCurrentSession(); } catch { }
                // La session « courante » est en pause mais une autre joue : on suit celle qui joue.
                if (chosen == null || !Playing(chosen))
                {
                    var playing = sessions.FirstOrDefault(Playing);
                    if (playing != null) chosen = playing;
                }
                if (chosen == null) chosen = sessions.FirstOrDefault();
            }

            SessionCount = sessions.Count;
            SessionIndex = chosen == null ? 0 : Math.Max(0, sessions.ToList().FindIndex(s => Id(s) == Id(chosen)));

            var changedSession = !ReferenceEquals(chosen, _session) && (chosen == null || _session == null || Id(chosen) != Id(_session));
            _session = chosen;
            if (_session == null)
            {
                Clear();
                Changed?.Invoke();
                return;
            }
            if (changedSession) Cover = null;
            AppId = Id(_session);
            AppName = PrettyName(AppId);
            ReadPlayback();
            ReadTimeline();
            _ = ReadPropertiesAsync();
            Changed?.Invoke();
        }

        private void Clear()
        {
            Title = Artist = Album = AppName = AppId = "";
            Cover = null;
            IsPlaying = CanNext = CanPrevious = CanPlayPause = CanSeek = false;
            Shuffle = null;
            Repeat = null;
            _position = _start = _end = TimeSpan.Zero;
        }

        private static string Id(GlobalSystemMediaTransportControlsSession s)
        {
            try { return s.SourceAppUserModelId ?? ""; } catch { return ""; }
        }

        private static bool Playing(GlobalSystemMediaTransportControlsSession s)
        {
            try { return s.GetPlaybackInfo()?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing; }
            catch { return false; }
        }

        private void Hook(GlobalSystemMediaTransportControlsSession s)
        {
            if (!_hooked.Add(s)) return;
            s.MediaPropertiesChanged += (x, e) => Post(() => { if (Same(x)) _ = ReadPropertiesAsync(); });
            s.PlaybackInfoChanged += (x, e) => Post(() =>
            {
                // Une autre appli se met à jouer : on la suit si rien n'est épinglé.
                if (!Same(x) && _pinnedId == null && Playing(x) && (_session == null || !Playing(_session))) { Refresh(); return; }
                if (Same(x)) { ReadPlayback(); Changed?.Invoke(); }
            });
            s.TimelinePropertiesChanged += (x, e) => Post(() => { if (Same(x)) { ReadTimeline(); Changed?.Invoke(); } });
        }

        private bool Same(GlobalSystemMediaTransportControlsSession s) => _session != null && Id(s) == Id(_session);

        private void ReadPlayback()
        {
            try
            {
                var info = _session.GetPlaybackInfo();
                var wasPlaying = IsPlaying;
                IsPlaying = info.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
                var c = info.Controls;
                CanPrevious = c.IsPreviousEnabled;
                CanNext = c.IsNextEnabled;
                CanPlayPause = c.IsPlayPauseToggleEnabled || c.IsPlayEnabled || c.IsPauseEnabled;
                CanSeek = c.IsPlaybackPositionEnabled;
                Shuffle = c.IsShuffleEnabled ? info.IsShuffleActive : null;
                Repeat = c.IsRepeatEnabled ? info.AutoRepeatMode : null;
                _rate = info.PlaybackRate ?? 1;
                if (_rate <= 0) _rate = 1;
                if (wasPlaying != IsPlaying)
                {
                    // Pause / reprise : on fige ou relance l'estimation de la position.
                    var now = Position + _start;
                    _position = now;
                    _positionAt = DateTimeOffset.Now;
                }
            }
            catch { }
        }

        private void ReadTimeline()
        {
            try
            {
                var t = _session.GetTimelineProperties();
                _start = t.StartTime;
                _end = t.EndTime;
                _position = t.Position;
                _positionAt = t.LastUpdatedTime.Year > 2000 ? t.LastUpdatedTime : DateTimeOffset.Now;
                // Certaines applis renvoient une date de mise à jour très ancienne : on se méfie.
                if (DateTimeOffset.Now - _positionAt > TimeSpan.FromHours(6)) _positionAt = DateTimeOffset.Now;
            }
            catch { }
        }

        private async Task ReadPropertiesAsync()
        {
            var token = Interlocked.Increment(ref _refreshToken);
            var session = _session;
            if (session == null) return;
            try
            {
                var p = await session.TryGetMediaPropertiesAsync();
                if (token != _refreshToken || !ReferenceEquals(session, _session) || p == null) return;
                var titleChanged = Title != (p.Title ?? "") || Artist != (p.Artist ?? "");
                Title = p.Title ?? "";
                Artist = string.IsNullOrEmpty(p.Artist) ? (p.AlbumArtist ?? "") : p.Artist;
                Album = p.AlbumTitle ?? "";
                Changed?.Invoke();
                if (p.Thumbnail != null)
                {
                    var img = await LoadThumbnailAsync(p.Thumbnail);
                    if (token != _refreshToken) { img?.Dispose(); return; }
                    var old = Cover;
                    Cover = img;
                    if (old != null && !ReferenceEquals(old, img)) old.Dispose();
                }
                else if (titleChanged)
                {
                    Cover?.Dispose();
                    Cover = null;
                }
                Changed?.Invoke();
            }
            catch { }
        }

        private static async Task<Image> LoadThumbnailAsync(IRandomAccessStreamReference reference)
        {
            try
            {
                using (var stream = await reference.OpenReadAsync())
                using (var net = stream.AsStreamForRead())
                {
                    var ms = new MemoryStream();
                    await net.CopyToAsync(ms);
                    ms.Position = 0;
                    using (var raw = Image.FromStream(ms))
                    {
                        // Copie réduite : l'image d'origine garde son flux ouvert sinon.
                        var size = Math.Min(256, Math.Max(raw.Width, raw.Height));
                        var scale = (float)size / Math.Max(raw.Width, raw.Height);
                        var bmp = new Bitmap(Math.Max(1, (int)(raw.Width * scale)), Math.Max(1, (int)(raw.Height * scale)));
                        using (var g = Graphics.FromImage(bmp))
                        {
                            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                            g.DrawImage(raw, 0, 0, bmp.Width, bmp.Height);
                        }
                        return bmp;
                    }
                }
            }
            catch { return null; }
        }

        /// <summary>« Spotify.exe » → « Spotify », « Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic » → « Zune Music »…</summary>
        public static string PrettyName(string aumid)
        {
            if (string.IsNullOrEmpty(aumid)) return "";
            var known = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
            {
                { "chrome", "Chrome" }, { "msedge", "Edge" }, { "firefox", "Firefox" }, { "opera", "Opera" },
                { "brave", "Brave" }, { "spotify", "Spotify" }, { "vlc", "VLC" }, { "platine", "Platine" },
                { "deezer", "Deezer" }, { "Microsoft.ZuneMusic", "Lecteur multimédia" }, { "discord", "Discord" },
            };
            var s = aumid;
            var bang = s.LastIndexOf('!');
            if (bang >= 0) s = s.Substring(0, bang);
            s = s.Split('\\').Last();
            if (s.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) s = s.Substring(0, s.Length - 4);
            var underscore = s.IndexOf('_');
            if (underscore > 0) s = s.Substring(0, underscore);
            foreach (var k in known)
                if (s.IndexOf(k.Key, StringComparison.OrdinalIgnoreCase) >= 0) return k.Value;
            var dot = s.LastIndexOf('.');
            if (dot >= 0 && dot < s.Length - 1) s = s.Substring(dot + 1);
            return s.Length > 0 ? char.ToUpper(s[0]) + s.Substring(1) : aumid;
        }

        // ---- Commandes ----

        private async void Do(Func<GlobalSystemMediaTransportControlsSession, Windows.Foundation.IAsyncOperation<bool>> op)
        {
            var s = _session;
            if (s == null) return;
            try { await op(s); } catch { }
        }

        public void PlayPause() => Do(s => s.TryTogglePlayPauseAsync());
        public void Next() => Do(s => s.TrySkipNextAsync());
        public void Previous() => Do(s => s.TrySkipPreviousAsync());

        public void Seek(TimeSpan position)
        {
            _position = _start + position;
            _positionAt = DateTimeOffset.Now;
            Do(s => s.TryChangePlaybackPositionAsync((_start + position).Ticks));
        }

        public void ToggleShuffle()
        {
            if (Shuffle == null) return;
            var v = !Shuffle.Value;
            Do(s => s.TryChangeShuffleActiveAsync(v));
        }

        public void CycleRepeat()
        {
            if (Repeat == null) return;
            var next = Repeat == WinMedia.MediaPlaybackAutoRepeatMode.None ? WinMedia.MediaPlaybackAutoRepeatMode.List
                : Repeat == WinMedia.MediaPlaybackAutoRepeatMode.List ? WinMedia.MediaPlaybackAutoRepeatMode.Track
                : WinMedia.MediaPlaybackAutoRepeatMode.None;
            Do(s => s.TryChangeAutoRepeatModeAsync(next));
        }

        /// <summary>Passe à la session suivante (ou précédente) quand plusieurs applis jouent.</summary>
        public void CycleSession(int dir)
        {
            var sessions = Sessions();
            if (sessions.Count < 2) return;
            var i = _session == null ? 0 : sessions.ToList().FindIndex(s => Id(s) == Id(_session));
            i = ((i + dir) % sessions.Count + sessions.Count) % sessions.Count;
            _pinnedId = Id(sessions[i]);
            Refresh();
        }
    }
}
