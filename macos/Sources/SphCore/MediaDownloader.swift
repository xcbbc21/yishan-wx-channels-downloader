import Foundation

public final class MediaDownloader: NSObject, @unchecked Sendable {
    public typealias ProgressHandler = @Sendable (Double, Int64, Int64) -> Void

    public static func uniqueFileURL(in directory: URL, filename: String) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(filename)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let ext = (filename as NSString).pathExtension
        let stem = (filename as NSString).deletingPathExtension
        var index = 1
        while index < 10_000 {
            let nextName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let nextURL = directory.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            index += 1
        }
        return directory.appendingPathComponent("\(UUID().uuidString)-\(filename)")
    }

    public static func uniqueDirectoryURL(in directory: URL, folderName: String) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(folderName, isDirectory: true)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        var index = 1
        while index < 10_000 {
            let nextURL = directory.appendingPathComponent("\(folderName) (\(index))", isDirectory: true)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            index += 1
        }
        return directory.appendingPathComponent("\(folderName)-\(UUID().uuidString.prefix(6))", isDirectory: true)
    }

    public func downloadFile(
        from remoteURL: URL,
        toDirectory directory: URL,
        filename: String,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destURL = Self.uniqueFileURL(in: directory, filename: filename)

        let bridge = DownloadDelegateBridge(onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: remoteURL)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")

        let tempURL: URL = try await withTaskCancellationHandler {
            try await bridge.start(session: session, request: request)
        } onCancel: {
            bridge.cancel()
        }

        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: destURL)
        return destURL
    }

    public func downloadPicturePost(
        presentation: FeedPresentation,
        toDirectory directory: URL,
        mode: PictureSaveMode,
        onProgress: @escaping ProgressHandler
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var fetchItems: [(url: String, baseName: String)] = []
        for (idx, pic) in presentation.picInfo.enumerated() {
            fetchItems.append((pic.url, String(format: "%02d.jpg", idx + 1)))
        }
        if !presentation.bgmUrl.isEmpty {
            let safeBgm = SphHelpers.sanitizeNameComponent(presentation.bgmName.isEmpty ? "bgm" : presentation.bgmName)
                .replacingOccurrences(of: #"\.[a-zA-Z0-9]{2,5}$"#, with: "", options: .regularExpression)
            fetchItems.append((presentation.bgmUrl, "\(safeBgm.isEmpty ? "bgm" : safeBgm).mp3"))
        }

        guard !fetchItems.isEmpty else {
            throw SphError(title: "无可下载内容", message: "该动态中未包含图片或 BGM 下载地址。", code: "NO_MEDIA")
        }

        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        var entries: [StoreZipBuilder.Entry] = [
            StoreZipBuilder.Entry(name: "info.json", data: Data(presentation.rawJSON.utf8)),
        ]
        var completedCount = 0
        var totalBytes: Int64 = 0

        for item in fetchItems {
            try Task.checkCancellation()
            guard let url = URL(string: item.url) else { continue }
            var req = URLRequest(url: url)
            req.setValue("*/*", forHTTPHeaderField: "Accept")
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw SphError(title: "下载图集失败", message: "\(item.baseName) 下载失败（HTTP \(http.statusCode)）", code: "MEDIA_HTTP_ERROR")
            }
            let contentType = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
            let finalName = SphHelpers.ensureFileExtension(name: item.baseName, url: item.url, contentType: contentType)
            entries.append(StoreZipBuilder.Entry(name: finalName, data: data))
            completedCount += 1
            totalBytes += Int64(data.count)
            onProgress(Double(completedCount) / Double(fetchItems.count), totalBytes, totalBytes)
        }

        switch mode {
        case .zip:
            let zipName = SphHelpers.sanitizeFilename(description: presentation.description, createtime: presentation.createtime, extension: "zip")
            let destURL = Self.uniqueFileURL(in: directory, filename: zipName)
            let zipData = StoreZipBuilder.buildZip(entries: entries)
            try zipData.write(to: destURL)
            return destURL

        case .folder:
            let folderRaw = SphHelpers.sanitizeFilename(description: presentation.description, createtime: presentation.createtime, extension: "")
            let folderURL = Self.uniqueDirectoryURL(in: directory, folderName: folderRaw)
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            for entry in entries {
                let fileURL = folderURL.appendingPathComponent(entry.name)
                try entry.data.write(to: fileURL)
            }
            return folderURL
        }
    }
}

private final class DownloadDelegateBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: MediaDownloader.ProgressHandler
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var tempFileURL: URL?

    init(onProgress: @escaping MediaDownloader.ProgressHandler) {
        self.onProgress = onProgress
    }

    func start(session: URLSession, request: URLRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            self.continuation = cont
            let downloadTask = session.downloadTask(with: request)
            self.task = downloadTask
            lock.unlock()
            downloadTask.resume()
        }
    }

    func cancel() {
        lock.lock()
        let t = task
        lock.unlock()
        t?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let progress: Double
        if totalBytesExpectedToWrite > 0 {
            progress = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else {
            progress = 0.0
        }
        onProgress(progress, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Copy immediately because URLSession deletes `location` when this delegate returns.
        let stableTemp = FileManager.default.temporaryDirectory.appendingPathComponent("yishan-dl-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: location, to: stableTemp)
            lock.lock()
            self.tempFileURL = stableTemp
            lock.unlock()
        } catch {
            lock.lock()
            let cont = self.continuation
            self.continuation = nil
            lock.unlock()
            cont?.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cont = self.continuation
        self.continuation = nil
        let stableTemp = self.tempFileURL
        self.tempFileURL = nil
        lock.unlock()

        guard let cont else {
            if let stableTemp {
                try? FileManager.default.removeItem(at: stableTemp)
            }
            return
        }

        if let error {
            if let stableTemp {
                try? FileManager.default.removeItem(at: stableTemp)
            }
            cont.resume(throwing: error)
            return
        }

        if let http = task.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let stableTemp {
                try? FileManager.default.removeItem(at: stableTemp)
            }
            cont.resume(throwing: SphError(title: "下载失败", message: "媒体服务器返回 HTTP \(http.statusCode)。", code: "DOWNLOAD_HTTP_ERROR"))
            return
        }

        guard let stableTemp else {
            cont.resume(throwing: SphError(title: "下载失败", message: "未获取到下载临时文件。", code: "MISSING_TEMP_FILE"))
            return
        }
        cont.resume(returning: stableTemp)
    }
}
