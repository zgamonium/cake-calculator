using System;
using System.Drawing;
using System.IO;
using System.Reflection;

namespace CakeCalculator;

internal static class AppIcon
{
    /// <summary>Иконка окна: берётся из встроенных ресурсов (src/assets/icon.ico).</summary>
    public static Icon? Load()
    {
        try
        {
            Assembly asm = typeof(AppIcon).Assembly;
            using Stream? stream = asm.GetManifestResourceStream("frontend/assets/icon.ico");
            if (stream is not null)
            {
                return new Icon(stream);
            }
        }
        catch
        {
            // ниже — резервный вариант
        }

        try
        {
            return Icon.ExtractAssociatedIcon(Environment.ProcessPath ?? string.Empty);
        }
        catch
        {
            return null;
        }
    }
}
