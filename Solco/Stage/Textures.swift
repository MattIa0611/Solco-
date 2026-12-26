import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import simd

/// Immagini della confezione e del disco, preparate fuori dal thread principale.
struct StageImages: @unchecked Sendable {
    struct Disc: @unchecked Sendable {
        var look: Pressing
        var pattern: CGImage?
        var frontRoughness: CGImage
        var backRoughness: CGImage
        var frontNormal: CGImage
        var backNormal: CGImage
        var frontLabel: CGImage
        var backLabel: CGImage
    }

    var front: CGImage
    var back: CGImage
    var spine: UIColor
    var backdrop: CGImage

    static func sleeve(for record: Record) -> StageImages {
        let cover = record.hasFront ? ImageStore.decode(Folders.front(record.id), maxPixels: 2048).map(squared) : nil
        let palette = Palette(cover)
        let front = cover ?? Painter.placeholder(record)
        let back = (record.hasBack ? ImageStore.decode(Folders.back(record.id), maxPixels: 2048).map(squared) : nil)
            ?? Painter.backCover(record, palette)
        return StageImages(front: front, back: back, spine: palette.edge.uiColor, backdrop: Painter.backdrop(front))
    }

    /// Le foto molto più larghe o alte vengono ritagliate al centro invece di essere deformate.
    private static func squared(_ image: CGImage) -> CGImage {
        let ratio = Double(image.width) / Double(image.height)
        guard abs(ratio - 1) > 0.12 else { return image }
        let side = min(image.width, image.height)
        let area = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        return image.cropping(to: area) ?? image
    }

    static func disc(_ index: Int, of record: Record, cover: CGImage?) -> Disc {
        let look = record.pressing.look(disc: index, of: record.discCount)
        let palette = Palette(cover)
        let sideA = record.sideName(disc: index, face: 0)
        let sideB = record.sideName(disc: index, face: 1)
        let grooveA = Groove(record.tracks(onSide: sideA))
        let grooveB = Groove(record.tracks(onSide: sideB))
        return Disc(
            look: look,
            pattern: look.pattern == .picture ? cover.flatMap(Painter.pictureDisc) : Painter.pattern(look),
            frontRoughness: grooveA.roughness, backRoughness: grooveB.roughness,
            frontNormal: grooveA.normal, backNormal: grooveB.normal,
            frontLabel: Painter.label(record, side: sideA, palette),
            backLabel: Painter.label(record, side: sideB, palette)
        )
    }
}

/// Colori ricavati dalla copertina vera.
struct Palette {
    var edge = RGB(hex: 0x2A2A2C)
    var paper = RGB(hex: 0xE8E2D4)

    init(_ image: CGImage?) {
        guard let image, let pixels = Bitmap(image, side: 24) else { return }
        var left = SIMD3<Double>.zero
        for y in 0..<24 { left += pixels[0, y] }
        left /= 24
        edge = RGB(left.x, left.y, left.z)

        // Il colore più presente e vivo della copertina tinge la carta dell'etichetta.
        var best = SIMD3<Double>(0.9, 0.88, 0.82)
        var score = 0.0
        for y in 0..<24 {
            for x in 0..<24 {
                let c = pixels[x, y]
                let value = (c.max() - c.min()) * (0.35 + c.max())
                if value > score { score = value; best = c }
            }
        }
        paper = RGB(best.x, best.y, best.z)
    }
}

private struct Bitmap {
    let side: Int
    let data: [UInt8]

    init?(_ image: CGImage, side: Int) {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        self.side = side
        data = bytes
    }

    subscript(x: Int, y: Int) -> SIMD3<Double> {
        let i = (y * side + x) * 4
        return SIMD3(Double(data[i]), Double(data[i + 1]), Double(data[i + 2])) / 255
    }
}

