import AppKit
import Metal
import MetalKit
import SwiftUI

struct CloudFluidView: NSViewRepresentable {
    let position: Double

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        guard let device = MTLCreateSystemDefaultDevice() else {
            let view = MTKView(frame: .zero)
            view.isHidden = true
            return view
        }

        let view = MTKView(frame: .zero, device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.wantsLayer = true
        view.layer?.isOpaque = false
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false

        do {
            let renderer = try MoonfallCloudRenderer(device: device)
            context.coordinator.renderer = renderer
            view.delegate = renderer
        } catch {
            view.isHidden = true
            NSLog("Moonfall cloud renderer unavailable: %@", error.localizedDescription)
        }

        context.coordinator.lastPosition = position
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        guard let renderer = context.coordinator.renderer else { return }
        if let previous = context.coordinator.lastPosition {
            renderer.addImpulse(for: position - previous)
        }
        context.coordinator.lastPosition = position
    }

    final class Coordinator {
        fileprivate var renderer: MoonfallCloudRenderer?
        var lastPosition: Double?
    }
}

private enum CloudFluidError: Error {
    case missingShader
    case missingFunction(String)
    case unableToCreateTexture
}

private struct VelocityStepUniforms {
    var timestep: Float
    var impulse: Float
    var simulationTime: Float
}

