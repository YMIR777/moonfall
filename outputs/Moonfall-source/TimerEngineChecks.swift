import AppKit
import IOKit.pwr_mgt

@main
struct TimerEngineChecks {
    static func main() throws {
        let root = TimerEngine.root
        try? FileManager.default.removeItem(at: root)
        try TimerEngine.prepare()

        checkTrackMonitor()

        var shortPlan = SleepPlan(id: UUID(), startedAt: Date(), deadline: Date().addingTimeInterval(1), status: "running", detail: "test", finishedAt: nil)
        try TimerEngine.save(shortPlan)
        precondition(TimerEngine.runWorker(id: shortPlan.id, dryRun: true) == 0)
        shortPlan = TimerEngine.read()!
        precondition(shortPlan.status == "completed", "The test timer should finish and save its result")

        let executable = URL(fileURLWithPath: CommandLine.arguments[1])
        _ = try TimerEngine.start(seconds: 120, workerExecutable: executable)
        precondition(TimerEngine.workerPID() != nil, "launchd should own a live background timer")
        let assertions = try TimerEngine.command("/usr/bin/pmset", ["-g", "assertions"])
        precondition(assertions.1.contains("Moonfall sleep timer"), "The timer must hold a system no-idle-sleep assertion")
        try TimerEngine.cancel()
        precondition(TimerEngine.read()?.status == "cancelled", "Cancellation should persist in timer state")
        precondition(TimerEngine.workerPID() == nil, "Cancellation should stop the launchd worker")
        print("PASS: worker completion, launchd persistence, sleep assertion and cancellation")
        try? FileManager.default.removeItem(at: root)
    }

    static func checkTrackMonitor() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func track(_ id: String, elapsed: Double, rate: Double = 1, at time: Date = start) -> TrackSnapshot {
            TrackSnapshot(bundleIdentifier: TimerEngine.appID, identifier: id, title: "Track", artist: "Artist", duration: 100, elapsed: elapsed, rate: rate, timestamp: time)
        }

        var monitor = TrackMonitor(track("first", elapsed: 70), now: start)
        precondition(monitor.update(track("first", elapsed: 80, at: start.addingTimeInterval(10)), now: start.addingTimeInterval(10)) == .wait)
        precondition(monitor.update(track("second", elapsed: 0, at: start.addingTimeInterval(11)), now: start.addingTimeInterval(11)) == .finish, "Changing tracks should finish the wait")

        monitor = TrackMonitor(track("first", elapsed: 70), now: start)
        precondition(monitor.update(track("first", elapsed: 80, rate: 0, at: start.addingTimeInterval(10)), now: start.addingTimeInterval(10)) == .finish, "Pausing should end the wait")

        monitor = TrackMonitor(track("first", elapsed: 99.95), now: start)
        precondition(monitor.update(track("first", elapsed: 99.95, at: start.addingTimeInterval(0.1)), now: start.addingTimeInterval(0.1)) == .finish, "Reaching the track duration should finish the wait")

        monitor = TrackMonitor(track("first", elapsed: 99.5), now: start)
        precondition(monitor.update(track("first", elapsed: 0.2, at: start.addingTimeInterval(1)), now: start.addingTimeInterval(1)) == .finish, "A replayed track should finish at the first end")

        monitor = TrackMonitor(track("first", elapsed: 90), now: start)
        precondition(monitor.update(nil, now: start.addingTimeInterval(15)) == .wait, "A brief metadata gap must not end a song early")
        precondition(monitor.update(nil, now: start.addingTimeInterval(30)) == .unavailable, "A missing player must exit after the estimated track end and grace period")
        print("PASS: track change, pause, end, replay and metadata-loss behavior")
    }
}