/// Generatore ripetibile: lo stesso disco ha sempre lo stesso aspetto.
struct Noise {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }

    mutating func next() -> Float {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Float(state >> 40) / Float(1 << 24)
    }

    private static func hash(_ x: Int32, _ y: Int32) -> Float {
        var h = UInt32(bitPattern: x) &* 374_761_393 &+ UInt32(bitPattern: y) &* 668_265_263
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Float((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    static func value(_ x: Float, _ y: Float) -> Float {
        let fx = floor(x)
        let fy = floor(y)
        let ix = Int32(fx)
        let iy = Int32(fy)
        let u = simd_smoothstep(0, 1, x - fx)
        let v = simd_smoothstep(0, 1, y - fy)
        let top = simd_mix(hash(ix, iy), hash(ix + 1, iy), u)
        let bottom = simd_mix(hash(ix, iy + 1), hash(ix + 1, iy + 1), u)
        return simd_mix(top, bottom, v)
    }

    static func layered(_ x: Float, _ y: Float) -> Float {
        value(x, y) * 0.55 + value(x * 2.1 + 7, y * 2.1) * 0.28 + value(x * 4.3, y * 4.3 + 13) * 0.17
    }
}

/// Solchi di un lato. Le fasce lisce tra i brani cadono dove le mettono le durate vere.
struct Groove {
    let roughness: CGImage
    let normal: CGImage

    init(_ tracks: [Track]) {
        let height = 2048
        let width = 8
        let inner = Size.labelRadius
        let outer = Size.discRadius - 0.0008

        let lengths = tracks.map { Float($0.duration ?? 210) }
        let total = max(1, lengths.reduce(0, +))
        // Un lato breve lascia più spazio libero verso l'etichetta.
        let filled = simd_clamp(total / 1320, 0.45, 1)
        let end = Size.grooveOuter - (Size.grooveOuter - Size.grooveInner) * filled
        var gaps: [Float] = []
        var elapsed: Float = 0
        for length in lengths.dropLast() {
            elapsed += length
            gaps.append(Size.grooveOuter - (Size.grooveOuter - end) * elapsed / total)
        }

        var noise = Noise(UInt64(tracks.count) &* 31 &+ UInt64(total))
        var rough = [UInt8](repeating: 255, count: width * height * 4)
        var normals = rough
        var loudness: Float = 0.5
        for row in 0..<height {
            let r = outer - (outer - inner) * Float(row) / Float(height - 1)
            let smooth = r > Size.grooveOuter || r < end || gaps.contains { abs($0 - r) < 0.00045 }
            loudness = simd_mix(loudness, noise.next(), 0.10)
            let value: Float = smooth ? 0.16 : 0.27 + loudness * 0.16
            let tilt: Float = smooth ? 0 : (noise.next() - 0.5) * 0.34
            for column in 0..<width {
                let i = (row * width + column) * 4
                let gray = UInt8(value * 255)
                rough[i] = gray
                rough[i + 1] = gray
                rough[i + 2] = gray
                normals[i] = 128
                normals[i + 1] = UInt8(simd_clamp(127.5 + tilt * 127.5, 0, 255))
                normals[i + 2] = 254
            }
        }
        roughness = Painter.image(width, height, rough, linear: true)
        normal = Painter.image(width, height, normals, linear: true)
    }
}

enum Painter {
    static func image(_ width: Int, _ height: Int, _ bytes: [UInt8], linear: Bool = false) -> CGImage {
        let space = CGColorSpace(name: linear ? CGColorSpace.linearSRGB : CGColorSpace.sRGB)!
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent)!
    }

    private static func draw(_ width: CGFloat, _ height: CGFloat, _ body: (CGContext) -> Void) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { body($0.cgContext) }.cgImage!
    }

    private static func write(_ text: String, _ rect: CGRect, size: CGFloat, weight: UIFont.Weight, color: UIColor,
                              align: NSTextAlignment = .left, spacing: CGFloat = 0) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        style.lineSpacing = spacing
        (text as NSString).draw(
            with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
                         .paragraphStyle: style], context: nil)
    }

    private static func ink(on color: RGB) -> UIColor {
        color.luminance > 0.45 ? UIColor(white: 0.08, alpha: 1) : UIColor(white: 0.97, alpha: 1)
    }

    static func placeholder(_ record: Record) -> CGImage {
        draw(1024, 1024) { context in
            context.setFillColor(UIColor(white: 0.22, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
            write(record.title, CGRect(x: 80, y: 90, width: 864, height: 420), size: 96, weight: .bold, color: .white)
            write(record.artist, CGRect(x: 80, y: 880, width: 864, height: 80), size: 48, weight: .regular, color: .white)
        }
    }

    /// Usato solo se il catalogo non ha la scansione del retro.
    static func backCover(_ record: Record, _ palette: Palette) -> CGImage {
        let ink = ink(on: palette.edge)
        return draw(1400, 1400) { context in
            context.setFillColor(palette.edge.uiColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1400, height: 1400))
            write(record.title, CGRect(x: 100, y: 100, width: 1200, height: 150), size: 60, weight: .bold, color: ink)
            write(record.artist, CGRect(x: 100, y: 250, width: 1200, height: 60), size: 40, weight: .regular, color: ink)
            let sides = record.sides
            let columns = min(2, max(1, sides.count))
            let width = 1200 / CGFloat(columns)
            let rows = CGFloat((sides.count + columns - 1) / columns)
            for (index, side) in sides.enumerated() {
                let list = record.tracks(onSide: side).map { "\($0.position)  \($0.title)" }.joined(separator: "\n")
                let rect = CGRect(x: 100 + CGFloat(index % columns) * width,
                                  y: 380 + CGFloat(index / columns) * (900 / rows),
                                  width: width - 40, height: 900 / rows - 30)
                write(list, rect, size: rows > 1 ? 24 : 30, weight: .regular, color: ink, spacing: 10)
            }
            let foot = [record.label, record.catalogNumber, record.year].compactMap { $0 }.joined(separator: " · ")
            write(foot, CGRect(x: 100, y: 1300, width: 1200, height: 40), size: 24, weight: .regular, color: ink)
        }
    }

    static func label(_ record: Record, side: String, _ palette: Palette) -> CGImage {
        let ink = ink(on: palette.paper)
        return draw(1024, 1024) { context in
            context.setFillColor(palette.paper.uiColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
            write(record.label ?? record.artist, CGRect(x: 232, y: 120, width: 560, height: 84), size: 60, weight: .bold,
                  color: ink, align: .center)
            write(record.title, CGRect(x: 142, y: 226, width: 740, height: 156), size: 62, weight: .semibold,
                  color: ink, align: .center)
            write(side, CGRect(x: 90, y: 430, width: 220, height: 170), size: 132, weight: .bold, color: ink,
                  align: .center)
            let speed = record.rpm == 45 ? "45" : record.rpm == 78 ? "78" : "33⅓"
            write("\(speed)\n\(record.catalogNumber ?? "")", CGRect(x: 690, y: 450, width: 260, height: 130), size: 44,
                  weight: .medium, color: ink, align: .center)
            let list = record.tracks(onSide: side).prefix(7).map(\.title).joined(separator: "\n")
            write(list, CGRect(x: 182, y: 646, width: 660, height: 290), size: 34, weight: .regular, color: ink,
                  align: .center, spacing: 1)
            context.setStrokeColor(ink.withAlphaComponent(0.35).cgColor)
            context.setLineWidth(2)
            context.strokeEllipse(in: CGRect(x: 392, y: 392, width: 240, height: 240))
        }
    }

    /// Copertina sfocata e scurita, da mettere dietro alla scena.
    static func backdrop(_ image: CGImage) -> CGImage {
        let side = 512
        let small = draw(CGFloat(side), CGFloat(side)) { context in
            context.translateBy(x: 0, y: CGFloat(side))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let source = CIImage(cgImage: small)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = source.clampedToExtent()
        blur.radius = 80
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let output = blur.outputImage?.cropped(to: source.extent),
              let result = context.createCGImage(output, from: source.extent),
              let pixels = Bitmap(result, side: side) else { return small }

        // Scurito moltiplicando, così le tinte restano quelle della copertina. Una grana minima evita le bande.
        var grain = Noise(11)
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let c = pixels[x, y]
                let gray = c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
                let dx = Double(x) / Double(side) - 0.5
                let dy = Double(y) / Double(side) - 0.46
                let shade = 0.46 * exp(-(dx * dx + dy * dy) * 5.5)
                let i = (y * side + x) * 4
                for channel in 0..<3 {
                    let soft = (gray + (c[channel] - gray) * 0.8) * 255 * shade + Double(grain.next()) * 1.4
                    bytes[i + channel] = UInt8(max(0, min(255, soft)))
                }
            }
        }
        return Painter.image(side, side, bytes)
    }

    // MARK: - Colori speciali, in coordinate polari (X = giro, Y = dal bordo all'etichetta)

    private static let width = 2048
    private static let height = 512

    private static func polar(_ shade: (_ angle: Float, _ radius: Float) -> RGB) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let radius = 1 - Float(row) / Float(height - 1) * (1 - Size.labelRadius / Size.discRadius)
            for column in 0..<width {
                let color = shade(Float(column) / Float(width) * 2 * .pi, radius)
                let i = (row * width + column) * 4
                bytes[i] = UInt8(max(0, min(1, color.r)) * 255)
                bytes[i + 1] = UInt8(max(0, min(1, color.g)) * 255)
                bytes[i + 2] = UInt8(max(0, min(1, color.b)) * 255)
            }
        }
        return bytes
    }

    static func pattern(_ look: Pressing) -> CGImage? {
        let colors = look.colors
        guard colors.count > 1 else { return nil }
        switch look.pattern {
        case .solid, .picture:
            return nil
        case .split:
            return image(width, height, polar { angle, _ in
                colors[min(colors.count - 1, Int(angle / (2 * .pi) * Float(colors.count)))]
            })
        case .marbled:
            return image(width, height, polar { angle, radius in
                let x = cos(angle) * radius * 3.2
                let y = sin(angle) * radius * 3.2
                let bend = Noise.layered(x + 20, y + 20) * 3.4
                let value = simd_clamp((Noise.layered(x + bend + 40, y - bend + 40) - 0.24) / 0.5, 0, 0.9999)
                let place = value * Float(colors.count - 1)
                let index = min(colors.count - 2, Int(place))
                let blend = simd_smoothstep(0.3, 0.7, place - Float(index))
                return colors[index].mixed(with: colors[index + 1], Double(blend))
            })
        case .splatter:
            var bytes = polar { _, _ in colors[0] }
            var noise = Noise(UInt64(colors.count) &* 97 &+ 5)
            for drop in 0..<900 {
                let color = colors[1 + drop % (colors.count - 1)]
                let size = pow(noise.next(), 3) * 14 + 1.5
                let length = size * (0.9 + noise.next() * 1.6)
                let cx = Int(noise.next() * Float(width))
                let cy = Int(noise.next() * Float(height))
                let reach = Int(length) + 2
                for dy in -reach...reach {
                    let row = cy + dy
                    guard row >= 0, row < height else { continue }
                    // La stessa goccia occupa più colonne vicino all'etichetta, dove il giro è più corto.
                    let radius = 1 - Float(row) / Float(height - 1) * 0.67
                    let half = Int(size * 0.75 / radius) + 2
                    for dx in -half...half {
                        let a = Float(dx) * radius / (size * 0.75)
                        let b = Float(dy) / length
                        let wobble = Noise.value(Float(dx + cx) * 0.16, Float(row) * 0.13) * 0.45
                        guard a * a + b * b + wobble < 1 else { continue }
                        let column = (cx + dx + width * 2) % width
                        let i = (row * width + column) * 4
                        bytes[i] = UInt8(color.r * 255)
                        bytes[i + 1] = UInt8(color.g * 255)
                        bytes[i + 2] = UInt8(color.b * 255)
                    }
                }
            }
            return image(width, height, bytes)
        }
    }

    /// Picture disc: la grafica della copertina avvolta sulla superficie.
    static func pictureDisc(_ cover: CGImage) -> CGImage? {
        let side = 1024
        guard let pixels = Bitmap(cover, side: side) else { return nil }
        return image(width, height, polar { angle, radius in
            let x = Int((0.5 + cos(angle) * radius * 0.5) * Float(side - 1))
            let y = Int((0.5 - sin(angle) * radius * 0.5) * Float(side - 1))
            let c = pixels[x, y]
            return RGB(c.x, c.y, c.z)
        })
    }
}
