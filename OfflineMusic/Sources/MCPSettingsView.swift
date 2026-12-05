import SwiftUI
import UIKit

struct MCPSettingsView: View {
    @EnvironmentObject private var player: MusicPlayer
    @EnvironmentObject private var library: LibraryStore
    @State private var isImportingLibrary = false
    @State private var exportFolderURL: URL?
    @State private var isShowingExporter = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        ListeningHistoryView(history: player.listeningHistory)
                    } label: {
                        Label("Listening history", systemImage: "clock")
                    }
                }

                Section("Playlists") {
                    NavigationLink {
                        PlaylistExportView()
                    } label: {
                        Label("Export playlists", systemImage: "square.and.arrow.up")
                    }
                    .disabled(!library.isLibraryReady)
                }

                Section("Library safety") {
                    Label(library.dataSafetyStatus, systemImage: "checkmark.shield.fill")
                        .foregroundStyle(Color.accentColor)

                    Button {
                        Task {
                            if let folder = await library.makeExportFolder() {
                                exportFolderURL = folder
                                isShowingExporter = true
                            }
                        }
                    } label: {
                        Label("Export complete library", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        isImportingLibrary = true
                    } label: {
                        Label("Import exported folder", systemImage: "square.and.arrow.down")
                    }

                    if let status = library.transferStatus {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Text("An export contains every audio file, cover, lyric, track field, playlist and queue in a readable folder with a versioned manifest.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("ChatGPT, Claude / MCP") {
                    LabeledContent("Status") {
                        Text(library.syncStatus)
                            .foregroundStyle(library.syncStatus == "Connected" ? Color.accentColor : .secondary)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("MCP URL")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(OfflineMusicConfiguration.mcpURL.absoluteString)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    Button {
                        UIPasteboard.general.string = OfflineMusicConfiguration.mcpURL.absoluteString
                    } label: {
                        Label("Copy MCP URL", systemImage: "doc.on.doc")
                    }

                    Link(destination: URL(string: "https://chatgpt.com/")!) {
                        Label("Open ChatGPT", systemImage: "arrow.up.right.square")
                    }
                }

                Section("One-time code") {
                    Button {
                        Task { await library.generateMCPLinkCode() }
                    } label: {
                        Label("Generate code", systemImage: "key.fill")
                    }
                    .disabled(library.syncStatus != "Connected")

                    if let code = library.mcpLinkCode {
                        Text(code.code)
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .tracking(5)
                            .frame(maxWidth: .infinity)
                            .textSelection(.enabled)

                        Text("Enter this code on the authorization page that ChatGPT or Claude opens. It works once and expires in 10 minutes.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Add the URL to ChatGPT or Claude first, then generate a code here when it asks you to connect.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Access") {
                    Label("Create and edit albums", systemImage: "checkmark.circle.fill")
                    Label("Add, edit and delete tracks", systemImage: "checkmark.circle.fill")
                    Label("Remove tracks from albums", systemImage: "checkmark.circle.fill")
                    Label("Tag tracks", systemImage: "checkmark.circle.fill")
                    Label("Set covers and lyrics", systemImage: "checkmark.circle.fill")
                    Label("Album deletion is blocked", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                }

                Section("Connected apps") {
                    if library.mcpConnections.filter({ $0.revokedAt == nil }).isEmpty {
                        Text("No connected apps")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.mcpConnections.filter { $0.revokedAt == nil }) { connection in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(connection.appName)
                                    Text(connection.lastUsedAt?.formatted() ?? connection.createdAt.formatted())
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Revoke", role: .destructive) {
                                    Task { await library.revokeMCPConnection(connection.id) }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(MusicTheme.canvas)
            .listStyle(.plain)
            .musicPage("Settings", backLabel: "Done") { EmptyView() }
            .task {
                await library.syncNow()
                await library.refreshMCPConnections()
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $isImportingLibrary) {
            LibraryFolderImportPicker { folder in
                library.importLibraryFolder(from: folder)
            }
        }
        .sheet(isPresented: $isShowingExporter, onDismiss: {
            exportFolderURL = nil
        }) {
            if let exportFolderURL {
                LibraryFolderExportPicker(folderURL: exportFolderURL)
            }
        }
    }
}

private extension MCPConnection {
    var appName: String {
        let id = clientID.lowercased()
        if id.contains("chatgpt") || id.contains("openai") { return "ChatGPT" }
        if id.contains("claude") || id.hasPrefix("mcp-client-") { return "Claude" }
        return "MCP app"
    }
}

private struct PlaylistExportView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var selection: Set<UUID> = []
    @State private var isPreparing = false
    @State private var exportFolder: URL?
    @State private var isShowingFiles = false
    @State private var errorMessage = ""
    @State private var isShowingError = false

    private var availableSelection: Set<UUID> {
        selection.intersection(library.playlists.map(\.id))
    }

    var body: some View {
        List {
            if library.playlists.isEmpty {
                Text("No playlists to export")
                    .foregroundStyle(.secondary)
            }
            ForEach(library.playlists) { playlist in
                Button {
                    if selection.contains(playlist.id) {
                        selection.remove(playlist.id)
                    } else {
                        selection.insert(playlist.id)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(playlist.name)
                            Text("\(playlist.trackIDs.count) tracks")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: selection.contains(playlist.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection.contains(playlist.id) ? Color.accentColor : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection.contains(playlist.id) ? .isSelected : [])
            }
        }
        .disabled(isPreparing || isShowingFiles)
        .scrollContentBackground(.hidden)
        .background(MusicTheme.canvas)
        .listStyle(.plain)
        .interactiveDismissDisabled(isPreparing)
        .musicPage("Export playlists", backDisabled: isPreparing) {
            if isPreparing {
                ProgressView().accessibilityLabel("Preparing export")
            } else {
                Button("Export", action: prepareExport)
                    .disabled(availableSelection.isEmpty || isShowingFiles)
            }
        }
        .sheet(isPresented: $isShowingFiles, onDismiss: {
            if let exportFolder {
                try? FileManager.default.removeItem(at: exportFolder)
            }
            exportFolder = nil
        }) {
            if let exportFolder {
                LibraryFolderExportPicker(folderURL: exportFolder) {
                    isShowingFiles = false
                }
            }
        }
        .fullScreenCover(isPresented: $isShowingError) {
            Text(errorMessage)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .musicPage("Export failed", backLabel: "OK") { EmptyView() }
        }
    }

    private func prepareExport() {
        let selected = availableSelection
        isPreparing = true
        Task {
            defer { isPreparing = false }
            do {
                exportFolder = try await library.makePlaylistExportFolder(for: selected)
                isShowingFiles = true
            } catch {
                errorMessage = error.localizedDescription
                isShowingError = true
            }
        }
    }
}

private struct ListeningHistoryView: View {
    @ObservedObject var history: ListeningHistory
    @Environment(\.calendar) private var calendar
    @State private var year: Int?
    @State private var showsPeriods = false

    var body: some View {
        let years = Set(history.tracks.values.flatMap { track in
            track.dates.map { calendar.component(.year, from: $0) }
        }).sorted(by: >)
        let tracks = history.tracks.values.compactMap { $0.during(year: year, calendar: calendar) }
            .sorted {
                if $0.minimumCount != $1.minimumCount { return $0.minimumCount > $1.minimumCount }
                if $0.title == $1.title { return $0.id.uuidString < $1.id.uuidString }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }

        List {
            if let error = history.storageError {
                Text("History storage error: \(error)").foregroundStyle(.secondary)
            }
            Section {
                DisclosureGroup(isExpanded: $showsPeriods) {
                    Button("All time") { year = nil; showsPeriods = false }
                    ForEach(years, id: \.self) { option in
                        Button(String(option)) { year = option; showsPeriods = false }
                    }
                } label: {
                    LabeledContent("Period", value: year.map { String($0) } ?? "All time")
                }
            } footer: {
                Text("Each time a track starts counts as one play. Resuming after a pause continues the same play.")
            }
            if tracks.isEmpty {
                ContentUnavailableView("No plays yet", systemImage: "music.note")
            } else {
                Section("Most played") {
                    ForEach(tracks) { track in
                        NavigationLink {
                            List {
                                if track.heardBeforeUpdate {
                                    Text("Played at least once before the update. The date and exact count are unknown.")
                                }
                                ForEach(Array(track.dates.sorted(by: >).enumerated()), id: \.offset) { item in
                                    Text(item.element.formatted(date: .long, time: .standard))
                                        .accessibilityIdentifier("Listening date")
                                }
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                            .musicPage(track.title) { EmptyView() }
                        } label: {
                            LabeledContent(track.title, value: track.heardBeforeUpdate ? "≥ \(track.minimumCount)" : String(track.minimumCount))
                        }
                        .accessibilityIdentifier("Listening history: \(track.title)")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .musicPage("Listening history") { EmptyView() }
    }
}
