using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;

namespace CakeCalculator;

/// <summary>
/// Отдаёт файлы фронтенда, встроенные в exe как EmbeddedResource (логические имена
/// "frontend/&lt;путь&gt;"), по виртуальному хосту https://app.local/.
/// </summary>
internal static class EmbeddedFrontend
{
    private const string Prefix = "frontend/";

    internal readonly struct Entry
    {
        public Entry(byte[] bytes, string contentType)
        {
            Bytes = bytes;
            ContentType = contentType;
        }

        public byte[] Bytes { get; }
        public string ContentType { get; }
    }

    private static readonly Dictionary<string, Entry> Map = Build();

    public static int Count => Map.Count;

    public static IEnumerable<string> Keys => Map.Keys;

    private static Dictionary<string, Entry> Build()
    {
        var map = new Dictionary<string, Entry>(StringComparer.OrdinalIgnoreCase);
        Assembly asm = typeof(EmbeddedFrontend).Assembly;

        foreach (string name in asm.GetManifestResourceNames())
        {
            if (!name.StartsWith(Prefix, StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            string relative = name.Substring(Prefix.Length).Replace('\\', '/');
            using Stream? source = asm.GetManifestResourceStream(name);
            if (source is null || source.Length == 0)
            {
                continue;
            }

            using var buffer = new MemoryStream((int)source.Length);
            source.CopyTo(buffer);
            map["/" + relative] = new Entry(buffer.ToArray(), ContentTypes.For(relative));
        }

        return map;
    }

    /// <summary>Ищет файл по URL-пути ("/", "/index.html", "/css/base.css").</summary>
    public static bool TryGet(string urlPath, out Entry entry)
    {
        string path = urlPath;
        if (string.IsNullOrEmpty(path) || path == "/")
        {
            path = "/index.html";
        }

        if (Map.TryGetValue(path, out entry))
        {
            return true;
        }

        // "/css/" -> "/css/index.html" (на будущее), "/dir" -> "/dir/index.html"
        if (!Path.HasExtension(path) && Map.TryGetValue(path.TrimEnd('/') + "/index.html", out entry))
        {
            return true;
        }

        return false;
    }
}

internal static class ContentTypes
{
    public static string For(string relativePath)
    {
        string ext = Path.GetExtension(relativePath).ToLowerInvariant();
        return ext switch
        {
            ".html" or ".htm" => "text/html; charset=utf-8",
            ".css" => "text/css; charset=utf-8",
            ".js" or ".mjs" => "application/javascript; charset=utf-8",
            ".json" => "application/json; charset=utf-8",
            ".svg" => "image/svg+xml",
            ".png" => "image/png",
            ".jpg" or ".jpeg" => "image/jpeg",
            ".gif" => "image/gif",
            ".webp" => "image/webp",
            ".ico" => "image/x-icon",
            ".woff" => "font/woff",
            ".woff2" => "font/woff2",
            ".ttf" => "font/ttf",
            ".otf" => "font/otf",
            ".txt" or ".md" => "text/plain; charset=utf-8",
            ".map" => "application/json; charset=utf-8",
            _ => "application/octet-stream",
        };
    }
}
