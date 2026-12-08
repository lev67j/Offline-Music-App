import Foundation
import Combine

struct Track: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var audioFileName: String
    var coverFileName: String?
    var lyrics: String?
    var dateAdded: Date?
    var remoteAudioURL: URL?
    var remoteCoverURL: URL?
    var updatedAt: Date?
    /// Labels the user makes up, such as "gym" or "calm". `nil` in older libraries.
    var tags: [String]?

    init(
        id: UUID = UUID(),
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval,
        audioFileName: String,
        coverFileName: String? = nil,
        lyrics: String? = nil,
        dateAdded: Date? = nil,
        remoteAudioURL: URL? = nil,
        remoteCoverURL: URL? = nil,
        updatedAt: Date? = Date(),
        tags: [String]? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.audioFileName = audioFileName
        self.coverFileName = coverFileName
        self.lyrics = lyrics
        self.dateAdded = dateAdded
        self.remoteAudioURL = remoteAudioURL
        self.remoteCoverURL = remoteCoverURL
        self.updatedAt = updatedAt
        self.tags = tags
    }
}

extension Track {
    var tagList: [String] {
        tags ?? []
    }

    func hasTag(_ tag: String) -> Bool {
        tagList.contains { TrackTag.key($0) == TrackTag.key(tag) }
    }

    var hasLyrics: Bool {
        !(lyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

enum TrackTag {
    /// Comparison key: tags differ only by meaning, not by case or spacing.
    static func key(_ tag: String) -> String {
        clean(tag).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func clean(_ tag: String) -> String {
        tag.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    }

    /// Trimmed, non-empty and without duplicates, keeping the first spelling.
    static func normalized(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map(clean).filter { !$0.isEmpty && seen.insert(key($0)).inserted }
    }
}

struct Playlist: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var trackIDs: [UUID]
    var coverFileName: String?
    var remoteCoverURL: URL?
    var updatedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        trackIDs: [UUID] = [],
        coverFileName: String? = nil,
        remoteCoverURL: URL? = nil,
        updatedAt: Date? = Date()
    ) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
        self.coverFileName = coverFileName
        self.remoteCoverURL = remoteCoverURL
        self.updatedAt = updatedAt
    }
}

struct QueueEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let trackID: UUID

    init(id: UUID = UUID(), trackID: UUID) {
        self.id = id
        self.trackID = trackID
    }
}

enum RepeatMode: String, Codable, Equatable {
    case off
    case once
    case continuous

    var next: RepeatMode {
        switch self {
        case .off:
            return .once
        case .once:
            return .continuous
        case .continuous:
            return .off
        }
    }
}

struct LibrarySnapshot: Codable {
    var schemaVersion: Int
    var savedAt: Date
    var tracks: [Track]
    var playlists: [Playlist]
    var selectedPlaylistID: UUID?
    var queue: [QueueEntry]
    var trackTombstones: [DeletionTombstone]?
    var albumTombstones: [DeletionTombstone]?

    init(
        schemaVersion: Int = 2,
        savedAt: Date = Date(),
        tracks: [Track],
        playlists: [Playlist],
        selectedPlaylistID: UUID?,
        queue: [QueueEntry],
        trackTombstones: [DeletionTombstone]? = [],
        albumTombstones: [DeletionTombstone]? = []
    ) {
        self.schemaVersion = schemaVersion
        self.savedAt = savedAt
        self.tracks = tracks
        self.playlists = playlists
        self.selectedPlaylistID = selectedPlaylistID
        self.queue = queue
        self.trackTombstones = trackTombstones
        self.albumTombstones = albumTombstones
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, savedAt, tracks, playlists, selectedPlaylistID, queue
        case trackTombstones, albumTombstones
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
        tracks = try container.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        playlists = try container.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        selectedPlaylistID = try container.decodeIfPresent(UUID.self, forKey: .selectedPlaylistID)
        queue = try container.decodeIfPresent([QueueEntry].self, forKey: .queue) ?? []
        trackTombstones = try container.decodeIfPresent([DeletionTombstone].self, forKey: .trackTombstones) ?? []
        albumTombstones = try container.decodeIfPresent([DeletionTombstone].self, forKey: .albumTombstones) ?? []
    }
}

struct DeletionTombstone: Codable, Equatable {
    let id: UUID
    let updatedAt: Date
}

enum LibraryExportFolderResolver {
    enum Failure: LocalizedError {
        case manifestNotFound
        case multipleExports

        var errorDescription: String? {
            switch self {
            case .manifestNotFound:
                return "No Offline Music export was found. Select the exported folder that contains manifest.json and Tracks."
            case .multipleExports:
                return "This folder contains several Offline Music exports. Select one export folder."
            }
        }
    }

