// Desktop-image sampling for the widget. No window, file path or pixel data crosses the JS bridge.
import AppKit
import ImageIO
import ScreenCaptureKit

enum Backdrop {
    struct Sample {
        let brightness: Double
        let hue: Int
        let intensity: Int
    }

    // Average in the OKLab chromatic plane. Neutral regions get a neutral accent.
    static func palette(_ rgb: UnsafePointer<UInt8>) -> (Int, Int) {
        func linear(_ channel: UInt8) -> Double {
            let c = Double(channel)/255
            return c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055, 2.4)
        }
        var a = 0.0, b = 0.0
        for i in stride(from: 0, to: 256, by: 4) {
            let r = linear(rgb[i]), g = linear(rgb[i+1]), blue = linear(rgb[i+2])
            let l = cbrt(0.41222147*r + 0.53633254*g + 0.05144599*blue)
            let m = cbrt(0.21190350*r + 0.68069955*g + 0.10739696*blue)
            let s = cbrt(0.08830246*r + 0.28171884*g + 0.62997870*blue)
            a += 1.9779985*l - 2.4285922*m + 0.4505937*s
            b += 0.0259040*l + 0.7827718*m - 0.8086758*s
        }
        let chroma = hypot(a,b)/64
        guard chroma >= 0.012 else { return (0, 0) }
        let intensity = min(65, Int((chroma * 650).rounded()))
        return ((Int((atan2(b,a) * 180 / .pi).rounded()) + 360) % 360, intensity)
    }

    enum Layout: Equatable {
        case fill, fit, stretch, center
    }

    static func isDark(_ brightness: Double?, previous: Bool?, systemDark: Bool) -> Bool {
        guard let brightness, brightness.isFinite else { return systemDark }
        if brightness < 0.49 { return true }
        if brightness > 0.56 { return false }
        return previous ?? systemDark
    }

    static func load(_ url: URL) -> CGImage? {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              let props = try? url.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey, .ubiquitousItemDownloadingStatusKey]),
              props.isRegularFile == true, props.volumeIsLocal != false,
              props.ubiquitousItemDownloadingStatus != .notDownloaded,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(src) == 1 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceThumbnailMaxPixelSize: 128, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true
        ] as CFDictionary)
    }

    // AppKit screen coordinates are bottom-up, CGImage crop coordinates top-down.
    static func sample(_ image: CGImage, screen: CGRect, panel: CGRect,
                           layout: Layout = .fill, centeredSize: CGSize? = nil,
                           padding: CGColor? = nil) -> Sample? {
        let area = screen.intersection(panel)
        guard !area.isEmpty, !area.isNull else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        let sx = screen.width / size.width, sy = screen.height / size.height
        let scale = layout == .fit ? min(sx,sy) : max(sx,sy)
        var drawn = CGSize(width: size.width * scale, height: size.height * scale)
        if layout == .stretch { drawn = screen.size }
        if layout == .center { drawn = centeredSize ?? size }
        let target = CGRect(x: screen.midX - drawn.width/2, y: screen.midY - drawn.height/2,
                            width: drawn.width, height: drawn.height)
        let piece = target.intersection(area)
        guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixel = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        if let padding {
            context.setFillColor(padding)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        } else if !target.contains(area) { return nil }
        if !piece.isEmpty {
            let region = CGRect(x: (piece.minX-target.minX)*size.width/drawn.width,
                                y: (target.maxY-piece.maxY)*size.height/drawn.height,
                                width: piece.width*size.width/drawn.width,
                                height: piece.height*size.height/drawn.height)
            guard let crop = image.cropping(to: region.integral) else { return nil }
            context.interpolationQuality = .high
            context.draw(crop, in: CGRect(x: (piece.minX-area.minX)*8/area.width,
                                         y: (piece.minY-area.minY)*8/area.height,
                                         width: piece.width*8/area.width, height: piece.height*8/area.height))
        }
        var total = 0.0
        for i in stride(from: 0, to: 256, by: 4) {
            if pixel[i+3] != 255 && padding == nil { return nil }
            total += 0.213*Double(pixel[i]) + 0.715*Double(pixel[i+1]) + 0.072*Double(pixel[i+2])
        }
        let (hue, intensity) = palette(pixel)
        return Sample(brightness: total / 64 / 255, hue: hue, intensity: intensity)
    }

    static func isWallpaper(owner: String?, layer: Int, frame: CGRect, target: CGRect,
                            title: String? = nil) -> Bool {
        guard frame == target else { return false }
        let desktop = Int(CGWindowLevelForKey(.desktopWindow))
        // Newer systems place WindowManager's named Wallpaper window one level lower.
        if owner == "com.apple.WindowManager" { return layer == desktop - 1 && title == "Wallpaper" }
        let owners = ["com.apple.wallpaper.agent", "com.apple.dock", "com.apple.WallpaperAgent"]
        return layer == desktop && owners.contains(owner ?? "")
    }

    @available(macOS 14.0, *)
    @MainActor static func wallpaperLayer(display: CGRect, panel: CGRect) async -> Sample? {
        guard CGPreflightScreenCaptureAccess(), let top = NSScreen.screens.first?.frame.maxY,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              !Task.isCancelled else { return nil }
        let target = CGRect(x: display.minX, y: top-display.maxY, width: display.width, height: display.height)
        let candidates = content.windows.filter { window in
            guard window.isOnScreen, let owner = window.owningApplication,
                  isWallpaper(owner: owner.bundleIdentifier, layer: window.windowLayer,
                              frame: window.frame, target: target, title: window.title),
                  let application = NSRunningApplication(processIdentifier:owner.processID),
                  application.bundleIdentifier == owner.bundleIdentifier,
                  application.executableURL?.resolvingSymlinksInPath().path.hasPrefix("/System/Library/") == true
            else { return false }
            return true
        }
        // Never capture a display, a rectangle or an ambiguous set of windows.
        guard candidates.count == 1, let wall = candidates.first, CGPreflightScreenCaptureAccess() else { return nil }
        let config = SCStreamConfiguration()
        let scale = 128 / max(display.width, display.height)
        config.width = max(1, Int((display.width*scale).rounded()))
        config.height = max(1, Int((display.height*scale).rounded()))
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: wall)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              !Task.isCancelled else { return nil }
        return sample(image, screen: display, panel: panel, layout: .stretch)
    }
}

// Decode off the main thread; only the most recent static thumbnail stays in memory.
actor WallpaperThumbnail {
    private var cached: (URL, Date, CGImage)?
    func level(url: URL, display: CGRect, panel: CGRect, layout: Backdrop.Layout,
               padding: CGColor?, backing: CGFloat) -> Backdrop.Sample? {
        guard !Task.isCancelled else { return nil }
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let image: CGImage
        if let cached, date != nil, cached.0 == url, cached.1 == date {
            image = cached.2
        } else {
            cached = nil
            guard let small = Backdrop.load(url) else { return nil }
            image = small
            if let date { cached = (url, date, small) }
        }
        var original: CGSize?
        if layout == .center {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString:Any],
                  let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
                  let h = props[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
            let swap = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            original = CGSize(width: (swap ? h : w)/backing, height: (swap ? w : h)/backing)
        }
        return Backdrop.sample(image, screen: display, panel: panel, layout: layout, centeredSize: original, padding: padding)
    }
}
