import Combine
import Foundation
import Network

@MainActor
final class VelvetFlowDirector: ObservableObject {
    @Published private(set) var activeSurface: VelvetLaneState = .velvetWarmupLane
    
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "VelvetFlowDirector.NetworkPath")
    private let http: VelvetWireClient
    private let startupTimeout: TimeInterval = 8
    private var isNetworkUnavailable = false
    
    init(http: VelvetWireClient = VelvetWireClient()) {
        self.http = http
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let isUnavailable = path.status == .unsatisfied
            Task { @MainActor [weak self] in
                self?.velvetUpdateNetworkAvailability(isUnavailable)
            }
        }
        pathMonitor.start(queue: pathQueue)
    }
    
    func velvetResolveRemoteFlowSurface() async {
        guard activeSurface == .velvetWarmupLane else { return }
        let destination = await velvetFetchConfiguredRemoteBrowseURL(timeout: startupTimeout)
        guard !Task.isCancelled, activeSurface == .velvetWarmupLane else { return }
        
        if let destination, !isNetworkUnavailable {
            activeSurface = .velvetExternalLane(destination)
        } else {
            activeSurface = .velvetLocalLane
        }
        VelvetPrefsRegistry.isFirstLaunch = false
    }
    
    func velvetReturnToDesk() {
        activeSurface = .velvetLocalLane
    }
    
    private func velvetFetchConfiguredRemoteBrowseURL(timeout: TimeInterval) async -> URL? {
        guard let origin = URL(string: VelvetLaunchGlyphs.configOrigin),
              VelvetWireClient.velvetIsHTTPURL(origin) else { return nil }
        
        do {
            let pins = try VelvetLaunchPins.velvetDecode(try await http.velvetGet(origin, timeout: timeout))
            guard let endpoint = pins.configEndpoint,
                  let privacy = pins.privacyPolicyURL else { return nil }
            let destination = try VelvetRemoteAddress.velvetDecode(try await http.velvetGet(endpoint, timeout: timeout))
            let final = try await http.velvetProbeFinalURL(destination, timeout: timeout, matching: privacy)
            guard !velvetMatchesTrust(final, privacy) else { return nil }
            return final
        } catch {
            return nil
        }
    }
    
    private func velvetMatchesTrust(_ lhs: URL, _ rhs: URL) -> Bool {
        if lhs == rhs { return true }
        func normalized(_ url: URL) -> String {
            var value = url.absoluteString
            if value.hasSuffix("/") { value.removeLast() }
            return value
        }
        return normalized(lhs) == normalized(rhs)
    }
    
    private func velvetUpdateNetworkAvailability(_ isUnavailable: Bool) {
        isNetworkUnavailable = isUnavailable
        if isUnavailable, case .velvetExternalLane = activeSurface {
            activeSurface = .velvetLocalLane
        }
    }
    
    deinit {
        pathMonitor.cancel()
    }
}
