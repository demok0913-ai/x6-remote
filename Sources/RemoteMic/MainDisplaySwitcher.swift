import CoreGraphics
import Foundation

struct DisplayOrigin: Equatable {
    let id: CGDirectDisplayID
    let x: Double
    let y: Double
}

enum MainDisplaySwitcher {
    private static let queue = DispatchQueue(label: "x6.main-display-switcher")
    private static var lastSwitch = Date.distantPast

    // Translate every display together, retaining the physical arrangement.
    // The display placed at the global origin becomes the main display.
    static func translatedOrigins(_ origins: [DisplayOrigin], newMain: CGDirectDisplayID) -> [DisplayOrigin]? {
        guard let main = origins.first(where: { $0.id == newMain }) else { return nil }
        let translated = origins.map { DisplayOrigin(id: $0.id, x: $0.x - main.x, y: $0.y - main.y) }
        guard translated.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
            $0.x >= Double(Int32.min) && $0.x <= Double(Int32.max) &&
            $0.y >= Double(Int32.min) && $0.y <= Double(Int32.max) }) else { return nil }
        return translated.filter { $0.id == newMain } + translated.filter { $0.id != newMain }
    }

    static func toggle() -> Bool {
        queue.async { switchDisplay() }
        return true
    }

    private static func switchDisplay() {
        func log(_ result: String) { AppLogger.shared.write("X6 MAIN_DISPLAY result=\(result)") }
        guard Date().timeIntervalSince(lastSwitch) > 1 else { return }
        lastSwitch = Date()
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else {
            log("enumeration_failed"); return
        }
        let displays = ids.prefix(Int(count)).filter { CGDisplayIsInMirrorSet($0) == 0 }
        // This action is an exact two-screen toggle, without altering mirroring.
        guard displays.count == 2, let target = displays.first(where: { $0 != CGMainDisplayID() }) else {
            log("requires_two_extended_displays"); return
        }
        let origins = displays.map { id -> DisplayOrigin in
            let bounds = CGDisplayBounds(id)
            return DisplayOrigin(id: id, x: bounds.minX, y: bounds.minY)
        }
        guard let plan = translatedOrigins(origins, newMain: target) else { log("invalid_origins"); return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { log("begin_failed"); return }
        for origin in plan {
            let result = CGConfigureDisplayOrigin(config, origin.id, Int32(origin.x), Int32(origin.y))
            guard result == .success else {
                CGCancelDisplayConfiguration(config)
                log("configure_failed_\(result.rawValue)"); return
            }
        }
        let result = CGCompleteDisplayConfiguration(config, .permanently)
        guard result == .success else { log("commit_failed_\(result.rawValue)"); return }
        let deadline = Date().addingTimeInterval(3)
        while CGMainDisplayID() != target && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        log(CGMainDisplayID() == target ? "switched_\(target)" : "verification_failed")
    }
}
