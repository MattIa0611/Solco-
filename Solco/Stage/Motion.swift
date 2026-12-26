import Foundation
import simd

/// Molla a smorzamento critico risolta in forma esatta: resta fluida e stabile a qualsiasi frequenza dello schermo.
struct Spring {
    var value: Float
    var target: Float
    var velocity: Float = 0
    var speed: Float

    init(_ value: Float, speed: Float = 9) {
        self.value = value
        self.target = value
        self.speed = speed
    }

    mutating func step(_ dt: Float) {
        let offset = value - target
        let decay = exp(-speed * dt)
        let push = (velocity + speed * offset) * dt
        value = target + (offset + push) * decay
        velocity = (velocity - speed * push) * decay
    }

    mutating func jump(_ new: Float) {
        value = new
        target = new
        velocity = 0
    }
}

struct Spring3 {
    var x: Spring
    var y: Spring
    var z: Spring

    init(_ value: SIMD3<Float>, speed: Float = 7) {
        x = Spring(value.x, speed: speed)
        y = Spring(value.y, speed: speed)
        z = Spring(value.z, speed: speed)
    }

    var value: SIMD3<Float> { [x.value, y.value, z.value] }

    var target: SIMD3<Float> {
        get { [x.target, y.target, z.target] }
        set {
            x.target = newValue.x
            y.target = newValue.y
            z.target = newValue.z
        }
    }

    mutating func step(_ dt: Float) {
        x.step(dt)
        y.step(dt)
        z.step(dt)
    }
}
