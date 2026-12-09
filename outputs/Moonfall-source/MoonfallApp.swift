import SwiftUI
import AppKit

#if !WINDOW_LIFECYCLE_CHECKS
@main
#endif
struct MoonfallApp {
    private static var delegate: MoonfallAppDelegate?

    @MainActor
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        delegate = MoonfallAppDelegate()
        application.delegate = delegate
        application.run()
    }
}

@MainActor
final class MoonfallAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let model = TimerViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        showWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow() }
        return true
    }

    private func showWindow() {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hostingView = NSHostingView(rootView: ContentView(model: model).frame(width: 390, height: 630).preferredColorScheme(.light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 630), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        // Swift owns this reusable window, including while it is closed.
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("moonfall.main")
        window.title = "Moonfall"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.contentView = hostingView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }
}

@MainActor
final class TimerViewModel: ObservableObject {
    @Published var minutes = 20.0 {
        didSet { UserDefaults.standard.set(minutes, forKey: "selectedMinutes") }
    }
    @Published var finishCurrentTrack = true {
        didSet { UserDefaults.standard.set(finishCurrentTrack, forKey: "finishCurrentTrack") }
    }
    @Published var isStarting = false
    @Published var plan: SleepPlan?
    @Published var error: String?
    @Published var now = Date()
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init() {
        UserDefaults.standard.register(defaults: ["selectedMinutes": 20.0, "finishCurrentTrack": true])
        minutes = min(60, max(1, UserDefaults.standard.double(forKey: "selectedMinutes").rounded()))
        finishCurrentTrack = UserDefaults.standard.bool(forKey: "finishCurrentTrack")
        plan = TimerEngine.read()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    deinit {
        timer?.invalidate()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var isRunning: Bool { plan?.isActive == true }
    var isWaitingForTrack: Bool { plan?.status == "waitingForTrack" }
    var remaining: TimeInterval { max(0, (plan?.deadline ?? now).timeIntervalSince(now)) }
    var remainingText: String {
        let total = Int(remaining.rounded(.up))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
    var endsAtText: String {
        guard let deadline = plan?.deadline else { return "" }
        return deadline.formatted(date: .omitted, time: .shortened)
    }

    func refresh() {
        now = Date()
        plan = TimerEngine.read()
    }

    func start() {
        guard !isStarting else { return }
        error = nil
        isStarting = true
        let seconds = minutes * 60
        let finishTrack = finishCurrentTrack
        Task {
            do {
                guard let resources = Bundle.main.resourceURL else {
                    throw MoonfallError.message("后台计时组件缺失，请重新安装 Moonfall。")
                }
                plan = try await Task.detached {
                    try TimerEngine.start(seconds: seconds, workerExecutable: resources.appendingPathComponent("MoonfallWorker"), finishCurrentTrack: finishTrack, metadataScript: resources.appendingPathComponent("NowPlaying.js"))
                }.value
            } catch {
                self.error = error.localizedDescription
                refresh()
            }
            isStarting = false
        }
    }

    func cancel() {
        error = nil
        do { try TimerEngine.cancel(); refresh() }
        catch { self.error = error.localizedDescription }
    }

    func dismissStatus() {
        guard let plan, !plan.isActive else { return }
        self.plan = nil
    }
}

struct ContentView: View {
    @ObservedObject var model: TimerViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isEditingMinutes = false
    @State private var minuteEntry = "20"
    @FocusState private var minuteFieldFocused: Bool

    private let ink = Color(red: 0.12, green: 0.17, blue: 0.20)
    private let muted = Color(red: 0.48, green: 0.54, blue: 0.56)
    private let mint = Color(red: 0.10, green: 0.56, blue: 0.49)
    private let canvas = Color(red: 0.96, green: 0.97, blue: 0.95)

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, 25)

            Spacer(minLength: 14)

            if model.isRunning {
                activeTimer
            } else {
                setupTimer
            }

            Spacer(minLength: 14)
            footer
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
        }
        .background(canvas.ignoresSafeArea())
        .foregroundStyle(ink)
        .alert("无法开始计时", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("好", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(ink).frame(width: 36, height: 36)
                    Image(systemName: "moon.stars.fill").font(.system(size: 16, weight: .medium)).foregroundStyle(Color(red: 0.73, green: 0.91, blue: 0.83))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("MOONFALL").font(.system(size: 11, weight: .bold, design: .rounded)).tracking(1.5)
                    Text("音乐睡眠计时").font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(model.isRunning ? mint : muted.opacity(0.45)).frame(width: 6, height: 6)
                Text(model.isRunning ? "守候中" : "已就绪")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.white.opacity(0.75), in: Capsule())
        }
    }

