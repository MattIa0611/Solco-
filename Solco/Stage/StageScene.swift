import Combine
import CoreMotion
import Metal
import Observation
import RealityKit
import UIKit
import simd

/// La scena 3D: copertina, disco, luci e movimento. Ne esiste una sola, già pronta dall'avvio.
@MainActor
@Observable
final class StageScene {
    enum Phase { case closed, opening, out, returning }

    static let shared = StageScene()

    private(set) var phase: Phase = .closed
    private(set) var ready = false
    private(set) var disc = 0
    /// Faccia rivolta verso chi guarda: 0 o 1.
    private(set) var face = 0
    private(set) var problem: String?

    @ObservationIgnored var spinning = false
    @ObservationIgnored let view: ARView

    @ObservationIgnored private var record: Record?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var updates: (any Cancellable)?
    @ObservationIgnored private let motion = CMMotionManager()

    // Oggetti
    @ObservationIgnored private let stage = Entity()
    @ObservationIgnored private let sleeve = ModelEntity()
    @ObservationIgnored private let discBody = Entity()
    @ObservationIgnored private let discModel = ModelEntity()
    @ObservationIgnored private let camera = PerspectiveCamera()
    @ObservationIgnored private let backdrop = ModelEntity()
    @ObservationIgnored private let studio = Entity()
    @ObservationIgnored private var sleeveMesh: SleeveMesh?

    // Movimento
    @ObservationIgnored private var gape = Spring(0, speed: 10)
    @ObservationIgnored private var pull = Spring(0, speed: 11)
    @ObservationIgnored private var lift = Spring(0, speed: 5.5)
    @ObservationIgnored private var yaw = Spring(0, speed: 14)
    @ObservationIgnored private var pitch = Spring(0, speed: 14)
    @ObservationIgnored private var sleevePosition = Spring3(.zero)
    @ObservationIgnored private var discPosition = Spring3(.zero, speed: 12)
    @ObservationIgnored private var distance = Spring(1.2, speed: 6)
    @ObservationIgnored private var zoom = Spring(1, speed: 14)
    @ObservationIgnored private var flip = Spring(0, speed: 8)
    @ObservationIgnored private var tilt = StageScene.restingTilt
    @ObservationIgnored private var angular = SIMD3<Float>.zero
    @ObservationIgnored private var settle: Float = 0
    @ObservationIgnored private var spin: Float = 0
    @ObservationIgnored private var spinSpeed = Spring(0, speed: 3)
    @ObservationIgnored private var gravity = SIMD2<Float>.zero
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var zoomStart: Float = 1
    @ObservationIgnored private var ticks = 0
    /// Faccia verso cui il disco sta già girando, e lato da mostrare appena esce.
    @ObservationIgnored private var turningTo: Int?
    @ObservationIgnored private var pendingSide: String?

    @ObservationIgnored private let softTap = UIImpactFeedbackGenerator(style: .soft)
    @ObservationIgnored private let firmTap = UIImpactFeedbackGenerator(style: .rigid)

    private static let restingTilt = simd_quatf(angle: -0.30, axis: [1, 0, 0])
    private static let openYaw: Float = -0.42
    /// Mentre il disco esce, la copertina scivola a sinistra e lascia spazio.
    private static let retreat: Float = 0.15

