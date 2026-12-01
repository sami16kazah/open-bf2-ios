import QuartzCore
import UIKit

/// Full-screen CAMetalLayer host view for OpenBF2's Metal 3 renderer.
/// Preserves MetalBridge.mm's drawableSize once the engine owns it, and maps UIKit touch taps/drags
/// in BF2's menus (!bf2IosInGame()) into back-buffer pixel coordinates for Swiff menu clicks.
final class MetalGameView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
    var engineOwnsDrawableSize = false

    private var activeMenuTouch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        backgroundColor = .black
        isOpaque = true
        isMultipleTouchEnabled = false
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = false
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.presentsWithTransaction = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Before the engine starts, give the layer a non-zero size. Once MetalBridge.mm resets
        // drawableSize to the user's chosen render resolution (e.g. 1966x904), never overwrite it
        // because MetalBridge::resized() compares layer.drawableSize to the back buffer.
        if !engineOwnsDrawableSize && bounds.width > 0 && bounds.height > 0 {
            let scale = UIScreen.main.nativeScale
            metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        }
    }

    private func backbufferPoint(for touch: UITouch) -> (x: Float, y: Float) {
        let pt = touch.location(in: self)
        let bw = max(1, Int(bf2IosBackbufferWidth()))
        let bh = max(1, Int(bf2IosBackbufferHeight()))
        let vw = max(bounds.width, 1.0)
        let vh = max(bounds.height, 1.0)
        let x = Float(max(0.0, min(1.0, pt.x / vw))) * Float(bw)
        let y = Float(max(0.0, min(1.0, pt.y / vh))) * Float(bh)
        return (x, y)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard bf2IosInGame() == 0, activeMenuTouch == nil, let touch = touches.first else { return }
        activeMenuTouch = touch
        let p = backbufferPoint(for: touch)
        bf2IosMouseMove(0, 0, p.x, p.y, false)
        bf2IosMouseButton(0, true, p.x, p.y, false)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard bf2IosInGame() == 0, let active = activeMenuTouch, touches.contains(active) else { return }
        let p = backbufferPoint(for: active)
        bf2IosMouseMove(0, 0, p.x, p.y, false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeMenuTouch, touches.contains(active) else { return }
        let p = backbufferPoint(for: active)
        bf2IosMouseButton(0, false, p.x, p.y, false)
        activeMenuTouch = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activeMenuTouch, touches.contains(active) else { return }
        let p = backbufferPoint(for: active)
        bf2IosMouseButton(0, false, p.x, p.y, false)
        activeMenuTouch = nil
    }
}
