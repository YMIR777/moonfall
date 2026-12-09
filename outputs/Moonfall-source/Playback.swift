import Foundation

struct TrackSnapshot: Codable, Equatable {
    var bundleIdentifier: String
    var identifier: String?
    var title: String
    var artist: String?
    var duration: Double
    var elapsed: Double
    var rate: Double
    var timestamp: Date

    func position(at date: Date) -> Double {
        min(duration, max(0, elapsed + max(0, date.timeIntervalSince(timestamp)) * max(0, rate)))
    }
    func sameTrack(as other: TrackSnapshot) -> Bool {
        if let identifier, let otherID = other.identifier { return identifier == otherID }
        return title == other.title && artist == other.artist && abs(duration - other.duration) < 1
    }
}

enum TrackDecision: Equatable {
    case wait
    case finish
    case unavailable
}

struct TrackMonitor {
    let original: TrackSnapshot
    let estimatedEnd: Date
    var previous: TrackSnapshot
    var lastValidAt: Date

    init(_ track: TrackSnapshot, now: Date) {
        original = track
        estimatedEnd = track.timestamp.addingTimeInterval(max(0, track.duration - track.elapsed) / max(0.01, track.rate))
        previous = track
        lastValidAt = now
    }

    mutating func update(_ snapshot: TrackSnapshot?, now: Date) -> TrackDecision {
        guard let snapshot else {
            let unavailableSince = lastValidAt.addingTimeInterval(10)
            let gracePeriod = estimatedEnd.addingTimeInterval(5)
            return now >= max(unavailableSince, gracePeriod) ? .unavailable : .wait
        }
        lastValidAt = now
        guard snapshot.sameTrack(as: original), snapshot.rate > 0 else { return .finish }
        let oldPosition = previous.position(at: now)
        let position = snapshot.position(at: now)
        // A repeat of the same item may retain its identifier. Detect its wrap.
        if oldPosition >= original.duration - 2 && position < 2 { return .finish }
        previous = snapshot
        if position >= snapshot.duration - 0.08 { return .finish }
        return .wait
    }
}

enum PlaybackReader {
    static func read(script: URL) throws -> TrackSnapshot {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", script.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            throw MoonfallError.message("读取播放状态超时，请重试。")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: text) else {
                throw MoonfallError.message("歌曲时间信息不可用。")
            }
            return date
        }
        guard process.terminationStatus == 0,
              let snapshot = try? decoder.decode(TrackSnapshot.self, from: data),
              snapshot.bundleIdentifier == TimerEngine.appID,
              snapshot.duration.isFinite, snapshot.duration > 0,
              snapshot.elapsed.isFinite, snapshot.rate.isFinite else {
            throw MoonfallError.message("暂时无法读取网易云音乐的歌曲进度。请先播放一首歌曲后重试，或关闭“播完当前歌曲再退出”。")
        }
        return snapshot
    }
}
