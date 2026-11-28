using System;
using System.Drawing;
using System.IO;
using System.Text.Json;
using System.Windows.Forms;

namespace CakeCalculator;

/// <summary>Запоминание положения/размера окна в %APPDATA%\CakeCalculator\window.json.</summary>
internal static class WindowGeometry
{
    private sealed class State
    {
        public int Left { get; set; }
        public int Top { get; set; }
        public int Width { get; set; }
        public int Height { get; set; }
        public bool Maximized { get; set; }
    }

    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };

    public static void Apply(Form form)
    {
        try
        {
            string path = AppPaths.WindowStateFile;
            if (!File.Exists(path))
            {
                return;
            }

            State? state = JsonSerializer.Deserialize<State>(File.ReadAllText(path));
            if (state is null || state.Width <= 0 || state.Height <= 0)
            {
                return;
            }

            var saved = new Rectangle(state.Left, state.Top, state.Width, state.Height);
            Rectangle usable = Screen.FromRectangle(saved).WorkingArea;
            var minimum = new Size(
                Math.Max(form.MinimumSize.Width, 640),
                Math.Max(form.MinimumSize.Height, 480));

            if (!SystemInformation.VirtualScreen.IntersectsWith(saved) || usable.IsEmpty)
            {
                return;
            }

            form.StartPosition = FormStartPosition.Manual;
            form.Bounds = new Rectangle(
                saved.Left,
                saved.Top,
                Math.Max(saved.Width, minimum.Width),
                Math.Max(saved.Height, minimum.Height));

            if (state.Maximized)
            {
                form.WindowState = FormWindowState.Maximized;
            }
        }
        catch
        {
            // повреждённый/недоступный файл геометрии не должен мешать запуску
        }
    }

    public static void Save(Form form)
    {
        try
        {
            Directory.CreateDirectory(AppPaths.RoamingRoot);
            Rectangle bounds = form.WindowState == FormWindowState.Normal ? form.Bounds : form.RestoreBounds;
            var state = new State
            {
                Left = bounds.Left,
                Top = bounds.Top,
                Width = bounds.Width,
                Height = bounds.Height,
                Maximized = form.WindowState == FormWindowState.Maximized,
            };
            File.WriteAllText(AppPaths.WindowStateFile, JsonSerializer.Serialize(state, Options));
        }
        catch
        {
            // геометрия — не критичная функция
        }
    }
}
