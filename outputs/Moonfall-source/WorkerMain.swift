import Foundation

@main
struct MoonfallWorker {
    static func main() {
        guard CommandLine.arguments.count == 2, let id = UUID(uuidString: CommandLine.arguments[1]) else { exit(64) }
        let dryRun = ProcessInfo.processInfo.environment["MOONFALL_TEST_ROOT"] != nil
        exit(TimerEngine.runWorker(id: id, dryRun: dryRun))
    }
}
