import AppKit
import QuartzCore
import SwiftUI

struct MinuteWheel: View {
    @Binding var minutes: Double
    @State private var position: Double

    init(minutes: Binding<Double>) {
        _minutes = minutes
        _position = State(initialValue: minutes.wrappedValue)
    }

    var body: some View {
        GeometryReader { geometry in
            let centerX = geometry.size.width / 2
            let centerY = geometry.size.height / 2
            let middle = Int(position.rounded())

            ZStack {
                CloudFluidView(position: position)
                    .frame(width: geometry.size.width + 48, height: geometry.size.height + 40)
                    .position(x: centerX, y: centerY)
                    .allowsHitTesting(false)

                ZStack {
                    ForEach(max(1, middle - 3)...min(1440, middle + 3), id: \.self) { minute in
                        WheelNumeral(minute: minute, distance: abs(Double(minute) - position))
                            .position(x: centerX, y: centerY + (Double(minute) - position) * 59)
                    }
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white, location: 0.18), .init(color: .white, location: 0.82), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay {
                MinuteWheelInput(minutes: $minutes, position: $position)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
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

private struct WheelNumeral: View {
    let minute: Int
    let distance: Double

    var body: some View {
        let emphasis = exp(-distance * distance * 2.8)
        let opacity = min(1, 0.12 + emphasis * 0.88 + max(0, 1 - distance / 3) * 0.16)
        Text("\(minute)")
            .font(.system(size: 82, weight: .light, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(MoonfallPalette.text.opacity(opacity))
            .fixedSize()
            .scaleEffect(0.25 + emphasis * 0.75)
            .shadow(color: MoonfallPalette.canvas.opacity(0.8), radius: 8)
            .shadow(color: MoonfallPalette.accent.opacity(emphasis * 0.22), radius: 16)
    }
}

// Position is continuous during input. The selected duration stays on whole minutes.
struct MinuteWheelMotion {
    private(set) var position: Double
    private(set) var velocity = 0.0
    private var snapTarget: Double?
    var isMoving: Bool { velocity != 0 || snapTarget != nil }

    init(position: Double) {
        self.position = min(1440, max(1, position))
    }

    mutating func move(to value: Double) {
        position = min(1440, max(1, value))
        velocity = 0
        snapTarget = nil
    }

    mutating func release(velocity: Double) {
        self.velocity = min(180, max(-180, velocity))
        snapTarget = abs(self.velocity) < 4 ? position.rounded() : nil
    }

    mutating func snap() {
        velocity = 0
        snapTarget = position.rounded()
    }

    mutating func advance(by elapsed: Double) {
        let timestep = min(0.05, max(0, elapsed))
        if let target = snapTarget {
            // Exact critically damped spring, independent of display refresh rate.
            let frequency = 24.0
            let offset = position - target
            let coefficient = velocity + frequency * offset
            let decay = exp(-frequency * timestep)
            position = target + (offset + coefficient * timestep) * decay
            velocity = (velocity - frequency * coefficient * timestep) * decay
            if abs(position - target) < 0.002 && abs(velocity) < 0.03 {
                move(to: target)
            }
            return
        }

        let friction = 2.7
        let decay = exp(-friction * timestep)
        let nextPosition = position + velocity * (1 - decay) / friction
        position = min(1440, max(1, nextPosition))
        velocity *= decay
        if position != nextPosition || abs(velocity) < 3 {
            snap()
        }
    }
}

private struct MinuteWheelInput: NSViewRepresentable {
    @Binding var minutes: Double
    @Binding var position: Double

    func makeNSView(context: Context) -> MinuteWheelInputView {
        let view = MinuteWheelInputView()
        view.synchronize(with: minutes)
        return view
    }

    func updateNSView(_ view: MinuteWheelInputView, context: Context) {
        view.onPositionChange = { value in
            position = value
            let selection = value.rounded()
            if minutes != selection { minutes = selection }
        }
        view.synchronize(with: minutes)
    }

    static func dismantleNSView(_ view: MinuteWheelInputView, coordinator: ()) {
        view.cancelInteraction()
        view.onPositionChange = nil
    }
}

private final class MinuteWheelInputView: NSView {
    var onPositionChange: ((Double) -> Void)?

    private let pointsPerMinute = 12.0
    private var motion = MinuteWheelMotion(position: 20)
    private var publishedMinute = 20.0
    private var lastDragY = 0.0
    private var lastDragTime = 0.0
    private var dragVelocity = 0.0
    private var isDragging = false
    private var isScrolling = false
    private var scrollEndTimer: Timer?
    private var animationLink: CADisplayLink?
    private var animationTimestamp = 0.0
    private lazy var animationTarget = WheelDisplayLinkTarget(view: self)

    override var acceptsFirstResponder: Bool { true }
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

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelInteraction() }
        super.viewWillMove(toWindow: newWindow)
    }

    func synchronize(with minutes: Double) {
        guard minutes != publishedMinute else { return }
        cancelInteraction()
        motion.move(to: minutes)
        publishedMinute = minutes
        // SwiftUI updates this NSView while rendering. Publish on the next turn.
        DispatchQueue.main.async { [weak self] in self?.publishPosition() }
    }

    func cancelInteraction() {
        animationLink?.invalidate()
        animationLink = nil
        scrollEndTimer?.invalidate()
        scrollEndTimer = nil
        isDragging = false
        isScrolling = false
        motion.move(to: motion.position)
    }

    override func mouseDown(with event: NSEvent) {
        cancelInteraction()
        isDragging = true
        window?.makeFirstResponder(self)
        lastDragY = Double(convert(event.locationInWindow, from: nil).y)
        lastDragTime = event.timestamp
        dragVelocity = 0
        window?.invalidateCursorRects(for: self)
    }

    override func mouseDragged(with event: NSEvent) {
        let currentY = Double(convert(event.locationInWindow, from: nil).y)
        let elapsed = max(0.001, event.timestamp - lastDragTime)
        let delta = currentY - lastDragY
        // Slow movements retain precision. Fast sweeps cover a wider range.
        let speed = abs(delta) / elapsed
        let gain = 1 + min(1.2, max(0, (speed - 250) / 1100))
        let displacement = delta / pointsPerMinute * gain
        let smoothing = 1 - exp(-elapsed * 28)
        dragVelocity += (displacement / elapsed - dragVelocity) * smoothing
        motion.move(to: motion.position + displacement)
        lastDragY = currentY
        lastDragTime = event.timestamp
        publishPosition()
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        // Holding still before release removes stale momentum.
        let pause = max(0, event.timestamp - lastDragTime - 0.045)
        motion.release(velocity: dragVelocity * exp(-pause * 24))
        startAnimation()
        window?.invalidateCursorRects(for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        if isDragging { return }
        animationLink?.invalidate()
        animationLink = nil
        isScrolling = true
        scrollEndTimer?.invalidate()
        let delta = event.hasPreciseScrollingDeltas
            ? Double(event.scrollingDeltaY) / pointsPerMinute
            : Double(event.deltaY)
        motion.move(to: motion.position + delta)
        publishPosition()

        // macOS supplies trackpad momentum. Snap only after its event stream ends.
        let timer = Timer(timeInterval: 0.12, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.isScrolling = false
            self.motion.snap()
            self.startAnimation()
        }
        scrollEndTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func keyDown(with event: NSEvent) {
        let change: Double
        switch event.keyCode {
        case 126: change = 1
        case 125: change = -1
        default: super.keyDown(with: event); return
        }
        cancelInteraction()
        motion.move(to: motion.position.rounded() + change)
        publishPosition()
    }

    private func publishPosition() {
        publishedMinute = motion.position.rounded()
        onPositionChange?(motion.position)
    }

    private func startAnimation() {
        animationLink?.invalidate()
        animationTimestamp = 0
        let link = displayLink(target: animationTarget, selector: #selector(WheelDisplayLinkTarget.advance(_:)))
        animationLink = link
        link.add(to: .main, forMode: .common)
    }

    fileprivate func advanceAnimation(_ link: CADisplayLink) {
        let elapsed = animationTimestamp == 0 ? link.duration : link.timestamp - animationTimestamp
        animationTimestamp = link.timestamp
        motion.advance(by: elapsed)
        publishPosition()
        if !motion.isMoving {
            animationLink?.invalidate()
            animationLink = nil
        }
    }
}

private final class WheelDisplayLinkTarget: NSObject {
    weak var view: MinuteWheelInputView?

    init(view: MinuteWheelInputView) { self.view = view }

    @objc func advance(_ link: CADisplayLink) {
        view?.advanceAnimation(link)
    }
}
