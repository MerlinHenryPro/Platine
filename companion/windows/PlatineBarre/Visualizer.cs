using System;
using NAudio.Dsp;
using NAudio.Wave;

namespace PlatineBarre
{
    /// <summary>
    /// Visualiseur : écoute ce qui sort des haut-parleurs (capture « loopback » WASAPI, donc
    /// toutes les applis) et en tire des barres de fréquences lissées.
    /// </summary>
    internal sealed class Visualizer : IDisposable
    {
        private const int FftLog = 11;            // 2048 échantillons
        private const int FftSize = 1 << FftLog;
        private readonly float[] _ring = new float[FftSize];
        private int _ringPos;
        private readonly object _lock = new object();
        private WasapiLoopbackCapture _capture;
        private int _sampleRate = 48000;
        private float[] _levels = new float[0];
        private DateTime _lastData;
        private DateTime _retryAt;

        public bool Running => _capture != null;

        public void Start()
        {
            if (_capture != null || DateTime.Now < _retryAt) return;
            try
            {
                var c = new WasapiLoopbackCapture();
                _sampleRate = c.WaveFormat.SampleRate;
                c.DataAvailable += OnData;
                c.RecordingStopped += (s, e) =>
                {
                    // Sortie audio changée (casque branché…) : on relancera plus tard.
                    if (ReferenceEquals(_capture, c)) { _capture = null; _retryAt = DateTime.Now.AddSeconds(2); }
                    try { c.Dispose(); } catch { }
                };
                c.StartRecording();
                _capture = c;
                _lastData = DateTime.Now;
            }
            catch
            {
                _capture = null;
                _retryAt = DateTime.Now.AddSeconds(5);
            }
        }

        public void Stop()
        {
            var c = _capture;
            _capture = null;
            if (c == null) return;
            try { c.StopRecording(); } catch { }
        }

        private void OnData(object sender, WaveInEventArgs e)
        {
            var c = (WasapiLoopbackCapture)sender;
            var fmt = c.WaveFormat;
            var ch = Math.Max(1, fmt.Channels);
            lock (_lock)
            {
                _lastData = DateTime.Now;
                if (fmt.Encoding == WaveFormatEncoding.IeeeFloat && fmt.BitsPerSample == 32
                    || fmt.Encoding == WaveFormatEncoding.Extensible && fmt.BitsPerSample == 32)
                {
                    var frames = e.BytesRecorded / (4 * ch);
                    for (var i = 0; i < frames; i++)
                    {
                        float sum = 0;
                        for (var k = 0; k < ch; k++) sum += BitConverter.ToSingle(e.Buffer, (i * ch + k) * 4);
                        _ring[_ringPos] = sum / ch;
                        _ringPos = (_ringPos + 1) % FftSize;
                    }
                }
                else if (fmt.BitsPerSample == 16)
                {
                    var frames = e.BytesRecorded / (2 * ch);
                    for (var i = 0; i < frames; i++)
                    {
                        float sum = 0;
                        for (var k = 0; k < ch; k++) sum += BitConverter.ToInt16(e.Buffer, (i * ch + k) * 2) / 32768f;
                        _ring[_ringPos] = sum / ch;
                        _ringPos = (_ringPos + 1) % FftSize;
                    }
                }
            }
        }

        /// <summary>
        /// Niveaux (0..1) de <paramref name="bands"/> bandes de fréquences, de 50 Hz à 14 kHz en échelle
        /// logarithmique, lissés (montée rapide, descente douce). À appeler à chaque image.
        /// </summary>
        public float[] Levels(int bands)
        {
            if (_levels.Length != bands) _levels = new float[bands];
            var target = new float[bands];
            var silent = _capture == null || (DateTime.Now - _lastData).TotalMilliseconds > 400;
            if (!silent)
            {
                var buf = new Complex[FftSize];
                lock (_lock)
                {
                    for (var i = 0; i < FftSize; i++)
                    {
                        var s = _ring[(_ringPos + i) % FftSize];
                        buf[i].X = (float)(s * FastFourierTransform.HannWindow(i, FftSize));
                        buf[i].Y = 0;
                    }
                }
                FastFourierTransform.FFT(true, FftLog, buf);
                var binHz = (double)_sampleRate / FftSize;
                const double lo = 50, hi = 14000;
                for (var b = 0; b < bands; b++)
                {
                    var f0 = lo * Math.Pow(hi / lo, (double)b / bands);
                    var f1 = lo * Math.Pow(hi / lo, (double)(b + 1) / bands);
                    var i0 = Math.Max(1, (int)(f0 / binHz));
                    var i1 = Math.Min(FftSize / 2 - 1, Math.Max(i0, (int)(f1 / binHz)));
                    double peak = 0;
                    for (var i = i0; i <= i1; i++)
                    {
                        var m = Math.Sqrt(buf[i].X * buf[i].X + buf[i].Y * buf[i].Y);
                        if (m > peak) peak = m;
                    }
                    // dB → 0..1 (‑70 dB = rien, ‑15 dB = plein), un peu relevé dans les aigus.
                    var db = 20 * Math.Log10(peak + 1e-9) + 6 * (double)b / bands;
                    target[b] = (float)Math.Max(0, Math.Min(1, (db + 70) / 55));
                }
            }
            for (var b = 0; b < bands; b++)
            {
                var cur = _levels[b];
                var t = target[b];
                _levels[b] = t > cur ? cur + (t - cur) * 0.6f : cur + (t - cur) * 0.18f;
                if (_levels[b] < 0.004f) _levels[b] = 0;
            }
            return (float[])_levels.Clone();
        }

        /// <summary>Plus rien ne bouge (on peut arrêter l'animation).</summary>
        public bool AtRest
        {
            get
            {
                foreach (var l in _levels) if (l > 0) return false;
                return true;
            }
        }

        public void Dispose() => Stop();
    }
}
