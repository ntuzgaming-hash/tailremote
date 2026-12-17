import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Local privacy screen: while a remote viewer is connected, every physical
/// display on this Mac is covered by a black window. The windows are excluded
/// from ScreenCaptureKit capture, so the remote viewer still sees the real desktop.
@MainActor
final class PrivacyScreen {
    static let shared = PrivacyScreen()
    private static let defaultsKey = "PrivacyScreenEnabled"

    private var windows: [NSWindow] = []
    private var sessionActive = false
    private var screenObserver: NSObjectProtocol?
    /// Called after overlay windows appear or are rebuilt, so capture filters can be refreshed.
    var onWindowsChanged: (() -> Void)?

    /// Window IDs read off the main actor by capture code.
    nonisolated(unsafe) private static var overlayIDs = Set<CGWindowID>()
    nonisolated private static let idsLock = NSLock()

    nonisolated static func excludedWindows(in content: SCShareableContent) -> [SCWindow] {
        idsLock.lock()
        let ids = overlayIDs
        idsLock.unlock()
        guard !ids.isEmpty else { return [] }
        return content.windows.filter { ids.contains($0.windowID) }
    }

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.defaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
            refresh()
        }
    }

    private init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                let s = PrivacyScreen.shared
                if !s.windows.isEmpty { s.hide(); s.refresh() }
            }
        }
    }

    func setSessionActive(_ active: Bool) {
        guard active != sessionActive else { return }
        sessionActive = active
        refresh()
    }

    private func refresh() {
        if isEnabled && sessionActive {
            if windows.isEmpty { show() }
        } else {
            hide()
        }
    }

    private func show() {
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.backgroundColor = .black
            w.isOpaque = true
            w.hasShadow = false
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.sharingType = .none
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        publishIDs()
        onWindowsChanged?()
    }

    private func hide() {
        guard !windows.isEmpty else { return }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        publishIDs()
        onWindowsChanged?()
    }

    private func publishIDs() {
        let ids = Set(windows.map { CGWindowID($0.windowNumber) })
        Self.idsLock.lock()
        Self.overlayIDs = ids
        Self.idsLock.unlock()
    }
}