    /// File providers do not all return the same directory level. Resolve the
    /// export itself, a directory containing one export, or a visible child such
    /// as Tracks without recursively scanning unrelated user files.
    static func resolve(from selectedURL: URL, manager: FileManager = .default) throws -> URL {
        let selectedURL = selectedURL.standardizedFileURL

        if manager.fileExists(atPath: selectedURL.appendingPathComponent("manifest.json").path) {
            return selectedURL
        }

        let children = (try? manager.contentsOfDirectory(
            at: selectedURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let childExports = children.filter {
            manager.fileExists(atPath: $0.appendingPathComponent("manifest.json").path)
        }
        if childExports.count == 1, let export = childExports.first {
            return export.standardizedFileURL
        }
        if childExports.count > 1 {
            throw Failure.multipleExports
        }

        var ancestor = selectedURL
        for _ in 0..<2 {
            let parent = ancestor.deletingLastPathComponent().standardizedFileURL
            guard parent != ancestor else { break }
            if manager.fileExists(atPath: parent.appendingPathComponent("manifest.json").path) {
                return parent
            }
            ancestor = parent
        }

        throw Failure.manifestNotFound
    }
}

/// Stored separately from audio and library snapshots so deleting a track keeps its history.
struct TrackListeningHistory: Codable, Identifiable {
    let id: UUID
    var title: String
    var dates: [Date] = []
    var heardBeforeUpdate = false

    var minimumCount: Int { dates.count + (heardBeforeUpdate ? 1 : 0) }

    func during(year: Int?, calendar: Calendar) -> Self? {
        guard let year else { return self }
        var result = self
        result.dates = dates.filter { calendar.component(.year, from: $0) == year }
        result.heardBeforeUpdate = false
        return result.dates.isEmpty ? nil : result
    }
}

@MainActor
final class ListeningHistory: ObservableObject {
    @Published private(set) var tracks: [UUID: TrackListeningHistory] = [:]
    @Published private(set) var storageError: String?
    private let directory: URL
    private var loaded = false
    private var unreadableFiles: Set<URL> = []

    init(supportURL: URL) {
        directory = supportURL.appendingPathComponent("ListeningHistory", isDirectory: true)
    }

    private func loadIfNeeded() throws {
        guard !loaded else { return }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var records: [UUID: TrackListeningHistory] = [:]
        for file in files where file.pathExtension == "json" {
            do {
                let entry = try JSONDecoder().decode(TrackListeningHistory.self, from: Data(contentsOf: file))
                records[entry.id] = entry
            } catch {
                unreadableFiles.insert(file)
                storageError = error.localizedDescription
            }
        }
        tracks = records
        loaded = true
    }

    func load() {
        do { try loadIfNeeded() } catch { storageError = error.localizedDescription }
    }

    @discardableResult
    func record(_ track: Track, at date: Date?) -> Bool {
        do {
            try loadIfNeeded()
            let file = directory.appendingPathComponent(track.id.uuidString + ".json")
            guard !unreadableFiles.contains(file) else { return false }
            var entry = tracks[track.id] ?? TrackListeningHistory(id: track.id, title: track.title)
            if let date {
                entry.dates.append(date)
            } else {
                guard !entry.heardBeforeUpdate else { return true }
                entry.heardBeforeUpdate = true
            }
            entry.title = track.title
            let data = try JSONEncoder().encode(entry)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            tracks[track.id] = entry
            return true
        } catch {
            storageError = error.localizedDescription
            return false
        }
    }
}

/// An LRC timestamp starts a line. An empty timed line clears the overlay.
struct LyricTimeline {
    struct Cue {
        let start: TimeInterval
        let text: String
    }

    let lines: [String]
    let cues: [Cue]

    private static let timestamp = try! NSRegularExpression(
        pattern: #"^\[(\d{1,4}):([0-5]?\d(?:[.,:]\d{1,3})?)\]"#
    )

    init(_ source: String) {
        var offset: TimeInterval = 0
        var parsed: [Cue] = []
        var plain: [String] = []
        for raw in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("[offset:"), line.hasSuffix("]"),
               let milliseconds = Double(line.dropFirst(8).dropLast()), milliseconds.isFinite {
                offset = milliseconds / 1000
                continue
            }
            if line.range(of: #"^\[(ar|al|ti|au|by|re|ve|length|id):.*\]$"#,
                          options: [.regularExpression, .caseInsensitive]) != nil { continue }
            var times: [TimeInterval] = []
            while let match = Self.timestamp.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                let value = line as NSString
                let seconds = value.substring(with: match.range(at: 2))
                    .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: ":", with: ".")
                guard let minute = Double(value.substring(with: match.range(at: 1))),
                      let second = Double(seconds) else { break }
                times.append(minute * 60 + second)
                line = value.substring(from: match.range.length).trimmingCharacters(in: .whitespaces)
            }
            plain.append(line)
            for time in times { parsed.append(Cue(start: time, text: line)) }
        }
        // Positive LRC offsets advance the words relative to the recording.
        cues = parsed.sorted { $0.start < $1.start }.map { Cue(start: $0.start - offset, text: $0.text) }
        lines = cues.isEmpty ? plain : cues.map(\.text)
    }

    func line(at position: TimeInterval) -> String? {
        var low = 0
        var high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= position { low = middle + 1 } else { high = middle }
        }
        guard low > 0, !cues[low - 1].text.isEmpty else { return nil }
        return cues[low - 1].text
    }
}
