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

struct ContentView: View {
    @ObservedObject var model: TimerViewModel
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

            VStack(spacing: 0) {
                MinuteWheel(minutes: $model.minutes)
                    .frame(height: 190)
                HStack(spacing: 5) {
                    Text("分钟后结束播放")
                    Button {
                        minuteEntry = String(Int(model.minutes))
                        isEditingMinutes = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(muted)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel("输入计时时长")
                    .help("输入 1–1,440 分钟的精确时长，最多 24 小时")
                    .popover(isPresented: $isEditingMinutes, arrowEdge: .bottom) { minuteEditor }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(muted)
            }
            .padding(.top, 22)
            .padding(.bottom, 16)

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

            Text("上下滑动调整 · 每格 1 分钟")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(muted.opacity(0.8))
                .padding(.top, 8)

            Toggle(isOn: $model.finishCurrentTrack) {
                HStack(spacing: 7) {
                    Image(systemName: "music.note").font(.system(size: 11, weight: .medium)).foregroundStyle(mint)
                    Text("播完当前歌曲再退出").font(.system(size: 12, weight: .medium))
                }
            }
            .toggleStyle(.switch).controlSize(.small).tint(mint)
            .help("计时到点时，正在播放的歌曲会完整播完；已暂停则直接退出。")
            .padding(.top, 12)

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
                TextField("分钟", text: $minuteEntry)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 86)
                    .focused($minuteFieldFocused)
                    .onSubmit(commitMinutes)
                Text("分钟").font(.system(size: 12)).foregroundStyle(muted)
                Button("确定", action: commitMinutes)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validMinuteEntry == nil)
            }
            Text("支持超过 60 分钟的自定义时长，最长 24 小时")
                .font(.system(size: 10)).foregroundStyle(muted)
        }
        .padding(18)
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

private struct MinuteWheel: View {
    @Binding var minutes: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let rowHeight = 38.0

    var body: some View {
        let centerMinute = Int(minutes.rounded())

        ZStack {
            CloudFluidView(minute: Int(minutes))
                .frame(width: 282, height: 190)
                .allowsHitTesting(false)

            ForEach(-2...2, id: \.self) { offset in
                let minute = centerMinute + offset
                if (1...1440).contains(minute) {
                    let distance = abs(Double(minute) - minutes)
                    Text("\(minute)")
                        .font(.system(size: distance < 0.5 ? 68 : 19, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.12, green: 0.17, blue: 0.20).opacity(max(0.08, 1 - distance * 0.29)))
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .fixedSize()
                        .position(x: 141, y: CGFloat(95 + (Double(minute) - minutes) * rowHeight))
                        .animation(reduceMotion ? nil : .interactiveSpring(response: 0.2, dampingFraction: 0.88), value: minutes)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .overlay {
            MinuteWheelInput(minutes: $minutes)
                .frame(width: 282, height: 190)
                .accessibilityHidden(true)
        }
        .accessibilityElement()
        .accessibilityLabel("计时时长，单位分钟")
        .accessibilityValue("\(Int(minutes)) 分钟")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: minutes = min(1440, minutes + 1)
            case .decrement: minutes = max(1, minutes - 1)
            @unknown default: break
            }
        }
    }
}

private struct MinuteWheelInput: NSViewRepresentable {
    @Binding var minutes: Double

    func makeCoordinator() -> Coordinator {
        Coordinator(binding: $minutes)
    }

    func makeNSView(context: Context) -> MinuteWheelInputView {
        let view = MinuteWheelInputView()
        view.onValueChange = { [weak coordinator = context.coordinator] value in
            coordinator?.binding.wrappedValue = value
        }
        view.synchronize(with: minutes)
        return view
    }

    func updateNSView(_ view: MinuteWheelInputView, context: Context) {
        context.coordinator.binding = $minutes
        view.onValueChange = { [weak coordinator = context.coordinator] value in
            coordinator?.binding.wrappedValue = value
        }
        view.synchronize(with: minutes)
    }

    final class Coordinator {
        var binding: Binding<Double>

        init(binding: Binding<Double>) {
            self.binding = binding
        }
    }
}

private final class MinuteWheelInputView: NSView {
    var onValueChange: ((Double) -> Void)?

    private let pointsPerMinute = 38.0
    private var selectedMinute = 20.0
    private var interactionValue = 20.0
    private var dragStartMinute = 20.0
    private var dragStartY = 0.0
    private var lastDragY = 0.0
    private var lastDragTime = 0.0
    private var dragVelocity = 0.0
    private var isDragging = false
    private var isScrolling = false
    private var scrollEndTimer: Timer?

    override var acceptsFirstResponder: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func synchronize(with minutes: Double) {
        guard !isDragging && !isScrolling else { return }
        selectedMinute = minutes
        interactionValue = minutes
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        isScrolling = false
        scrollEndTimer?.invalidate()
        dragStartMinute = selectedMinute
        dragStartY = Double(convert(event.locationInWindow, from: nil).y)
        lastDragY = dragStartY
        lastDragTime = event.timestamp
        dragVelocity = 0
    }

    override func mouseDragged(with event: NSEvent) {
        let currentY = Double(convert(event.locationInWindow, from: nil).y)
        let elapsed = max(0.001, event.timestamp - lastDragTime)
        dragVelocity = (currentY - lastDragY) / elapsed
        lastDragY = currentY
        lastDragTime = event.timestamp
        setInteractionValue(dragStartMinute + (currentY - dragStartY) / pointsPerMinute)
    }

    override func mouseUp(with event: NSEvent) {
        let momentum = min(2, max(-2, dragVelocity * 0.12 / pointsPerMinute))
        setInteractionValue(interactionValue + momentum)
        isDragging = false
        interactionValue = selectedMinute
    }

    override func scrollWheel(with event: NSEvent) {
        if !isScrolling {
            interactionValue = selectedMinute
            isScrolling = true
        }

        let delta = event.hasPreciseScrollingDeltas
            ? Double(event.scrollingDeltaY)
            : Double(event.deltaY) * pointsPerMinute
        setInteractionValue(interactionValue + delta / pointsPerMinute)
        scheduleScrollEnd()
    }

    private func setInteractionValue(_ value: Double) {
        interactionValue = min(1440, max(1, value))
        let minute = interactionValue.rounded()
        guard minute != selectedMinute else { return }
        selectedMinute = minute
        onValueChange?(minute)
    }

    private func scheduleScrollEnd() {
        scrollEndTimer?.invalidate()
        scrollEndTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.isScrolling = false
            self.interactionValue = self.selectedMinute
        }
    }
}
