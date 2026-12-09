import AppKit

@main
struct WindowLifecycleChecks {
    @MainActor
    static func main() throws {
        checkMinuteWheelMotion()
        guard let testRoot = ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"], !testRoot.isEmpty else {
            fatalError("Set MOONFALL_TEST_ROOT to an isolated Application Support directory.")
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = MoonfallAppDelegate()
        application.delegate = delegate
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

        func mainWindow() -> NSWindow {
            application.windows.first { $0.identifier?.rawValue == "moonfall.main" }!
        }
        precondition(!mainWindow().isMovableByWindowBackground, "Dragging the minute wheel must not move the application window")
        func drainEvents() {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }

        for _ in 0..<100 {
            autoreleasepool { mainWindow().performClose(nil) }
            drainEvents()
            _ = delegate.applicationShouldHandleReopen(application, hasVisibleWindows: false)
            precondition(mainWindow().isVisible, "Closing and reopening must show the main window")
        }
        for _ in 0..<10 {
            mainWindow().miniaturize(nil)
            drainEvents()
            _ = delegate.applicationShouldHandleReopen(application, hasVisibleWindows: false)
            precondition(!mainWindow().isMiniaturized && mainWindow().isVisible)
        }
        print("PASS: 100 close/reopen cycles and 10 minimize/reopen cycles")

        let worker = URL(fileURLWithPath: CommandLine.arguments[1])
        let plan = try TimerEngine.start(seconds: 120, workerExecutable: worker)
        defer { try? TimerEngine.cancel() }
        let pid = TimerEngine.workerPID()
        precondition(pid != nil)
        for _ in 0..<10 {
            autoreleasepool { mainWindow().performClose(nil) }
            drainEvents()
            _ = delegate.applicationShouldHandleReopen(application, hasVisibleWindows: false)
            precondition(mainWindow().isVisible)
            precondition(TimerEngine.read()?.id == plan.id && TimerEngine.read()?.status == "running")
            precondition(TimerEngine.workerPID() == pid, "Window actions must preserve the background timer")
        }
        let assertions = try TimerEngine.command("/usr/bin/pmset", ["-g", "assertions"])
        precondition(assertions.1.contains("Moonfall sleep timer"))
        print("PASS: timer identity, worker PID and sleep assertion survive 10 additional close/reopen cycles")
        mainWindow().close()
    }

    private static func checkMinuteWheelMotion() {
        func coast(velocity: Double, framesPerSecond: Double) -> (position: Double, duration: Double) {
            var motion = MinuteWheelMotion(position: 100.3)
            motion.release(velocity: velocity)
            var duration = 0.0
            while motion.isMoving && duration < 5 {
                motion.advance(by: 1 / framesPerSecond)
                duration += 1 / framesPerSecond
                precondition((1...1440).contains(motion.position))
            }
            precondition(!motion.isMoving, "The wheel must settle on a minute")
            precondition(motion.position == motion.position.rounded())
            return (motion.position, duration)
        }

        let slow = coast(velocity: 2, framesPerSecond: 60)
        let fast = coast(velocity: 120, framesPerSecond: 60)
        precondition(slow.position == 100 && slow.duration < 0.5)
        precondition(fast.position > 140 && fast.duration > 1.5)
        precondition(coast(velocity: -120, framesPerSecond: 60).position < 60)
        for refreshRate in [30.0, 120.0] {
            precondition(abs(coast(velocity: 120, framesPerSecond: refreshRate).position - fast.position) <= 1)
        }

        for (start, velocity) in [(1.1, -180.0), (1439.9, 180.0)] {
            var motion = MinuteWheelMotion(position: start)
            motion.release(velocity: velocity)
            for _ in 0..<240 { motion.advance(by: 1 / 60) }
            precondition(motion.position == start.rounded() && !motion.isMoving)
        }

        var interrupted = MinuteWheelMotion(position: 35.2)
        interrupted.release(velocity: 100)
        interrupted.advance(by: 1 / 60)
        interrupted.move(to: 20)
        precondition(interrupted.position == 20 && !interrupted.isMoving)
        print("PASS: slow/fast inertia, both directions, 30/60/120 Hz, bounds and interruption")
    }
}
