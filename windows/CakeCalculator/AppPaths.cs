using System;
using System.IO;

namespace CakeCalculator;

/// <summary>Пути данных приложения (per-user, без прав администратора).</summary>
internal static class AppPaths
{
    public static string LocalRoot =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CakeCalculator");

    public static string RoamingRoot =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "CakeCalculator");

    public static string WebView2UserData => Path.Combine(LocalRoot, "WebView2");

    public static string WindowStateFile => Path.Combine(RoamingRoot, "window.json");

    public static void EnsureDirectories()
    {
        Directory.CreateDirectory(LocalRoot);
        Directory.CreateDirectory(RoamingRoot);
        Directory.CreateDirectory(WebView2UserData);
    }
}
