using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace CakeCalculator;

internal sealed class MainForm : Form
{
    private const string StartUrl = "https://app.local/index.html";
    private const string HostFilter = "https://app.local/*";

    private readonly string? _capturePath;
    private readonly string? _printTestPath;
    private readonly bool _scrollTop;
    private readonly WebView2 _web;
    private readonly Label _overlay;
    private readonly List<MemoryStream> _liveStreams = new();
    private bool _captureStarted;
    private bool _printRequested;
    private bool _printTestDone;

    public MainForm(string? capturePath, bool scrollTop = false, string? printTestPath = null)
    {
        _capturePath = capturePath;
        _scrollTop = scrollTop;
        _printTestPath = printTestPath;

        SuspendLayout();
        Text = Program.AppTitle;
        AutoScaleDimensions = new SizeF(96F, 96F);
        AutoScaleMode = AutoScaleMode.Dpi;
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(1240, 860);
        MinimumSize = new Size(900, 620);
        BackColor = Color.FromArgb(253, 248, 241);
        DoubleBuffered = true;
        KeyPreview = true;
        try
        {
            Icon? icon = AppIcon.Load();
            if (icon is not null)
            {
                Icon = icon;
            }
        }
        catch
        {
            // без иконки приложение работоспособно
        }

        _web = new WebView2
        {
            Dock = DockStyle.Fill,
            DefaultBackgroundColor = Color.FromArgb(253, 248, 241),
            Visible = false,
        };

        _overlay = new Label
        {
            Dock = DockStyle.Fill,
            Text = "Загрузка интерфейса…",
            TextAlign = ContentAlignment.MiddleCenter,
            ForeColor = Color.FromArgb(92, 64, 51),
            BackColor = Color.FromArgb(253, 248, 241),
            Font = new Font("Segoe UI", 12F, FontStyle.Regular, GraphicsUnit.Point),
        };

        Controls.Add(_web);
        Controls.Add(_overlay);

        ResumeLayout(true);

        WindowGeometry.Apply(this);

        Load += async (_, _) => await InitializeWebViewAsync();
        FormClosing += (_, _) => WindowGeometry.Save(this);
        ResizeEnd += (_, _) => WindowGeometry.Save(this);
        Shown += async (_, _) =>
        {
            // окно уже показано — сохраняем геометрию сразу, чтобы файл существовал
            // даже если процесс завершат принудительно
            await Task.Delay(3000);
            WindowGeometry.Save(this);
        };
    }

