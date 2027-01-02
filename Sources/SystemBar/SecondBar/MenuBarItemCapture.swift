import ScreenCaptureKit
import AppKit
import CoreGraphics

/// Captures crisp images for menu-bar items on macOS 26 (Tahoe).
///
/// Strategy (verified against macOS 26.5.1):
/// 1. Try per-window `SCScreenshotManager.captureImage`, one item at a time, and
///    validate that the returned bitmap actually contains non-zero alpha pixels
///    (on macOS 26 several third-party status items return 100% transparent
///    buffers from single-window capture even while visible!).
/// 2. For any remaining on-screen, non-notched item, crop its exact live pixels
///    from a single 1-shot capture of that display's top menu bar strip.
/// 3. Items still missing (e.g. off-screen/notched windows returning `-3811`)
///    are left omitted so the UI cleanly renders their real app icon fallback.
enum MenuBarItemCapture {
    /// Immutable newly-created `NSImage` bitmaps transferred once to `@MainActor`.
    /// `@unchecked Sendable` keeps Xcode 16 (macOS 15 SDK) Swift 6 builds green
    /// alongside Xcode 26 where `NSImage` conforms to `Sendable`.
    struct CaptureResult: @unchecked Sendable {
        let images: [CGWindowID: NSImage]
        /// Window IDs cropped from the display menu bar strip (carry wallpaper backdrop).
        let stripBackedIDs: Set<CGWindowID>
    }

    static func captureImages(for items: [MenuBarItem], targetScreenFrame: CGRect? = nil) async -> CaptureResult {
        guard ScreenRecordingPermission.isGranted, !items.isEmpty else {
            return CaptureResult(images: [:], stripBackedIDs: [])
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: false
            )
        } catch {
            SystemBarLogger.log("SCShareableContent failed: \(error.localizedDescription)", level: "WARN")
            return CaptureResult(images: [:], stripBackedIDs: [])
        }

        let windowsByID = Dictionary(
            content.windows.map { ($0.windowID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let screenInfo: [(frame: CGRect, scale: CGFloat, displayID: CGDirectDisplayID?)] = await MainActor.run {
            NSScreen.screens.map { s in
                let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                return (s.frame, s.backingScaleFactor, num.map { CGDirectDisplayID($0.uint32Value) })
            }
        }
        let defaultScale = screenInfo.first?.scale ?? 2.0

        let targetScreenInfo: (frame: CGRect, scale: CGFloat, displayID: CGDirectDisplayID?)? = {
            if let targetScreenFrame {
                return screenInfo.first(where: { abs($0.frame.minX - targetScreenFrame.minX) < 1 && abs($0.frame.maxY - targetScreenFrame.maxY) < 1 })
            }
            return screenInfo.first
        }()

        // Tier 1: Single-window capture for items currently on-screen with alpha
        // validation (off-screen/notched windows return SCStreamError -3811 on
        // macOS 26, so skip them and let the UI render crisp app icons).
        // Uses the live placement: items revealed a moment ago are capturable
        // even though their badge still says Hidden.
        let barThickness = await MainActor.run { MenuBarScanner.barThickness }
        let isCapturable: (MenuBarItem) -> Bool = { item in
            guard item.currentPlacement == .visible, item.currentIsOnscreen else { return false }
            let screens = targetScreenInfo.map { [$0] } ?? screenInfo
            return screens.contains {
                MenuBarGeometry.isInStrip(item.frame, of: $0.frame, barThickness: barThickness)
            }
        }

        var resultImages: [CGWindowID: NSImage] = [:]
        var stripBackedIDs: Set<CGWindowID> = []

        for item in items where isCapturable(item) {
            if Task.isCancelled { break }
            guard let scWindow = windowsByID[item.id] else { continue }
            let scale = screenInfo.first(where: { $0.frame.intersects(item.frame) })?.scale ?? defaultScale
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            config.width = max(1, Int((scWindow.frame.width * scale).rounded()))
            config.height = max(1, Int((scWindow.frame.height * scale).rounded()))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true

            do {
                let cgImage = try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: config
                )
                guard hasVisiblePixels(cgImage) else { continue }
                resultImages[item.id] = NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: scWindow.frame.width, height: scWindow.frame.height)
                )
            } catch {
                continue
            }
        }

