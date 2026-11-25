import AppKit
import Foundation
@testable import RemoteMic

@MainActor
enum X6PageButtonTests {
    static func testNativePageOwnershipSurvivesRestartWithoutKeepingKeysSuppressed() throws {
        let suite = "X6NativePageChecks." + UUID().uuidString
        let defaults = try unwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let up: UInt64 = (7 << 32) | 75
        var current: [HIDUsageMapping] = []
        let service = RemoteVoiceMappingService(registryID: 1,
            readMappings: { current }, setMappings: { current = $0; return true })
        let original = X6NativePageKeyMapper(defaults: defaults, serviceProvider: { [service] })
        requireTrue(original.update(sources: [up]))
        // Simulate process death: create a new controller without calling restore.
        let restarted = X6NativePageKeyMapper(defaults: defaults, serviceProvider: { [service] })
        requireTrue(restarted.update(sources: [up]))
        restarted.restore()
        requireTrue(current.isEmpty)
    }

    static func testNativePageSuppressionPreservesOtherMappingsAndRestoresOnPause() {
        let up: UInt64 = (7 << 32) | 75
        let down: UInt64 = (7 << 32) | 78
        let unrelated = HIDUsageMapping(source: 123, destination: 456)
        let originalPage = HIDUsageMapping(source: up, destination: 789)
        var current = [unrelated, originalPage]
        let service = RemoteVoiceMappingService(registryID: 123, locationID: nil,
            readMappings: { current }, setMappings: { current = $0; return true })
        let mapper = X6NativePageKeyMapper(serviceProvider: { [service] })
        requireTrue(mapper.update(sources: [up, down]))
        requireTrue(current.contains(unrelated))
        requireTrue(current.contains(HIDUsageMapping(source: up, destination: 0)))
        requireTrue(current.contains(HIDUsageMapping(source: down, destination: 0)))
        requireTrue(mapper.update(sources: [down]))
        requireTrue(current.contains(originalPage))
        // A setting written by another utility must survive restoration.
        current.append(HIDUsageMapping(source: 555, destination: 666))
        mapper.restore()
        requireEqual(current.count, 3)
        requireTrue(current.contains(originalPage))
        requireTrue(current.contains(unrelated))
        requireTrue(current.contains(HIDUsageMapping(source: 555, destination: 666)))
    }

    static func testNativePageSuppressionRollsBackFailedServiceAndHandlesReconnect() {
        let up: UInt64 = (7 << 32) | 75
        var first: [HIDUsageMapping] = []
        var second: [HIDUsageMapping] = []
        let a = RemoteVoiceMappingService(registryID: 1, locationID: nil,
            readMappings: { first }, setMappings: { first = $0; return true })
        let failing = RemoteVoiceMappingService(registryID: 2, locationID: nil,
            readMappings: { [] }, setMappings: { _ in false })
        let b = RemoteVoiceMappingService(registryID: 3, locationID: nil,
            readMappings: { second }, setMappings: { second = $0; return true })
        var services = [a, failing]
        let mapper = X6NativePageKeyMapper(serviceProvider: { services })
        requireFalse(mapper.update(sources: [up]))
        requireTrue(first.isEmpty)
        services = [a]
        requireTrue(mapper.update(sources: [up]))
        services = [b]
        requireTrue(mapper.update(sources: [up]))
        requireEqual(second, [HIDUsageMapping(source: up, destination: 0)])
        mapper.restore()
        requireTrue(second.isEmpty)
        requireTrue(mapper.update(sources: []))
    }

