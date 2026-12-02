import LoopCore
import LoopRender
import MetalKit
import SwiftUI

/// Live preview: renders the project at the current phase every display frame.
struct PreviewView: NSViewRepresentable {
    let model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: model.renderer?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
        // Composite values are display-encoded sRGB.
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let model: AppModel
        init(model: AppModel) { self.model = model }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let r = model.renderer, let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable, let cb = r.queue.makeCommandBuffer() else { return }
            let h = model.previewHeight
            let tex = r.encode(model.project, phase: model.currentPhase(), duration: model.timing.duration,
                               width: h * 16 / 9, height: h, into: cb)
            r.encodePresent(tex, pass: pass, drawableSize: view.drawableSize, pixelFormat: view.colorPixelFormat, into: cb)
            cb.present(drawable)
            cb.commit()
        }
    }
}
