import AppKit

@main
struct WindowLifecycleChecks {
    @MainActor
    static func main() throws {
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
}
