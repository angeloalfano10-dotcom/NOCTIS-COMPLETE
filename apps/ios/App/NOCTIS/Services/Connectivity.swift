import Foundation
import Network

/// Watches whether this phone has a connection, so the app can try NOCTIS again the moment it comes back.
final class Connectivity: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "tech.offhours.noctis.connectivity")
    private let lock = NSLock()
    private var started = false

    /// Starts watching, once; asking again does nothing.
    func start(_ change: @escaping @MainActor @Sendable (Bool) -> Void) {
        let first: Bool = lock.withLock {
            defer { started = true }
            return !started
        }
        guard first else { return }
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in change(online) }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}