    private async Task InitializeWebViewAsync()
    {
        string? runtimeVersion = WebViewRuntime.GetVersion();
        if (string.IsNullOrEmpty(runtimeVersion))
        {
            ShowRuntimeMissingDialog();
            Close();
            return;
        }

        try
        {
            AppPaths.EnsureDirectories();
            CoreWebView2Environment environment = await CoreWebView2Environment.CreateAsync(
                browserExecutableFolder: null,
                userDataFolder: AppPaths.WebView2UserData);

            await _web.EnsureCoreWebView2Async(environment);
            CoreWebView2 core = _web.CoreWebView2;

            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsSwipeNavigationEnabled = false;
            core.Settings.IsZoomControlEnabled = true;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsWebMessageEnabled = true;

            core.WebMessageReceived += OnWebMessageReceived;
            core.WebResourceRequested += OnWebResourceRequested;
            core.NavigationCompleted += OnNavigationCompleted;
            core.NewWindowRequested += (_, e) => e.Handled = true;
            core.ProcessFailed += OnProcessFailed;

            core.AddWebResourceRequestedFilter(HostFilter, CoreWebView2WebResourceContext.All);

            core.Navigate(StartUrl);
        }
        catch (WebView2RuntimeNotFoundException)
        {
            ShowRuntimeMissingDialog();
            Close();
        }
        catch (Exception ex)
        {
            ShowOverlay("Не удалось запустить WebView2.\n\n" + ex.Message);
            MessageBox.Show(
                this,
                "Не удалось инициализировать WebView2.\n\n" + ex.Message,
                Program.AppTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }

    private static void ShowRuntimeMissingDialog()
    {
        const string message =
            "Не найден компонент «Microsoft Edge WebView2 Runtime», необходимый для работы приложения.\n\n" +
            "Установите его (Evergreen Standalone Installer, x64) и запустите «Калькулятор тортов» снова:\n" +
            "https://go.microsoft.com/fwlink/p/?LinkId=2124703\n\n" +
            "Открыть страницу загрузки сейчас?";

        DialogResult answer = MessageBox.Show(
            message,
            Program.AppTitle,
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Warning);

        if (answer == DialogResult.Yes)
        {
            try
            {
                Process.Start(new ProcessStartInfo("https://go.microsoft.com/fwlink/p/?LinkId=2124703")
                {
                    UseShellExecute = true,
                });
            }
            catch
            {
                // пользователь сможет открыть ссылку вручную
            }
        }
    }

    private void OnWebResourceRequested(object? sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        CoreWebView2? core = _web.CoreWebView2;
        if (core is null)
        {
            return;
        }

        try
        {
            var uri = new Uri(e.Request.Uri);
            string urlPath = Uri.UnescapeDataString(uri.AbsolutePath);

            if (EmbeddedFrontend.TryGet(urlPath, out EmbeddedFrontend.Entry entry))
            {
                var stream = new MemoryStream(entry.Bytes, writable: false);
                _liveStreams.Add(stream);
                e.Response = core.Environment.CreateWebResourceResponse(
                    stream,
                    200,
                    "OK",
                    "Content-Type: " + entry.ContentType + "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff");
            }
            else
            {
                byte[] notFound = Encoding.UTF8.GetBytes("404 Not Found: " + urlPath);
                var stream = new MemoryStream(notFound, writable: false);
                _liveStreams.Add(stream);
                e.Response = core.Environment.CreateWebResourceResponse(
                    stream,
                    404,
                    "Not Found",
                    "Content-Type: text/plain; charset=utf-8");
            }
        }
        catch
        {
            try
            {
                e.Response = core.Environment.CreateWebResourceResponse(
                    null,
                    500,
                    "Internal Server Error",
                    "Content-Type: text/plain; charset=utf-8");
            }
            catch
            {
                // игнорируем: WebView2 сам покажет сетевую ошибку
            }
        }
    }

    private void OnWebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        string message;
        try
        {
            message = e.TryGetWebMessageAsString();
        }
        catch
        {
            message = e.WebMessageAsJson ?? string.Empty;
        }

        message = message.Trim().Trim('"');

        if (string.Equals(message, "print", StringComparison.OrdinalIgnoreCase))
        {
            RequestPrint();
        }
    }

    private void RequestPrint()
    {
        try
        {
            _web.CoreWebView2?.ShowPrintUI(CoreWebView2PrintDialogKind.Browser);
            _printRequested = true;
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                this,
                "Не удалось открыть печать.\n\n" + ex.Message,
                Program.AppTitle,
                MessageBoxButtons.OK,
                MessageBoxIcon.Warning);
        }
    }

