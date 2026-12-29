import AppKit
import SwiftUI

// Host the system material below the existing transparent WKWebView. The glass
// strength and the user's tint opacity are independent, as are tint and accent.
private struct Frost: NSViewRepresentable {
    let material: NSView
    let radius: CGFloat
    let strength: CGFloat
    @Environment(\.colorScheme) private var scheme

    func makeNSView(context: Context) -> NSView { material }
    func updateNSView(_ view: NSView, context: Context) {
        view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        view.alphaValue = strength
        if view.responds(to: NSSelectorFromString("setCornerRadius:")) {
            view.setValue(radius, forKey: "cornerRadius")
        } else {
            view.wantsLayer = true
            view.layer?.cornerRadius = radius
            view.layer?.masksToBounds = true
        }
    }
}

private struct CardGlass: View {
    let material: NSView
    var radius: CGFloat
    var strength: CGFloat
    var tone: ColorScheme
    var fill: Color
    var opacity: Double
    var body: some View {
        ZStack {
            Frost(material: material, radius: radius, strength: strength)
            RoundedRectangle(cornerRadius: radius).fill(fill.opacity(opacity))
        }
        .environment(\.colorScheme, tone)
        .allowsHitTesting(false)
    }
}

@MainActor @objc(NMWBackdrop) public final class AdaptiveGlass: NSObject {
    private weak var panel: NSPanel?
    private let inset: CGFloat
    private let publish: (NSDictionary) -> Void
    private let host: NSHostingView<CardGlass>
    @objc public let material: NSView
    @objc public var view: NSView { host }
    @objc public private(set) var info: NSDictionary = [:]

    private var mode = ""
    private var useLayer = false
    private var manualRGB: UInt32 = 0xffffff
    private var transparency = 100.0
    private var strength: CGFloat = 0.12
    private var radius: CGFloat = 28
    private var lastDark: Bool?
    private var source = "system"
    private var pending: Task<Void, Never>?
    private var observing: NSKeyValueObservation?
    private var palette: Backdrop.Sample?
    private var storeEvents: DispatchSourceFileSystemObject?
    private var followUp: Task<Void, Never>?
    private var dragging = false
    private var settling = false

    private static func makeMaterial() -> NSView {
        // Also supports builds with the macOS 14/15 SDK.
        if #available(macOS 26.0, *),
           let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type,
           cls.instancesRespond(to: NSSelectorFromString("setCornerRadius:")) {
            return cls.init(frame: .zero)
        }
        let effect = NSVisualEffectView()
        effect.blendingMode = .behindWindow
        effect.material = .popover
        effect.state = .active
        return effect
    }

    @objc(initWithPanel:inset:publish:)
    public init(panel: NSPanel, inset: CGFloat, publish: @escaping (NSDictionary) -> Void) {
        self.panel = panel
        self.inset = inset
        self.publish = publish
        let view = Self.makeMaterial()
        material = view
        host = NSHostingView(rootView: CardGlass(material: view, radius: 28, strength: 0.12,
                                                 tone: .light, fill: .white, opacity: 0))
        super.init()
        if #available(macOS 13, *) { host.sizingOptions = [] }
        host.frame = panel.contentView!.bounds.insetBy(dx: inset, dy: inset)
        host.autoresizingMask = [.width, .height]
        let app = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            app.addObserver(self, selector: #selector(schedule), name: name, object: panel)
        }
        app.addObserver(self, selector: #selector(schedule), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            ws.addObserver(self, selector: #selector(schedule), name: name, object: nil)
        }
        ws.addObserver(self, selector: #selector(appearanceChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        observing = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.appearanceChanged() }
        }
    }

    private var systemDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    @objc public func setRadius(_ value: CGFloat) {
        radius = value
        paint()
    }

    @objc public func configure(_ state: NSDictionary) {
        let selected = state["textTone"] as? String ?? "auto"
        let next = ["light","dark"].contains(selected) ? selected : "auto"
        let layer = state["sampleWallpaperLayer"] as? Bool == true
        let changed = mode != next || layer != useLayer
        // Carry the last visible tone through a resample. Only a genuine failure
        // switches to the system scheme, so midtones do not cause a flash.
        if mode != "auto" && !mode.isEmpty { lastDark = mode == "light" }
        mode = next
        useLayer = layer
        strength = ["thin": 0.06, "thick": 0.34][state["glass"] as? String ?? ""] ?? 0.12
        transparency = min(100, max(0, (state["glassTransparency"] as? NSNumber)?.doubleValue ?? 100))
        let hex = state["glassHex"] as? String ?? ""
        manualRGB = hex.count == 7 && hex.hasPrefix("#") ? UInt32(hex.dropFirst(), radix: 16) ?? 0xffffff : 0xffffff
        if changed {
            followUp?.cancel()
            palette = nil
            storeEvents?.cancel()
            storeEvents = nil
            if mode == "auto" { watchWallpaper() }
            pending?.cancel()
            settling = false
            source = mode == "auto" ? "detecting" : "manual"
        }
        paint()
        if changed { refresh() }
    }

