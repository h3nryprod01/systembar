import Foundation

/// Lightweight, rotating file logger for SystemBar runtime diagnostics.
///
/// Writes to `~/Library/Logs/SystemBar/systembar.log` (rotating at ~512 KB) and
/// keeps `~/Library/Caches/SystemBar-startup.log` fresh for backwards
/// compatibility with earlier releases and Homebrew zap rules.
///
/// File I/O runs asynchronously on a dedicated serial `.utility` queue so
/// logging never blocks the main thread.
enum SystemBarLogger {
    private static let maxBytes: UInt64 = 512 * 1024
    private static let ioQueue = DispatchQueue(label: "com.systembar.logger", qos: .utility)

    static var logDirectory: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Logs/SystemBar", isDirectory: true)
    }

    static var logFileURL: URL {
        logDirectory.appendingPathComponent("systembar.log")
    }

    static var startupCacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SystemBar-startup.log")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("SystemBar-startup.log")
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static func log(_ message: String, level: String = "INFO") {
        let timestamp = Date()
        let dir = logDirectory
        let file = logFileURL
        ioQueue.async {
            let line = formatLine(message, level: level, date: timestamp)
            let data = Data(line.utf8)
            FileHandle.standardError.write(data)
            appendToDisk(data: data, dir: dir, file: file)
        }
    }

    static func writeStartupSnapshot(screenRecording: Bool, accessibility: Bool, hotkey: String, notchSummary: String) {
        let summary = "SystemBar v\(appVersion) startup: screenRecording=\(screenRecording) accessibility=\(accessibility) hotkey=\(hotkey) notch=\(notchSummary)\n"
        let cacheURL = startupCacheURL
        let timestamp = Date()
        let dir = logDirectory
        let file = logFileURL
        ioQueue.async {
            try? summary.write(to: cacheURL, atomically: true, encoding: .utf8)
            let line = formatLine(summary.trimmingCharacters(in: .newlines), level: "INFO", date: timestamp)
            let data = Data(line.utf8)
            FileHandle.standardError.write(data)
            appendToDisk(data: data, dir: dir, file: file)
        }
    }

    /// Waits for pending log writes to flush (used during graceful termination).
    static func flush() {
        ioQueue.sync {}
    }

    private static func formatLine(_ message: String, level: String, date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return "[\(f.string(from: date))] [\(level)] \(message)\n"
    }

    private static func appendToDisk(data: Data, dir: URL, file: URL) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let attrs = try? fm.attributesOfItem(atPath: file.path),
               let size = attrs[.size] as? UInt64,
               size >= maxBytes {
                let backup = dir.appendingPathComponent("systembar.log.1")
                try? fm.removeItem(at: backup)
                try? fm.moveItem(at: file, to: backup)
            }
            if !fm.fileExists(atPath: file.path) {
                try data.write(to: file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        } catch {
            // Avoid crashing on logging failures.
        }
    }
}
