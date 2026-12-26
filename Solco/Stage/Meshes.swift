import Metal
import RealityKit
import simd

/// Misure reali in metri: un LP da 12 pollici e la sua copertina.
enum Size {
    static let sleeve: Float = 0.315
    static let sleeveHalfDepth: Float = 0.0019
    static let card: Float = 0.0005
    static let discRadius: Float = 0.1508
    static let discHalfDepth: Float = 0.0009
    static let labelRadius: Float = 0.050
    static let holeRadius: Float = 0.0036
    static let grooveOuter: Float = 0.1462
    static let grooveInner: Float = 0.0600
    /// Quanto il disco si sposta per uscire del tutto dalla copertina.
    static let travel: Float = 0.318
}

struct Vertex {
    var position: SIMD3<Float> = .zero
    var normal: SIMD3<Float> = [0, 0, 1]
    var tangent: SIMD3<Float> = [1, 0, 0]
    var bitangent: SIMD3<Float> = [0, 1, 0]
    var uv: SIMD2<Float> = .zero
}

/// Costruisce mesh a basso livello, aggiornabili a ogni fotogramma senza ricrearle.
struct MeshBuilder {
    var vertices: [Vertex] = []
    var parts: [[UInt32]] = []

    mutating func beginPart() { parts.append([]) }

    /// Triangolo con il verso ricavato dalle normali, così le facce guardano sempre verso l'esterno.
    mutating func triangle(_ a: Int, _ b: Int, _ c: Int) {
        let pa = vertices[a].position
        let facing = simd_cross(vertices[b].position - pa, vertices[c].position - pa)
        let normal = vertices[a].normal + vertices[b].normal + vertices[c].normal
        let order = simd_dot(facing, normal) >= 0 ? [a, b, c] : [a, c, b]
        parts[parts.count - 1].append(contentsOf: order.map(UInt32.init))
    }

    /// Griglia di `columns` × `rows` riquadri: `make` riceve coordinate da 0 a 1.
    mutating func grid(_ columns: Int, _ rows: Int, _ make: (Float, Float) -> Vertex) {
        let start = vertices.count
        for row in 0...rows {
            for column in 0...columns {
                vertices.append(make(Float(column) / Float(columns), Float(row) / Float(rows)))
            }
        }
        let stride = columns + 1
        for row in 0..<rows {
            for column in 0..<columns {
                let a = start + row * stride + column
                triangle(a, a + 1, a + 1 + stride)
                triangle(a, a + 1 + stride, a + stride)
            }
        }
    }

    @MainActor
    func build(bounds: BoundingBox) throws -> (LowLevelMesh, MeshResource) {
        var descriptor = LowLevelMesh.Descriptor()
        descriptor.vertexCapacity = vertices.count
        descriptor.indexCapacity = parts.reduce(0) { $0 + $1.count }
        descriptor.indexType = .uint32
        descriptor.vertexAttributes = [
            .init(semantic: .position, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.position)!),
            .init(semantic: .normal, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.normal)!),
            .init(semantic: .tangent, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.tangent)!),
            .init(semantic: .bitangent, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.bitangent)!),
            .init(semantic: .uv0, format: .float2, offset: MemoryLayout<Vertex>.offset(of: \.uv)!)
        ]
        descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)]

        let mesh = try LowLevelMesh(descriptor: descriptor)
        write(to: mesh)
        let indices = parts.flatMap { $0 }
        mesh.withUnsafeMutableIndices { raw in
            let target = raw.bindMemory(to: UInt32.self)
            for (index, value) in indices.enumerated() { target[index] = value }
        }
        var offset = 0
        var list: [LowLevelMesh.Part] = []
        for (material, part) in parts.enumerated() {
            list.append(LowLevelMesh.Part(
                indexOffset: offset * MemoryLayout<UInt32>.stride,
                indexCount: part.count,
                topology: .triangle,
                materialIndex: material,
                bounds: bounds
            ))
            offset += part.count
        }
        mesh.parts.replaceAll(list)
        return (mesh, try MeshResource(from: mesh))
    }

    @MainActor
    func write(to mesh: LowLevelMesh) {
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            vertices.withUnsafeBytes { source in raw.copyMemory(from: source) }
        }
    }
}

/// Copertina di cartone con la bocca a destra. I due pannelli si flettono come quelli veri.
@MainActor
final class SleeveMesh {
    enum Part: Int { case front, back, edges, inside }

    private static let cells = 40
    let resource: MeshResource
    private let mesh: LowLevelMesh
    private var shown: Float = -1

    init() throws {
        // La forma semiaperta serve solo a ricavare il verso corretto dei triangoli.
        let bounds = BoundingBox(min: [-0.2, -0.2, -0.05], max: [0.2, 0.2, 0.05])
        (mesh, resource) = try Self.shape(gape: 0.4).build(bounds: bounds)
        update(gape: 0)
    }

    func update(gape: Float) {
        guard abs(gape - shown) > 0.0005 else { return }
        shown = gape
        Self.shape(gape: gape, vertexOnly: true).write(to: mesh)
    }

    /// Metà apertura in un punto: zero su dorso, bordo alto e basso, massima al centro della bocca.
    private static func bulge(_ u: Float, _ v: Float, _ gape: Float) -> Float {
        let across = pow(simd_clamp(u, 0, 1), 1.7)
        let along = pow(max(0, sin(.pi * simd_clamp(v, 0, 1))), 0.85)
        return gape * 0.020 * across * along
    }