    // Watch the directory for atomic replacements. No reading private plist data.
    // If unavailable, minute refresh and screen notifications still work.
    private func watchWallpaper() {
        let store = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store")
        let fd = open(store.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let events = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write,.rename,.delete,.revoke], queue: .main)
        events.setCancelHandler { close(fd) }
        events.setEventHandler { [weak self] in
            guard let self, let active = self.storeEvents else { return }
            if !active.data.intersection([.delete,.rename,.revoke]).isEmpty {
                active.cancel()
                self.storeEvents = nil
            }
            self.wallpaperChanged()
        }
        storeEvents = events
        events.resume()
    }

    deinit { storeEvents?.cancel(); followUp?.cancel(); pending?.cancel() }

    private func wallpaperChanged() {
        guard !dragging, mode == "auto" else { return }
        followUp?.cancel()
        queueSample(delay: 140_000_000)
        // A change may be signalled before WindowManager finishes its crossfade.
        followUp = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 950_000_000) } catch { return }
            self?.refresh()
        }
    }

    @objc private func appearanceChanged() {
        paint()
        schedule()
    }

    private func paint() {
        let auto = mode == "auto"
        let dark = auto ? (lastDark ?? systemDark) : mode == "light"
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let alpha = max(auto ? 0.12 : 0, 1 - transparency/100)
        let rgb: UInt32 = auto || reduced ? (dark ? 0x171A20 : 0xFFFFFF) : manualRGB
        let color = Color(.sRGB, red: Double(rgb >> 16)/255, green: Double((rgb >> 8) & 255)/255,
                          blue: Double(rgb & 255)/255, opacity: 1)
        let scheme: ColorScheme = dark ? .dark : .light
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.rootView = CardGlass(material: material, radius: radius, strength: reduced ? 0 : strength,
                                  tone: scheme, fill: color,
                                  opacity: reduced ? 1 : alpha)
        var values: [String:Any] = ["tone": dark ? "light" : "dark", "source": source, "reduced": reduced]
        if auto, let palette {
            values["hue"] = palette.hue
            values["intensity"] = palette.intensity
        }
        let snapshot = values as NSDictionary
        if info != snapshot { info = snapshot; publish(snapshot) }
    }

    @objc public func drag(_ active: Bool) {
        followUp?.cancel()
        dragging = active
        settling = false
        pending?.cancel()
        if !active { schedule() }
    }
    @objc private func schedule() { queueSample(delay: 300_000_000) }
    private func queueSample(delay: UInt64) {
        guard !dragging, mode == "auto" else { return }
        pending?.cancel()
        settling = true
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.settling = false
            self?.sample()
        }
    }
    @objc public func refresh() {
        guard !dragging, !settling, mode == "auto" else { return }
        if storeEvents == nil { watchWallpaper() }
        pending?.cancel()
        sample()
    }

    private func apply(_ value: Backdrop.Sample?, from reason: String) {
        palette = value
        lastDark = value.map { Backdrop.isDark($0.brightness, previous: lastDark, systemDark: systemDark) }
        source = reason
        paint()
    }

    private func sample() {
        guard let panel, let screen = panel.screen, mode == "auto", !dragging else {
            if mode == "auto" && !dragging { apply(nil, from: "system") }
            return
        }
        let frame = panel.frame.insetBy(dx: inset, dy: inset), display = screen.frame
        if useLayer {
            guard #available(macOS 14, *) else { apply(nil, from: "unsupported"); return }
            guard CGPreflightScreenCaptureAccess() else { apply(nil, from: "denied"); return }
            pending = Task { [weak self] in
                let level = await Backdrop.wallpaperLayer(display: display, panel: frame)
                guard !Task.isCancelled else { return }
                self?.apply(level, from: level == nil ? "unavailable" : "layer")
            }
            return
        }

        let ws = NSWorkspace.shared
        guard let url = ws.desktopImageURL(for: screen), url.isFileURL else {
            apply(nil, from: "system"); return
        }
        let options = ws.desktopImageOptions(for: screen) ?? [:]
        let layout: Backdrop.Layout
        switch (options[.imageScaling] as? NSNumber)?.uintValue {
        case NSImageScaling.scaleAxesIndependently.rawValue: layout = .stretch
        case NSImageScaling.scaleNone.rawValue: layout = .center
        default: layout = (options[.allowClipping] as? Bool == false) ? .fit : .fill
        }
        let padding = (options[.fillColor] as? NSColor)?.usingColorSpace(.sRGB)?.cgColor
        let backing = screen.backingScaleFactor
        let cache = self.cache
        pending = Task { [weak self] in
            let level = await cache.level(url: url, display: display, panel: frame, layout: layout, padding: padding, backing: backing)
            guard !Task.isCancelled else { return }
            self?.apply(level, from: level == nil ? "system" : "file")
        }
    }
    private let cache = WallpaperThumbnail()
}
