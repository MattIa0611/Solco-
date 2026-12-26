import RealityKit
import SwiftUI
import UIKit

/// Porta la scena 3D in SwiftUI e legge i gesti con più dita insieme.
struct StageContainer: UIViewRepresentable {
    let scene: StageScene

    func makeCoordinator() -> Coordinator { Coordinator(scene) }

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .black
        host.isAccessibilityElement = false
        let view = scene.view
        view.removeFromSuperview()
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(view)
        context.coordinator.attach(to: host)
        return host
    }

    func updateUIView(_ view: UIView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let scene: StageScene

        init(_ scene: StageScene) { self.scene = scene }

        func attach(to view: UIView) {
            let drag = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            drag.maximumNumberOfTouches = 1
            let move = UIPanGestureRecognizer(target: self, action: #selector(move(_:)))
            move.minimumNumberOfTouches = 2
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            let twice = UITapGestureRecognizer(target: self, action: #selector(twice(_:)))
            twice.numberOfTapsRequired = 2
            for gesture in [drag, move, pinch, twice] {
                gesture.delegate = self
                view.addGestureRecognizer(gesture)
            }
        }

        @objc private func drag(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                scene.dragBegan()
            case .changed:
                scene.dragMoved(gesture.translation(in: gesture.view))
                gesture.setTranslation(.zero, in: gesture.view)
            case .ended, .cancelled, .failed:
                scene.dragEnded(gesture.velocity(in: gesture.view))
            default:
                break
            }
        }

        @objc private func move(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .changed else { return }
            scene.moved(gesture.translation(in: gesture.view))
            gesture.setTranslation(.zero, in: gesture.view)
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began: scene.pinchBegan()
            case .changed: scene.pinched(gesture.scale)
            case .ended, .cancelled, .failed: scene.pinchEnded()
            default: break
            }
        }

        @objc private func twice(_ gesture: UITapGestureRecognizer) {
            if scene.phase == .opening { scene.pullOut() } else { scene.turnOver() }
        }

        func gestureRecognizer(_ first: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
            // Spostare e ingrandire con due dita funzionano insieme.
            first.view === second.view && !(first is UITapGestureRecognizer) && !(second is UITapGestureRecognizer)
        }
    }
}
