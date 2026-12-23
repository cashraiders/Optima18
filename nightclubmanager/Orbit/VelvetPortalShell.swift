import SwiftUI

@MainActor
public struct VelvetPortalShell<Content: View, Loader: View>: View {
    private let loader: Loader
    private let content: Content
    @StateObject private var routePilot: VelvetFlowDirector
    @State private var warmupElapsed = false

    public init(
        loader: Loader,
        @ViewBuilder content: () -> Content
    ) {
        self.loader = loader
        self.content = content()
        _routePilot = StateObject(wrappedValue: VelvetFlowDirector())
    }

    public var body: some View {
        ZStack {
            switch displayedSurface {
            case .velvetLocalLane:
                content
            case .velvetExternalLane(let url):
                VelvetViewportBridge(url: url.absoluteString, onUnavailable: routePilot.velvetReturnToDesk)
            case .velvetWarmupLane:
                loader
            }
        }
        .task { await velvetHoldLaunchSurface() }
    }

    private var displayedSurface: VelvetLaneState {
        if !warmupElapsed || routePilot.activeSurface == .velvetWarmupLane {
            return .velvetWarmupLane
        }
        return routePilot.activeSurface
    }

    private func velvetHoldLaunchSurface() async {
        async let resolved: Void = routePilot.velvetResolveRemoteFlowSurface()
        async let held: Void = velvetHoldWarmup()
        _ = await (resolved, held)
        warmupElapsed = true
    }

    private func velvetHoldWarmup() async {
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
    }
}
