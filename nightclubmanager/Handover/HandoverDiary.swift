import SwiftUI

struct HandoverDiary: View {
    let clock: HandoverClock
    @Binding var book: HandoverBook
    @State private var team: CrewRole?
    @State private var source: HandoverSource?
    @State private var upcoming = false

    var body: some View {
        let events = book.timeline(source: source, role: team)
        let slots = events.keys.filter { !upcoming || $0 >= book.now }.sorted()
        List {
            filters()
            if slots.isEmpty { empty() }
            ForEach(slots, id: \.self) { time in
                group(time, events: events[time] ?? [])
            }
        }.handoverPage("Timeline")
    }

    private func filters() -> some View {
        Section {
            handoverRoleFilter($team)
            Picker("Source", selection: $source) {
                Text("All registers").tag(nil as HandoverSource?)
                ForEach(HandoverSource.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Toggle("From \(clock.label(book.now)) onward", isOn: $upcoming)
        } footer: {
            Text("Checks appear at their planned start until completed. Other entries use the recorded time.")
        }.listRowBackground(RoomInk.surface)
    }

    private func empty() -> some View {
        ContentUnavailableView {
            Label("No events here", systemImage: "clock")
        } description: {
            Text("Log an event or change the filters.")
        } actions: {
            Button("Clear filters") { team = nil; source = nil; upcoming = false }
        }.listRowBackground(Color.clear)
    }

    private func group(_ time: Int, events: [HandoverEvent]) -> some View {
        Section {
            ForEach(events) { event in
                NavigationLink { destination(event) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        RoomCaption(title: event.source.rawValue + " · " + event.role.rawValue, color: RoomInk.teal)
                        Text(event.title).font(.headline)
                        Text(event.caption).font(.subheadline).foregroundStyle(RoomInk.muted)
                    }.padding(.vertical, 4)
                }
            }
        } header: {
            Text(clock.label(time) + " · " + clock.phase(time).rawValue)
        }.listRowBackground(time == book.now ? RoomInk.mist : RoomInk.surface)
    }

    @ViewBuilder private func destination(_ event: HandoverEvent) -> some View {
        switch event.source {
        case .check: HandoverCheckDetail(clock: clock, book: $book, id: event.target)
        case .ticket: HandoverTicketDetail(clock: clock, book: $book, id: event.target)
        case .asset: HandoverAssetDetail(clock: clock, book: $book, id: event.target)
        case .property: HandoverRecordDetail(clock: clock, book: $book, id: event.target)
        }
    }
}
