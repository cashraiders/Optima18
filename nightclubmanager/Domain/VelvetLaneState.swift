import Foundation

enum VelvetLaneState: Equatable {
    case velvetLocalLane
    case velvetExternalLane(URL)
    case velvetWarmupLane
}
