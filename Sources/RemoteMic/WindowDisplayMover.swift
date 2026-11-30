import AppKit
import ApplicationServices

enum WindowDisplayMover {
    private struct Display {
        let id: CGDirectDisplayID
        let bounds: CGRect
        let visible: CGRect
    }
    private struct ReturnFrame {
        let window: AXUIElement
        let display: CGDirectDisplayID
        let original: CGRect
        let moved: CGRect
    }
    private static let queue = DispatchQueue(label: "x6.window-display-mover")
    private static var returnFrame: ReturnFrame?

    static func moveFrontmost() -> Bool {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        let top = CGDisplayBounds(CGMainDisplayID()).maxY
        let displays = NSScreen.screens.compactMap { screen -> Display? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = number.uint32Value
            guard CGDisplayIsInMirrorSet(id) == 0 else { return nil }
            let f = screen.visibleFrame
            return Display(id: id, bounds: CGDisplayBounds(id),
                           visible: CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height))
        }
        guard displays.count > 1 else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        guard let value = attribute(root, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        let window = unsafeBitCast(value, to: AXUIElement.self)
        queue.async { move(window, displays: displays) }
        return true
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func frame(_ window: AXUIElement) -> CGRect? {
        guard let p = attribute(window, kAXPositionAttribute), let s = attribute(window, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    private static func fullScreen(_ window: AXUIElement) -> Bool {
        attribute(window, "AXFullScreen") as? Bool ?? false
    }
    private static func wait(_ seconds: Double, for condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        return condition()
    }
    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX-b.minX) < 8 && abs(a.minY-b.minY) < 8 &&
        abs(a.width-b.width) < 8 && abs(a.height-b.height) < 8
    }
    private static func move(_ window: AXUIElement, displays: [Display]) {
        func log(_ result: String) { AppLogger.shared.write("X6 WINDOW_DISPLAY result=\(result)") }
        guard let original = frame(window) else { log("window_unavailable"); return }
        let current = displays.enumerated().max { a, b in
            let x = a.element.bounds.intersection(original)
            let y = b.element.bounds.intersection(original)
            return (x.isNull ? 0 : x.width*x.height) < (y.isNull ? 0 : y.width*y.height)
        }!.offset
        let destination = displays[(current + 1) % displays.count]
        let wasFullScreen = fullScreen(window)
        // Native full-screen windows must leave their Space before moving.
        if wasFullScreen {
            guard AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanFalse) == .success,
                  wait(5, for: { !fullScreen(window) }) else { log("exit_full_screen_failed"); return }
            Thread.sleep(forTimeInterval: 0.6)
        }
        guard let normal = frame(window) else { log("window_unavailable"); return }
        var target = DisplayWindowGeometry.targetFrame(normal, from: displays[current].visible, to: destination.visible)
        if let saved = returnFrame, CFEqual(saved.window, window), saved.display == destination.id,
           close(original, saved.moved) {
            target = DisplayWindowGeometry.targetFrame(saved.original, from: destination.visible, to: destination.visible)
        }
        var size = target.size
        var position = target.origin
        // Resize first so AppKit can fit windows moving to a smaller display.
        if let value = AXValueCreate(.cgSize, &size) {
            _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
        let moved = AXValueCreate(.cgPoint, &position).map {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, $0) == .success
        } ?? false
        let verified = moved && wait(2, for: {
            guard let actual = frame(window) else { return false }
            return destination.bounds.contains(CGPoint(x: actual.midX, y: actual.midY))
        })
        // Restore full-screen state even when the move is refused by an app.
        if wasFullScreen {
            _ = AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, kCFBooleanTrue)
            _ = wait(5, for: { fullScreen(window) })
        }
        guard verified, let actual = frame(window) else { log("move_failed"); return }
        returnFrame = ReturnFrame(window: window, display: displays[current].id, original: original, moved: actual)
        log("moved")
    }
}
