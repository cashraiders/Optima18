import SwiftUI

struct RoomLibraryView: View {
    @EnvironmentObject private var library: RoomCueLibraryStore
    @State private var templatesOpen = false
    @State private var shelf: RoomCueShelf?
    @State private var pinnedOnly = false
    @State private var query = ""
    @State private var detail: RoomCueCard?
    @State private var editsSource = false
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 38

    private var matches: [RoomCueCard] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.deck.cards.filter { card in
            (shelf == nil || shelf == card.shelf) &&
                (!pinnedOnly || library.isPinned(card)) &&
                (term.isEmpty || [card.title, card.shelf.name, card.lead, card.moment].contains {
                    $0.localizedCaseInsensitiveContains(term)
                })
        }
    }

    var body: some View {
        let cards = matches
        ScrollView {
            LazyVStack(alignment: .leading, spacing: RoomSpace.s18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: RoomSpace.s7) {
                        RoomCueEyebrow(text: "SHIFT MANUAL")
                        Text("Cue library")
                            .font(.system(size: titleSize, weight: .bold))
                            .tracking(-1.5)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer()
                    Button { editsSource = true } label: {
                        Label("Catalog source", systemImage: "externaldrive.connected.to.line.below")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RoomInk.darkOrange)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, RoomSpace.s10)
                            .frame(minHeight: 44)
                            .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
                    }
                    .accessibilityLabel("Catalog source")
                    .accessibilityIdentifier("library.source")
                }
                if query.isEmpty && !pinnedOnly && shelf == nil && !library.templates.isEmpty {
                    Button { templatesOpen = true } label: {
                        HStack(spacing: RoomSpace.s12) {
                            Image(systemName: "slider.horizontal.3").foregroundStyle(RoomInk.teal)
                            Text("Shift templates").font(.headline).foregroundStyle(RoomInk.ink)
                            Spacer()
                            Image(systemName: "arrow.up.right").foregroundStyle(RoomInk.teal)
                        }
                        .padding(RoomSpace.s14)
                        .background(RoomInk.mist, in: RoundedRectangle(cornerRadius: RoomRadius.r13))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.templates")
                }
                if let lead = library.deck.cards.first, query.isEmpty, shelf == nil, !pinnedOnly {
                    Button { detail = lead } label: { RoomCueCover(card: lead) }
                        .buttonStyle(.plain)
                }
                HStack(spacing: RoomSpace.s10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(RoomInk.muted)
                    TextField("Find a cue", text: $query)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .accessibilityIdentifier("library.search")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .accessibilityLabel("Clear search")
                            .foregroundStyle(RoomInk.muted)
                    }
                }
                .font(.body)
                .padding(.horizontal, RoomSpace.s14)
                .frame(minHeight: 46)
                .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r12))
                ScrollView(.horizontal) {
                    HStack(spacing: RoomSpace.s7) {
                        filterButton("All", selected: !pinnedOnly && shelf == nil) { shelf = nil; pinnedOnly = false }
                        filterButton("Pinned", selected: pinnedOnly, symbol: "bookmark") { pinnedOnly = true; shelf = nil }
                        ForEach(RoomCueShelf.allCases) { item in
                            filterButton(item.name, selected: shelf == item) { shelf = item; pinnedOnly = false }
                        }
                    }
                    .padding(.vertical, RoomSpace.s1)
                }
                .scrollIndicators(.hidden)
                HStack(alignment: .firstTextBaseline) {
                    RoomCueEyebrow(text: shelf.map { "\($0.name.uppercased()) CUES" } ?? (pinnedOnly ? "PINNED CUES" : "CUE INDEX"))
                    Spacer()
                    Text("\(cards.count) \(cards.count == 1 ? "card" : "cards")")
                        .font(.caption.monospacedDigit()).foregroundStyle(RoomInk.muted)
                }
                if cards.isEmpty {
                    ContentUnavailableView(
                        pinnedOnly && query.isEmpty ? "No pinned cues yet" : "No matching cues",
                        systemImage: pinnedOnly ? "bookmark" : "magnifyingglass",
                        description: Text(pinnedOnly && query.isEmpty
                                          ? "Open a cue and tap its bookmark to keep it here."
                                          : "Try another search or choose a different section.")
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    ForEach(cards) { card in
                        Button { detail = card } label: {
                            HStack(alignment: .center, spacing: RoomSpace.s13) {
                                Image(systemName: card.shelf.symbol)
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(RoomInk.darkOrange)
                                    .frame(width: 41, height: 46)
                                    .background(RoomInk.surface, in: RoundedRectangle(cornerRadius: RoomRadius.r8))
                                VStack(alignment: .leading, spacing: RoomSpace.s4) {
                                    Text(card.title)
                                        .font(.headline)
                                        .foregroundStyle(RoomInk.ink)
                                    Text("\(card.shelf.name)  /  \(card.moment)")
                                        .font(.caption)
                                        .foregroundStyle(RoomInk.muted)
                                }
                                Spacer(minLength: RoomSpace.s3)
                                Image(systemName: library.isPinned(card) ? "bookmark.fill" : "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(library.isPinned(card) ? RoomInk.darkOrange : RoomInk.muted)
                            }
                            .padding(.bottom, RoomSpace.s14)
                            .overlay(alignment: .bottom) { Rectangle().fill(RoomInk.line).frame(height: 1) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.card.\(card.id)")
                    }
                }
            }
            .padding(.horizontal, RoomSpace.s20)
            .padding(.top, RoomSpace.s14)
            .padding(.bottom, RoomSpace.s30)
        }
        .background { RoomPaper() }
        .foregroundStyle(RoomInk.ink)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $detail) { card in
            RoomCueDetail(card: card, library: library)
        }
        .sheet(isPresented: $templatesOpen) { RoomTemplateShelf(templates: library.templates) }
        .sheet(isPresented: $editsSource) { RoomCueSourceEditor(library: library) }
    }

    private func filterButton(_ title: String, selected: Bool, symbol: String? = nil,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: RoomSpace.s5) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? RoomInk.onAccent : RoomInk.ink)
            .padding(.horizontal, RoomSpace.s13)
            .padding(.vertical, RoomSpace.s8)
            .background(selected ? RoomInk.orange : RoomInk.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct RoomCueEyebrow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(.caption2, design: .monospaced, weight: .bold))
            .tracking(1.3)
            .foregroundStyle(RoomInk.darkOrange)
    }
}