    private var setupTimer: some View {
        VStack(spacing: 0) {
            Text("让音乐，轻轻落幕。")
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .tracking(-0.6)
            Text("为今晚设定一段安静的时间")
                .font(.system(size: 12)).foregroundStyle(muted).padding(.top, 7)

            ZStack {
                Circle().stroke(ink.opacity(0.055), lineWidth: 1).frame(width: 218, height: 218)
                Circle().trim(from: 0.08, to: 0.71).stroke(LinearGradient(colors: [mint.opacity(0.18), mint.opacity(0.72)], startPoint: .bottomLeading, endPoint: .topTrailing), style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: 218, height: 218).rotationEffect(.degrees(12))
                Circle().fill(mint).frame(width: 7, height: 7).offset(x: 78, y: -77)
                VStack(spacing: 2) {
                    Button {
                        minuteEntry = String(Int(model.minutes))
                        isEditingMinutes = true
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(Int(model.minutes))")
                                .font(.system(size: 68, weight: .light, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .identity : .numericText(value: model.minutes))
                                .fixedSize()
                                .padding(.horizontal, 10)
                                .frame(width: 168, height: 84)
                                .animation(reduceMotion ? nil : .interactiveSpring(response: 0.19, dampingFraction: 0.88), value: model.minutes)
                            HStack(spacing: 5) {
                                Text("分钟后结束播放")
                                Image(systemName: "pencil").font(.system(size: 9, weight: .medium))
                            }
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("计时时长，\(Int(model.minutes)) 分钟，点按编辑")
                    .help("输入 1–60 分钟的精确时长")
                    .popover(isPresented: $isEditingMinutes, arrowEdge: .bottom) { minuteEditor }
                }
            }
            .padding(.top, 28)
            .padding(.bottom, 21)

            HStack(spacing: 9) {
                ForEach([10.0, 15.0, 20.0, 30.0], id: \.self) { value in
                    Button { model.minutes = value } label: {
                        Text("\(Int(value)) 分钟")
                            .font(.system(size: 11, weight: model.minutes == value ? .semibold : .medium))
                            .foregroundStyle(model.minutes == value ? .white : muted)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(model.minutes == value ? ink : .white.opacity(0.78), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }

            Slider(value: $model.minutes, in: 1...60, step: 1)
                .tint(mint)
                .accessibilityLabel("计时时长，单位分钟")
                .accessibilityValue("\(Int(model.minutes)) 分钟")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: model.minutes = min(60, model.minutes + 1)
                    case .decrement: model.minutes = max(1, model.minutes - 1)
                    @unknown default: break
                    }
                }
                .padding(.horizontal, 3)
                .padding(.top, 20)

            HStack {
                Text("1 分钟"); Spacer(); Text("60 分钟")
            }
            .font(.system(size: 10, weight: .medium)).foregroundStyle(muted.opacity(0.8))
            .padding(.horizontal, 2).padding(.top, 3)

            Toggle(isOn: $model.finishCurrentTrack) {
                HStack(spacing: 7) {
                    Image(systemName: "music.note").font(.system(size: 11, weight: .medium)).foregroundStyle(mint)
                    Text("播完当前歌曲再退出").font(.system(size: 12, weight: .medium))
                }
            }
            .toggleStyle(.switch).controlSize(.small).tint(mint)
            .help("计时到点时，正在播放的歌曲会完整播完；已暂停则直接退出。")
            .padding(.top, 19)

            Button(action: model.start) {
                HStack(spacing: 9) {
                    Image(systemName: "moon.zzz.fill").font(.system(size: 13, weight: .medium))
                    Text(model.isStarting ? "正在准备…" : "开始睡眠计时").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(ink, in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain)
            .disabled(model.isStarting)
            .padding(.top, 17)

            if let plan = model.plan, !plan.isActive {
                HStack(spacing: 5) {
                    Image(systemName: plan.status == "completed" ? "checkmark.circle.fill" : "info.circle.fill")
                    Text(plan.detail)
                }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
                .padding(.top, 10).onTapGesture { model.dismissStatus() }
            }
        }
        .padding(.horizontal, 32)
    }

    private var activeTimer: some View {
        VStack(spacing: 0) {
            Text(model.isWaitingForTrack ? "让这一首，完整落幕。" : "今晚，安心入睡。")
                .font(.system(size: 23, weight: .semibold, design: .rounded)).tracking(-0.6)
            Text(model.isWaitingForTrack ? "计时已到 · 播完当前歌曲后退出" : "\(model.endsAtText) 到时\(model.plan?.finishCurrentTrack == true ? "，播完当前歌曲再退出" : "退出网易云音乐")")
                .font(.system(size: 12)).foregroundStyle(muted).padding(.top, 7)

            ZStack {
                Circle().stroke(ink.opacity(0.055), lineWidth: 5)
                Circle().trim(from: 0, to: progress).stroke(mint, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 5) {
                    if model.isWaitingForTrack {
                        Image(systemName: "music.note").font(.system(size: 34, weight: .light)).foregroundStyle(mint)
                        Text(model.plan?.waitingTrack?.title ?? "当前歌曲")
                            .font(.system(size: 14, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                            .frame(maxWidth: 160).padding(.top, 6)
                    } else {
                        Text(model.remainingText).font(.system(size: 41, weight: .light, design: .rounded)).monospacedDigit()
                            .fixedSize().padding(.horizontal, 6)
                        Text("剩余时间").font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                    }
                }
            }
            .frame(width: 214, height: 214).padding(.vertical, 32)

            HStack(spacing: 10) {
                Image(systemName: "sparkle").font(.system(size: 12, weight: .semibold)).foregroundStyle(mint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("防休眠已开启").font(.system(size: 12, weight: .semibold))
                    Text("屏幕可熄灭，请勿合盖或手动睡眠")
                        .font(.system(size: 10)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                Circle().fill(mint.opacity(0.12)).frame(width: 28, height: 28).overlay(Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(mint))
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .background(.white.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))

            Button(action: model.cancel) {
                Text("取消计时").font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
                    .frame(maxWidth: .infinity).frame(height: 42)
            }
            .buttonStyle(.plain).padding(.top, 8)
        }
        .padding(.horizontal, 32)
    }

    private var progress: CGFloat {
        guard let plan = model.plan else { return 0 }
        if model.isWaitingForTrack { return 1 }
        return CGFloat(min(1, max(0, model.remaining / max(1, plan.deadline.timeIntervalSince(plan.startedAt)))))
    }

    private var minuteEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("计时时长").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 10) {
                TextField("1–60", text: $minuteEntry)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 86)
                    .focused($minuteFieldFocused)
                    .onSubmit(commitMinutes)
                Text("分钟").font(.system(size: 12)).foregroundStyle(muted)
                Button("确定", action: commitMinutes)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validMinuteEntry == nil)
            }
            Text("1–60 分钟，支持键盘直接输入")
                .font(.system(size: 10)).foregroundStyle(muted)
        }
        .padding(18)
        .onAppear { minuteFieldFocused = true }
    }

    private var validMinuteEntry: Int? {
        guard let value = Int(minuteEntry.trimmingCharacters(in: .whitespaces)), (1...60).contains(value) else { return nil }
        return value
    }

    private func commitMinutes() {
        guard let value = validMinuteEntry else { return }
        model.minutes = Double(value)
        isEditingMinutes = false
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Rectangle().fill(ink.opacity(0.08)).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: "powerplug.fill").font(.system(size: 9))
                Text(model.isRunning ? "自动防休眠已启用 · 保持 Mac 接通电源" : "到时退出网易云音乐 · 无需安装额外组件")
                    .font(.system(size: 10, weight: .medium))
                Spacer()
                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.1")").font(.system(size: 9, weight: .medium, design: .monospaced)).opacity(0.65)
            }
            .foregroundStyle(muted)
            .padding(.top, 4)
        }
    }
}
