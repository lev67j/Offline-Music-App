import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    @State private var showsPlaylists = false
    @State private var isImporting = false
    @State private var isShowingQueue = false
    @State private var isCreatingPlaylist = false
    @State private var playlistPendingRename: Playlist?
    @State private var playlistPendingDeletion: Playlist?
    @State private var coverPickerItem: PhotosPickerItem?
    @State private var artworkTrackID: UUID?
    @State private var isShowingMCPSettings = false
    @State private var didRecordFirstFrame = false
    @State private var trackSearchText = ""
    /// Tag keys picked in the tag bar; only tracks with one of them are shown.
    @State private var selectedTagKeys: Set<String> = []
    @FocusState private var isTrackSearchFocused: Bool

    var body: some View {
        Group {
            if library.isLibraryReady {
                libraryContent
            } else {
                launchContent
            }
        }
        .tint(Color.accentColor)
        .task {
            guard await library.start() else { return }
            player.restorePlaybackState()
            await library.syncNow()
        }
        .onAppear {
            guard !didRecordFirstFrame else { return }
            didRecordFirstFrame = true
            let elapsed = ProcessInfo.processInfo.systemUptime - LaunchPerformance.processStartedAt
            LaunchPerformance.logger
                .notice("First UI frame ready in \(elapsed, format: .fixed(precision: 3)) seconds")
        }
        .sheet(isPresented: $isImporting) {
            AudioDocumentPicker { urls in
                library.importAudioFiles(from: urls)
            }
        }
        .fullScreenCover(isPresented: $isShowingQueue) {
            QueueView()
                .environmentObject(library)
                .environmentObject(player)
        }
        .fullScreenCover(isPresented: $isCreatingPlaylist) {
            NewPlaylistView()
                .environmentObject(library)
        }
        .fullScreenCover(isPresented: $isShowingMCPSettings) {
            MCPSettingsView()
                .environmentObject(library)
        }
        .fullScreenCover(item: $playlistPendingRename) { playlist in
            RenamePlaylistView(playlist: playlist)
                .environmentObject(library)
        }
        .fullScreenCover(item: $playlistPendingDeletion) { playlist in
            VStack(alignment: .leading, spacing: 16) {
                Text("“\(playlist.name)” will be deleted. Its tracks will remain available in other playlists.")
                Button("Delete Playlist", role: .destructive) {
                    library.deletePlaylist(playlist.id)
                    playlistPendingDeletion = nil
                    showsPlaylists = false
                }
                .buttonStyle(MusicActionRow())
                Spacer()
            }
            .padding(20)
            .musicPage("Delete Playlist?", backLabel: "Cancel") { EmptyView() }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { artworkTrackID != nil },
                set: { if !$0 { artworkTrackID = nil } }
            )
        ) {
            if let artworkTrackID {
                NowPlayingArtworkView(trackID: artworkTrackID)
                .environmentObject(library)
                .environmentObject(player)
            }
        }
        .onChange(of: coverPickerItem) { _, newItem in
            guard let newItem else { return }

            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        library.setSelectedPlaylistCover(data: data)
                    }
                }

                await MainActor.run {
                    coverPickerItem = nil
                }
            }
        }
    }

    private var libraryContent: some View {
        ZStack(alignment: .bottom) {
            MusicTheme.canvas.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    topBar
                    if showsPlaylists { playlistChoices }
                    playlistHeader
                    trackSection
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 128)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: library.selectedPlaylistID) { _, _ in
                trackSearchText = ""
                selectedTagKeys = []
                isTrackSearchFocused = false
            }

            if !isTrackSearchFocused {
                // Hidden while typing so it never covers the search field.
                PlayerIsland(
                    isShowingQueue: $isShowingQueue,
                    artworkTrackID: $artworkTrackID
                )
                    .environmentObject(library)
                    .environmentObject(player)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: isTrackSearchFocused)
    }

    private var launchContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "music.note")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                Text("Offline Music")
                    .font(.system(size: 28, weight: .bold))
                ProgressView()
                    .tint(Color.accentColor)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Offline Music is loading your protected library")
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showsPlaylists.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "books.vertical.fill")
                        .font(.title2)
                    Text("Your Library")
                        .font(.title.bold())
                    Image(systemName: showsPlaylists ? "chevron.up" : "chevron.down")
                        .font(.caption.bold())
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Switch playlist")
            .accessibilityValue(library.selectedPlaylist?.name ?? "Playlist")

            Spacer(minLength: 10)

            Button {
                isShowingMCPSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")

            Button {
                isImporting = true
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import tracks")
        }
    }

    private var playlistChoices: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(library.playlists) { playlist in
                Button {
                    withAnimation(.smooth(duration: 0.22)) {
                        library.selectPlaylist(playlist.id)
                        showsPlaylists = false
                    }
                } label: {
                    Label(
                        playlist.name,
                        systemImage: playlist.id == library.selectedPlaylist?.id
                            ? "checkmark"
                            : "music.note.list"
                    )
                }
            }

            Divider()

            Button {
                isCreatingPlaylist = true
            } label: {
                Label("New Playlist", systemImage: "plus")
            }

            if let selectedPlaylist = library.selectedPlaylist {
                Button {
                    playlistPendingRename = selectedPlaylist
                } label: {
                    Label("Rename Playlist", systemImage: "pencil")
                }

                if library.playlists.count > 1 {
                    Button(role: .destructive) {
                        playlistPendingDeletion = selectedPlaylist
                    } label: {
                        Label("Delete Playlist", systemImage: "trash")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .background(MusicTheme.surface)
        .buttonStyle(MusicActionRow())
    }

    private var playlistHeader: some View {
        VStack(spacing: 20) {
            HStack(alignment: .bottom, spacing: 18) {
                ArtworkView(
                    url: library.playlistCoverURL(
                        for: library.selectedPlaylist
                    ),
                    size: 132,
                    cornerRadius: 2
                )
                VStack(alignment: .leading, spacing: 7) {
                    Text("PLAYLIST")
                        .font(.caption2.bold())
                        .tracking(1.4)
                    Text(library.selectedPlaylist?.name ?? "Offline Music")
                        .font(.largeTitle.bold())
                        .lineLimit(3)
                    Text(playlistSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                PhotosPicker(
                    selection: $coverPickerItem,
                    matching: .images
                ) {
                    Image(systemName: "pencil")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set playlist cover")
                Spacer()
                Button {
                    player.toggleShuffle()
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .labelStyle(.iconOnly)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(player.isShuffleEnabled ? Color.accentColor : .secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(library.selectedTracks.isEmpty)
                .accessibilityValue(player.isShuffleEnabled ? "On" : "Off")

                Button {
                    player.playSelectedPlaylist(visibleTrackIDs: visibleTrackIDs, onlyVisible: !selectedTagKeys.isEmpty)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .labelStyle(.iconOnly)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 56, height: 56)
                        .background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(library.selectedTracks.isEmpty)
                .accessibilityIdentifier("Play playlist")
            }
        }
    }

    private var playlistSummary: String {
        let tracks = library.selectedTracks
        let duration = tracks.reduce(0) { $0 + $1.duration }
        let count = "\(tracks.count) \(tracks.count == 1 ? "track" : "tracks")"
        guard duration > 0 else { return count }
        return "\(count)  •  \(duration.formattedPlaylistDuration)"
    }

    /// Track IDs exactly as listed while searching or filtering by tags;
    /// `nil` when the whole playlist is shown.
    private var visibleTrackIDs: [UUID]? {
        isFilteringTracks ? filteredTracks.map(\.id) : nil
    }

    private var isFilteringTracks: Bool {
        isSearchingTracks || !selectedTagKeys.isEmpty
    }

    private var isSearchingTracks: Bool {
        !trackSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Tracks of the selected playlist with all selected tags that
    /// match the search query. Every word of the query must appear in the
    /// title, artist, album or tags; matching ignores case and diacritics
    /// (so "e" also finds "é"/"ё").
    private var filteredTracks: [Track] {
        var tracks = library.selectedTracks
        if !selectedTagKeys.isEmpty {
            tracks = tracks.filter { track in
                selectedTagKeys.isSubset(of: track.tagList.map { TrackTag.key($0) })
            }
        }
        let tokens = trackSearchText
            .searchNormalized
            .split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return tracks }

        return tracks.filter { track in
            let haystack = ([track.title, track.artist, track.album] + track.tagList)
                .joined(separator: " ")
                .searchNormalized
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    private var trackSection: some View {
        let tracks = filteredTracks
        let isSearching = isFilteringTracks
        let playlistTags = library.tags(inPlaylist: library.selectedPlaylist?.id)

        return VStack(spacing: 0) {
            if !playlistTags.isEmpty {
                TagFilterBar(tags: playlistTags, selection: $selectedTagKeys)
                    .padding(.bottom, 14)
            }

            if !library.selectedTracks.isEmpty {
                TrackSearchField(
                    text: $trackSearchText,
                    isFocused: $isTrackSearchFocused,
                    resultCount: isSearchingTracks ? tracks.count : nil
                )
                .padding(.bottom, 16)
            }

            HStack {
                Text("Tracks").font(.title3.bold()).foregroundStyle(.white)

                Spacer()

                Button {
                    withAnimation(.smooth(duration: 0.24)) {
                        library.shuffleSelectedPlaylistOrder()
                    }
                } label: {
                    Image(systemName: "shuffle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(library.selectedTracks.count < 2 || isSearching)
                .accessibilityLabel("Shuffle track order")
                .accessibilityHint("Randomizes and saves the order of tracks in this playlist")

                Button {
                    withAnimation(.smooth(duration: 0.24)) {
                        library.sortSelectedPlaylistNewestFirst()
                    }
                } label: {
                    Image(systemName: "calendar.badge.clock")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(library.selectedTracks.count < 2 || isSearching)
                .accessibilityLabel("Sort newest first")
                .accessibilityHint("Places recently added tracks first and saves the order")


            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.bottom, 8)

            if library.selectedTracks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(
                            .system(
                                size: 40,
                                weight: .semibold
                            )
                        )
                        .foregroundStyle(.secondary)

                    Text("No Tracks")
                        .font(.title3.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
                .padding(.bottom, 28)
            } else if tracks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text("No Results")
                        .font(.title3.weight(.semibold))

                    Text(isSearchingTracks
                         ? "Nothing in this playlist matches \u{201c}\(trackSearchText.trimmingCharacters(in: .whitespacesAndNewlines))\u{201d}."
                         : "No tracks in this playlist have these tags.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
                .padding(.bottom, 28)
                .transition(.opacity)
            } else {
                LazyVStack(spacing: 2) {
                    let visible = isSearching ? tracks.map(\.id) : nil
                    let onlyVisible = !selectedTagKeys.isEmpty
                    ForEach(tracks) { track in
                        TrackRow(track: track, visibleTrackIDs: visible, onlyVisible: onlyVisible)
                            .environmentObject(library)
                            .environmentObject(player)
                    }
                }
            }
        }
    }
}

/// Horizontal row of tag chips. Several can be picked; the list then shows
/// tracks that carry all of them.
private struct TagFilterBar: View {
    let tags: [String]
    @Binding var selection: Set<String>

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if !selection.isEmpty {
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { selection.removeAll() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.1), in: Circle())
                            .overlay { Circle().stroke(.white.opacity(0.14), lineWidth: 1) }
                    }
                    .accessibilityLabel("Clear tags")
                    .transition(.scale.combined(with: .opacity))
                }

                ForEach(tags, id: \.self) { tag in
                    let key = TrackTag.key(tag)
                    let isOn = selection.contains(key)
                    Button {
                        withAnimation(.smooth(duration: 0.2)) {
                            if isOn { selection.remove(key) } else { selection.insert(key) }
                        }
                    } label: {
                        Text("#\(tag)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isOn ? .black : .white.opacity(0.86))
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(isOn ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
                            .overlay {
                                Capsule().stroke(isOn ? Color.clear : .white.opacity(0.14), lineWidth: 1)
                            }
                    }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityValue(isOn ? "Selected" : "")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 22)
            .buttonStyle(.plain)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -22)
    }
}

private struct TrackSearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    /// Number of matches while a query is active; `nil` hides the counter.
    let resultCount: Int?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(isFocused.wrappedValue ? Color.accentColor : .secondary)
                .accessibilityHidden(true)

            TextField(
                "",
                text: $text,
                prompt: Text("Search in playlist")
                    .foregroundStyle(.white.opacity(0.45))
            )
            .focused(isFocused)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .onSubmit { isFocused.wrappedValue = false }
            .foregroundStyle(.primary)
            .accessibilityLabel("Search tracks in playlist")

            if let resultCount {
                Text("\(resultCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(.white.opacity(0.1), in: Capsule())
                    .accessibilityLabel("\(resultCount) \(resultCount == 1 ? "result" : "results")")
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }

            if !text.isEmpty {
                Button {
                    withAnimation(.smooth(duration: 0.2)) {
                        text = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .font(.body)
        .padding(.leading, 16)
        .padding(.trailing, text.isEmpty ? 16 : 8)
        .frame(height: 46)
        .background(MusicTheme.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    isFocused.wrappedValue
                        ? Color.accentColor.opacity(0.7)
                        : .white.opacity(0.14),
                    lineWidth: 1
                )
        }
        .contentShape(Capsule())
        .onTapGesture { isFocused.wrappedValue = true }
        .animation(.smooth(duration: 0.2), value: text.isEmpty)
        .animation(.smooth(duration: 0.2), value: resultCount == nil)
        .animation(.smooth(duration: 0.2), value: isFocused.wrappedValue)
    }
}

private extension String {
    /// Lowercased, diacritic-free form used for playlist search matching.
    var searchNormalized: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct TrackRow: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    @State private var showsActions = false
    @State private var choosesPlaylist = false

    let track: Track
    /// The search results this row belongs to, so playback follows them.
    var visibleTrackIDs: [UUID]?
    /// Tags are selected: playback stays inside the visible tracks.
    var onlyVisible = false

    var body: some View {
        HStack(spacing: 0) {
            Button {
                player.playTrackFromSelectedPlaylist(track.id, visibleTrackIDs: visibleTrackIDs, onlyVisible: onlyVisible)
            } label: {
                HStack(spacing: 14) {
                    ArtworkView(
                        url: library.coverFileURL(named: track.coverFileName),
                        size: 48,
                        cornerRadius: 4
                    )
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(.black.opacity(0.45))
                            NowPlayingBars(isAnimating: player.isPlaying)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.body.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                            .lineLimit(1)

                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.duration.formattedDuration)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)

            trackMenu
        }
        .padding(.vertical, 6)
    }

    private var isCurrent: Bool {
        player.currentTrackID == track.id
    }

    private var subtitle: String {
        let album = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !album.isEmpty, album != "Unknown Album" else { return track.artist }
        return "\(track.artist) · \(album)"
    }

    private var trackMenu: some View {
        Button {
            choosesPlaylist = false
            showsActions = true
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Track actions")
        .fullScreenCover(isPresented: $showsActions) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if choosesPlaylist {
                        ForEach(library.playlists) { playlist in
                            Button(playlist.name) {
                                library.add(track.id, to: playlist.id)
                                showsActions = false
                            }
                        }
                    } else {
                        Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
                            library.addToQueue(track.id)
                            showsActions = false
                        }
                        Button("Add to Playlist", systemImage: "music.note.list") { choosesPlaylist = true }
                        if let playlistID = library.selectedPlaylist?.id {
                            Button("Remove from Playlist", systemImage: "minus.circle", role: .destructive) {
                                showsActions = false
                                library.remove(track.id, from: playlistID)
                            }
                        }
                    }
                }
                .buttonStyle(MusicActionRow())
                .padding(.horizontal, 20)
            }
            .musicPage(choosesPlaylist ? "Add to Playlist" : track.title) { EmptyView() }
        }
    }
}

private struct PlayerIsland: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    @Binding var isShowingQueue: Bool
    @Binding var artworkTrackID: UUID?

    var body: some View {
        HStack(spacing: 6) {
            if let track = player.currentTrack {
                Button {
                    artworkTrackID = track.id
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(
                            url: library.coverFileURL(named: track.coverFileName),
                            size: 50,
                            cornerRadius: 3
                        )
                        .overlay(alignment: .bottomTrailing) {
                            if track.hasLyrics {
                                Image(systemName: "text.quote")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(4)
                                    .background(.black.opacity(0.62), in: Circle())
                                    .offset(x: 4, y: 4)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(track.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Now playing: \(track.title), \(track.artist)")
                .accessibilityHint("Opens the player")
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 50, height: 50)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Text("Not Playing")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 0)
                }
            }

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            Button {
                player.nextTrack()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 44)
            }
            .disabled(player.currentTrackID == nil)
            .accessibilityLabel("Next track")

            Button {
                isShowingQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 44)
            }
            .accessibilityLabel("Up next")
        }
        .foregroundStyle(.primary)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 64)
        .background(MusicTheme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .bottom) {
            if player.currentTrackID != nil {
                PlaybackProgressLine()
                    .padding(.horizontal, 22)
                    .padding(.bottom, 1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Thin accent line along the bottom of the mini player.
private struct PlaybackProgressLine: View {
    @EnvironmentObject private var player: MusicPlayer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = player.playbackDuration
            let fraction = duration > 0 ? min(max(player.playbackPosition / duration, 0), 1) : 0

            GeometryReader { proxy in
                Capsule()
                    .fill(.white.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: proxy.size.width * fraction)
                    }
            }
            .frame(height: 2.5)
        }
        .accessibilityHidden(true)
    }
}

/// Three bouncing bars shown on the artwork of the track that is playing.
private struct NowPlayingBars: View {
    let isAnimating: Bool

    var body: some View {
        TimelineView(.animation(paused: !isAnimating)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<3) { index in
                    let phase = time * (5.2 + Double(index) * 1.3) + Double(index) * 1.9
                    let height = isAnimating ? 5 + (sin(phase) + 1) * 5.5 : 6
                    Capsule()
                        .frame(width: 3.5, height: height)
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
        .foregroundStyle(Color.accentColor)
        .accessibilityHidden(true)
    }
}

private struct PlayingLyrics: View {
    @EnvironmentObject private var player: MusicPlayer
    let track: Track
    let timeline: LyricTimeline
    @State private var matched: LyricTimeline?

    var body: some View {
        let timing = matched ?? timeline
        let plain = timeline.lines.filter { !$0.isEmpty && !($0.hasPrefix("[") && $0.hasSuffix("]")) }
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let position = player.playbackPosition
            let duration = player.playbackDuration
            let line = timing.cues.isEmpty
                ? estimatedLine(plain, position: position, duration: duration)
                : timing.line(at: position)
            if let line, player.currentTrackID == track.id {
                Text(verbatim: line)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 62)
                    .accessibilityIdentifier("coverLyrics")
            }
        }
        .overlay(alignment: .bottom) {
            if timing.cues.isEmpty && plain.count > 1 {
                Text("Approximate timing")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.bottom, 24)
            }
        }
        .task {
            guard timeline.cues.isEmpty, let synced = await LyricLookup.match(track, lines: plain),
                  !Task.isCancelled else { return }
            matched = synced
        }
    }

    private func estimatedLine(_ lines: [String], position: Double, duration: Double) -> String? {
        guard !lines.isEmpty, duration.isFinite, duration > 0, position.isFinite else { return nil }
        let fraction = min(max(position / duration, 0), 1)
        return lines[min(Int(fraction * Double(lines.count)), lines.count - 1)]
    }
}

private enum LyricLookup {
    private struct Result: Decodable {
        let duration: Double?
        let syncedLyrics: String?
    }

    static func match(_ track: Track, lines: [String]) async -> LyricTimeline? {
        guard !lines.isEmpty, track.duration > 0, !track.artist.isEmpty,
              track.artist != "Unknown Artist", !track.title.isEmpty else { return nil }
        let cache = URL.cachesDirectory.appendingPathComponent("lyrics-\(track.id).lrc")
        let words = normalized(lines.joined())
        guard !words.isEmpty else { return nil }
        func verified(_ source: String) -> LyricTimeline? {
            let candidate = LyricTimeline(source)
            guard !candidate.cues.isEmpty, normalized(candidate.lines.joined()) == words else { return nil }
            return candidate
        }
        if let source = try? String(contentsOf: cache, encoding: .utf8), let cached = verified(source) {
            return cached
        }
        guard !UserDefaults.standard.bool(forKey: "OfflineMusicCloudSyncDisabled"),
              var url = URLComponents(string: "https://lrclib.net/api/search") else { return nil }
        url.queryItems = [URLQueryItem(name: "track_name", value: track.title),
                          URLQueryItem(name: "artist_name", value: track.artist)]
        guard let endpoint = url.url else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 8)
        request.setValue("OfflineMusic/1.1 (https://github.com/lev67j/Offline-Music-App)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let results = try JSONDecoder().decode([Result].self, from: data)
            for result in results {
                guard let duration = result.duration, abs(duration - track.duration) <= 2,
                      let source = result.syncedLyrics, let synced = verified(source) else { continue }
                try Task.checkCancellation()
                try? source.write(to: cache, atomically: true, encoding: .utf8)
                return synced
            }
        } catch { return nil }
        return nil
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

private struct NowPlayingArtworkView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    let trackID: UUID
    @State private var coverPickerItem: PhotosPickerItem?
    @State private var backgroundColors = ArtworkPalette.fallback
    @State private var editingTrackID: UUID?
    private var displayedTrackID: UUID { editingTrackID ?? player.currentTrackID ?? trackID }
    @State private var lyricsDraft = ""

    var body: some View {
        ZStack {
            artworkBackground

            if let track = library.track(id: displayedTrackID) {
                let coverURL = library.coverFileURL(named: track.coverFileName)
                let timeline = LyricTimeline(track.lyrics ?? "")

                ScrollView {
                    VStack(spacing: 0) {
                        HStack {
                            Button { dismiss() } label: {
                                Image(systemName: "chevron.down")
                                    .font(.title3.bold())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Back")

                            Text("Now playing")
                                .font(.headline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.trailing, 44)
                        }

                        ArtworkView(
                            url: coverURL,
                            size: min(UIScreen.main.bounds.width - 48, 390),
                            cornerRadius: 6
                        )
                        .blur(radius: track.hasLyrics ? 4 : 0)
                        .overlay {
                            if track.hasLyrics {
                                LinearGradient(
                                    colors: [.black.opacity(0.42), .black.opacity(0.68)],
                                    startPoint: .top, endPoint: .bottom
                                )

                                PlayingLyrics(track: track, timeline: timeline)
                                    .id(LyricSource(id: track.id, lyrics: track.lyrics))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            PhotosPicker(selection: $coverPickerItem, matching: .images) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.headline.weight(.semibold))
                                    .frame(width: 48, height: 48)
                                    .background(MusicTheme.surface, in: Circle())
                                    .padding(14)
                                    .frame(
                                        maxWidth: track.hasLyrics ? nil : .infinity,
                                        maxHeight: track.hasLyrics ? nil : .infinity,
                                        alignment: .bottomTrailing
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Change track artwork")
                        }

                        .padding(.top, 12)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.system(size: 28, weight: .bold))
                                .lineLimit(2)

                            Text(track.artist)
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)

                            if !track.album.isEmpty && track.album != "Unknown Album" {
                                Text(track.album)
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.42))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 24)

                        TrackTagsRow(track: track)
                            .padding(.top, 12)

                        if player.currentTrackID == track.id {
                            PlaybackScrubber()
                                .padding(.top, 24)
                        }

                        if editingTrackID != nil {
                            VStack(spacing: 14) {
                                TextEditor(text: $lyricsDraft)
                                    .font(.body)
                                    .foregroundStyle(.white)
                                    .scrollContentBackground(.hidden)
                                    .padding(10)
                                    .frame(minHeight: 320)
                                    .background(
                                        .black.opacity(0.2),
                                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .stroke(.white.opacity(0.16), lineWidth: 1)
                                    }

                                HStack(spacing: 12) {
                                    Button("Cancel") {
                                        withAnimation(.smooth(duration: 0.2)) {
                                            editingTrackID = nil
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                                    .background(MusicTheme.surface, in: Capsule())

                                    Button("Save") {
                                        library.setLyrics(lyricsDraft, for: track.id)
                                        withAnimation(.smooth(duration: 0.2)) {
                                            editingTrackID = nil
                                        }
                                    }
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                                    .background(Color.accentColor, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 32)
                        } else if track.hasLyrics {
                            VStack(alignment: .leading, spacing: 12) {
                                lyricsEditButton(for: track)

                                ForEach(Array(timeline.lines.enumerated()), id: \.offset) { _, line in
                                    LyricLineView(line: line)
                                }
                            }
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .background(MusicTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                            .padding(.top, 32)
                        } else {
                            VStack(spacing: 14) {
                                Text("No lyrics")
                                    .font(.title3.weight(.semibold))

                                lyricsEditButton(for: track)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 36)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 48)
                    .foregroundStyle(.white)
                }
                .scrollIndicators(.hidden)
            }
        }
        .task(id: artworkURL?.path) {
            guard let path = artworkURL?.path else {
                backgroundColors = ArtworkPalette.fallback
                return
            }

            let colors = await Task.detached(priority: .userInitiated) {
                ArtworkPalette.colors(fromImageAt: path)
            }.value

            withAnimation(.easeInOut(duration: 0.45)) {
                backgroundColors = colors
            }
        }
        .tint(Color.accentColor)
        .onChange(of: coverPickerItem) { _, newItem in
            guard let newItem else { return }
            let target = displayedTrackID
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        library.setCover(data: data, for: target)
                        player.refreshNowPlayingInfo()
                    }
                }
                await MainActor.run { coverPickerItem = nil }
            }
        }
    }

    private struct LyricSource: Hashable {
        let id: UUID
        let lyrics: String?
    }

    private func lyricsEditButton(for track: Track) -> some View {
        Button {
            lyricsDraft = track.lyrics ?? ""
            withAnimation(.smooth(duration: 0.2)) {
                editingTrackID = track.id
            }
        } label: {
            Label(track.hasLyrics ? "Edit Lyrics" : "Add Lyrics", systemImage: "pencil")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(MusicTheme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var artworkURL: URL? {
        guard let track = library.track(id: displayedTrackID) else { return nil }
        return library.coverFileURL(named: track.coverFileName)
    }

    private var artworkBackground: some View {
        MusicTheme.background(artworkColor: backgroundColors[0])
    }
}

/// Small tags under the title in the track view, with a little plus to add
/// one. Long-press a tag to remove it.
private struct TrackTagsRow: View {
    @EnvironmentObject private var library: LibraryStore

    let track: Track
    @State private var showsTagEditor = false
    @State private var tagPendingRemoval: String?
    @State private var newTag = ""

    var body: some View {
        let suggestions = library.allTags.filter { !track.hasTag($0) }

        FlowLayout(spacing: 6) {
            ForEach(track.tagList, id: \.self) { tag in
                Text("#\(tag)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(.white.opacity(0.12), in: Capsule())
                    .onLongPressGesture { tagPendingRemoval = tag }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityAction(named: "Remove") { library.removeTag(tag, from: track.id) }
            }

            Button {
                newTag = ""
                showsTagEditor = true
            } label: {
                Image(systemName: "plus")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(0.08), in: Circle())
                    .overlay { Circle().stroke(.white.opacity(0.16), lineWidth: 1) }
            }
            .accessibilityLabel("Add tag")
        }
        .frame(maxWidth: .infinity)
        .fullScreenCover(isPresented: $showsTagEditor) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("New tag", text: $newTag)
                        .textInputAutocapitalization(.never)
                        .padding(14)
                        .background(MusicTheme.surface)
                    ForEach(suggestions, id: \.self) { tag in
                        Button("#\(tag)") {
                            library.addTag(tag, to: track.id)
                            showsTagEditor = false
                        }
                        .buttonStyle(MusicActionRow())
                    }
                }
                .padding(20)
            }
            .musicPage("Add tag", backLabel: "Cancel") {
                Button("Add") {
                    library.addTag(newTag, to: track.id)
                    showsTagEditor = false
                }
                .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .overlay {
            if let tag = tagPendingRemoval {
                HStack {
                    Button("Cancel") { tagPendingRemoval = nil }
                    Button("Remove #\(tag)", role: .destructive) {
                        library.removeTag(tag, from: track.id)
                        tagPendingRemoval = nil
                    }
                }
                .padding(10)
                .background(MusicTheme.surface)
                .buttonStyle(.plain)
            }
        }
    }
}

/// Lays children out in centered rows, wrapping like text.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.midX - row.width / 2
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (indices: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let added = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if added > width, !current.indices.isEmpty {
                rows.append(current)
                current = ([index], size.width, size.height)
            } else {
                current = (current.indices + [index], added, max(current.height, size.height))
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

private struct PlaybackScrubber: View {
    @EnvironmentObject private var player: MusicPlayer

    @State private var draggedPosition: TimeInterval = 0
    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 22) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let duration = max(player.playbackDuration, 0)
                let position = min(isDragging ? draggedPosition : player.playbackPosition, duration)

                VStack(spacing: 6) {
                    GeometryReader { geometry in
                        let width = max(geometry.size.width, 1)
                        let progress = duration > 0 ? position / duration : 0
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(white: 0.32)).frame(height: 4)
                            Capsule().fill(.white).frame(width: width * progress, height: 4)
                            Circle().fill(.white).frame(width: 12, height: 12)
                                .offset(x: max(0, (width - 12) * progress))
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                isDragging = true
                                draggedPosition = min(max(value.location.x / width, 0), 1) * duration
                            }
                            .onEnded { value in
                                player.seek(to: min(max(value.location.x / width, 0), 1) * duration)
                                isDragging = false
                            })
                    }
                    .frame(height: 44)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: player.seek(to: min(duration, position + 5))
                        case .decrement: player.seek(to: max(0, position - 5))
                        @unknown default: break
                        }
                    }
                    .disabled(duration <= 0)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue("\(formattedTime(position)) of \(formattedTime(duration))")

                    HStack {
                        Text(formattedTime(position))
                        Spacer()
                        Text("-" + formattedTime(max(duration - position, 0)))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.68))
                }
            }

            HStack {
                Button {
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(player.isShuffleEnabled ? Color.accentColor : .white.opacity(0.6))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Shuffle")
                .accessibilityValue(player.isShuffleEnabled ? "On" : "Off")

                Spacer()

                Button {
                    player.previousTrack()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title.weight(.semibold))
                        .frame(width: 56, height: 56)
                }
                .accessibilityLabel("Previous track")

                Spacer()

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.black)
                        .frame(width: 76, height: 76)
                        .background(.white, in: Circle())

                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Spacer()

                Button {
                    player.nextTrack()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title.weight(.semibold))
                        .frame(width: 56, height: 56)
                }
                .accessibilityLabel("Next track")

                Spacer()

                Button {
                    player.cycleRepeatMode()
                } label: {
                    RepeatIcon(mode: player.repeatMode)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(repeatAccessibilityLabel)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
        }
    }

    private var repeatAccessibilityLabel: String {
        switch player.repeatMode {
        case .off: return "Repeat off"
        case .once: return "Repeat current track"
        case .continuous: return "Repeat playlist"
        }
    }

    private func formattedTime(_ time: TimeInterval) -> String {
        guard time.isFinite, time >= 0 else { return "0:00" }
        let totalSeconds = Int(time.rounded(.down))
        return "\(totalSeconds / 60):\(String(format: "%02d", totalSeconds % 60))"
    }
}