    static func testPageHotspotsAreSeparateFromExistingButtons() throws {
        let keys = X6RemoteLayout.keys
        let up = try unwrap(keys.first { $0.0 == "page_up" })
        let down = try unwrap(keys.first { $0.0 == "page_down" })
        requireLessThan(up.2, 0.5)
        requireLessThan(up.3, down.3)
        for key in [up, down] {
            let rect = CGRect(x: key.2 - key.4 / 2, y: key.3 - key.5 / 2,
                              width: key.4, height: key.5)
            requireTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(rect))
            for other in keys where other.0 != key.0 {
                let otherRect = CGRect(x: other.2 - other.4 / 2, y: other.3 - other.5 / 2,
                                       width: other.4, height: other.5)
                requireFalse(rect.intersects(otherRect), "Overlaps \(other.0)")
            }
        }
    }

    static func testPageButtonsHaveIndependentPersistentSlotsWithoutChangingXiaomiLayout() throws {
        let pgUp = try unwrap(RemoteButton(rawValue: "page_up"))
        let pgDown = try unwrap(RemoteButton(rawValue: "page_down"))
        requireEqual(RemoteButton.x6Cases, RemoteButton.xiaomiCases + [pgUp, pgDown])
        requireFalse(RemoteButton.xiaomiCases.contains(pgUp))
        requireFalse(RemoteButton.xiaomiCases.contains(pgDown))
        requireEqual(try JSONDecoder().decode(RemoteButton.self, from: JSONEncoder().encode(pgUp)), pgUp)
        requireEqual(try JSONDecoder().decode(RemoteButton.self, from: JSONEncoder().encode(pgDown)), pgDown)
    }

    static func testSavingPageMappingPreservesExistingShortcutAfterReload() throws {
        let suite = "X6PageChecks." + UUID().uuidString
        let defaults = try unwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let left = ConfiguredButtonAction(action: .customShortcut,
            shortcut: CustomKeyboardShortcut(keyCode: 123, modifierFlags: .control, keyLabel: "Left"))
        settings.setBaseBinding(left, for: .left, trigger: .singleClick,
                                profileID: settings.selectedRemoteProfileID)
        let before = settings.configuredAction(for: .left, trigger: .singleClick)
        let pg = try unwrap(RemoteButton(rawValue: "page_up"))
        let pageAction = ConfiguredButtonAction(action: .customShortcut,
            shortcut: CustomKeyboardShortcut(keyCode: 116, modifierFlags: [], keyLabel: "Page Up"))
        settings.setBaseBinding(pageAction, for: pg, trigger: .singleClick,
                                profileID: settings.selectedRemoteProfileID)
        let reloaded = AppSettings(defaults: defaults)
        requireEqual(reloaded.configuredAction(for: pg, trigger: .singleClick), pageAction)
        requireEqual(reloaded.configuredAction(for: .left, trigger: .singleClick), before)
    }

    static func testLearningPageButtonCannotStealExistingPhysicalBinding() throws {
        let existing = X6MappingRouter.Binding(key: .init(page: 7, usage: 78), name: "down",
            action: "down", shortcutCode: 124, shortcutFlags: 262144, shortcutLabel: "Right")
        let duplicate = X6MappingRouter.Binding(key: existing.key, name: "page_down",
            action: "page_down", shortcutCode: nil, shortcutFlags: 0, shortcutLabel: "")
        requireNil(X6MappingRouter.adding(duplicate, to: [existing]))
        let newKey = X6MappingRouter.Binding(key: .init(page: 7, usage: 75), name: "page_up",
            action: "page_up", shortcutCode: nil, shortcutFlags: 0, shortcutLabel: "")
        let added = try unwrap(X6MappingRouter.adding(newKey, to: [existing]))
        requireEqual(added.first, existing)
        requireEqual(added.last, newKey)
        var router = X6MappingRouter()
        router.bindings = added
        router.enabled = true
        requireEqual(router.consume(.init(device: 1, key: newKey.key, pressed: true)).binding, newKey)
        requireEqual(router.consume(.init(device: 1, key: newKey.key, pressed: false)).released, newKey)
    }
}

private func requireTrue(_ value: @autoclosure () -> Bool) { precondition(value()) }
private func requireFalse(_ value: @autoclosure () -> Bool, _ message: String = "") { precondition(!value(), message) }
private func requireEqual<T: Equatable>(_ a: T, _ b: T) { precondition(a == b) }
private func requireLessThan<T: Comparable>(_ a: T, _ b: T) { precondition(a < b) }
private func requireNil<T>(_ value: T?) { precondition(value == nil) }
private func unwrap<T>(_ value: T?) throws -> T { guard let value else { throw NSError(domain: "X6Checks", code: 1) }; return value }
@MainActor
@_cdecl("x6_page_checks")
public func x6PageChecks() -> Int32 {
    do {
        X6PageButtonTests.testNativePageSuppressionPreservesOtherMappingsAndRestoresOnPause()
        X6PageButtonTests.testNativePageSuppressionRollsBackFailedServiceAndHandlesReconnect()
        try X6PageButtonTests.testNativePageOwnershipSurvivesRestartWithoutKeepingKeysSuppressed()
        try X6PageButtonTests.testPageHotspotsAreSeparateFromExistingButtons()
        try X6PageButtonTests.testPageButtonsHaveIndependentPersistentSlotsWithoutChangingXiaomiLayout()
        try X6PageButtonTests.testLearningPageButtonCannotStealExistingPhysicalBinding()
        try X6PageButtonTests.testSavingPageMappingPreservesExistingShortcutAfterReload()
        print("PASS: X6 page hotspots, independent slots, persistence, duplicate-binding protection, routing")
        return 0
    } catch { print("FAIL: \(error)"); return 1 }
}
