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
        let hostingView = NSHostingView(rootView: ContentView(model: model).frame(width: 430, height: 730).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 730), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        // Swift owns this reusable window, including while it is closed.
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("moonfall.main")
        window.title = "Moonfall"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(red: 0.035, green: 0.043, blue: 0.078, alpha: 1)
        // A drag inside the time picker must never move the whole application window.
        window.isMovableByWindowBackground = false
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
        minutes = min(1440, max(1, UserDefaults.standard.double(forKey: "selectedMinutes").rounded()))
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

enum MoonfallPalette {
    static let canvas = Color(red: 0.035, green: 0.043, blue: 0.078)
    static let text = Color(red: 0.94, green: 0.95, blue: 1.0)
    static let muted = Color(red: 0.59, green: 0.62, blue: 0.73)
    static let accent = Color(red: 0.72, green: 0.75, blue: 1.0)
}

struct ContentView: View {
    @ObservedObject var model: TimerViewModel
    @State private var isEditingMinutes = false
    @State private var minuteEntry = "20"
    @FocusState private var minuteFieldFocused: Bool

    private let ink = MoonfallPalette.text
    private let muted = MoonfallPalette.muted
    private let accent = MoonfallPalette.accent

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 30).padding(.top, 23)
            Spacer(minLength: 14)
            if model.isRunning {
                activeTimer
            } else {
                setupTimer
            }
            Spacer(minLength: 14)
            footer.padding(.horizontal, 30).padding(.bottom, 20)
        }
        .background {
            MoonfallPalette.canvas.ignoresSafeArea()
                .overlay {
                    RadialGradient(colors: [Color(red: 0.19, green: 0.14, blue: 0.39).opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.4), startRadius: 8, endRadius: 265)
                }
        }
        .foregroundStyle(ink)
        .alert("无法开始计时", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("好", role: .cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(accent)
                .frame(width: 32, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("MOONFALL")
                    .font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(2)
                Text("音乐睡眠计时").font(.system(size: 10)).foregroundStyle(muted)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(model.isRunning ? accent : muted.opacity(0.6)).frame(width: 4, height: 4)
                Text(model.isRunning ? "守候中" : "已就绪").font(.system(size: 10))
            }
            .foregroundStyle(muted)
        }
    }

    private var setupTimer: some View {
        VStack(spacing: 0) {
            Text("让音乐，轻轻落幕。")
                .font(.system(size: 23, weight: .medium, design: .rounded)).tracking(-0.5)
            Text("为今晚设定一段安静的时间")
                .font(.system(size: 12)).foregroundStyle(muted).padding(.top, 8)

            MinuteWheel(minutes: $model.minutes)
                .frame(height: 242)
                .padding(.top, 8)

            Button {
                minuteEntry = String(Int(model.minutes))
                isEditingMinutes = true
            } label: {
                HStack(spacing: 7) {
                    Text("分钟后结束播放").font(.system(size: 12))
                    Image(systemName: "pencil").font(.system(size: 9, weight: .medium))
                }
                .foregroundStyle(muted)
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityLabel("输入计时时长")
            .help("输入 1–1,440 分钟的精确时长，最多 24 小时")
            .popover(isPresented: $isEditingMinutes, arrowEdge: .bottom) { minuteEditor }

            HStack(spacing: 10) {
                ForEach([10.0, 15.0, 20.0, 30.0], id: \.self) { value in
                    Button { model.minutes = value } label: {
                        Text("\(Int(value)) 分钟")
                            .font(.system(size: 11, weight: model.minutes == value ? .semibold : .regular))
                            .foregroundStyle(model.minutes == value ? ink : muted)
                            .frame(width: 70, height: 34)
                            .background(model.minutes == value ? accent.opacity(0.14) : .white.opacity(0.035), in: Capsule())
                            .overlay(Capsule().stroke(model.minutes == value ? accent.opacity(0.35) : .white.opacity(0.065), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 14)

            Text("上下轻扫调节 · 每格 1 分钟")
                .font(.system(size: 10)).foregroundStyle(muted.opacity(0.85)).padding(.top, 10)

            Toggle(isOn: $model.finishCurrentTrack) {
                HStack(spacing: 8) {
                    Image(systemName: "music.note").font(.system(size: 12)).foregroundStyle(accent)
                    Text("播完当前歌曲再退出").font(.system(size: 12))
                }
            }
            .toggleStyle(.switch).controlSize(.small).tint(accent)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14).padding(.vertical, 13)
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.055), lineWidth: 1))
            .help("计时到点时，正在播放的歌曲会完整播完；已暂停则直接退出。")
            .padding(.top, 19)

            Button(action: model.start) {
                HStack(spacing: 9) {
                    Image(systemName: "moon.zzz.fill").font(.system(size: 13))
                    Text(model.isStarting ? "正在准备…" : "开始睡眠计时").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(MoonfallPalette.canvas)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(LinearGradient(colors: [Color(red: 0.84, green: 0.85, blue: 1.0), accent], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(model.isStarting)
            .padding(.top, 15)

            if let plan = model.plan, !plan.isActive {
                HStack(spacing: 5) {
                    Image(systemName: plan.status == "completed" ? "checkmark.circle" : "info.circle")
                    Text(plan.detail)
                }
                .font(.system(size: 10)).foregroundStyle(muted)
                .padding(.top, 12).onTapGesture { model.dismissStatus() }
            }
        }
        .padding(.horizontal, 32)
    }

    private var activeTimer: some View {
        VStack(spacing: 0) {
            Text(model.isWaitingForTrack ? "让这一首，完整落幕。" : "今晚，安心入睡。")
                .font(.system(size: 23, weight: .medium, design: .rounded)).tracking(-0.5)
            Text(model.isWaitingForTrack ? "计时已到 · 播完当前歌曲后退出" : "\(model.endsAtText) 到时\(model.plan?.finishCurrentTrack == true ? "，播完当前歌曲再退出" : "退出网易云音乐")")
                .font(.system(size: 12)).foregroundStyle(muted).padding(.top, 8)

            ZStack {
                VStack(spacing: 12) {
                    if model.isWaitingForTrack {
                        Image(systemName: "music.note").font(.system(size: 35, weight: .light)).foregroundStyle(accent)
                        Text(model.plan?.waitingTrack?.title ?? "当前歌曲")
                            .font(.system(size: 15, weight: .medium)).lineLimit(2)
                            .multilineTextAlignment(.center).frame(maxWidth: 240)
                    } else {
                        Text(model.remainingText)
                            .font(.system(size: 46, weight: .light, design: .rounded)).monospacedDigit()
                            .minimumScaleFactor(0.75).lineLimit(1)
                        Text("剩余时间").font(.system(size: 11)).foregroundStyle(muted)
                    }
                }
                .shadow(color: MoonfallPalette.canvas.opacity(0.7), radius: 10)
            }
            .frame(maxWidth: .infinity).frame(height: 260)
            .background {
                CloudFluidView(position: 0)
                    .frame(width: 400, height: 260)
                    .allowsHitTesting(false)
            }
            .padding(.top, 20)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.08))
                    Capsule().fill(accent.opacity(0.65)).frame(width: geometry.size.width * progress)
                }
            }
            .frame(width: 150, height: 2).padding(.bottom, 32)

            HStack(spacing: 10) {
                Image(systemName: "sparkle").font(.system(size: 13)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("防休眠已开启").font(.system(size: 12, weight: .medium))
                    Text("屏幕可熄灭，请勿合盖或手动睡眠").font(.system(size: 10)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark").font(.system(size: 11)).foregroundStyle(accent)
            }
            .padding(15)
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.055), lineWidth: 1))

            Button(action: model.cancel) {
                Text("取消计时").font(.system(size: 12)).foregroundStyle(muted)
                    .frame(maxWidth: .infinity).frame(height: 42)
            }
            .buttonStyle(.plain).padding(.top, 12)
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
                TextField("分钟", text: $minuteEntry)
                    .textFieldStyle(.plain)
                    .padding(8)
                    .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
                    .frame(width: 86)
                    .focused($minuteFieldFocused)
                    .focusEffectDisabled()
                    .onSubmit(commitMinutes)
                Text("分钟").font(.system(size: 12)).foregroundStyle(muted)
                Button("确定", action: commitMinutes)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validMinuteEntry == nil)
            }
            Text("1–1,440 分钟，最长 24 小时").font(.system(size: 10)).foregroundStyle(muted)
        }
        .padding(18)
        .preferredColorScheme(.dark)
        .onAppear { minuteFieldFocused = true }
    }

    private var validMinuteEntry: Int? {
        guard let value = Int(minuteEntry.trimmingCharacters(in: .whitespaces)), (1...1440).contains(value) else { return nil }
        return value
    }

    private func commitMinutes() {
        guard let value = validMinuteEntry else { return }
        model.minutes = Double(value)
        isEditingMinutes = false
    }

    private var footer: some View {
        VStack(spacing: 12) {
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            HStack(spacing: 6) {
                Image(systemName: "powerplug").font(.system(size: 10))
                Text(model.isRunning ? "自动防休眠已启用 · 保持 Mac 接通电源" : "到时退出网易云音乐")
                    .font(.system(size: 10))
                Spacer()
                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1")")
                    .font(.system(size: 9, design: .monospaced)).opacity(0.65)
            }
            .foregroundStyle(muted.opacity(0.85))
        }
    }
}