    private static func shape(gape: Float, vertexOnly: Bool = false) -> MeshBuilder {
        var builder = MeshBuilder()
        let side = Size.sleeve
        let half = side / 2
        let n = cells

        func depth(_ u: Float, _ v: Float) -> Float { Size.sleeveHalfDepth + bulge(u, v, gape) }
        func slope(_ u: Float, _ v: Float) -> SIMD2<Float> {
            let e: Float = 0.01
            return [
                (bulge(u + e, v, gape) - bulge(u - e, v, gape)) / (2 * e * side),
                (bulge(u, v + e, gape) - bulge(u, v - e, gape)) / (2 * e * side)
            ]
        }
        func grid(_ columns: Int, _ rows: Int, _ make: (Float, Float) -> Vertex) {
            if vertexOnly {
                for row in 0...rows {
                    for column in 0...columns {
                        builder.vertices.append(make(Float(column) / Float(columns), Float(row) / Float(rows)))
                    }
                }
            } else {
                builder.grid(columns, rows, make)
            }
        }
        /// `face` +1 davanti, -1 dietro; `inner` per il lato interno del cartone.
        func panel(face: Float, inner: Bool) {
            grid(n, n) { u, v in
                let s = slope(u, v)
                let z = depth(u, v) - (inner ? Size.card : 0)
                var normal = simd_normalize(SIMD3<Float>(-s.x, -s.y, 1))
                normal.z *= face
                if inner { normal = -normal }
                let tangent = simd_normalize(SIMD3<Float>(face, 0, s.x * face * face))
                return Vertex(
                    position: [(u - 0.5) * side, (v - 0.5) * side, z * face],
                    normal: normal,
                    tangent: tangent,
                    bitangent: [0, 1, 0],
                    uv: [face > 0 ? u : 1 - u, v]
                )
            }
        }

        if !vertexOnly { builder.beginPart() }
        panel(face: 1, inner: false)
        if !vertexOnly { builder.beginPart() }
        panel(face: -1, inner: false)

        if !vertexOnly { builder.beginPart() }
        // Dorso.
        grid(1, 1) { s, v in
            Vertex(position: [-half, (v - 0.5) * side, (s - 0.5) * 2 * Size.sleeveHalfDepth], normal: [-1, 0, 0],
                   tangent: [0, 0, 1], bitangent: [0, 1, 0], uv: [s, v])
        }
        // Bordo alto e bordo basso, incollati.
        for sign in [Float(1), Float(-1)] {
            grid(n, 1) { u, s in
                Vertex(position: [(u - 0.5) * side, sign * half, (s - 0.5) * 2 * Size.sleeveHalfDepth],
                       normal: [0, sign, 0], tangent: [1, 0, 0], bitangent: [0, 0, 1], uv: [u, s])
            }
        }
        // Spessore del cartone lungo la bocca.
        for face in [Float(1), Float(-1)] {
            grid(1, n) { s, v in
                Vertex(position: [half, (v - 0.5) * side, (depth(1, v) - s * Size.card) * face], normal: [1, 0, 0],
                       tangent: [0, 0, 1], bitangent: [0, 1, 0], uv: [s, v])
            }
        }

        if !vertexOnly { builder.beginPart() }
        panel(face: 1, inner: true)
        panel(face: -1, inner: true)
        return builder
    }
}

/// Il disco: due facce incise, bordo arrotondato, due etichette e il foro.
enum DiscMesh {
    enum Part: Int { case grooveFront, grooveBack, rim, labelFront, labelBack }

    @MainActor
    static func make() throws -> MeshResource {
        var builder = MeshBuilder()
        let turns = 256
        let t = Size.discHalfDepth
        let inner = Size.labelRadius
        let outer = Size.discRadius - 0.0008

        func around(_ s: Float) -> (Float, Float) { (cos(s * 2 * .pi), sin(s * 2 * .pi)) }

        // Superficie incisa. La U segue il solco, la V va dall'etichetta al bordo.
        func groove(_ face: Float) {
            builder.beginPart()
            builder.grid(turns, 4) { s, v in
                let (c, d) = around(s)
                let r = inner + v * (outer - inner)
                return Vertex(position: [r * c, r * d, t * face], normal: [0, 0, face],
                              tangent: [-d, c, 0], bitangent: [c, d, 0], uv: [s, v])
            }
        }
        groove(1)
        groove(-1)

        // Bordo esterno arrotondato e foro centrale.
        builder.beginPart()
        builder.grid(turns, 8) { s, v in
            let (c, d) = around(s)
            let angle = (v - 0.5) * .pi
            let r = outer + 0.0008 * cos(angle)
            return Vertex(position: [r * c, r * d, t * sin(angle)],
                          normal: [cos(angle) * c, cos(angle) * d, sin(angle)],
                          tangent: [-d, c, 0], bitangent: [0, 0, 1], uv: [s, v])
        }
        builder.grid(48, 1) { s, v in
            let (c, d) = around(s)
            return Vertex(position: [Size.holeRadius * c, Size.holeRadius * d, (v - 0.5) * 2 * t], normal: [-c, -d, 0],
                          tangent: [-d, c, 0], bitangent: [0, 0, 1], uv: [s, v])
        }

        func label(_ face: Float) {
            builder.beginPart()
            builder.grid(128, 2) { s, v in
                let (c, d) = around(s)
                let r = Size.holeRadius + v * (inner - Size.holeRadius)
                let x = r * c
                let y = r * d
                return Vertex(position: [x, y, t * face], normal: [0, 0, face], tangent: [face, 0, 0],
                              bitangent: [0, 1, 0],
                              uv: [0.5 + face * x / (2 * inner), 0.5 + y / (2 * inner)])
            }
        }
        label(1)
        label(-1)

        let r = Size.discRadius
        return try builder.build(bounds: BoundingBox(min: [-r, -r, -t], max: [r, r, t])).1
    }
}
