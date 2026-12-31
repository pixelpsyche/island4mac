import SwiftUI

struct AnimatedFaceView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBlinking = false
    @State private var lookOffset = CGSize.zero

    var body: some View {
        HStack(spacing: 8) {
            EyeView(isBlinking: isBlinking, lookOffset: lookOffset)
            EyeView(isBlinking: isBlinking, lookOffset: lookOffset)
        }
        // Single cancellable task with generous sleep tolerance instead of two always-running .common Timers.
        // Automatically stops when the view disappears or Reduce Motion is enabled.
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                isBlinking = false
                lookOffset = .zero
                return
            }

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4.5), tolerance: .seconds(1))
                guard !Task.isCancelled else { break }

                await performBlink()
                guard !Task.isCancelled else { break }

                if Int.random(in: 1...100) > 70 {
                    await performLookAround()
                }
            }
        }
        .onDisappear {
            isBlinking = false
            lookOffset = .zero
        }
    }

    @MainActor
    private func performBlink() async {
        let doubleBlink = Bool.random()

        withAnimation(.easeOut(duration: 0.1)) {
            isBlinking = true
        }
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }

        withAnimation(.easeIn(duration: 0.1)) {
            isBlinking = false
        }

        if doubleBlink {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.1)) {
                isBlinking = true
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.1)) {
                isBlinking = false
            }
        }
    }

    @MainActor
    private func performLookAround() async {
        let maxOffset: CGFloat = 2.0
        let randomX = CGFloat.random(in: -maxOffset...maxOffset)
        let randomY = CGFloat.random(in: -maxOffset...maxOffset)

        withAnimation(.interactiveSpring(response: 0.5, dampingFraction: 0.7)) {
            lookOffset = CGSize(width: randomX, height: randomY)
        }

        try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
        guard !Task.isCancelled else { return }

        withAnimation(.interactiveSpring(response: 0.5, dampingFraction: 0.7)) {
            lookOffset = .zero
        }
    }
}

private struct EyeView: View {
    var isBlinking: Bool
    var lookOffset: CGSize

    var body: some View {
        Capsule()
            .fill(Color.white)
            .frame(width: 8, height: 8) // Small dots like Boring Notch's face
            .scaleEffect(y: isBlinking ? 0.1 : 1.0)
            .offset(lookOffset)
    }
}

struct AnimatedFaceView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            Color.black
            AnimatedFaceView()
        }
        .frame(width: 100, height: 50)
    }
}
