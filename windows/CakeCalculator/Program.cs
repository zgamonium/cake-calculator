using System;
using System.IO;
using System.Windows.Forms;

namespace CakeCalculator;

internal static class Program
{
    internal const string AppTitle = "Калькулятор тортов";

    [STAThread]
    private static void Main(string[] args)
    {
        try
        {
            Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        }
        catch
        {
            // манифест уже выставляет PerMonitorV2 — повторная установка не критична
        }

        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        string? capturePath = null;
        string? printTestPath = null;
        bool scrollTop = false;
        for (int i = 0; i < args.Length; i++)
        {
            if (string.Equals(args[i], "--capture", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
            {
                capturePath = Path.GetFullPath(args[i + 1]);
            }
            else if (string.Equals(args[i], "--print-test", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
            {
                printTestPath = Path.GetFullPath(args[i + 1]);
            }
            else if (string.Equals(args[i], "--scroll-top", StringComparison.OrdinalIgnoreCase))
            {
                scrollTop = true;
            }
        }

        Application.Run(new MainForm(capturePath, scrollTop, printTestPath));
    }
}
