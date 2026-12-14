using System;
using System.Windows.Forms;
using Microsoft.Win32;

namespace PlatineBarre
{
    /// <summary>
    /// Réglages, dans HKCU\Software\Platine\Barre (lus aussi par l'appli Platine),
    /// et lancement au démarrage de Windows (HKCU\...\Run, valeur « PlatineBarre »).
    /// </summary>
    internal static class Settings
    {
        private const string KeyPath = @"Software\Platine\Barre";
        private const string RunPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        public const string RunName = "PlatineBarre";

        private static object Get(string name, object def)
        {
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(KeyPath)) return k?.GetValue(name, def) ?? def;
            }
            catch { return def; }
        }

        private static void Set(string name, object value, RegistryValueKind kind)
        {
            try
            {
                using (var k = Registry.CurrentUser.CreateSubKey(KeyPath)) k.SetValue(name, value, kind);
            }
            catch { }
        }

        /// <summary>Widget visible dans la barre des tâches.</summary>
        public static bool WidgetEnabled
        {
            get => Convert.ToInt32(Get("WidgetEnabled", 1)) != 0;
            set => Set("WidgetEnabled", value ? 1 : 0, RegistryValueKind.DWord);
        }

        /// <summary>« right » : à gauche de la zone de notification ; « left » : au début de la barre.</summary>
        public static string Position
        {
            get => Convert.ToString(Get("Position", "right"));
            set => Set("Position", value, RegistryValueKind.String);
        }

        /// <summary>Visualiseur audio (capture de ce qui sort des haut-parleurs).</summary>
        public static bool Visualizer
        {
            get => Convert.ToInt32(Get("Visualizer", 1)) != 0;
            set => Set("Visualizer", value ? 1 : 0, RegistryValueKind.DWord);
        }

        public static bool StartWithWindows
        {
            get
            {
                try
                {
                    using (var k = Registry.CurrentUser.OpenSubKey(RunPath)) return k?.GetValue(RunName) != null;
                }
                catch { return false; }
            }
            set
            {
                try
                {
                    using (var k = Registry.CurrentUser.CreateSubKey(RunPath))
                    {
                        if (value) k.SetValue(RunName, "\"" + Application.ExecutablePath + "\" --background");
                        else k.DeleteValue(RunName, false);
                    }
                }
                catch { }
            }
        }
    }
}
