import LoopCore
import LoopRender
import MetalKit
import SwiftUI

/// Live preview: renders the project at the current phase every display frame.
///
/// Frames are driven by the view's own display link rather than MTKView's
/// internal timer. When the app was launched by opening a file from Finder,
/// MTKView's timer never started and the preview stayed black.
struct PreviewView: NSViewRepresentable {
    let model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: model.renderer?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.framebufferOnly = true
        // Composite values are display-encoded sRGB.
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.delegate = context.coordinator
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        context.coordinator.start(view)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {}

    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let model: AppModel
        private weak var view: MTKView?
        private var link: CADisplayLink?

        init(model: AppModel) { self.model = model }

        func start(_ view: MTKView) {
            self.view = view
            let link = view.displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            let c0 = CACurrentMediaTime()
            view?.draw()
            if frameLog { logFrame(at: link.timestamp, cpu: CACurrentMediaTime() - c0) }
        }

        // WebGPU spike (spike/webgpu): with SUNDAYLOOPS_FRAME_LOG set, the
        // preview steps through 360p, 540p and 720p, 7 s each, and prints
        // frame pacing to stderr, measured as the spike measures the browser
        // (the first second of each size isn't counted).
        private let frameLog = ProcessInfo.processInfo.environment["SUNDAYLOOPS_FRAME_LOG"] != nil
        private var logStart: CFTimeInterval?
        private var logLast: CFTimeInterval?
        private var logIntervals: [Double] = []
        private var logCPU: [Double] = []
        private var logSizes = [360, 540, 720]

        private func logFrame(at t: CFTimeInterval, cpu: CFTimeInterval) {
            guard let size = logSizes.first else { return }
            if logStart == nil { logStart = t; model.previewHeight = size }
            let elapsed = t - logStart!
            if let last = logLast, elapsed > 1 { logIntervals.append((t - last) * 1000); logCPU.append(cpu * 1000) }
            logLast = t
            guard elapsed >= 7 else { return }
            let s = logIntervals.sorted(), median = s[s.count / 2]
            let mean = s.reduce(0, +) / Double(s.count)
            let line = String(format: "{\"height\": %d, \"frames\": %d, \"fps\": %.3f, \"medianIntervalMs\": %.3f, \"p99IntervalMs\": %.3f, \"maxIntervalMs\": %.3f, \"late\": %d, \"cpuMsPerFrame\": %.3f, \"drawable\": [%d, %d]}\n",
                              size, s.count + 1, 1000 / mean, median, s[min(s.count - 1, Int(Double(s.count) * 0.99))], s.last!,
                              s.filter { $0 > median * 1.5 }.count, logCPU.sorted()[logCPU.count / 2],
                              Int(view?.drawableSize.width ?? 0), Int(view?.drawableSize.height ?? 0))
            FileHandle.standardError.write(line.data(using: .utf8)!)
            logSizes.removeFirst()
            logStart = nil; logLast = nil; logIntervals = []; logCPU = []
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let r = model.renderer, let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable, let cb = r.queue.makeCommandBuffer() else { return }
            let h = model.previewHeight
            let tex = r.encode(model.project, phase: model.currentPhase(), plan: model.plan,
                               width: h * 16 / 9, height: h, into: cb)
            r.encodePresent(tex, pass: pass, drawableSize: view.drawableSize, pixelFormat: view.colorPixelFormat, into: cb)
            cb.present(drawable)
            cb.commit()
        }
    }
}
