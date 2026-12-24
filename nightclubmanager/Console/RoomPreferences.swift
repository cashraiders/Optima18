import StoreKit
import SwiftUI
import UIKit

/// The container owns the single reset boundary for the desk, history, catalog and guide.
struct RoomPreferences: View {
    @EnvironmentObject private var venue: RoomtoneVenueContainer
    @Environment(\.requestReview) private var requestReview
    @AppStorage("venue.motion") private var motion = true
    @AppStorage("venue.sound") private var sound = false
    @State private var guide = false
    @State private var confirmingReset = false

    var body: some View {
        List {
            Section {
                HStack(spacing: RoomSpace.s11) {
                    RoomSignalMark()
                    Text("ROOMTONE").font(.headline.weight(.heavy)).tracking(1.7)
                    Spacer()
                    Text(version).font(.roomCode(12)).foregroundStyle(RoomInk.muted)
                }
                Button { guide = true } label: { Label("Replay the guide", systemImage: "rectangle.on.rectangle") }
                Button(action: rateApp) { Label("Rate App", systemImage: "star") }
                    .accessibilityIdentifier("settings.rate")
            }.listRowBackground(RoomInk.surface)
            RoomtoneExchangeActions()
            Section("Playback") {
                Toggle("Animate the club", isOn: $motion).accessibilityIdentifier("settings.motion")
                Toggle("Sound for shift decisions", isOn: $sound).accessibilityIdentifier("settings.sound")
                    .onChange(of: sound) { if sound { ShiftChime.shared.play() } }
            }.listRowBackground(RoomInk.surface)
            Section("Privacy & contact") {
                if let url = RoomPublication.policy { Link(destination: url) { Label("Privacy Policy", systemImage: "arrow.up.right.square") } }
                if let url = RoomPublication.contact { Link(destination: url) { Label("Contact", systemImage: "envelope") } }
            }.listRowBackground(RoomInk.surface)
            Section {
                Button(role: .destructive) { confirmingReset = true } label: {
                    Label("Reset local data", systemImage: "trash")
                        .foregroundStyle(RoomInk.destructive)
                }.accessibilityIdentifier("settings.reset")
            }.listRowBackground(RoomInk.surface)
        }
        .scrollContentBackground(.hidden).background(RoomPaper())
        .navigationTitle("Settings")
        .fullScreenCover(isPresented: $guide) {
            RoomDeskGuide { guide = false }.tint(RoomInk.darkOrange)
        }
        .alert("Reset Roomtone?", isPresented: $confirmingReset) {
            Button("Reset local data", role: .destructive) { venue.resetVenue() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This erases night files, operations and all revisions, your decision card, live shifts, the opening fund, playback settings, your plan, rehearsals, undo history, cue marks and downloaded catalog. Roomtone will reopen with the starter plan and guide.")
        }
    }

    private var version: String {
        let release = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "v\(release) (\(build))"
    }

    private func rateApp() {
        if let url = RoomPublication.review {
            UIApplication.shared.open(url)
        } else {
            requestReview()
        }
    }
}

private struct RoomAboutDesk: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s17) {
                HStack { RoomSignalMark(); Text("ROOMTONE").font(.headline).tracking(2) }
                RoomCaption(title: "About the desk", color: RoomInk.darkOrange)
                Text("A rehearsal before doors.").font(.roomDisplay(36)).tracking(-1)
                Text("Roomtone is a planning notebook for club operators. Dress a room, put a team on shift and rehearse a night before committing to the setup.")
                Divider()
                Text("Live shift moves in quarter hours. You can play, step forward or jump to the next decision. Decisions affect service and cash. A finished shift sets the next opening fund. The room shows groups of guests and the counters show exact totals.")
                Text("Inside the model").font(.title3.bold())
                Text("The model spreads your expected guests across 15-minute intervals. Admission depends on space and door staffing. Menu speed, stock and bar coverage determine how many orders can be served.")
                Text("The guest score combines conditions such as wait, service and crowding. Modeled shift margin uses sample admission income, bar contribution, crew wages and booking costs in US dollars. Actual prices, occupancy limits and staffing requirements belong to your venue.")
                Text("All artist bookings are fictional planning choices. A rehearsal saves a snapshot on this iPhone.")
                    .foregroundStyle(RoomInk.muted)
            }.padding(RoomInk.gutter).frame(maxWidth: 640)
        }.background(RoomPaper()).foregroundStyle(RoomInk.ink)
            .navigationTitle("About Roomtone").navigationBarTitleDisplayMode(.inline)
    }
}

private struct RoomPolicyText: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s16) {
                RoomCaption(title: "Privacy summary", color: RoomInk.darkOrange)
                Text("Your plan stays here.").font(.roomDisplay(36))
                Text("Plans, night files, operations, rehearsals, library progress and preferences are saved on your device. Use fictional names and anonymous groups. Statistics are computed locally. The planner requires no account.")
                Text("At launch").font(.headline)
                Text("Roomtone reads a launch file from Dropbox and checks the destination. If the destination is the privacy page, or the request fails, the planner opens. Otherwise the destination opens inside the app. If you are offline, the planner opens directly.")
                Text("These sites receive network information such as your IP address and may process visits under their own privacy policies. Roomtone keeps the last site origin on this device. The web session uses temporary storage. No shift data is included in launch requests.")
                Text("Optional catalog").font(.headline)
                Text("The built-in edition works offline. When you connect a catalog, Roomtone downloads public cards and templates from that host. It checks for updates on return to the app and when connectivity resumes. Your plans and checklist progress stay on the device. Like any web request, the connection exposes its IP address to that host.")
                Text("Check with host sends the catalog version, public template code, guest count and duration to that host for a staffing estimate. You can use the local calculation instead.")
                Text("Sharing and external links").font(.headline)
                Text("You choose where to save files and share reports. Operations exports include the calendar, crew labels, show program, guest groups and stock records. Review notes and names before sharing. External links open in your browser and follow the destination’s privacy policy.")
                Text("Removing local data").font(.headline)
                Text("You can delete individual rehearsals in Reports. In Settings, Reset local data erases the working plan, night files, operations and revisions, decision card, live shift checkpoints, saved reports, catalog connection, bookmarks and checks. Copies saved in Files or sent to others remain where you placed them.")
            }.padding(RoomInk.gutter).frame(maxWidth: 640)
        }.foregroundStyle(RoomInk.ink).background(RoomPaper())
            .navigationTitle("Privacy summary").navigationBarTitleDisplayMode(.inline)
    }
}
