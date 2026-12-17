import SwiftUI

/// A native, searchable Home dashboard for the configured Home Assistant
/// entities. Entity commands remain owned by the connection model.
struct HomeAssistantDashboardView: View {
    @ObservedObject var model: NotchHomeAssistant
    @State private var section: DashboardSection = .all
    @State private var searchText = ""
    @State private var appliedQuery = ""

    private enum DashboardSection: String, CaseIterable, Identifiable {
        case all = "All"
        case favorites = "Favorites"
        case rooms = "Rooms"
        var id: Self { self }
    }

    private var searchedEntities: [HAEntity] {
        let query = appliedQuery
        guard !query.isEmpty else { return model.entities }
        return model.entities.filter { entity in
            let room = model.roomNames[entity.id] ?? ""
            return [entity.title, entity.id, entity.domain, entity.displayState, room]
                .contains { $0.localizedStandardContains(query) }
        }
    }

    private var visibleEntities: [HAEntity] {
        switch section {
        case .all, .rooms: searchedEntities
        case .favorites: searchedEntities.filter { model.favoriteIDs.contains($0.id) }
        }
    }

    private func roomGroups(for entities: [HAEntity]) -> [(name: String, entities: [HAEntity])] {
        let grouped = Dictionary(grouping: entities) { entity in
            let room = model.roomNames[entity.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return room.isEmpty ? "Other Devices" : room
        }
        return grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { ($0, grouped[$0, default: []]) }
    }

    var body: some View {
        let entities = visibleEntities
        VStack(alignment: .leading, spacing: 12) {
            header(count: entities.count)
            searchField
            Picker("Devices", selection: $section) {
                ForEach(DashboardSection.allCases) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)

            ScrollView {
                if entities.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 10)],
                              alignment: .leading, spacing: 10) {
                        if section == .rooms {
                            ForEach(roomGroups(for: entities), id: \.name) { group in
                                Section {
                                    deviceCards(group.entities)
                                } header: {
                                    roomHeader(group.name, count: group.entities.count)
                                }
                            }
                        } else {
                            deviceCards(entities)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Home Assistant dashboard")
        .task(id: searchText) {
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                if !query.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
                try Task.checkCancellation()
                appliedQuery = query
            } catch is CancellationError {
                // A newer keystroke superseded this filter.
            } catch { }
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(count) device\(count == 1 ? "" : "s")")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if model.busy {
                ProgressView().controlSize(.small).accessibilityLabel("Home Assistant is working")
            }
            Button {
                Task { await model.refresh() }
            } label: {
                Label("Refresh Devices", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.busy || !model.configured)
            .help("Refresh devices")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search devices or rooms", text: $searchText)
                .textFieldStyle(.plain)
                .accessibilityLabel("Search Home Assistant devices and rooms")
            if !searchText.isEmpty {
                Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear device search")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .standardMaterialPanel(tint: .clear, cornerRadius: 12)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: searchText.isEmpty ? "switch.2" : "magnifyingglass")
                .font(.title2).foregroundStyle(.secondary)
            Text(searchText.isEmpty ? (section == .favorites ? "No Favorites Yet" : "No Devices") : "No Matches")
                .font(.subheadline.weight(.semibold))
            Text(searchText.isEmpty
                 ? (section == .favorites ? "Select a device’s star to keep it here." : "Refresh to discover devices from your Home Assistant server.")
                 : "Try a different device, room, or entity name.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !searchText.isEmpty {
                Button("Clear Search") { searchText = "" }
            } else if section == .favorites {
                Button("Show All Devices") { section = .all }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .standardMaterialPanel(tint: .clear, cornerRadius: 16)
    }

    private func roomHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            Text("\(count)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private func deviceCards(_ entities: [HAEntity]) -> some View {
        ForEach(entities) { entity in
            HomeAssistantDeviceCard(
                model: model,
                entity: entity,
                room: model.roomNames[entity.id],
                isFavorite: model.favoriteIDs.contains(entity.id),
                busy: model.busy
            )
        }
    }
}

private struct HomeAssistantDeviceCard: View {
    let model: NotchHomeAssistant
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let entity: HAEntity
    let room: String?
    let isFavorite: Bool
    let busy: Bool
    @State private var confirmUnlock = false
    @State private var confirmOpenCover = false

    private var isAvailable: Bool { entity.isAvailable }
    private var isOn: Bool { ["on", "open", "opening", "playing"].contains(entity.state.lowercased()) }
    private var roomLabel: String {
        guard let room else { return entity.domain.capitalized }
        let trimmed = room.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? entity.domain.capitalized : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: entity.icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 30, height: 30)
                    .background(iconColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entity.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(roomLabel)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                Button { model.toggleFavorite(entity.id) } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
                .accessibilityLabel(isFavorite ? "Remove \(entity.title) from Favorites" : "Add \(entity.title) to Favorites")
                .accessibilityAddTraits(isFavorite ? .isSelected : [])
            }

            HStack(spacing: 6) {
                Circle().fill(isAvailable ? (isOn ? Color.green : Color.secondary.opacity(0.65)) : Color.red)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(isAvailable ? entity.displayState : "Unavailable")
                    .font(.caption).foregroundStyle(isAvailable ? Color.secondary : Color.red).lineLimit(1)
                    .accessibilityLabel("Status: \(isAvailable ? entity.displayState : "Unavailable")")
                Spacer(minLength: 0)
            }

            action
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            let cardFill: AnyShapeStyle = reduceTransparency
                ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                : AnyShapeStyle(Material.regular)
            shape.fill(cardFill)
                .overlay { shape.strokeBorder(.primary.opacity(0.08)) }
        }
        .opacity(isAvailable ? 1 : 0.72)
        .confirmationDialog("Unlock \(entity.title)?", isPresented: $confirmUnlock, titleVisibility: .visible) {
            Button("Unlock", role: .destructive) { Task { await model.setLock(entity, locked: false) } }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Unlocking this device may affect your home’s security.")
        }
        .confirmationDialog("Open \(entity.title)?", isPresented: $confirmOpenCover, titleVisibility: .visible) {
            Button("Open Cover") { Task { await model.setCover(entity, open: true) } }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Make sure the area is clear before opening this cover.")
        }
    }

    @ViewBuilder
    private var action: some View {
        if !isAvailable {
            Label("Unavailable", systemImage: "exclamationmark.circle")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
        } else if entity.canToggle {
            Button {
                Task { await model.activate(entity) }
            } label: {
                Label(isOn ? "Turn Off" : "Turn On", systemImage: isOn ? "power.circle.fill" : "power")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(busy)
            .accessibilityHint("Changes the state of \(entity.title)")
        } else if entity.domain == "scene" {
            Button { Task { await model.activate(entity) } } label: {
                Label("Activate Scene", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(busy)
        } else if entity.domain == "climate", let temperature = entity.attributes.temperature {
            HStack(spacing: 8) {
                Button { Task { await model.changeTemperature(entity, increment: false) } } label: {
                    Image(systemName: "minus").frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Decrease target temperature")
                .disabled(busy)
                Text(temperature, format: .number.precision(.fractionLength(0...1)))
                    .font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
                    .frame(maxWidth: .infinity).accessibilityLabel("Target temperature")
                Button { Task { await model.changeTemperature(entity, increment: true) } } label: {
                    Image(systemName: "plus").frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Increase target temperature")
                .disabled(busy)
            }
        } else if entity.domain == "lock" {
            if entity.state.lowercased() == "locked" {
                Button { confirmUnlock = true } label: {
                    Label("Unlock", systemImage: "lock.open").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).disabled(busy)
            } else {
                Button { Task { await model.setLock(entity, locked: true) } } label: {
                    Label("Lock", systemImage: "lock.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).disabled(busy)
            }
        } else if entity.domain == "cover" {
            if ["open", "opening"].contains(entity.state.lowercased()) {
                Button { Task { await model.setCover(entity, open: false) } } label: {
                    Label("Close", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).disabled(busy)
            } else {
                Button { confirmOpenCover = true } label: {
                    Label("Open", systemImage: "arrow.up.to.line").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).disabled(busy)
            }
        } else if entity.domain == "media_player" {
            let playing = entity.state.lowercased() == "playing"
            Button { Task { await model.setMediaPlayback(entity, playing: !playing) } } label: {
                Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(busy)
        } else {
            Label("Status only", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var iconColor: Color {
        guard isAvailable else { return .secondary }
        if isOn { return .green }
        switch entity.domain {
        case "light": return .yellow
        case "climate": return .orange
        case "lock": return entity.state.lowercased() == "locked" ? .green : .orange
        default: return .accentColor
        }
    }
}
