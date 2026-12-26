import CoreGraphics
import Foundation
import simd

/// Luci da studio fotografico calcolate dal codice: pannelli morbidi che scorrono sui solchi.
enum Studio {
    private struct Panel {
        var azimuth: Float
        var elevation: Float
        var width: Float
        var height: Float
        var light: SIMD3<Float>
    }

    private static let panels = [
        Panel(azimuth: -0.95, elevation: 0.75, width: 0.28, height: 0.30, light: [9.0, 8.8, 8.3]),
        Panel(azimuth: 1.20, elevation: 0.30, width: 0.09, height: 0.70, light: [9.0, 9.2, 9.8]),
        Panel(azimuth: 0.10, elevation: 1.15, width: 0.75, height: 0.12, light: [4.5, 4.5, 4.6]),
        Panel(azimuth: 2.70, elevation: 0.35, width: 0.50, height: 0.30, light: [2.6, 2.5, 2.3])
    ]

    /// Panorama HDR. La luce diffusa su una copertina frontale è normalizzata a `level`,
    /// così i colori stampati restano quelli dell'originale.
    static func panorama(level: Float = 1.34) -> CGImage? {
        let width = 512
        let height = 256
        var pixels = [Float](repeating: 1, count: width * height * 4)
        var received = SIMD3<Float>.zero

        for row in 0..<height {
            let elevation = (0.5 - (Float(row) + 0.5) / Float(height)) * .pi
            for column in 0..<width {
                // Il centro dell'immagine corrisponde alla direzione della camera (+Z).
                let azimuth = ((Float(column) + 0.5) / Float(width) - 0.5) * 2 * .pi
                var light = SIMD3<Float>(repeating: 0.20 + 0.16 * max(0, sin(elevation)))
                for panel in panels {
                    let x = abs(azimuth - panel.azimuth) / panel.width
                    let y = abs(elevation - panel.elevation) / panel.height
                    let mask = (1 - simd_smoothstep(0.82, 1.12, x)) * (1 - simd_smoothstep(0.82, 1.12, y))
                    light += panel.light * mask
                }
                let i = (row * width + column) * 4
                pixels[i] = light.x
                pixels[i + 1] = light.y
                pixels[i + 2] = light.z

                let facing = cos(elevation) * cos(azimuth)
                if facing > 0 {
                    let area = cos(elevation) * (.pi / Float(height)) * (2 * .pi / Float(width))
                    received += light * facing * area / .pi
                }
            }
        }

        let gain = SIMD3<Float>(repeating: level) / received
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] *= gain.x
            pixels[i + 1] *= gain.y
            pixels[i + 2] *= gain.z
        }

        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        let info = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            | CGImageAlphaInfo.noneSkipLast.rawValue
        return CGImage(
            width: width, height: height, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: width * 16,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }
}
