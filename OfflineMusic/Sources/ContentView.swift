import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    @State private var isImporting = false
    @State private var isShowingQueue = false
    @State private var isCreatingPlaylist = false
    @State private var playlistPendingRename: Playlist?
    @State private var playlistPendingDeletion: Playlist?
    @State private var coverPickerItem: PhotosPickerItem?
    @State private var artworkTrackID: UUID?
    @State private var isShowingMCPSettings = false
    @State private var didRecordFirstFrame = false
    @State private var albumAccentColor = ArtworkPalette.fallbackAccent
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
        .tint(albumAccentColor)
        .accentColor(albumAccentColor)
        .task {
            guard await library.start() else { return }
            player.restorePlaybackState()
            await library.syncNow()
        }
        .task(id: selectedPlaylistArtworkURL?.path) {
            guard let path = selectedPlaylistArtworkURL?.path else {
                albumAccentColor = ArtworkPalette.fallbackAccent
                return
            }

            let palette = await Task.detached(priority: .utility) {
                ArtworkPalette.colors(fromImageAt: path)
            }.value
            withAnimation(.easeInOut(duration: 0.35)) {
                albumAccentColor = ArtworkPalette.accentColor(from: palette)
            }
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
        .sheet(isPresented: $isShowingQueue) {
            QueueView()
                .environmentObject(library)
                .environmentObject(player)
        }
        .sheet(isPresented: $isCreatingPlaylist) {
            NewPlaylistView()
                .environmentObject(library)
        }
        .sheet(isPresented: $isShowingMCPSettings) {
            MCPSettingsView()
                .environmentObject(library)
        }
        .sheet(item: $playlistPendingRename) { playlist in
            RenamePlaylistView(playlist: playlist)
                .environmentObject(library)
        }
        .alert(
            "Delete Playlist?",
            isPresented: Binding(
                get: { playlistPendingDeletion != nil },
                set: { if !$0 { playlistPendingDeletion = nil } }
            ),
            presenting: playlistPendingDeletion
        ) { playlist in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                library.deletePlaylist(playlist.id)
                playlistPendingDeletion = nil
            }
        } message: { playlist in
            Text("\u{201c}\(playlist.name)\u{201d} will be deleted. Its tracks will remain available in other playlists.")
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
            AppBackground(
                artworkURL: library.playlistCoverURL(for: library.selectedPlaylist)
            )

            ScrollView {
                VStack(spacing: 28) {
                    topBar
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
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: isTrackSearchFocused)
    }

    private var selectedPlaylistArtworkURL: URL? {
        library.playlistCoverURL(for: library.selectedPlaylist)
    }

    private var launchContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "music.note")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                Text("Offline Music")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                ProgressView()
                    .tint(Color.accentColor)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Offline Music is loading your protected library")
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(library.playlists) { playlist in
                    Button {
                        withAnimation(.smooth(duration: 0.22)) {
                            library.selectPlaylist(playlist.id)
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
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "music.note.list")

                    Text(library.selectedPlaylist?.name ?? "Playlist")
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .font(.headline)
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .spotifyCapsule()
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .contentShape(Capsule())
            .accessibilityLabel("Switch playlist")
            .accessibilityValue(library.selectedPlaylist?.name ?? "Playlist")

            Spacer(minLength: 10)

            Button {
                isShowingMCPSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .spotifyCircle()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")

            Button {
                isImporting = true
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .spotifyCircle()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import tracks")
        }
    }

    private var playlistHeader: some View {
        VStack(spacing: 20) {
            ZStack(alignment: .bottomTrailing) {
                ArtworkView(
                    url: library.playlistCoverURL(
                        for: library.selectedPlaylist
                    ),
                    size: 264,
                    cornerRadius: 24
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(.white.opacity(0.12), lineWidth: 1)
                }
                .shadow(color: Color.accentColor.opacity(0.32), radius: 44, y: 22)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 12)

                PhotosPicker(
                    selection: $coverPickerItem,
                    matching: .images
                ) {
                    Image(systemName: "pencil")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 46, height: 46)
                        .spotifyCircle()
                        .padding(14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set playlist cover")
            }

            VStack(spacing: 7) {
                Text(library.selectedPlaylist?.name ?? "Offline Music")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)

                Text(playlistSummary)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.52))
            }

            HStack(spacing: 16) {
                Button {
                    player.playSelectedPlaylist(visibleTrackIDs: visibleTrackIDs, onlyVisible: !selectedTagKeys.isEmpty)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .mainActionButton()
                }
                .buttonStyle(.plain)
                .disabled(library.selectedTracks.isEmpty)
                .accessibilityIdentifier("Play playlist")

                Button {
                    player.toggleShuffle()
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .toggleActionButton(isOn: player.isShuffleEnabled)
                }
                .buttonStyle(.plain)
                .disabled(library.selectedTracks.isEmpty)
                .accessibilityValue(player.isShuffleEnabled ? "On" : "Off")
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
                Text("Song")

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

                Text("Time")
                    .frame(width: 56, alignment: .trailing)

                Spacer()
                    .frame(width: 44)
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
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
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
                        size: 54,
                        cornerRadius: 10
                    )
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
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
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.white.opacity(0.07))
            }
        }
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
        Menu {
            Button {
                library.addToQueue(track.id)
            } label: {
                Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
            }

            Menu("Add to Playlist") {
                ForEach(library.playlists) { playlist in
                    Button(playlist.name) {
                        library.add(
                            track.id,
                            to: playlist.id
                        )
                    }
                }
            }

            if let playlistID = library.selectedPlaylist?.id {
                Button(
                    "Remove from Playlist",
                    role: .destructive
                ) {
                    library.remove(
                        track.id,
                        from: playlistID
                    )
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Track actions")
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
                            cornerRadius: 12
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
                Image(systemName: "forward.fill")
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
        .frame(height: 72)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(alignment: .bottom) {
            if player.currentTrackID != nil {
                PlaybackProgressLine()
                    .padding(.horizontal, 22)
                    .padding(.bottom, 1)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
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

private struct NowPlayingArtworkView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: MusicPlayer

    let trackID: UUID
    @State private var coverPickerItem: PhotosPickerItem?
    @State private var backgroundColors = ArtworkPalette.fallback
    @State private var isEditingLyrics = false
    @State private var lyricsDraft = ""

    var body: some View {
        ZStack {
            artworkBackground

            if let track = library.track(id: trackID) {
                let coverURL = library.coverFileURL(named: track.coverFileName)

                ScrollView {
                    VStack(spacing: 0) {
                        HStack {
                            Button { dismiss() } label: {
                                Label("Back", systemImage: "arrow.left")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 15)
                                    .frame(height: 44)
                                    .spotifyCapsule()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Back")

                            Spacer()
                        }

                        ArtworkView(
                            url: coverURL,
                            size: min(UIScreen.main.bounds.width - 48, 390),
                            cornerRadius: 24
                        )
                        .blur(radius: track.hasLyrics ? 4 : 0)
                        .overlay {
                            if track.hasLyrics {
                                LinearGradient(
                                    colors: [.black.opacity(0.42), .black.opacity(0.68)],
                                    startPoint: .top, endPoint: .bottom
                                )

                                coverLyrics(for: track)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            PhotosPicker(selection: $coverPickerItem, matching: .images) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.headline.weight(.semibold))
                                    .frame(width: 48, height: 48)
                                    .background(.ultraThinMaterial, in: Circle())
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
                        .shadow(color: .black.opacity(0.48), radius: 34, y: 22)
                        .padding(.top, 12)

                        VStack(spacing: 7) {
                            Text(track.title)
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)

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
                        .padding(.top, 24)

                        TrackTagsRow(track: track)
                            .padding(.top, 12)

                        if player.currentTrackID == track.id {
                            PlaybackScrubber()
                                .padding(.top, 24)
                        }

                        if isEditingLyrics {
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
                                            isEditingLyrics = false
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                                    .spotifyCapsule()

                                    Button("Save") {
                                        library.setLyrics(lyricsDraft, for: track.id)
                                        withAnimation(.smooth(duration: 0.2)) {
                                            isEditingLyrics = false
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

                                ForEach(Array(lyricLines(for: track).enumerated()), id: \.offset) { _, line in
                                    LyricLineView(line: line)
                                }
                            }
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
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
        .tint(ArtworkPalette.accentColor(from: backgroundColors))
        .accentColor(ArtworkPalette.accentColor(from: backgroundColors))
        .onChange(of: coverPickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        library.setCover(data: data, for: trackID)
                        player.refreshNowPlayingInfo()
                    }
                }
                await MainActor.run { coverPickerItem = nil }
            }
        }
    }

    private func coverLyrics(for track: Track) -> some View {
        let lines = lyricLines(for: track).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return GeometryReader { geometry in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        ViewThatFits(in: .vertical) {
                            Text(verbatim: line)
                            ScrollView { Text(verbatim: line) }
                        }
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("coverLyrics")
        }
        .padding(.vertical, 66)
    }

    private func lyricLines(for track: Track) -> [String] {
        (track.lyrics ?? "").components(separatedBy: .newlines)
    }

    private func lyricsEditButton(for track: Track) -> some View {
        Button {
            lyricsDraft = track.lyrics ?? ""
            withAnimation(.smooth(duration: 0.2)) {
                isEditingLyrics = true
            }
        } label: {
            Label(track.hasLyrics ? "Edit Lyrics" : "Add Lyrics", systemImage: "pencil")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .spotifyCapsule()
        }
        .buttonStyle(.plain)
    }

    private var artworkURL: URL? {
        guard let track = library.track(id: trackID) else { return nil }
        return library.coverFileURL(named: track.coverFileName)
    }

    private var artworkBackground: some View {
        ZStack {
            LinearGradient(
                colors: backgroundColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [backgroundColors[1].opacity(0.9), .clear],
                center: UnitPoint(x: 0.88, y: 0.15),
                startRadius: 0,
                endRadius: 430
            )

            LinearGradient(
                colors: [.black.opacity(0.08), .black.opacity(0.58)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

/// Small tags under the title in the track view, with a little plus to add
/// one. Long-press a tag to remove it.
private struct TrackTagsRow: View {
    @EnvironmentObject private var library: LibraryStore

    let track: Track
    @State private var isNamingTag = false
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
                    .contextMenu {
                        Button("Remove Tag", systemImage: "minus.circle", role: .destructive) {
                            library.removeTag(tag, from: track.id)
                        }
                    }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityAction(named: "Remove") { library.removeTag(tag, from: track.id) }
            }

            Menu {
                Button("New Tag…", systemImage: "plus") {
                    newTag = ""
                    isNamingTag = true
                }
                if !suggestions.isEmpty {
                    Divider()
                    ForEach(suggestions, id: \.self) { tag in
                        Button("#\(tag)") { library.addTag(tag, to: track.id) }
                    }
                }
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
        .alert("New Tag", isPresented: $isNamingTag) {
            TextField("Tag", text: $newTag)
                .textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("Add") { library.addTag(newTag, to: track.id) }
        } message: {
            Text("For example: gym, calm, road.")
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
                    Slider(
                        value: Binding(
                            get: { position },
                            set: { draggedPosition = $0 }
                        ),
                        in: 0...max(duration, 1),
                        onEditingChanged: { editing in
                            if editing {
                                draggedPosition = player.playbackPosition
                            } else {
                                player.seek(to: draggedPosition)
                            }
                            isDragging = editing
                        }
                    )
                    .tint(.white)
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
                    Image(systemName: "backward.fill")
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
                        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Spacer()

                Button {
                    player.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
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
                .font(.system(size: 20, weight: .semibold, design: .rounded))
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
            .font(.system(size: 30, weight: .bold, design: .rounded))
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
        NavigationStack {
            List {
                if let track = player.currentTrack {
                    Section("Now Playing") {
                        QueueTrackLabel(track: track, isCurrent: true)
                            .listRowBackground(Color.white.opacity(0.08))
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
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.06, green: 0.06, blue: 0.07).ignoresSafeArea())
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.smooth(duration: 0.22)) {
                            library.shuffleQueue()
                        }
                    } label: {
                        Label("Shuffle Queue", systemImage: "shuffle")
                    }
                    .disabled(library.queue.count < 2)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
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

private struct NewPlaylistView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore

    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField(
                    "Playlist name",
                    text: $name
                )
            }
            .navigationTitle("New Playlist")
            .toolbar {
                ToolbarItem(
                    placement: .cancellationAction
                ) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(
                    placement: .confirmationAction
                ) {
                    Button("Create") {
                        library.createPlaylist(named: name)
                        dismiss()
                    }
                }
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
        NavigationStack {
            Form {
                TextField("Playlist name", text: $name)
                    .submitLabel(.done)
                    .onSubmit(save)
            }
            .navigationTitle("Rename Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(trimmedName.isEmpty)
                }
            }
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

private struct AppBackground: View {
    let artworkURL: URL?
    @State private var colors = ArtworkPalette.fallback

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [colors[1].opacity(0.72), .clear],
                center: UnitPoint(x: 0.78, y: 0.02),
                startRadius: 0,
                endRadius: 480
            )

            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .task(id: artworkURL?.path) {
            guard let path = artworkURL?.path else {
                withAnimation(.easeInOut(duration: 0.35)) {
                    colors = ArtworkPalette.fallback
                }
                return
            }
            let palette = await Task.detached(priority: .utility) {
                ArtworkPalette.colors(fromImageAt: path)
            }.value
            withAnimation(.easeInOut(duration: 0.45)) {
                colors = palette
            }
        }
    }
}

private extension View {
    func spotifyCapsule() -> some View {
        background(
            .ultraThinMaterial,
            in: Capsule()
        )
        .overlay {
            Capsule()
                .stroke(.white.opacity(0.14), lineWidth: 1)
        }
    }

    func spotifyCircle() -> some View {
        background(
            .ultraThinMaterial,
            in: Circle()
        )
        .overlay {
            Circle()
                .stroke(.white.opacity(0.14), lineWidth: 1)
        }
    }

    func toggleActionButton(isOn: Bool) -> some View {
        font(.headline.weight(.semibold))
            .foregroundStyle(isOn ? Color.accentColor : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                isOn ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.1),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .stroke(isOn ? Color.accentColor.opacity(0.8) : .white.opacity(0.14), lineWidth: 1)
            }
            .contentShape(Capsule())
            .animation(.smooth(duration: 0.2), value: isOn)
    }

    func mainActionButton(isActive: Bool = true) -> some View {
        font(.headline.weight(.semibold))
            .foregroundStyle(isActive ? .black : .white.opacity(0.58))
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                isActive ? Color.accentColor : Color.white.opacity(0.1),
                in: Capsule()
            )
            .contentShape(Capsule())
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
