import MetalKit
import OSLog
import SwiftUI
import UndertoneCore

/// A voice as a body: a sphere that the 192 numbers of its voiceprint push out and dig in, engraved with fine threads of light. A thread
/// is thick where the light falls and almost gone in the shade, as on a banknote: one colour, no gradient. Seen from above its
/// first pole, so the threads are rings round a centre. The Mac's GPU sculpts it anew for every picture, straight from the numbers.
@MainActor
final class Sculptor {
    static let shared = Sculptor()

    /// The same fields, in the same order, as `Scene` in the shader.
    struct Scene {
        var form: Float = 0, time: Float = 0, level: Float = 0, spin: Float = 0.4
        var tilt: Float = 0.95, threads: Float = 64, light: Float = 1, scale: Float = 1
        var columns: UInt32 = 0, rows: UInt32 = 0
        /// 1 on light paper: ink, thick in the shade, instead of threads of light.
        var turned: Float = 0
        /// How much a voice bends the calm sphere, 0...1.
        var swell: Float = 0
    }

    private struct Mesh { let columns: Int, rows: Int, count: Int, indices: MTLBuffer }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let fine: Mesh
    private let small: Mesh

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let pipeline = MTLRenderPipelineDescriptor()
        // Compiled here, once and in a moment: a .metal file would need another tool in the build.
        let library: MTLLibrary
        do { library = try device.makeLibrary(source: Self.shader, options: nil) } catch {
            Logger(subsystem: "Undertone", category: "sculpture").error("Shader not compiled: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        pipeline.vertexFunction = library.makeFunction(name: "sculpt")
        pipeline.fragmentFunction = library.makeFunction(name: "engrave")
        pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline.depthAttachmentPixelFormat = .depth32Float
        pipeline.rasterSampleCount = 4
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .less
        depth.isDepthWriteEnabled = true
        guard let state = try? device.makeRenderPipelineState(descriptor: pipeline), let test = device.makeDepthStencilState(descriptor: depth),
              let fine = Self.mesh(240, 180, device), let small = Self.mesh(128, 96, device) else { return nil }
        (self.device, self.queue, self.pipeline, self.depth, self.fine, self.small) = (device, queue, state, test, fine, small)
    }

    private static func mesh(_ columns: Int, _ rows: Int, _ device: MTLDevice) -> Mesh? {
        var indices: [UInt32] = []
        indices.reserveCapacity(columns * rows * 6)
        for row in 0..<rows {
            for column in 0..<columns {
                let a = UInt32(row * (columns + 1) + column), b = a + UInt32(columns) + 1
                indices += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        return device.makeBuffer(bytes: indices, length: indices.count * 4).map { Mesh(columns: columns, rows: rows, count: indices.count, indices: $0) }
    }

    /// `numbers`: 192, or none for the calm sphere.
    func draw(_ scene: Scene, numbers: [Float], in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let points = Float(view.bounds.width)
        let mesh = points > 150 ? fine : small
        var scene = scene
        // Fewer and thicker on a small body, so they stay threads and never turn into grey.
        // At least five of the screen's pixels from one to the next where they face us: closer they break into steps.
        // A large one has room for more, but its threads close up towards the edge: there are fewer than would fit.
        let pixels = points * Float(view.window?.backingScaleFactor ?? 2)
        scene.threads = min(3.6 * points.squareRoot(), points / 2.7, pixels / 4.6, 2.55 * pixels.squareRoot())
        (scene.columns, scene.rows) = (UInt32(mesh.columns), UInt32(mesh.rows))
        let bumps = Voiceprint.places.enumerated().map { SIMD4<Float>($1, numbers.isEmpty ? 0 : numbers[$0]) }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setVertexBytes(bumps, length: MemoryLayout<SIMD4<Float>>.stride * bumps.count, index: 1)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.count, indexType: .uint32, indexBuffer: mesh.indices, indexBufferOffset: 0)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Scene { float form, time, level, spin, tilt, threads, light, scale; uint columns, rows; float turned, swell; };
    struct Point { float4 at [[position]]; float3 normal; float place; float wave; };

    vertex Point sculpt(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], constant float4 *bumps [[buffer(1)]]) {
        uint column = id % (s.columns + 1), row = id / (s.columns + 1);
        float place = float(row) / s.rows, down = M_PI_F * place;
        float around = 2 * M_PI_F * float(column % s.columns) / s.columns;
        float3 out = float3(sin(down) * cos(around), cos(down), sin(down) * sin(around));
        // Every number moves the surface round its own place; the slope comes with it, so the light is exact.
        float sum = 0; float3 slope = 0;
        for (uint i = 0; i < 192; i++) {
            float push = bumps[i].w * exp(13 * (dot(out, bumps[i].xyz) - 1));
            sum += push; slope += 13 * push * bumps[i].xyz;
        }
        float bent = tanh(sum * 0.46);
        float radius = (1 + 0.4 * bent) / 1.38;
        slope = (slope - dot(slope, out) * out) * 0.4 * 0.46 * (1 - bent * bent) / 1.38;
        float3 normal = normalize(out * radius - slope);
        // The shape comes from the pole outwards, behind a soft front.
        float formed = smoothstep(0.0, 1.0, (s.form * 1.4 - place) / 0.4);
        float wave = s.level * sin(place * 34 - s.time * 7) * smoothstep(0.0, 0.1, place) * (1 - place * 0.7);
        float calm = 0.76 + 0.012 * sin(s.time * 1.1 + out.x * 3) + 0.01 * sin(s.time * 0.8 + out.z * 4);
        // A voice bends the calm sphere in broad lobes that roll over it; their slope too, so the light goes with them.
        float3 roll = float3(3.3 * out.x + s.time * 2.3, 3.9 * out.y - s.time * 1.9, 3.0 * out.z + s.time * 2.9);
        float3 lean = float3(3.3, 3.9, 3.0) * cos(roll);
        float bend = 0.06 * s.swell, lobes = bend * (sin(roll.x) + sin(roll.y) + sin(roll.z));
        float3 bentCalm = normalize(out * (calm + lobes) - bend * (lean - dot(lean, out) * out));
        // Somebody's form bends less: it has to stay theirs.
        float3 p = out * (mix(calm + lobes, radius + lobes * 0.55, formed) + wave * 0.022) * s.scale;
        float3 n = normalize(mix(bentCalm, normalize(normal - bend * 0.55 * (lean - dot(lean, out) * out)), formed));
        float a = cos(s.spin), b = sin(s.spin), c = cos(s.tilt), d = sin(s.tilt);
        float3x3 turn = float3x3(float3(1, 0, 0), float3(0, c, d), float3(0, -d, c)) * float3x3(float3(a, 0, -b), float3(0, 1, 0), float3(b, 0, a));
        p = turn * p;
        Point point;
        point.at = float4(p.xy * 0.88, 0.5 - p.z * 0.4, 1 - p.z * 0.1);
        point.normal = turn * n; point.place = place; point.wave = wave;
        return point;
    }

    fragment float4 engrave(Point in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float3 n = normalize(in.normal);
        float lit = max(dot(n, normalize(float3(-0.6, 0.62, 0.5))), 0.0), back = max(dot(n, normalize(float3(0.85, -0.5, 0.1))), 0.0);
        float tone = clamp(0.05 + 0.95 * pow(lit, 1.25) + 0.3 * pow(back, 3.0) + in.wave * 0.3, 0.03, 1.0);
        // Printed in dark ink the threads swell in the shade, as on a banknote; what the voice lights, it thins.
        if (s.turned > 0.5) tone = clamp(1.04 - tone, 0.06, 1.0);
        // Drawn at twice the screen's pixels: a thread is softened over one pixel of the screen, not of the drawing.
        float x = in.place * s.threads, w = 2 * length(float2(dfdx(x), dfdy(x))), wide = 0.05 + 0.36 * tone;
        float ink = 1 - smoothstep(wide - w * 0.9, wide + w * 0.9, abs(fract(x) - 0.5));
        // Where the threads are closer than the pixels, their mean.
        ink = mix(ink, 2 * wide, smoothstep(0.45, 1.0, w));
        return float4(mix(s.turned > 0.5 ? float3(0.98, 0.975, 0.96) : float3(0.0196), s.turned > 0.5 ? float3(0.09, 0.085, 0.075) : float3(0.93, 0.92, 0.89), ink * (0.22 + 0.78 * tone) * s.light), 1);
    }
    """
}

/// A body and what it is doing: taking shape, hearing a voice, turning. Each value eases to where it is going.
@MainActor
final class Figure {
    /// How much of the voice is known, 0...1: the shape spreads from the pole with it.
    var part = 0.0
    var level = 0.0
    /// fn is down.
    var held = false
    /// What it is drawn with is still loading: a wave crosses the calm sphere, again and again.
    var waiting = false
    /// Turns slowly on its own.
    var turning = true
    private var target: [Float] = []
    private var shape: [Float] = []
    private var front = 0.0
    private var gathered = 0.0
    private var known = 0.0
    private var heard = 0.0
    private var swell = 0.0
    private var pulsing = 0.0
    /// The bounce: how much larger it is now, and how fast that changes.
    private var puffed = 0.0
    private var push = 0.0
    private var spin = 0.4
    private var clock = 0.0
    private var last: Date?

    /// `prints`: a voice already known, that takes its shape as it appears.
    init(prints: [[Float]] = []) {
        target = Voiceprint.numbers(of: prints)
        shape = target
        if !target.isEmpty { part = 1 }
    }

    func aim(at print: [Float]) {
        let numbers = Voiceprint.numbers(of: [print])
        guard !numbers.isEmpty else { return }
        target = numbers
        if shape.isEmpty { shape = numbers }
    }

    /// Takes the shape of a voice, or as much of it as is known, or turns into the calm sphere again with none.
    func become(_ prints: [[Float]], part: Double) {
        let numbers = Voiceprint.numbers(of: prints)
        if numbers.isEmpty { self.part = 0 } else { aim(at: numbers); self.part = part }
    }

    /// A small soft bounce: a voice has turned out to be somebody.
    func pluff() { push = 2.2; pulse() }

    /// One wave of its own: the figure is whole.
    func pulse() { pulsing = 0.45 }

    func reset() {
        (part, level, held, target, shape) = (0, 0, false, [], [])
        (front, gathered, known, heard, pulsing, swell) = (0, 0, 0, 0, 0, 0)
    }

    func scene(at now: Date, still: Bool, lit: Bool = false) -> Sculptor.Scene {
        // After a pause it goes on from where it was.
        let passed = min(0.05, max(0, now.timeIntervalSince(last ?? now)))
        last = now
        func ease(_ value: inout Double, to goal: Double, over time: Double) { value = still ? goal : value + (goal - value) * (1 - exp(-passed / time)) }
        let nearer = still ? 1 : Float(1 - exp(-passed / 0.3))
        for i in shape.indices { shape[i] += (target[i] - shape[i]) * nearer }
        let loading = waiting && now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) < 0.7
        ease(&front, to: part, over: 0.35)
        ease(&gathered, to: held || lit ? 1 : 0, over: held || lit ? 0.09 : 0.3)
        ease(&known, to: target.isEmpty ? 0 : 1, over: 0.3)
        ease(&heard, to: still ? 0 : pulsing > 0 ? 1 : loading ? 0.7 : level, over: 0.09)
        // Quick to rise and slower to fall: between two words it does not snap back.
        // What a quiet room gives does not count as a voice.
        let voice = min(1, max(0, (level - 0.3) / 0.5))
        ease(&swell, to: still ? 0 : voice, over: voice > swell ? 0.07 : 0.24)
        pulsing = max(0, pulsing - passed)
        if still { (puffed, push) = (0, 0) } else {
            push += (-200 * puffed - 10 * push) * passed
            puffed += push * passed
            clock += passed
            if turning { spin += passed * (0.12 + 0.5 * heard) }
        }
        return Sculptor.Scene(
            form: Float(front * known), time: Float(clock), level: Float(heard), spin: Float(spin),
            // Calm it is dim; it lights up when it listens, and stays lit as it becomes someone.
            light: Float(0.5 + 0.5 * max(gathered, front * known, heard)), scale: Float((1 - 0.04 * gathered * (1 - front)) * (1 + puffed)), swell: Float(swell)
        )
    }

    var numbers: [Float] { shape }
}

/// A figure on screen. `paused`: it stands still, and nothing runs.
struct FigureView: View {
    let figure: Figure
    var paused = false
    /// It is listening, whatever else the figure is asked for.
    var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Sculpture(figure: figure, paused: paused, still: reduceMotion, lit: lit)
            .allowsHitTesting(false)
            .overlay { Color.clear.contentShape(Circle()) }
    }
}

private struct Sculpture: NSViewRepresentable {
    let figure: Figure
    let paused: Bool
    let still: Bool
    let lit: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Stage {
        let view = Stage(frame: .zero, device: Sculptor.shared?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 4
        view.autoResizeDrawable = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.layer?.isOpaque = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: Stage, context: Context) {
        (context.coordinator.figure, context.coordinator.still, context.coordinator.lit) = (figure, still, lit)
        view.stands = paused
    }

    static func dismantleNSView(_ view: Stage, coordinator: Coordinator) {
        view.stands = true
        view.delegate = nil
    }

    /// Drawn again when the page turns light or dark, even while it stands still.
    final class Stage: MTKView {
        /// It stands still: drawn only when something asks.
        var stands = false { didSet { run() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window { center.addObserver(self, selector: #selector(run), name: NSWindow.didChangeOcclusionStateNotification, object: window) }
            run()
        }

        /// The clock it is drawn by. Not the view's own: that one stops when the window closes, and never starts again when the same window comes
        /// back, as the welcome's does.
        private var clock: CADisplayLink?

        /// Behind other windows, or in a closed one, nothing moves: a note can last for hours.
        @objc private func run() {
            let moves = !stands && window?.occlusionState.contains(.visible) == true
            if moves, clock == nil {
                clock = displayLink(target: self, selector: #selector(tick))
                clock?.add(to: .main, forMode: .common)
            } else if !moves {
                clock?.invalidate()
                clock = nil
            }
            isPaused = true
            enableSetNeedsDisplay = stands
            if stands { needsDisplay = true }
        }

        @objc private func tick() {
            // A small one is there for a whole note, and half the pictures are enough for it.
            let pace: Float = bounds.width < 100 ? 30 : 60
            if clock?.preferredFrameRateRange.preferred != pace { clock?.preferredFrameRateRange = CAFrameRateRange(minimum: pace / 2, maximum: pace, preferred: pace) }
            draw()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

    @MainActor final class Coordinator: NSObject, MTKViewDelegate {
        var figure: Figure?
        var still = false
        var lit = false

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            if view.enableSetNeedsDisplay { view.needsDisplay = true }
        }

        func draw(in view: MTKView) {
            guard let figure, view.bounds.width > 0 else { return }
            // In a sheet just opened macOS leaves the layer's scale at 0, and nothing would be seen.
            let scale = view.window?.backingScaleFactor ?? 2
            if view.layer?.contentsScale != scale { view.layer?.contentsScale = scale }
            // Twice the pixels each way, brought down by the screen: on a display with one pixel to a point the threads and the edge would be steps.
            let size = CGSize(width: (view.bounds.width * scale).rounded() * 2, height: (view.bounds.height * scale).rounded() * 2)
            if view.drawableSize != size { view.drawableSize = size }
            var scene = figure.scene(at: Date(), still: still, lit: lit)
            scene.turned = view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0 : 1
            Sculptor.shared?.draw(scene, numbers: figure.numbers, in: view)
        }
    }
}
