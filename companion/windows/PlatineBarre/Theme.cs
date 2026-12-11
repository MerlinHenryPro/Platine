using System;
using System.Drawing;
using System.Linq;
using Microsoft.Win32;

namespace PlatineBarre
{
    /// <summary>Palette « Salon cosy » de Platine (assets/themes/default.json) et polices système.</summary>
    internal static class Theme
    {
        public static readonly Color Background = Color.FromArgb(0x1C, 0x15, 0x12);
        public static readonly Color Surface = Color.FromArgb(0x2A, 0x20, 0x1B);
        public static readonly Color Mortar = Color.FromArgb(0x4A, 0x3B, 0x32);
        public static readonly Color Accent = Color.FromArgb(0xE8, 0xA8, 0x5C);
        public static readonly Color AccentSoft = Color.FromArgb(0xD8, 0xC3, 0xA0);
        public static readonly Color Paper = Color.FromArgb(0xF3, 0xE9, 0xDC);
        public static readonly Color Brick = Color.FromArgb(0xA9, 0x63, 0x4A);
        public static readonly Color Vinyl = Color.FromArgb(0x12, 0x10, 0x12);
        public static readonly Color Platter = Color.FromArgb(0x3A, 0x2A, 0x20);

        private static string _textFont;
        private static string _iconFont;

        public static string TextFont => _textFont ?? (_textFont = Pick("Segoe UI Variable Text", "Segoe UI"));

        /// <summary>Icônes : Segoe Fluent Icons (Windows 11) ou Segoe MDL2 Assets (Windows 10).</summary>
        public static string IconFont => _iconFont ?? (_iconFont = Pick("Segoe Fluent Icons", "Segoe MDL2 Assets"));

        private static string Pick(params string[] names)
        {
            using (var fonts = new System.Drawing.Text.InstalledFontCollection())
            {
                foreach (var n in names)
                    if (fonts.Families.Any(f => string.Equals(f.Name, n, StringComparison.OrdinalIgnoreCase)))
                        return n;
            }
            return names.Last();
        }

        public const string IconPrev = "";
        public const string IconNext = "";
        public const string IconPlay = "";
        public const string IconPause = "";
        public const string IconShuffle = "";
        public const string IconRepeat = "";
        public const string IconRepeatOne = "";
        public const string IconOpen = "";

        /// <summary>La barre des tâches est-elle en thème clair ?</summary>
        public static bool TaskbarIsLight()
        {
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
                {
                    return k?.GetValue("SystemUsesLightTheme") is int v && v == 1;
                }
            }
            catch { return false; }
        }

        /// <summary>Police en pixels (taille donnée en points à 96 ppp, déjà multipliée par l'échelle).</summary>
        public static Font Font(float points, FontStyle style = FontStyle.Regular) =>
            new Font(TextFont, points * 96f / 72f, style, GraphicsUnit.Pixel);

        public static Font Icons(float points) => new Font(IconFont, points * 96f / 72f, FontStyle.Regular, GraphicsUnit.Pixel);

        public static Color WithAlpha(Color c, int a) => Color.FromArgb(Math.Max(0, Math.Min(255, a)), c);
    }
}