        let singleCount = resultImages.count
        if Task.isCancelled {
            return CaptureResult(images: resultImages, stripBackedIDs: stripBackedIDs)
        }

        // Tier 2: 1-shot menu bar strip crop for on-screen items whose
        // individual window capture failed or returned empty transparent pixels.
        let missingOnScreen = items.filter { resultImages[$0.id] == nil && isCapturable($0) }
        var stripCount = 0

        if !missingOnScreen.isEmpty {

            if let info = targetScreenInfo,
               let targetDisplayID = info.displayID,
               let scDisplay = content.displays.first(where: { $0.displayID == targetDisplayID }) {
                let barHeight = max(34, missingOnScreen.map(\.frame.height).max() ?? 34)
                let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = CGRect(x: 0, y: 0, width: info.frame.width, height: barHeight)
                config.width = max(1, Int((info.frame.width * info.scale).rounded()))
                config.height = max(1, Int((barHeight * info.scale).rounded()))
                config.showsCursor = false

                if let stripCG = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                    let pxPerPtX = CGFloat(stripCG.width) / info.frame.width
                    let pxPerPtY = CGFloat(stripCG.height) / barHeight

                    for item in missingOnScreen {
                        let localX = item.frame.origin.x - info.frame.origin.x
                        let topY = info.frame.maxY - item.frame.maxY
                        guard localX >= 0, localX + item.frame.width <= info.frame.width + 2,
                              topY >= 0, topY + item.frame.height <= barHeight + 2 else { continue }

                        let cropRect = CGRect(
                            x: localX * pxPerPtX,
                            y: topY * pxPerPtY,
                            width: item.frame.width * pxPerPtX,
                            height: item.frame.height * pxPerPtY
                        ).integral.intersection(CGRect(x: 0, y: 0, width: stripCG.width, height: stripCG.height))

                        if cropRect.width >= 4, cropRect.height >= 4,
                           let cropped = stripCG.cropping(to: cropRect),
                           hasVisiblePixels(cropped) {
                            resultImages[item.id] = NSImage(cgImage: cropped, size: item.frame.size)
                            stripBackedIDs.insert(item.id)
                            stripCount += 1
                        }
                    }
                }
            }
        }

        let fallbackCount = max(0, items.count - resultImages.count)
        SystemBarLogger.log("Captured \(resultImages.count)/\(items.count) menu bar icons (window=\(singleCount), stripCrop=\(stripCount), appFallback=\(fallbackCount))")
        return CaptureResult(images: resultImages, stripBackedIDs: stripBackedIDs)
    }

    /// Returns true if the image contains meaningful non-transparent pixels.
    ///
    /// Allocates the bitmap inside CoreGraphics (`data: nil`) and reads `ctx.data`
    /// so no Swift array pointer ever escapes its inout lifetime.
    private static func hasVisiblePixels(_ cgImage: CGImage) -> Bool {
        let sampleW = min(cgImage.width, 40)
        let sampleH = min(cgImage.height, 24)
        guard sampleW > 0, sampleH > 0 else { return false }

        let bytesPerRow = sampleW * 4
        guard let ctx = CGContext(
            data: nil,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let base = ctx.data else {
            return true
        }
        ctx.clear(CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        let byteCount = sampleH * bytesPerRow
        return withExtendedLifetime(ctx) {
            let pixels = base.bindMemory(to: UInt8.self, capacity: byteCount)
            var nonZero = 0
            for i in stride(from: 3, to: byteCount, by: 4) {
                if pixels[i] > 12 {
                    nonZero += 1
                    if nonZero >= 4 { return true }
                }
            }
            return false
        }
    }
}
