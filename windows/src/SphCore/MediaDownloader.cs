using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;

namespace SphCore;

public sealed class MediaDownloader : IDisposable
{
    private readonly HttpClient _http;
    private readonly bool _ownsClient;

    public MediaDownloader(HttpClient? httpClient = null)
    {
        if (httpClient is not null)
        {
            _http = httpClient;
            _ownsClient = false;
        }
        else
        {
            _http = new HttpClient
            {
                Timeout = TimeSpan.FromMinutes(10),
            };
            _http.DefaultRequestHeaders.TryAddWithoutValidation(
                "User-Agent",
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36 Edg/134.0.0.0");
            _ownsClient = true;
        }
    }

    public static string UniqueFilePath(string directory, string filename)
    {
        var candidate = Path.Combine(directory, filename);
        if (!File.Exists(candidate))
            return candidate;

        var ext = Path.GetExtension(filename);
        var stem = Path.GetFileNameWithoutExtension(filename);
        for (int i = 1; i < 10_000; i++)
        {
            var next = Path.Combine(directory, $"{stem} ({i}){ext}");
            if (!File.Exists(next))
                return next;
        }
        return Path.Combine(directory, $"{Guid.NewGuid():N}-{filename}");
    }

    public static string UniqueDirectoryPath(string directory, string folderName)
    {
        var candidate = Path.Combine(directory, folderName);
        if (!Directory.Exists(candidate))
            return candidate;

        for (int i = 1; i < 10_000; i++)
        {
            var next = Path.Combine(directory, $"{folderName} ({i})");
            if (!Directory.Exists(next))
                return next;
        }
        return Path.Combine(directory, $"{folderName}-{Guid.NewGuid().ToString("N")[..6]}");
    }

    public async Task<string> DownloadFileAsync(
        string remoteUrl,
        string directory,
        string filename,
        Action<double, long, long>? onProgress = null,
        CancellationToken cancellationToken = default)
    {
        Directory.CreateDirectory(directory);
        var destPath = UniqueFilePath(directory, filename);
        var tempPath = destPath + ".downloading";

        try
        {
            using var response = await _http.GetAsync(remoteUrl, HttpCompletionOption.ResponseHeadersRead, cancellationToken)
                .ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
            {
                throw new SphException("下载失败", $"媒体服务器返回 HTTP {(int)response.StatusCode}。", "DOWNLOAD_HTTP_ERROR");
            }

            var totalBytes = response.Content.Headers.ContentLength ?? -1L;
            await using var src = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false);
            await using (var dst = new FileStream(tempPath, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true))
            {
                var buffer = new byte[81920];
                long downloaded = 0;
                var lastReport = DateTime.UtcNow;

                while (true)
                {
                    var read = await src.ReadAsync(buffer, cancellationToken).ConfigureAwait(false);
                    if (read == 0) break;
                    await dst.WriteAsync(buffer.AsMemory(0, read), cancellationToken).ConfigureAwait(false);
                    downloaded += read;

                    var now = DateTime.UtcNow;
                    if ((now - lastReport).TotalMilliseconds >= 80 || (totalBytes > 0 && downloaded >= totalBytes))
                    {
                        lastReport = now;
                        var progress = totalBytes > 0 ? Math.Clamp((double)downloaded / totalBytes, 0.0, 1.0) : 0.0;
                        onProgress?.Invoke(progress, downloaded, totalBytes);
                    }
                }
                onProgress?.Invoke(1.0, downloaded, totalBytes > 0 ? totalBytes : downloaded);
            }

            if (File.Exists(destPath))
                File.Delete(destPath);
            File.Move(tempPath, destPath);
            return destPath;
        }
        catch
        {
            if (File.Exists(tempPath))
            {
                try { File.Delete(tempPath); } catch { /* ignore */ }
            }
            throw;
        }
    }

    public async Task<string> DownloadPicturePostAsync(
        FeedPresentation presentation,
        string directory,
        PictureSaveMode mode,
        Action<double, long, long>? onProgress = null,
        CancellationToken cancellationToken = default)
    {
        Directory.CreateDirectory(directory);

        var items = new List<(string Url, string BaseName)>();
        for (int i = 0; i < presentation.PicInfo.Count; i++)
        {
            items.Add((presentation.PicInfo[i].Url, $"{i + 1:D2}.jpg"));
        }
        if (!string.IsNullOrEmpty(presentation.BgmUrl))
        {
            var rawBgm = string.IsNullOrEmpty(presentation.BgmName) ? "bgm" : presentation.BgmName;
            var safeBgm = Regex.Replace(SphHelpers.SanitizeNameComponent(rawBgm), @"\.[a-zA-Z0-9]{2,5}$", string.Empty);
            if (string.IsNullOrEmpty(safeBgm)) safeBgm = "bgm";
            items.Add((presentation.BgmUrl, $"{safeBgm}.mp3"));
        }

        if (items.Count == 0)
            throw new SphException("无可下载内容", "该动态中未包含图片或 BGM 下载地址。", "NO_MEDIA");

        var entries = new List<(string Name, byte[] Data)>
        {
            ("info.json", Encoding.UTF8.GetBytes(presentation.RawJson)),
        };

        long totalBytes = 0;
        for (int i = 0; i < items.Count; i++)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var item = items[i];
            using var resp = await _http.GetAsync(item.Url, cancellationToken).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode)
            {
                throw new SphException("下载图集失败", $"{item.BaseName} 下载失败（HTTP {(int)resp.StatusCode}）", "MEDIA_HTTP_ERROR");
            }
            var contentType = resp.Content.Headers.ContentType?.MediaType;
            var bytes = await resp.Content.ReadAsByteArrayAsync(cancellationToken).ConfigureAwait(false);
            var finalName = SphHelpers.EnsureFileExtension(item.BaseName, item.Url, contentType);
            entries.Add((finalName, bytes));
            totalBytes += bytes.Length;
            onProgress?.Invoke((double)(i + 1) / items.Count, totalBytes, totalBytes);
        }

        if (mode == PictureSaveMode.Zip)
        {
            var zipName = SphHelpers.SanitizeFilename(presentation.Description, presentation.CreateTime, "zip");
            var destZip = UniqueFilePath(directory, zipName);
            await using var fs = new FileStream(destZip, FileMode.Create, FileAccess.Write, FileShare.None);
            using var archive = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false, entryNameEncoding: Encoding.UTF8);
            foreach (var (name, data) in entries)
            {
                var entry = archive.CreateEntry(name, CompressionLevel.NoCompression);
                await using var entryStream = entry.Open();
                await entryStream.WriteAsync(data, cancellationToken).ConfigureAwait(false);
            }
            return destZip;
        }
        else
        {
            var folderName = SphHelpers.SanitizeFilename(presentation.Description, presentation.CreateTime, string.Empty);
            var destFolder = UniqueDirectoryPath(directory, folderName);
            Directory.CreateDirectory(destFolder);
            foreach (var (name, data) in entries)
            {
                await File.WriteAllBytesAsync(Path.Combine(destFolder, name), data, cancellationToken).ConfigureAwait(false);
            }
            return destFolder;
        }
    }

    public void Dispose()
    {
        if (_ownsClient)
            _http.Dispose();
    }
}