private final class MoonfallCloudRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let simulationWidth = 224
    private let simulationHeight = 176
    private let computePipelines: [String: MTLComputePipelineState]
    private let renderPipeline: MTLRenderPipelineState

    private var velocityA: MTLTexture
    private var velocityB: MTLTexture
    private var densityA: MTLTexture
    private var densityB: MTLTexture
    private var divergence: MTLTexture
    private var curl: MTLTexture
    private var pressureA: MTLTexture
    private var pressureB: MTLTexture
    private var simulationTime: Float = 0
    private var activeImpulse: Float = 0
    private var pendingImpulse: Float = 0
    private let impulseLock = NSLock()

    init(device: MTLDevice) throws {
        self.device = device
        guard let commandQueue = device.makeCommandQueue() else {
            throw CloudFluidError.missingShader
        }
        self.commandQueue = commandQueue

        guard let shaderURL = Bundle.main.url(forResource: "CloudFluid", withExtension: "metal") else {
            throw CloudFluidError.missingShader
        }
        let shaderSource = try String(contentsOf: shaderURL, encoding: .utf8)
        let library = try device.makeLibrary(source: shaderSource, options: nil)

        var computePipelines: [String: MTLComputePipelineState] = [:]
        let computeFunctions = [
            "initializeCloud", "clearField", "advectVelocity", "calculateCurl",
            "confineVorticity", "calculateDivergence", "solvePressure",
            "projectVelocity", "advectDensity"
        ]
        for name in computeFunctions {
            guard let function = library.makeFunction(name: name) else {
                throw CloudFluidError.missingFunction(name)
            }
            computePipelines[name] = try device.makeComputePipelineState(function: function)
        }
        self.computePipelines = computePipelines

        guard let vertex = library.makeFunction(name: "cloudVertex"),
              let fragment = library.makeFunction(name: "cloudFragment") else {
            throw CloudFluidError.missingFunction("cloud render")
        }
        let renderDescriptor = MTLRenderPipelineDescriptor()
        renderDescriptor.vertexFunction = vertex
        renderDescriptor.fragmentFunction = fragment
        renderDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        renderDescriptor.colorAttachments[0].isBlendingEnabled = true
        renderDescriptor.colorAttachments[0].rgbBlendOperation = .add
        renderDescriptor.colorAttachments[0].alphaBlendOperation = .add
        renderDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        renderDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        renderDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        renderDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        self.renderPipeline = try device.makeRenderPipelineState(descriptor: renderDescriptor)

        guard let velocityA = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .rg16Float),
              let velocityB = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .rg16Float),
              let densityA = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .rgba16Float),
              let densityB = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .rgba16Float),
              let divergence = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .r16Float),
              let curl = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .r16Float),
              let pressureA = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .r16Float),
              let pressureB = Self.makeTexture(device: device, width: simulationWidth, height: simulationHeight, format: .r16Float) else {
            throw CloudFluidError.unableToCreateTexture
        }
        self.velocityA = velocityA
        self.velocityB = velocityB
        self.densityA = densityA
        self.densityB = densityB
        self.divergence = divergence
        self.curl = curl
        self.pressureA = pressureA
        self.pressureB = pressureB

        super.init()
        initializeFields()
        NSLog("Moonfall cloud renderer initialized at %dx%d", simulationWidth, simulationHeight)
    }

    func addImpulse(for positionChange: Double) {
        guard abs(positionChange) > 0.0001 else { return }
        impulseLock.lock()
        pendingImpulse = min(8, max(-8, pendingImpulse + Float(positionChange)))
        impulseLock.unlock()
    }

    func draw(in view: MTKView) {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        activeImpulse = activeImpulse * 0.96 + takePendingImpulse()
        let impulse = activeImpulse
        let timestep: Float = 1.0 / 60.0

        encode("advectVelocity", in: commandBuffer) { encoder in
            encoder.setTexture(self.velocityB, index: 0)
            encoder.setTexture(self.velocityA, index: 1)
            var uniforms = VelocityStepUniforms(timestep: timestep, impulse: impulse, simulationTime: self.simulationTime)
            encoder.setBytes(&uniforms, length: MemoryLayout<VelocityStepUniforms>.stride, index: 0)
        }
        encode("calculateCurl", in: commandBuffer) { encoder in
            encoder.setTexture(self.curl, index: 0)
            encoder.setTexture(self.velocityB, index: 1)
        }
        encode("confineVorticity", in: commandBuffer) { encoder in
            encoder.setTexture(self.velocityA, index: 0)
            encoder.setTexture(self.velocityB, index: 1)
            encoder.setTexture(self.curl, index: 2)
            var timestep = timestep
            encoder.setBytes(&timestep, length: MemoryLayout<Float>.size, index: 0)
        }
        encode("calculateDivergence", in: commandBuffer) { encoder in
            encoder.setTexture(self.divergence, index: 0)
            encoder.setTexture(self.velocityA, index: 1)
        }

        var pressureSource = pressureA
        var pressureDestination = pressureB
        for _ in 0..<20 {
            encode("solvePressure", in: commandBuffer) { encoder in
                encoder.setTexture(pressureDestination, index: 0)
                encoder.setTexture(pressureSource, index: 1)
                encoder.setTexture(self.divergence, index: 2)
            }
            swap(&pressureSource, &pressureDestination)
        }

        encode("projectVelocity", in: commandBuffer) { encoder in
            encoder.setTexture(self.velocityB, index: 0)
            encoder.setTexture(self.velocityA, index: 1)
            encoder.setTexture(pressureSource, index: 2)
            var uniforms = VelocityStepUniforms(timestep: timestep, impulse: impulse, simulationTime: self.simulationTime)
            encoder.setBytes(&uniforms, length: MemoryLayout<VelocityStepUniforms>.stride, index: 0)
        }
        encode("advectDensity", in: commandBuffer) { encoder in
            encoder.setTexture(self.densityB, index: 0)
            encoder.setTexture(self.densityA, index: 1)
            encoder.setTexture(self.velocityB, index: 2)
            var timestep = timestep
            encoder.setBytes(&timestep, length: MemoryLayout<Float>.size, index: 0)
        }

        if let renderPass = view.currentRenderPassDescriptor,
           let drawable = view.currentDrawable,
           let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) {
            encoder.setRenderPipelineState(renderPipeline)
            encoder.setFragmentTexture(densityB, index: 0)
            var renderTime = simulationTime
            encoder.setFragmentBytes(&renderTime, length: MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commandBuffer.present(drawable)
        }

        commandBuffer.addCompletedHandler { buffer in
            if buffer.status == .error {
                NSLog("Moonfall cloud frame failed: %@", buffer.error?.localizedDescription ?? "unknown Metal error")
            }
        }
        commandBuffer.commit()
        simulationTime += timestep
        swap(&velocityA, &velocityB)
        swap(&densityA, &densityB)
        pressureA = pressureSource
        pressureB = pressureDestination
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func initializeFields() {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        encode("initializeCloud", in: commandBuffer) { encoder in
            encoder.setTexture(self.densityA, index: 0)
            encoder.setTexture(self.velocityA, index: 1)
        }
        for field in [divergence, curl, pressureA, pressureB] {
            encode("clearField", in: commandBuffer) { encoder in
                encoder.setTexture(field, index: 0)
            }
        }
        commandBuffer.commit()
    }

    private func encode(_ name: String, in commandBuffer: MTLCommandBuffer, configure: (MTLComputeCommandEncoder) -> Void) {
        guard let pipeline = computePipelines[name], let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(pipeline)
        configure(encoder)
        let groupSize = MTLSize(width: 8, height: 8, depth: 1)
        let gridSize = MTLSize(width: simulationWidth, height: simulationHeight, depth: 1)
        encoder.dispatchThreads(gridSize, threadsPerThreadgroup: groupSize)
        encoder.endEncoding()
    }

    private func takePendingImpulse() -> Float {
        impulseLock.lock()
        defer { impulseLock.unlock() }
        let impulse = pendingImpulse
        pendingImpulse = 0
        return impulse
    }

    private static func makeTexture(device: MTLDevice, width: Int, height: Int, format: MTLPixelFormat) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }
}
