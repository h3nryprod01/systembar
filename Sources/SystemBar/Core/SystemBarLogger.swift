import Foundation

/// Lightweight, rotating file logger for SystemBar runtime diagnostics.
///
/// Writes to `~/Library/Logs/SystemBar/systembar.log` (rotating at ~512 KB) and
/// keeps `~/Library/Caches/SystemBar-startup.log` fresh for backwards
/// compatibility with earlier releases and Homebrew zap rules.
@MainActor
enum SystemBarLogger {
    private static let maxBytes: UInt64 = 512 * 1024
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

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
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
    }

    static func log(_ message: String, level: String = "INFO") {
        let stamp = formatter.string(from: Date())
        let line = "[\(stamp)] [\(level)] \(message)\n"
        FileHandle.standardError.write(Data(line.utf8))

        let fm = FileManager.default
        let dir = logDirectory
        let file = logFileURL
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
                try line.write(to: file, atomically: true, encoding: .utf8)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(line.utf8))
            }
        } catch {
            // Avoid crashing on logging failures.
        }
    }

    static func writeStartupSnapshot(screenRecording: Bool, accessibility: Bool, hotkey: String, notchSummary: String) {
        let summary = "SystemBar v\(appVersion) startup: screenRecording=\(screenRecording) accessibility=\(accessibility) hotkey=\(hotkey) notch=\(notchSummary)\n"
        try? summary.write(to: startupCacheURL, atomically: true, encoding: .utf8)
        log(summary.trimmingCharacters(in: .newlines))
    }
}
