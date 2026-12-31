import SwiftUI
import AppKit

// Boring Notch-style audio spectrum
// - Uses Core Animation layers for smooth, low-overhead animation
// - Designed to be used as a MASK (so bars are solid white)

final class AudioSpectrum: NSView {
    private var barLayers: [CAShapeLayer] = []
    private var barScales: [CGFloat] = []
    private var isPlaying: Bool = false
    private var animationTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupBars()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setupBars()
    }

    deinit {
        if let timer = animationTimer {
            if Thread.isMainThread {
                timer.invalidate()
            } else {
                nonisolated(unsafe) let detachedTimer = timer
                DispatchQueue.main.async { detachedTimer.invalidate() }
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                for barLayer in barLayers {
                    barLayer.removeAllAnimations()
                }
            }
        } else {
            nonisolated(unsafe) let layers = barLayers
            DispatchQueue.main.async {
                for barLayer in layers {
                    barLayer.removeAllAnimations()
                }
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopAnimating()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimationState()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopAnimating()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateAnimationState()
    }

    private func setupBars() {
        let barWidth: CGFloat = 2
        let barCount = 4
        let spacing: CGFloat = barWidth
        let totalWidth = CGFloat(barCount) * (barWidth + spacing)
        let totalHeight: CGFloat = 14
        frame.size = CGSize(width: totalWidth, height: totalHeight)

        for i in 0..<barCount {
            let xPosition = CGFloat(i) * (barWidth + spacing)
            let barLayer = CAShapeLayer()
            barLayer.frame = CGRect(x: xPosition, y: 0, width: barWidth, height: totalHeight)
            barLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            barLayer.position = CGPoint(x: xPosition + barWidth / 2, y: totalHeight / 2)
            barLayer.fillColor = NSColor.white.cgColor
            barLayer.backgroundColor = NSColor.white.cgColor
            barLayer.allowsGroupOpacity = false
            barLayer.masksToBounds = true

            let path = NSBezierPath(
                roundedRect: CGRect(x: 0, y: 0, width: barWidth, height: totalHeight),
                xRadius: barWidth / 2,
                yRadius: barWidth / 2
            )
            barLayer.path = path.cgPath

            barLayers.append(barLayer)
            barScales.append(0.35)
            layer?.addSublayer(barLayer)
        }
    }

    private func startAnimating() {
        guard animationTimer == nil else { return }
        // Use a longer interval with tolerance so macOS can coalesce wakeups and cut idle CPU
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateBars()
            }
        }
        timer.tolerance = 0.05
        animationTimer = timer
    }

    fileprivate func stopAnimating() {
        animationTimer?.invalidate()
        animationTimer = nil
        layer?.removeAllAnimations()
        resetBars()
    }

    private func updateAnimationState() {
        if isPlaying && window != nil && !isHiddenOrHasHiddenAncestor {
            startAnimating()
        } else {
            stopAnimating()
        }
    }

    private func updateBars() {
        guard isPlaying, window != nil, !isHiddenOrHasHiddenAncestor else {
            stopAnimating()
            return
        }
        // Optimized: smoother animation, longer duration, lower frame rate
        for (i, barLayer) in barLayers.enumerated() {
            let currentScale = barScales[i]
            // Narrower random range for more natural animation
            let targetScale = CGFloat.random(in: 0.4...0.85)
            barScales[i] = targetScale

            let animation = CABasicAnimation(keyPath: "transform.scale.y")
            animation.fromValue = currentScale
            animation.toValue = targetScale
            // Longer animation duration
            animation.duration = 0.5
            animation.autoreverses = true
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            // Lower the frame rate to 20fps
            if #available(macOS 13.0, *) {
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 20, preferred: 18)
            }
            barLayer.add(animation, forKey: "scaleY")
        }
    }

    private func resetBars() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (i, barLayer) in barLayers.enumerated() {
            barLayer.removeAllAnimations()
            barLayer.transform = CATransform3DMakeScale(1, 0.35, 1)
            barScales[i] = 0.35
        }
    }

    func setPlaying(_ playing: Bool) {
        guard isPlaying != playing || (playing && animationTimer == nil) else { return }
        isPlaying = playing
        updateAnimationState()
    }
}

struct AudioSpectrumView: NSViewRepresentable {
    @Binding var isPlaying: Bool

    func makeNSView(context: Context) -> AudioSpectrum {
        let spectrum = AudioSpectrum()
        spectrum.setPlaying(isPlaying)
        return spectrum
    }

    func updateNSView(_ nsView: AudioSpectrum, context: Context) {
        nsView.setPlaying(isPlaying)
    }

    static func dismantleNSView(_ nsView: AudioSpectrum, coordinator: ()) {
        nsView.setPlaying(false)
        nsView.stopAnimating()
    }
}

#Preview {
    AudioSpectrumView(isPlaying: .constant(true))
        .frame(width: 16, height: 12)
        .padding()
}