private struct LyricLineView: View {
    let line: String

    var body: some View {
        styledLine
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(line)
    }

    private var styledLine: Text {
        guard !line.isEmpty else {
            return Text(" ").font(.system(size: 16))
        }

        let source = line as NSString
        let pattern = #"\([^)]*\)"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return mainText(line)
        }

        let matches = expression.matches(
            in: line,
            range: NSRange(location: 0, length: source.length)
        )
        guard !matches.isEmpty else { return mainText(line) }

        var result = Text("")
        var location = 0

        for match in matches {
            if match.range.location > location {
                let mainRange = NSRange(location: location, length: match.range.location - location)
                result = result + mainText(source.substring(with: mainRange))
            }

            result = result + Text(source.substring(with: match.range))
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white.opacity(0.68))
            location = NSMaxRange(match.range)
        }

        if location < source.length {
            result = result + mainText(source.substring(from: location))
        }

        return result
    }

    private func mainText(_ value: String) -> Text {
        Text(value)
            .font(.system(size: 30, weight: .bold))
            .foregroundColor(.white)
    }
}

private struct RepeatIcon: View {
    let mode: RepeatMode

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "repeat")
                .font(.title3.weight(.semibold))
                .foregroundStyle(
                    mode == .off
                        ? .secondary
                        : Color.accentColor
                )

            if mode == .once {
                Text("1")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .offset(x: 4, y: -4)
            }
        }
    }
}

