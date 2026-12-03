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
            view?.draw()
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
