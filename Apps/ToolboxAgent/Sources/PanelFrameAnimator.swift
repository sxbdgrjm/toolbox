import AppKit
import QuartzCore
import SwiftUI

/// 用 CADisplayLink + 弹簧积分器逐帧改窗口尺寸，比 NSAnimationContext 更可控、可 120Hz。
final class PanelFrameAnimator: NSObject {
    private weak var panel: NSPanel?
    private var link: CADisplayLink?
    private var spring = Spring(duration: 0.36, bounce: 0.14)

    private var width: Double = 0
    private var height: Double = 0
    private var velocityWidth: Double = 0
    private var velocityHeight: Double = 0
    private var targetWidth: Double = 0
    private var targetHeight: Double = 0
    private var center: CGPoint = .zero
    private var completion: (() -> Void)?

    var isAnimating: Bool { link != nil }

    func animate(
        panel: NSPanel,
        to size: CGSize,
        center: CGPoint,
        spring: Spring,
        completion: @escaping () -> Void
    ) {
        link?.invalidate()
        self.panel = panel
        self.spring = spring
        targetWidth = Double(size.width)
        targetHeight = Double(size.height)
        self.center = center
        self.completion = completion

        width = Double(panel.frame.width)
        height = Double(panel.frame.height)
        velocityWidth = 0
        velocityHeight = 0
        panel.animationBehavior = .none

        let displayLink = panel.displayLink(target: self, selector: #selector(tick(_:)))
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
    }

    @objc private func tick(_ link: CADisplayLink) {
        // 用真实步长：ProMotion / 掉帧 / 低电量模式都正确。
        let deltaTime = min(max(link.targetTimestamp - link.timestamp, 1.0 / 480), 1.0 / 30)
        let substeps = max(1, Int((deltaTime * 480).rounded(.up)))
        let stepTime = deltaTime / Double(substeps)

        for _ in 0..<substeps {
            spring.update(
                value: &width,
                velocity: &velocityWidth,
                target: targetWidth,
                deltaTime: stepTime
            )
            spring.update(
                value: &height,
                velocity: &velocityHeight,
                target: targetHeight,
                deltaTime: stepTime
            )
        }

        let origin = CGPoint(
            x: center.x - CGFloat(width) / 2,
            y: center.y - CGFloat(height) / 2
        )
        panel?.setFrame(
            NSRect(x: origin.x, y: origin.y, width: CGFloat(width), height: CGFloat(height)),
            display: true
        )

        let settled = abs(width - targetWidth) < 0.3
            && abs(height - targetHeight) < 0.3
            && abs(velocityWidth) < 3
            && abs(velocityHeight) < 3

        if settled {
            let finalOrigin = CGPoint(
                x: center.x - CGFloat(targetWidth) / 2,
                y: center.y - CGFloat(targetHeight) / 2
            )
            panel?.setFrame(
                NSRect(x: finalOrigin.x, y: finalOrigin.y,
                       width: CGFloat(targetWidth), height: CGFloat(targetHeight)),
                display: true
            )
            panel?.invalidateShadow()
            link.invalidate()
            self.link = nil
            let finished = completion
            completion = nil
            DispatchQueue.main.async {
                finished?()
            }
        }
    }
}
