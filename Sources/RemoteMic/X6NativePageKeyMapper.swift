#if X6_ADAPTER_PREVIEW
import Foundation

/// Neutralizes native paging downstream of raw HID observation, on X6 only.
/// The raw PG edges still drive the user's configured action.
final class X6NativePageKeyMapper {
    private struct Ownership: Codable {
        var original: [HIDUsageMapping] = []
        var sources: Set<UInt64> = []
    }
    private var owned: [UInt64: Ownership] = [:]
    private let services: () -> [RemoteVoiceMappingService]
    private let defaults: UserDefaults?
    private static let ownershipKey = "x6NativePageKeyOwnership"

    init(defaults: UserDefaults? = nil,
         serviceProvider: @escaping () -> [RemoteVoiceMappingService] = {
        RemoteVoiceFunctionMapper.systemServices(vendor: X6PreviewPolicy.vendorID,
                                                  products: [X6PreviewPolicy.productID])
    }) {
        services = serviceProvider
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.ownershipKey),
           let previous = try? JSONDecoder().decode([UInt64: Ownership].self, from: data) {
            owned = previous
        }
    }

    @discardableResult
    func update(sources: Set<UInt64>) -> Bool {
        defer { persistOwnership() }
        let available = services()
        let connected = Set(available.compactMap(\.registryID))
        owned = owned.filter { connected.contains($0.key) }
        guard sources.isEmpty || !available.isEmpty else { return false }
        for service in available {
            guard let id = service.registryID else {
                if !sources.isEmpty { restore(); return false }
                continue
            }
            let current = service.readMappings()
            var state = owned[id] ?? Ownership()
            var desired = restored(current, state: state, sources: state.sources.subtracting(sources))
            for source in sources.subtracting(state.sources) {
                state.original.removeAll { $0.source == source }
                state.original += current.filter { $0.source == source }
            }
            desired.removeAll { sources.contains($0.source) }
            desired += sources.sorted().map { HIDUsageMapping(source: $0, destination: 0) }
            if !equivalent(current, desired) {
                // Keep ownership even when a setter reports failure after writing.
                state.sources.formUnion(sources)
                owned[id] = state
                persistOwnership()
                guard service.setMappings(desired), equivalent(service.readMappings(), desired) else {
                    restore()
                    return false
                }
            }
            state.sources = sources
            owned[id] = sources.isEmpty ? nil : state
        }
        return true
    }

    func restore() {
        defer { persistOwnership() }
        for service in services() {
            guard let id = service.registryID, let state = owned[id] else { continue }
            let current = service.readMappings()
            let desired = restored(current, state: state, sources: state.sources)
            if equivalent(current, desired) ||
                (service.setMappings(desired) && equivalent(service.readMappings(), desired)) {
                owned.removeValue(forKey: id)
            }
        }
    }

    private func restored(_ current: [HIDUsageMapping], state: Ownership,
                          sources: Set<UInt64>) -> [HIDUsageMapping] {
        var result = current
        for source in sources {
            // Do not overwrite a later edit by another mapping utility.
            guard result.contains(HIDUsageMapping(source: source, destination: 0)) else { continue }
            result.removeAll { $0.source == source }
            result += state.original.filter { $0.source == source }
        }
        return result
    }

    private func equivalent(_ a: [HIDUsageMapping], _ b: [HIDUsageMapping]) -> Bool {
        a.count == b.count && a.allSatisfy { b.contains($0) }
    }

    private func persistOwnership() {
        guard let defaults else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(owned),
              defaults.data(forKey: Self.ownershipKey) != data else { return }
        defaults.set(data, forKey: Self.ownershipKey)
        // Journal the original keys before writing the device property.
        defaults.synchronize()
    }
}
#endif
