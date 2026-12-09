import AppKit
import IOKit.pwr_mgt
import Darwin

struct SleepPlan: Codable {
    let id: UUID
    let startedAt: Date
    let deadline: Date
    var status: String
    var detail: String
    var finishedAt: Date?
    var finishCurrentTrack: Bool? = nil
    var waitingTrack: TrackSnapshot? = nil

    var isActive: Bool { status == "running" || status == "waitingForTrack" }
}

enum MoonfallError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

final class TimerEngine {
    static let appID = "com.netease.163music"
    static var label: String {
        ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"] == nil ? "local.moonfall.timer" : "local.moonfall.test.timer"
    }
    static var root: URL {
        if let testRoot = ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"] { return URL(fileURLWithPath: testRoot) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Moonfall", isDirectory: true)
    }
    static var stateURL: URL { root.appendingPathComponent("timer.json") }
    static var agentURL: URL {
        if ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"] != nil { return root.appendingPathComponent("timer.plist") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var domain: String { "gui/\(getuid())" }
    static var job: String { "\(domain)/\(label)" }

    static func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    static func read() -> SleepPlan? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        return try? JSONDecoder().decode(SleepPlan.self, from: data)
    }
    static func save(_ plan: SleepPlan) throws {
        try prepare()
        try JSONEncoder().encode(plan).write(to: stateURL, options: .atomic)
    }
    @discardableResult
    static func command(_ path: String, _ arguments: [String]) throws -> (Int32, String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
    static func workerPID() -> Int32? {
        guard let result = try? command("/bin/launchctl", ["print", job]), result.0 == 0 else { return nil }
        for line in result.1.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("pid = "), let pid = Int32(trimmed.dropFirst(6)), kill(pid, 0) == 0 { return pid }
        }
        return nil
    }
    static func stopWorker() {
        _ = try? command("/bin/launchctl", ["bootout", job])
    }
    static func start(seconds: TimeInterval, workerExecutable: URL, finishCurrentTrack: Bool = false, metadataScript: URL? = nil) throws -> SleepPlan {
        guard seconds >= 1, seconds <= 86400 else { throw MoonfallError.message("请选择 1 分钟至 24 小时内的时长。") }
        guard ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"] != nil || !NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty else {
            throw MoonfallError.message("请先打开网易云音乐并播放歌曲，再开始计时。")
        }
        try prepare()
        if finishCurrentTrack {
            guard let metadataScript else { throw MoonfallError.message("歌曲状态组件缺失，请重新安装 Moonfall。") }
            _ = try PlaybackReader.read(script: metadataScript)
            let installedScript = root.appendingPathComponent("NowPlaying.js")
            try Data(contentsOf: metadataScript).write(to: installedScript, options: .atomic)
        }
        stopWorker()
        let worker = root.appendingPathComponent("MoonfallWorker")
        let incoming = root.appendingPathComponent("MoonfallWorker.new")
        try? FileManager.default.removeItem(at: incoming)
        try FileManager.default.copyItem(at: workerExecutable, to: incoming)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: incoming.path)
        if FileManager.default.fileExists(atPath: worker.path) { try FileManager.default.removeItem(at: worker) }
        try FileManager.default.moveItem(at: incoming, to: worker)
        let plan = SleepPlan(id: UUID(), startedAt: Date(), deadline: Date().addingTimeInterval(seconds), status: "running", detail: "正在准备后台计时", finishCurrentTrack: finishCurrentTrack)
        try save(plan)
        let log = root.appendingPathComponent("worker.log").path
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [worker.path, plan.id.uuidString],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 2,
            "ProcessType": "Background",
            "StandardOutPath": log,
            "StandardErrorPath": log
        ]
        var job = plist
        if let testRoot = ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"] {
            job["EnvironmentVariables"] = ["MOONFALL_TEST_ROOT": testRoot]
        }
        try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: agentURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: agentURL.path)
        let launch = try command("/bin/launchctl", ["bootstrap", domain, agentURL.path])
        guard launch.0 == 0 else {
            var failed = plan
            failed.status = "failed"
            failed.detail = "后台计时启动失败，请重新开始。"
            try save(failed)
            throw MoonfallError.message("后台计时启动失败（\(launch.0)）。")
        }
        for _ in 0..<100 {
            if let current = read(), current.id == plan.id, current.detail == "防休眠已开启", workerPID() != nil { return current }
            Thread.sleep(forTimeInterval: 0.15)
        }
        stopWorker()
        var failed = plan
        failed.status = "failed"
        failed.detail = "未能确认防休眠已开启，请重试。"
        try save(failed)
        throw MoonfallError.message(failed.detail)
    }
    static func cancel() throws {
        stopWorker()
        try? FileManager.default.removeItem(at: agentURL)
        if var plan = read(), plan.isActive {
            plan.status = "cancelled"
            plan.detail = "计时已取消，系统恢复正常休眠"
            plan.finishedAt = Date()
            try save(plan)
        }
    }
    static func runWorker(id: UUID, dryRun: Bool = false) -> Int32 {
        guard var plan = read(), plan.id == id, plan.isActive else { return 0 }
        var assertion: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Moonfall sleep timer" as CFString, &assertion)
        guard result == kIOReturnSuccess else {
            plan.status = "failed"
            plan.detail = "系统防休眠启动失败，请重新开始。"
            plan.finishedAt = Date()
            try? save(plan)
            return 0
        }
        defer { IOPMAssertionRelease(assertion) }
        if plan.status == "running" { plan.detail = "防休眠已开启" }
        do { try save(plan) } catch { return 1 }
        while Date() < plan.deadline && plan.status == "running" {
            guard let current = read(), current.id == id, current.isActive else { return 0 }
            RunLoop.current.run(until: Date().addingTimeInterval(min(0.5, max(0, plan.deadline.timeIntervalSinceNow))))
        }
        guard let current = read(), current.id == id, current.isActive else { return 0 }
        if !dryRun, plan.finishCurrentTrack == true,
           !NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty {
            let script = root.appendingPathComponent("NowPlaying.js")
            var unavailableReason: String?
            if plan.waitingTrack == nil {
                // Retry briefly at the deadline if the system player is updating.
                for _ in 0..<3 {
                    if let snapshot = try? PlaybackReader.read(script: script) {
                        unavailableReason = nil
                        if snapshot.rate > 0 { plan.waitingTrack = snapshot }
                        break
                    }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                    unavailableReason = "到时未能读取歌曲状态，已按时退出网易云音乐"
                }
            }
            if let track = plan.waitingTrack {
                plan.status = "waitingForTrack"
                plan.detail = "正在等待当前歌曲播放结束"
                do { try save(plan) } catch { return 1 }
                var monitor = TrackMonitor(track, now: Date())
                while true {
                    guard let current = read(), current.id == id, current.isActive else { return 0 }
                    if NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty { break }
                    let snapshot = try? PlaybackReader.read(script: script)
                    let decision = monitor.update(snapshot, now: Date())
                    if decision == .unavailable {
                        unavailableReason = "歌曲状态读取中断，已退出网易云音乐"
                        break
                    }
                    if decision == .finish { break }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                }
            }
            plan.detail = unavailableReason ?? (plan.waitingTrack == nil ? "到时已暂停播放，网易云音乐已退出" : "当前歌曲已结束，网易云音乐已退出")
        }
        guard let latest = read(), latest.id == id, latest.isActive else { return 0 }
        if dryRun {
            plan.status = "completed"
            plan.detail = "测试计时已完成"
        } else {
            let targets = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
            for app in targets { _ = app.terminate() }
            let timeout = Date().addingTimeInterval(10)
            while targets.contains(where: { !$0.isTerminated }) && Date() < timeout {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            let closed = NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty
            plan.status = closed ? "completed" : "failed"
            if !closed {
                plan.detail = "网易云音乐未响应退出，请查看应用后重试。"
            } else if targets.isEmpty {
                plan.detail = "网易云音乐已提前退出，计时结束"
            } else if plan.finishCurrentTrack != true {
                plan.detail = "网易云音乐已退出，晚安"
            }
        }
        plan.finishedAt = Date()
        do { try save(plan) } catch { return 1 }
        try? FileManager.default.removeItem(at: agentURL)
        return 0
    }
}
