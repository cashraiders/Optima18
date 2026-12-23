import AVFoundation
import StoreKit
import SwiftUI

enum RoomPublication {
    static let policy: URL? = URL(string: "https://storepal.app/nightclub-manager/privacy")
    static let contact: URL? = URL(string: "https://storepal.app/nightclub-manager/privacy")
    static let appleID: UInt64? = nil
    static var review: URL? {
        guard let appleID, appleID > 0 else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(appleID)?action=write-review")
    }
}

final class ShiftChime {
    static let shared = ShiftChime()
    private var player: AVAudioPlayer?

    func play() {
        guard let url = Bundle.main.url(forResource: "ShiftChime", withExtension: "wav") else { return }
        if player == nil {
            try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
            player = try? AVAudioPlayer(contentsOf: url)
        }
        player?.currentTime = 0
        player?.play()
    }
}

struct ShiftFeedback: ViewModifier {
    @EnvironmentObject private var store: LiveShiftStore
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var phase
    @AppStorage("venue.sound") private var sound = false
    @AppStorage("venue.reviewedVersion") private var previousRequest = ""
    @State private var completed: UUID?

    func body(content: Content) -> some View {
        content
            .onChange(of: store.current?.ticket.tick) {
                if sound && store.current?.cue != nil { ShiftChime.shared.play() }
            }
            .onChange(of: store.completedCount) { old, new in
                guard new > old, store.current?.isClosed == true else { return }
                if sound { ShiftChime.shared.play() }
                if new >= 3 { completed = store.current?.id }
            }
            .task(id: completed) {
                guard let completed else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard phase == .active, completed == store.current?.id,
                      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                      version != previousRequest else { return }
                previousRequest = version
                requestReview()
            }
    }
}