    private init() {
        #if targetEnvironment(simulator)
        view = ARView(frame: .zero)
        #else
        view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        #endif
        view.environment.background = .color(.black)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableCameraGrain,
                              .disableAREnvironmentLighting, .disablePersonOcclusion, .disableFaceMesh]
        build()
    }

    // MARK: - Costruzione

    private func build() {
        let anchor = AnchorEntity(world: .zero)
        view.scene.addAnchor(anchor)
        anchor.addChild(stage)

        do {
            let mesh = try SleeveMesh()
            sleeveMesh = mesh
            sleeve.model = ModelComponent(mesh: mesh.resource, materials: [])
            discModel.model = ModelComponent(mesh: try DiscMesh.make(), materials: [])
        } catch {
            problem = "Questo iPhone non riesce a creare la scena 3D."
        }
        discBody.addChild(discModel)
        stage.addChild(sleeve)
        stage.addChild(discBody)
        stage.isEnabled = false

        camera.camera.fieldOfViewInDegrees = 36
        camera.camera.near = 0.02
        camera.camera.far = 20
        anchor.addChild(camera)

        backdrop.model = ModelComponent(mesh: .generatePlane(width: 3.4, height: 3.4),
                                        materials: [UnlitMaterial(color: .black)])
        backdrop.position = [0, 0, -1.4]
        anchor.addChild(backdrop)

        // Una sola luce diretta, bassa: serve a far cadere l'ombra del disco sulla copertina.
        let key = DirectionalLight()
        key.light.intensity = 1040
        key.light.color = .white
        key.shadow = DirectionalLightComponent.Shadow(maximumDistance: 3, depthBias: 2)
        key.look(at: .zero, from: [-0.5, 0.9, 1.3], relativeTo: nil)
        anchor.addChild(key)
        anchor.addChild(studio)

        Task { await lightUp() }

        updates = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.tick(Float(event.deltaTime))
        }
    }

    private func lightUp() async {
        let panorama = await Task.detached(priority: .userInitiated) { Studio.panorama() }.value
        guard let panorama, let light = try? await EnvironmentResource(equirectangular: panorama) else { return }
        var component = ImageBasedLightComponent(source: .single(light), intensityExponent: 0)
        component.inheritsRotation = true
        studio.components.set(component)
        for entity in [sleeve, discModel] {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: studio))
        }
    }

    // MARK: - Caricamento

    func show(_ new: Record) {
        startMotion()
        let sameAlbum = record?.id == new.id
        if sameAlbum, record == new, ready { return }
        record = new
        loading?.cancel()
        if !sameAlbum {
            reset()
            ready = false
            stage.isEnabled = false
        }
        let index = disc
        loading = Task { await load(new, disc: index) }
    }

    func leave() {
        motion.stopDeviceMotionUpdates()
        spinning = false
    }

    private func reset() {
        phase = .closed
        disc = 0
        face = 0
        gape.jump(0)
        pull.jump(0)
        lift.jump(0)
        yaw.jump(-0.5)
        yaw.target = 0
        pitch.jump(0.1)
        pitch.target = 0
        sleevePosition = Spring3(.zero)
        discPosition = Spring3(.zero, speed: 12)
        distance.jump(1.35)
        distance.target = 1.2
        zoom.jump(1)
        flip.jump(0)
        tilt = Self.restingTilt
        angular = .zero
        spin = 0
        spinSpeed.jump(0)
        ticks = 0
        turningTo = nil
        pendingSide = nil
    }

    private func load(_ record: Record, disc index: Int) async {
        let images = await Task.detached(priority: .userInitiated) { () -> (StageImages, StageImages.Disc) in
            let sleeve = StageImages.sleeve(for: record)
            return (sleeve, StageImages.disc(index, of: record, cover: record.hasFront ? sleeve.front : nil))
        }.value
        guard !Task.isCancelled else { return }
        do {
            let sleeveMaterials = try await Self.sleeveMaterials(images.0)
            let discMaterials = try await Self.discMaterials(images.1)
            let wall = try await TextureResource(image: images.0.backdrop, options: .init(semantic: .color))
            guard !Task.isCancelled else { return }
            sleeve.model?.materials = sleeveMaterials
            discModel.model?.materials = discMaterials
            var unlit = UnlitMaterial(applyPostProcessToneMap: false)
            unlit.color = .init(tint: .white, texture: .init(wall))
            backdrop.model?.materials = [unlit]
            stage.isEnabled = true
            ready = true
        } catch {
            problem = "Non riesco a preparare la copertina in 3D."
        }
    }

    private static func sharp(_ resource: TextureResource) -> MaterialParameters.Texture {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        descriptor.maxAnisotropy = 16
        descriptor.sAddressMode = .repeat
        descriptor.tAddressMode = .clampToEdge
        return MaterialParameters.Texture(resource, sampler: .init(descriptor))
    }

    private static func texture(_ image: CGImage, _ semantic: TextureResource.Semantic) async throws -> MaterialParameters.Texture {
        let options = TextureResource.CreateOptions(semantic: semantic, mipmapsMode: .allocateAndGenerateAll)
        return sharp(try await TextureResource(image: image, options: options))
    }

    private static func sleeveMaterials(_ images: StageImages) async throws -> [any RealityKit.Material] {
        func printed(_ image: CGImage) async throws -> PhysicallyBasedMaterial {
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: .white, texture: try await texture(image, .color))
            material.roughness = .init(floatLiteral: 0.5)
            material.metallic = .init(floatLiteral: 0)
            material.specular = .init(floatLiteral: 0.12)
            material.clearcoat = .init(floatLiteral: 0.14)
            material.clearcoatRoughness = .init(floatLiteral: 0.22)
            return material
        }
        var edge = PhysicallyBasedMaterial()
        edge.baseColor = .init(tint: images.spine)
        edge.roughness = .init(floatLiteral: 0.55)
        edge.metallic = .init(floatLiteral: 0)
        var paper = PhysicallyBasedMaterial()
        paper.baseColor = .init(tint: UIColor(red: 0.80, green: 0.76, blue: 0.69, alpha: 1))
        paper.roughness = .init(floatLiteral: 0.95)
        paper.metallic = .init(floatLiteral: 0)
        return [try await printed(images.front), try await printed(images.back), edge, paper]
    }

    private static func discMaterials(_ images: StageImages.Disc) async throws -> [any RealityKit.Material] {
        let look = images.look
        let pattern = try await images.pattern.asyncMap { try await texture($0, .color) }
        let color = pattern == nil ? look.mainColor.uiColor : UIColor.white

        func vinyl() -> PhysicallyBasedMaterial {
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: color, texture: pattern)
            material.metallic = .init(floatLiteral: 0)
            material.specular = .init(floatLiteral: 0.16)
            // Il riflesso si allunga di traverso ai solchi, come sul vinile vero.
            material.anisotropyLevel = .init(floatLiteral: 0.85)
            material.anisotropyAngle = .init(floatLiteral: 0)
            if look.translucent {
                material.blending = .transparent(opacity: .init(floatLiteral: 0.88))
            }
            return material
        }
        func grooves(_ rough: CGImage, _ normal: CGImage) async throws -> PhysicallyBasedMaterial {
            var material = vinyl()
            material.roughness = .init(scale: 1, texture: try await texture(rough, .raw))
            material.normal = .init(texture: try await texture(normal, .normal))
            return material
        }
        func label(_ image: CGImage) async throws -> PhysicallyBasedMaterial {
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: .white, texture: try await texture(image, .color))
            material.roughness = .init(floatLiteral: 0.75)
            material.metallic = .init(floatLiteral: 0)
            return material
        }
        var rim = vinyl()
        rim.anisotropyLevel = .init(floatLiteral: 0)
        rim.roughness = .init(floatLiteral: 0.2)
        return [
            try await grooves(images.frontRoughness, images.frontNormal),
            try await grooves(images.backRoughness, images.backNormal),
            rim,
            try await label(images.frontLabel),
            try await label(images.backLabel)
        ]
    }

    // MARK: - Comandi

    /// Tasto play: la copertina si gira appena e la bocca si apre.
    func open() {
        guard phase == .closed, ready else { return }
        phase = .opening
        yaw.speed = 6
        // Giri completi tolti: la copertina torna di fronte per la via più breve.
        yaw.value -= (yaw.value / (2 * .pi)).rounded() * 2 * .pi
        yaw.target = Self.openYaw
        pitch.target = 0.08
        gape.target = 1
        softTap.prepare()
        firmTap.prepare()
        softTap.impactOccurred(intensity: 0.7)
    }

    /// Estrae il disco senza trascinarlo.
    func pullOut() {
        guard phase == .opening else { return }
        pull.speed = 5
        pull.target = 1.02
        dragging = false
    }

    func close() {
        switch phase {
        case .opening:
            pull.target = 0
            gape.target = 0
            phase = .returning
        case .out:
            phase = .returning
            lift.target = 0
            zoom.target = 1
            // Torna dritto sul lato A per la via più breve.
            flip.target = (flip.value / (2 * .pi)).rounded() * 2 * .pi
            angular = .zero
        case .closed, .returning:
            break
        }
    }

    func turnOver() {
        guard phase == .out else { return }
        flip.target += .pi
        settle = 1
        turningTo = 1 - (turningTo ?? face)
        softTap.impactOccurred(intensity: 0.6)
    }

    /// Porta davanti il lato richiesto, cambiando disco se serve.
    func present(side: String) {
        guard let record, let index = record.sides.firstIndex(of: side) else { return }
        let wantedDisc = index / 2
        if wantedDisc != disc { choose(disc: wantedDisc) }
        guard phase == .out else {
            pendingSide = side
            return
        }
        pendingSide = nil
        if index % 2 != (turningTo ?? face) { turnOver() }
    }

    func choose(disc index: Int) {
        guard let record, index != disc, index < record.discCount else { return }
        disc = index
        loading?.cancel()
        loading = Task { await load(record, disc: index) }
    }

    // MARK: - Dita

    private var metersPerPoint: Float {
        let height = max(1, Float(view.bounds.height))
        return 2 * distance.value / zoom.value * tan(18 * .pi / 180) / height
    }

    func dragBegan() {
        dragging = true
        angular = .zero
        settle = 0
        turningTo = nil
        pull.speed = 26
        if phase == .closed { yaw.speed = 22; pitch.speed = 22 }
    }

    func dragMoved(_ delta: CGPoint) {
        guard dragging else { return }
        let dx = Float(delta.x)
        let dy = Float(delta.y)
        switch phase {
        case .closed:
            yaw.target += dx * 0.0085
            pitch.target = simd_clamp(pitch.target + dy * 0.006, -0.9, 0.9)
        case .opening:
            // Il disco resta sotto il dito, tenendo conto della copertina che arretra.
            let reach = Size.travel * cos(Self.openYaw) - Self.retreat
            pull.target = simd_clamp(pull.target + dx * metersPerPoint / reach, 0, 1.02)
        case .out:
            rotate(by: [dy * 0.0085, dx * 0.0085, 0])
        case .returning:
            break
        }
    }

    func dragEnded(_ velocity: CGPoint) {
        dragging = false
        let vx = Float(velocity.x)
        let vy = Float(velocity.y)
        switch phase {
        case .closed:
            // Si ferma sempre sul fronte o sul retro.
            yaw.speed = 7
            pitch.speed = 7
            yaw.target = ((yaw.target + vx * 0.0016) / .pi).rounded() * .pi
            pitch.target = 0
        case .opening:
            pull.speed = 9
            let projected = pull.target + vx * metersPerPoint * 0.9
            pull.target = projected > 0.5 ? 1.02 : 0
        case .out:
            angular = [vy * 0.0085, vx * 0.0085, 0]
            let speed = simd_length(angular)
            if speed > 14 { angular *= 14 / speed }
        case .returning:
            break
        }
    }

    func moved(_ delta: CGPoint) {
        guard phase == .out else { return }
        let scale = metersPerPoint
        var target = discPosition.target + SIMD3(Float(delta.x) * scale, -Float(delta.y) * scale, 0)
        target.x = simd_clamp(target.x, -0.22, 0.22)
        target.y = simd_clamp(target.y, -0.34, 0.34)
        discPosition.target = target
    }

    func pinchBegan() { zoomStart = zoom.target }

    func pinched(_ scale: CGFloat) {
        guard phase == .out || phase == .closed else { return }
        zoom.target = simd_clamp(zoomStart * Float(scale), 0.7, 3.2)
    }

    func pinchEnded() {
        if zoom.target < 1 || phase == .closed { zoom.target = 1 }
    }

    private func rotate(by angles: SIMD3<Float>) {
        let turn = simd_quatf(angle: angles.y, axis: [0, 1, 0]) * simd_quatf(angle: angles.x, axis: [1, 0, 0])
        tilt = simd_normalize(turn * tilt)
    }

    // MARK: - Fotogramma

    private func tick(_ elapsed: Float) {
        guard ready else { return }
        let dt = min(max(elapsed, 0), 0.05)

        advance(dt)

        // Copertina.
        let turn = simd_quatf(angle: yaw.value, axis: [0, 1, 0]) * simd_quatf(angle: pitch.value, axis: [1, 0, 0])
        sleeve.position = sleevePosition.value
        sleeve.orientation = turn
        sleeveMesh?.update(gape: max(0, gape.value))

        // Disco: finché è nella copertina ne segue l'inclinazione, poi diventa libero.
        let amount = simd_clamp(lift.value, 0, 1)
        let inside = sleevePosition.value + turn.act([pull.value * Size.travel, 0, 0])
        let arc = SIMD3<Float>(0, 0, 0.10 * sin(.pi * amount))
        discBody.position = simd_mix(inside, discPosition.value, SIMD3(repeating: amount)) + arc
        let free = tilt * simd_quatf(angle: flip.value, axis: [0, 1, 0])
        discBody.orientation = simd_slerp(turn, free, amount)
        discModel.orientation = simd_quatf(angle: spin, axis: [0, 0, 1])

        // Camera e luci seguono appena l'inclinazione del telefono.
        let away = distance.value / zoom.value
        camera.look(at: .zero, from: [gravity.x * 0.05, gravity.y * 0.05, away], relativeTo: nil)
        let sideways = simd_quatf(angle: gravity.x * 0.7, axis: [0, 1, 0])
        let upward = simd_quatf(angle: -gravity.y * 0.5, axis: [1, 0, 0])
        studio.orientation = sideways * upward
    }

    private func advance(_ dt: Float) {
        for path in [\StageScene.gape, \.pull, \.lift, \.yaw, \.pitch, \.distance, \.zoom, \.flip, \.spinSpeed] {
            self[keyPath: path].step(dt)
        }
        sleevePosition.step(dt)
        discPosition.step(dt)

        switch phase {
        case .closed:
            sleevePosition.target = .zero
            distance.target = 1.2
        case .opening:
            sleevePosition.target = [-Self.retreat * pull.value - 0.01, 0, 0]
            distance.target = 1.32 + 0.60 * pull.value
            tapWhileSliding()
            if pull.value > 0.97 { release() }
        case .out:
            // La copertina resta in vista, sopra e dietro al disco.
            sleevePosition.target = [0, 0.115, -0.20]
            distance.target = 1.32
            coast(dt)
        case .returning:
            if lift.target == 0, lift.value < 0.02, pull.target != 0 {
                pull.speed = 5
                pull.target = 0
                discPosition.target = .zero
            }
            if lift.value < 0.02 {
                sleevePosition.target = [-Self.retreat * pull.value, 0, 0]
            } else {
                yaw.target = Self.openYaw
                sleevePosition.target = [-Self.retreat, 0, 0]
            }
            if pull.value < 0.02, pull.target == 0 {
                gape.target = 0
                yaw.target = 0
                pitch.target = 0
                ticks = 0
                phase = .closed
                firmTap.impactOccurred(intensity: 0.5)
            }
        }

        // Rotazione della musica: in senso orario visto da chi guarda.
        spinSpeed.target = spinning && phase == .out ? 1 : 0
        let turns = Float((record?.rpm ?? 33.33) / 60)
        spin -= spinSpeed.value * turns * 2 * .pi * dt * (face == 0 ? 1 : -1)
        if abs(spin) > 1000 { spin.formTruncatingRemainder(dividingBy: 2 * .pi) }

        if let sample = motion.deviceMotion?.gravity {
            let wanted = SIMD2(Float(sample.x), Float(sample.y) + 0.75)
            let limited = simd_clamp(wanted, SIMD2(repeating: -0.6), SIMD2(repeating: 0.6))
            gravity += (limited - gravity) * (1 - exp(-6 * dt))
        }
    }

    /// Piccoli scatti mentre il disco scorre fuori.
    private func tapWhileSliding() {
        let step = Int(pull.value * 14)
        if step != ticks {
            ticks = step
            softTap.impactOccurred(intensity: 0.35)
        }
    }

    private func release() {
        phase = .out
        dragging = false
        firmTap.impactOccurred(intensity: 0.9)
        pull.target = 1
        tilt = Self.restingTilt
        flip.jump(0)
        angular = .zero
        face = 0
        lift.target = 1
        discPosition = Spring3([0, -0.055, 0.06], speed: 12)
        yaw.speed = 5
        yaw.target = 0.16
        pitch.target = 0
        gape.target = 0.35
        turningTo = nil
        if let side = pendingSide { present(side: side) }
    }

    /// Inerzia dopo un lancio e scelta della faccia visibile.
    private func coast(_ dt: Float) {
        if !dragging, simd_length(angular) > 0.01 {
            rotate(by: angular * dt)
            angular *= exp(-1.9 * dt)
        }
        if settle > 0, !dragging {
            // Dopo "Gira" il disco si raddrizza verso chi guarda.
            settle = max(0, settle - dt * 0.6)
            tilt = simd_slerp(tilt, Self.restingTilt, 1 - exp(-5 * dt))
        }
        let normal = (tilt * simd_quatf(angle: flip.value, axis: [0, 1, 0])).act([0, 0, 1])
        let visible = normal.z >= 0 ? 0 : 1
        if abs(normal.z) > 0.12, visible != face { face = visible }
        if turningTo == face { turningTo = nil }
    }

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive,
              !UIAccessibility.isReduceMotionEnabled else { return }
        motion.deviceMotionUpdateInterval = 1 / 60
        motion.startDeviceMotionUpdates()
    }

    #if DEBUG
    /// Porta la scena in un punto preciso per le immagini di controllo.
    func pose(_ name: String) {
        switch name {
        case "opening":
            open()
            pull.target = 0.5
        case "out":
            open()
            pullOut()
        default:
            break
        }
    }
    #endif
}

private extension Optional {
    func asyncMap<Result>(_ change: (Wrapped) async throws -> Result) async rethrows -> Result? {
        guard let self else { return nil }
        return try await change(self)
    }
}