private struct RoomCueCover: View {
    let card: RoomCueCard

    var body: some View {
        VStack(alignment: .leading, spacing: RoomSpace.s15) {
            HStack(alignment: .top) {
                Label(card.shelf.name.uppercased(), systemImage: card.shelf.symbol)
                    .font(.system(.caption, design: .monospaced, weight: .bold))
                    .tracking(1.2).foregroundStyle(RoomInk.lime)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.headline)
                    .foregroundStyle(RoomInk.lime)
            }
            Text(card.title)
                .font(.system(.title, design: .default, weight: .bold))
                .tracking(-0.7)
            Text(card.lead)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .center, spacing: RoomSpace.s7) {
                Capsule().fill(RoomInk.lime).frame(width: 24, height: 3)
                Text("\(card.cues.count) cues  /  \(card.moment)")
                    .font(.caption.monospaced())
            }
            .foregroundStyle(RoomInk.lime)
        }
        .multilineTextAlignment(.leading)
        .padding(RoomSpace.s20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(RoomInk.onDark)
        .background(RoomInk.night, in: RoundedRectangle(cornerRadius: RoomRadius.r17))
    }
}

private struct RoomCueDetail: View {
    let card: RoomCueCard
    @ObservedObject var library: RoomCueLibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RoomSpace.s18) {
                    RoomCueEyebrow(text: "\(card.shelf.name.uppercased()) / \(card.moment.uppercased())")
                    Text(card.title)
                        .font(.largeTitle.bold()).tracking(-1.2)
                        .accessibilityAddTraits(.isHeader)
                    Text(card.lead).font(.body).foregroundStyle(RoomInk.muted)
                    Divider()
                    HStack {
                        Text("Run-through").font(.title3.bold())
                        Spacer()
                        Text("\(library.checkedCount(in: card)) of \(card.cues.count)")
                            .font(.caption.monospacedDigit()).foregroundStyle(RoomInk.darkOrange)
                    }
                    ForEach(Array(card.cues.enumerated()), id: \.element) { index, cue in
                        let checked = library.isChecked(cue, in: card)
                        Button { library.toggleCue(cue, in: card) } label: {
                            HStack(alignment: .top, spacing: RoomSpace.s13) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(checked ? RoomInk.teal : RoomInk.muted)
                                Text(cue)
                                    .font(.body).foregroundStyle(RoomInk.ink)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: RoomSpace.s0)
                            }
                            .padding(.vertical, RoomSpace.s6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cue \(index + 1). \(cue)")
                        .accessibilityValue(checked ? "Complete" : "Open")
                        .accessibilityIdentifier("library.card.cue.\(index)")
                        Divider()
                    }
                    if library.checkedCount(in: card) > 0 {
                        Button("Reset this run-through") { confirmReset = true }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(RoomInk.darkOrange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(RoomSpace.s22)
            }
            .foregroundStyle(RoomInk.ink)
            .background(RoomInk.paper)
            .navigationTitle("Cue card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { library.togglePin(card) } label: {
                        Image(systemName: library.isPinned(card) ? "bookmark.fill" : "bookmark")
                    }
                    .accessibilityLabel(library.isPinned(card) ? "Unpin cue" : "Pin cue")
                    .accessibilityIdentifier("library.card.pin")
                }
            }
            .confirmationDialog("Reset all checks on this card?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset checks", role: .destructive) { library.clearCues(in: card) }
                Button("Cancel", role: .cancel) {}
            }
        }
        .tint(RoomInk.darkOrange)
    }
}
