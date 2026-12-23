import Network
import SwiftUI

/// The monitor lives only for an active, configured scene. Cancellation tears down both
/// the network callback and any pending refresh before a different source can replace it.
struct RoomCatalogSyncLifecycle: ViewModifier {
    @EnvironmentObject private var library: RoomCueLibraryStore
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let source = phase == .active ? library.origin : nil
        content.task(id: source) {
            guard let source else { return }
            let monitor = NWPathMonitor()
            let statuses = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(2))
            let continuation = statuses.continuation
            monitor.pathUpdateHandler = { path in
                continuation.yield(path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue(label: "roomtone.catalog.reachability", qos: .utility))
            defer {
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                continuation.finish()
            }
            var previouslyOnline: Bool?
            for await online in statuses.stream {
                guard !Task.isCancelled, library.origin == source else { return }
                if online && previouslyOnline != true {
                    await library.synchronizeIfConnected(reconnected: previouslyOnline == false)
                }
                previouslyOnline = online
            }
        }
    }
}
