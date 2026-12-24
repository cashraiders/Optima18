import SwiftUI

struct RoomReportShelf: View {
    @EnvironmentObject private var benchmarks: RoomtoneBenchmarks
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var router: RoomtoneCoordinator
    @State private var showDecisions = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s17) {
                RoomCaption(title: "Rehearsal archive", color: RoomInk.darkOrange)
                HStack {
                    Text("Reports").font(.roomDisplay(40)).tracking(-1.3).foregroundStyle(RoomInk.ink)
                    Spacer()
                    Button("Decision studio") { showDecisions = true }
                        .buttonStyle(.bordered).tint(RoomInk.darkOrange)
                        .frame(minHeight: 44).accessibilityIdentifier("reports.decisions")
                }
                insights()
                if studio.runs.isEmpty {
                    VStack(alignment: .leading, spacing: RoomSpace.s16) {
                        Image(systemName: "chart.bar.xaxis").font(.largeTitle).foregroundStyle(RoomInk.orange)
                        Text("Your first rehearsal").font(.title2.bold())
                        Text("Run your current plan to save its queue, floor load and bar forecast here.")
                            .font(.subheadline).foregroundStyle(RoomInk.muted)
                        Button { router.showRun(studio.runRehearsal()) } label: {
                            RoomActionLabel(title: "Run rehearsal", symbol: "waveform")
                        }.buttonStyle(.plain)
                    }
                    .padding(RoomSpace.s18).background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
                } else {
                    if let pair = benchmarks.pair {
                        RoomTakeComparison(pair: pair)
                    }
                    RoomCaption(title: "Saved takes · \(studio.totalRunCount)")
                    LazyVStack(spacing: RoomSpace.s0) {
                        ForEach(studio.runs) { run in
                            Button { router.showRun(run) } label: {
                                HStack(spacing: RoomSpace.s12) {
                                    Image(systemName: "waveform").foregroundStyle(RoomInk.darkOrange)
                                        .frame(width: 40, height: 40).background(RoomInk.blush, in: RoundedRectangle(cornerRadius: RoomRadius.r10))
                                    VStack(alignment: .leading, spacing: RoomSpace.s4) {
                                        Text(run.plan.title).font(.headline).foregroundStyle(RoomInk.ink)
                                        Text(run.date.formatted(RoomClock.recorded))
                                            .font(.caption).foregroundStyle(RoomInk.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(RoomInk.muted)
                                }.padding(.vertical, RoomSpace.s13).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                        if studio.hasOlderRuns {
                            Button("Load earlier takes") { studio.loadEarlierRuns() }
                                .frame(maxWidth: .infinity).padding(.vertical, RoomSpace.s12)
                        }
                    }
                }
                Button { router.presentation = .lab } label: {
                    HStack(spacing: RoomSpace.s12) {
                        Image(systemName: "slider.horizontal.3")
                        VStack(alignment: .leading, spacing: RoomSpace.s3) {
                            Text("What-if lab").font(.headline)
                            Text("Stress-test the working plan").font(.caption).foregroundStyle(RoomInk.muted)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }.foregroundStyle(RoomInk.ink).padding(RoomSpace.s16).background(RoomInk.stone, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
                }.buttonStyle(.plain)
            }.padding(RoomInk.gutter).frame(maxWidth: 660).frame(maxWidth: .infinity)
        }.background(RoomPaper()).toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(isPresented: $showDecisions) { DecisionStudio() }
    }

    private func insights() -> some View {
        NavigationLink {
            TakeInsights()
        } label: {
            BenchModuleRow(title: "Rehearsal insights", subtitle: "Hourly patterns, comparisons & CSV", symbol: "chart.xyaxis.line")
                .padding(.horizontal, RoomSpace.s14)
                .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reports.insights")
    }
}

private struct RoomTakeComparison: View {
    @EnvironmentObject private var benchmarks: RoomtoneBenchmarks
    @EnvironmentObject private var router: RoomtoneCoordinator
    let pair: RoomBenchmarkPair
    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s10) {
            let newer = pair.latest
            let older = pair.reference
            HStack {
                RoomCaption(title: "Latest vs " + pair.strategy.rawValue.lowercased(), color: RoomInk.lime)
                Spacer()
                Menu {
                    Picker("Compare with loaded takes", selection: $benchmarks.strategy) {
                        ForEach(RoomBenchmarkStrategy.allCases, id: \.self) { strategy in
                            Text(strategy.rawValue).tag(strategy)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right.circle")
                        .font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel("Compare loaded takes").accessibilityIdentifier("reports.compare")
            }
            Text(newer.plan.title).font(.headline).foregroundStyle(RoomInk.onDark)
            Button { router.showRun(older) } label: {
                Label("Against " + older.plan.title + " · " + older.date.formatted(RoomClock.timeOnly),
                      systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline).foregroundStyle(RoomInk.muted).multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
            HStack(spacing: RoomSpace.s14) {
                delta("Peak floor", newer.forecast.peakOccupancy - older.forecast.peakOccupancy)
                delta("Wait (min)", newer.forecast.waitMinutes - older.forecast.waitMinutes)
                delta("Mood", newer.forecast.satisfaction - older.forecast.satisfaction)
            }
        }.padding(RoomSpace.s17).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomInk.sheetRadius))
    }

    private func delta(_ title: String, _ amount: Int) -> some View {
        VStack(alignment: .leading, spacing: RoomSpace.s3) {
            Text(amount.formatted(.number.sign(strategy: .always(includingZero: false)))).font(.system(.title3, design: .monospaced, weight: .bold))
            Text(title).font(.caption)
        }.foregroundStyle(RoomInk.onDark).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RoomRehearsalReadout: View {
    let run: RoomtoneRun
    @EnvironmentObject private var studio: RoomtoneStudio
    @EnvironmentObject private var router: RoomtoneCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var restoring = false
    @State private var removing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RoomSpace.s19) {
                VStack(alignment: .leading, spacing: RoomSpace.s5) {
                    RoomCaption(title: "Saved rehearsal", color: RoomInk.darkOrange)
                    Text(run.plan.title).font(.roomDisplay(35)).tracking(-1).foregroundStyle(RoomInk.ink)
                    Text(run.date.formatted(RoomClock.recorded)).font(.caption).foregroundStyle(RoomInk.muted)
                }
                RoomLegacyTrace(forecast: run.forecast)
                facts
                NavigationLink {
                    NightOutlook(plan: run.plan, forecast: run.forecast)
                } label: { Label("Hourly forecast", systemImage: "chart.bar.xaxis") }
                VStack(alignment: .leading, spacing: RoomSpace.s11) {
                    Text("Shift notes").font(.title3.bold())
                    ForEach(Array(run.forecast.notes.enumerated()), id: \.offset) { index, note in
                        HStack(alignment: .top, spacing: RoomSpace.s10) {
                            Image(systemName: ["person.2", "cup.and.saucer", "square.3.layers.3d"][index % 3])
                                .frame(width: 21).foregroundStyle(RoomInk.darkOrange)
                            Text(note).font(.subheadline)
                        }
                    }
                }
                .foregroundStyle(RoomInk.ink)
                DisclosureGroup("Rehearsed setup") {
                    VStack(alignment: .leading, spacing: RoomSpace.s7) {
                        ForEach(setupLines, id: \.self) { Text($0) }
                    }.frame(maxWidth: .infinity, alignment: .leading).font(.subheadline)
                        .foregroundStyle(RoomInk.muted).padding(.vertical, RoomSpace.s8)
                }.font(.headline)
                if run.plan != studio.plan {
                    Button { restoring = true } label: {
                        Label("Restore this setup to the desk", systemImage: "arrow.counterclockwise")
                    }.buttonStyle(.bordered)
                }
                Button(role: .destructive) { removing = true } label: { Label("Delete saved take", systemImage: "trash") }
                    .font(.subheadline)
            }.padding(RoomInk.gutter).frame(maxWidth: 660).frame(maxWidth: .infinity)
        }
        .background(RoomPaper()).navigationTitle("Rehearsal report").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: brief) { Image(systemName: "square.and.arrow.up").accessibilityLabel("Share shift brief") }
            }
        }
        .alert("Replace the working plan?", isPresented: $restoring) {
            Button("Restore setup") { studio.restorePlan(from: run); router.tab = .desk; dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The desk will use the saved title, room settings and crew from this take.") }
        .alert("Delete this rehearsal?", isPresented: $removing) {
            Button("Delete", role: .destructive) { studio.removeRun(run.id); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes the saved take from this device.") }
    }

    private var facts: some View {
        VStack(spacing: RoomSpace.s0) {
            fact("Peak floor load", "\(run.forecast.peakOccupancy) / \(run.forecast.capacity)")
            fact("Longest estimated wait", "\(run.forecast.waitMinutes) min")
            fact("Guest satisfaction", "\(run.forecast.satisfaction) / 100")
            fact("Bar serves", "\(run.forecast.barServes)")
            fact("Modeled shift margin", run.forecast.net.formatted(.currency(code: "USD").locale(RoomClock.locale).precision(.fractionLength(0))))
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.subheadline).foregroundStyle(RoomInk.muted)
            Spacer()
            Text(value).font(.system(.subheadline, design: .monospaced, weight: .semibold)).foregroundStyle(RoomInk.ink)
        }
        .padding(.vertical, RoomSpace.s8).overlay(alignment: .bottom) { Rectangle().fill(RoomInk.line).frame(height: 0.6) }
    }

    private var setupLines: [String] {
        let p = run.plan
        let rooms = ([p.floor.title] + p.zones.map(\.title).sorted()).joined(separator: ", ")
        return [
            "\(p.eventDate.formatted(RoomClock.eventDay)) · \(RoomClock.label(p.openingHour)) · \(p.durationHours) hours",
            "\(p.theme.title) · \(p.expectedGuests) expected guests",
            "Floor: \(rooms) · \(p.lighting.title)",
            "Booth: \(p.music.title) · \(p.dj.title) · \(p.artist.title)",
            "Door: \(p.arrival.title) · \(p.doorCrew) door crew",
            "Bar: \(p.bar.title) · \(p.stock) serves · \(p.barCrew) bar crew",
            "Floor crew: \(p.floorCrew)"
        ]
    }

    private var brief: String {
        let f = run.forecast
        return (["Roomtone • \(run.plan.title)", "Rehearsal brief"] + setupLines + [
            "Peak floor \(f.peakOccupancy)/\(f.capacity). Longest line \(f.maxQueue). Peak wait \(f.waitMinutes) min.",
            "Guest mood \(f.satisfaction)/100. Bar serves \(f.barServes). Modeled margin USD \(f.net)."
        ] + f.notes + f.hours.map { "\($0.clock) · \($0.arrivals) arrivals · \($0.occupancy) peak inside · \($0.serves) serves" }).joined(separator: "\n")
    }
}