    private void OnProcessFailed(object? sender, CoreWebView2ProcessFailedEventArgs e)
    {
        if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.BrowserProcessExited)
        {
            ShowOverlay("Компонент WebView2 аварийно завершился.\nПерезапустите приложение.");
        }
    }

    private async void OnNavigationCompleted(object? sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        _liveStreams.Clear();

        if (!e.IsSuccess)
        {
            ShowOverlay(
                "Не удалось загрузить интерфейс приложения.\n\nКод ошибки: " + e.WebErrorStatus +
                "\nПопробуйте переустановить приложение.");
            if (_capturePath is not null)
            {
                WriteCaptureReport("navigation failed: " + e.WebErrorStatus, exitCode: 1);
            }

            return;
        }

        _overlay.Visible = false;
        _web.Visible = true;
        _web.BringToFront();

        if (_scrollTop)
        {
            // диагностический режим для снимков окна: страница принудительно наверху
            _ = ScrollToTopAsync();
        }

        if (_printTestPath is not null && !_printTestDone)
        {
            _printTestDone = true;
            _ = RunPrintTestAsync(_printTestPath);
        }

        if (_capturePath is not null && !_captureStarted)
        {
            _captureStarted = true;
            await CapturePreviewAsync(_printTestPath is not null ? 5000 : 1800);
        }
    }

    private void ShowOverlay(string text)
    {
        _overlay.Text = text;
        _overlay.Visible = true;
        _overlay.BringToFront();
        _web.Visible = false;
    }

    /// <summary>
    /// Сквозная проверка печати: страница сама отправляет postMessage('print'),
    /// приложение должно открыть встроенный диалог печати WebView2 (Browser).
    /// </summary>
    private async Task RunPrintTestAsync(string reportPath)
    {
        var report = new StringBuilder();
        try
        {
            await Task.Delay(1500);
            string result = await _web.CoreWebView2.ExecuteScriptAsync(
                "(function(){try{if(!(window.chrome&&chrome.webview))return 'no-webview-bridge';" +
                "chrome.webview.postMessage('print');return 'posted';}catch(e){return 'error:'+e;}})()");
            report.AppendLine("postMessage: " + result);

            for (int i = 0; i < 40 && !_printRequested; i++)
            {
                await Task.Delay(100);
            }

            report.AppendLine("print-requested: " + _printRequested);
            report.AppendLine("print-dialog-kind: Browser");

            // дополнительная проверка: остался ли диалог печати открыт (страница ещё жива)
            bool alive = _web.CoreWebView2 is not null;
            report.AppendLine("webview-alive-after-print: " + alive);
        }
        catch (Exception ex)
        {
            report.AppendLine("error: " + ex);
        }
        finally
        {
            try
            {
                File.WriteAllText(reportPath, report.ToString(), new UTF8Encoding(false));
            }
            catch
            {
                // отчёт вспомогательный
            }
        }
    }

    private async Task ScrollToTopAsync()
    {
        try
        {
            const string script =
                "(function(){try{window.scrollTo(0,0);var a=document.activeElement;" +
                "if(a&&a.blur){a.blur();}return document.documentElement.scrollTop;}catch(e){return -1;}})()";
            foreach (int delay in new[] { 250, 900, 1800 })
            {
                await Task.Delay(delay);
                if (_web.CoreWebView2 is null)
                {
                    return;
                }

                await _web.CoreWebView2.ExecuteScriptAsync(script);
            }
        }
        catch
        {
            // вспомогательная функция, ошибки не критичны
        }
    }

    private async Task CapturePreviewAsync(int settleMs = 1800)
    {
        string path = _capturePath!;
        int exitCode = 0;
        var report = new StringBuilder();

        try
        {
            // даём странице дорисоваться (шрифты, раскладка, первый рендер)
            await Task.Delay(settleMs);

            string script =
                "(function(){try{return JSON.stringify({" +
                "title:document.title," +
                "url:location.href," +
                "ready:document.readyState," +
                "textLen:(document.body?document.body.innerText:'').length," +
                "head:(document.body?document.body.innerText:'').slice(0,180).replace(/\\s+/g,' ')," +
                "bg:getComputedStyle(document.body).backgroundColor," +
                "h1:(document.querySelector('h1')||{}).textContent||''" +
                "});}catch(e){return JSON.stringify({error:String(e)});}})()";

            string json = await _web.CoreWebView2.ExecuteScriptAsync(script);
            report.AppendLine("runtime: " + WebViewRuntime.GetVersion());
            report.AppendLine("form: deviceDpi=" + DeviceDpi + " bounds=" + Bounds.Width + "x" + Bounds.Height +
                              " client=" + ClientSize.Width + "x" + ClientSize.Height);
            report.AppendLine("embedded assets: " + EmbeddedFrontend.Count);
            report.AppendLine("page: " + json);

            using (var stream = new MemoryStream())
            {
                await _web.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, stream);
                File.WriteAllBytes(path, stream.ToArray());
                report.AppendLine("png bytes: " + stream.Length);
            }
        }
        catch (Exception ex)
        {
            exitCode = 1;
            report.AppendLine("capture error: " + ex);
        }
        finally
        {
            WriteCaptureReport(report.ToString(), exitCode);
            BeginInvoke(new Action(Close));
        }
    }

    private void WriteCaptureReport(string text, int exitCode)
    {
        try
        {
            if (_capturePath is not null)
            {
                File.WriteAllText(_capturePath + ".txt", text, new UTF8Encoding(false));
            }
        }
        catch
        {
            // отчёт — вспомогательный
        }

        Environment.ExitCode = exitCode;
    }

    private static class WebViewRuntime
    {
        public static string? GetVersion()
        {
            try
            {
                string? version = CoreWebView2Environment.GetAvailableBrowserVersionString();
                return string.IsNullOrWhiteSpace(version) ? null : version;
            }
            catch
            {
                return null;
            }
        }
    }
}
