import SwiftUI
import UIKit
import VisionKit

/// Inquadra la copertina vera: trova i bordi, corregge la prospettiva e salva fronte e retro.
struct CoverScanner: UIViewControllerRepresentable {
    static var isAvailable: Bool { VNDocumentCameraViewController.isSupported }

    /// Prima pagina: fronte. Seconda pagina, se c'è: retro.
    let onDone: (_ front: Data?, _ back: Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let onDone: (Data?, Data?) -> Void

        init(_ onDone: @escaping (Data?, Data?) -> Void) { self.onDone = onDone }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            let front = scan.pageCount > 0 ? Self.square(scan.imageOfPage(at: 0)) : nil
            let back = scan.pageCount > 1 ? Self.square(scan.imageOfPage(at: 1)) : nil
            onDone(front, back)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onDone(nil, nil) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onDone(nil, nil)
        }

        /// Una copertina è quadrata: le piccole differenze di prospettiva spariscono.
        private static func square(_ image: UIImage) -> Data? {
            let side = min(2400, max(image.size.width, image.size.height) * image.scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let area = CGRect(x: 0, y: 0, width: side, height: side)
            return UIGraphicsImageRenderer(size: area.size, format: format)
                .jpegData(withCompressionQuality: 0.93) { _ in image.draw(in: area) }
        }
    }
}