private struct QueueView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Done")
                Text("Queue").font(.title.bold())
                Spacer()
                Button {
                    withAnimation(.smooth(duration: 0.22)) { library.shuffleQueue() }
                } label: {
                    Image(systemName: "shuffle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Shuffle Queue")
                .disabled(library.queue.count < 2)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            List {
                if let track = player.currentTrack {
                    Section("Now Playing") {
                        QueueTrackLabel(track: track, isCurrent: true)
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    if library.queue.isEmpty {
                        Text("Nothing queued")
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }

                    ForEach(library.queue) { entry in
                        if let track = library.track(id: entry.trackID) {
                            Button {
                                player.playQueueEntry(entry.id)
                            } label: {
                                QueueTrackLabel(track: track, isCurrent: false)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Play \(track.title)")
                            .listRowBackground(Color.clear)
                            .swipeActions {
                                Button("Remove", role: .destructive) {
                                    library.removeQueueEntry(entry.id)
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Up Next")
                        Spacer()
                        if player.isShuffleEnabled {
                            Label("Shuffle", systemImage: "shuffle")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(MusicTheme.canvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

private struct QueueTrackLabel: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(
                url: library.coverFileURL(named: track.coverFileName),
                size: 46,
                cornerRadius: 8
            )
            .overlay {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.black.opacity(0.45))
                    NowPlayingBars(isAnimating: player.isPlaying)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.body.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)

                Text(track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Text(track.duration.formattedDuration)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

private func playlistNameField(_ name: Binding<String>) -> some View {
    VStack(alignment: .leading) {
        TextField("Playlist name", text: name)
            .font(.title.bold())
            .padding(.vertical, 12)
        Rectangle().fill(Color(white: 0.4)).frame(height: 1)
        Spacer()
    }
    .padding(20)
}

private struct NewPlaylistView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore

    @State private var name = ""

    var body: some View {
        playlistNameField($name)
            .musicPage("New Playlist", backLabel: "Cancel") {
                Button("Create") {
                    library.createPlaylist(named: name)
                    dismiss()
                }
            }
    }
}

private struct RenamePlaylistView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore

    let playlist: Playlist
    @State private var name: String

    init(playlist: Playlist) {
        self.playlist = playlist
        _name = State(initialValue: playlist.name)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        playlistNameField($name)
            .submitLabel(.done)
            .onSubmit(save)
            .musicPage("Rename Playlist", backLabel: "Cancel") {
                Button("Save", action: save).disabled(trimmedName.isEmpty)
            }
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        library.renamePlaylist(playlist.id, to: trimmedName)
        dismiss()
    }
}

private struct ArtworkView: View {
    let url: URL?
    let size: CGFloat
    let cornerRadius: CGFloat
    @State private var artwork: UIImage?

    var body: some View {
        Group {
            if let artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
            } else if let defaultCover = UIImage(
                named: "DefaultCover"
            ) {
                Image(uiImage: defaultCover)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(
                        Color(
                            uiColor: .secondarySystemBackground
                        )
                    )
                    .overlay {
                        Image(systemName: "music.note")
                            .font(
                                .system(
                                    size: size * 0.28,
                                    weight: .bold
                                )
                            )
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(
            width: size,
            height: size
        )
        .clipShape(
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
        )
        .clipped()
        .task(id: url) {
            artwork = nil
            guard let path = url?.path else { return }
            artwork = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: path)?.preparingForDisplay()
            }.value
        }
    }
}

enum MusicTheme {
    static let canvas = Color(white: 0.07)
    static let surface = Color(white: 0.16)

    static func background(artworkColor: Color) -> some View {
        canvas.overlay {
            LinearGradient(
                stops: [
                    .init(color: artworkColor.opacity(0.65), location: 0),
                    .init(color: .clear, location: 0.60)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

private struct MusicActionRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(configuration.role == .destructive ? Color.red : .white)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    func musicPage<Actions: View>(_ title: String, backLabel: String = "Back",
                                  backDisabled: Bool = false, @ViewBuilder actions: () -> Actions) -> some View {
        modifier(MusicPage(title: title, backLabel: backLabel, backDisabled: backDisabled, actions: actions()))
    }
}

private struct MusicPage<Actions: View>: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let backLabel: String
    let backDisabled: Bool
    let actions: Actions

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "arrow.left").frame(width: 44, height: 44)
                }
                .disabled(backDisabled)
                .accessibilityLabel(backLabel)
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                actions.font(.headline).foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .buttonStyle(.plain)
            content
        }
        .background(MusicTheme.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

private extension TimeInterval {
    var formattedDuration: String {
        guard isFinite, self > 0 else {
            return "--:--"
        }

        let totalSeconds = Int(self.rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60

        return "\(minutes):\(String(format: "%02d", seconds))"
    }

    var formattedPlaylistDuration: String {
        let totalMinutes = Int(self / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return hours > 0 ? "\(hours) hr \(minutes) min" : "\(minutes) min"
    }
}
