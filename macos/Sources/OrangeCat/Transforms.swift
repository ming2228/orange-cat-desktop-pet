import simd

extension simd_float4x4 {
    var position: SIMD3<Float> {
        get { SIMD3(columns.3.x, columns.3.y, columns.3.z) }
        set { columns.3 = SIMD4(newValue, 1) }
    }

    init(rotationX x: Float = 0, y: Float = 0, z: Float = 0,
         translation: SIMD3<Float> = .zero, scale: SIMD3<Float> = SIMD3(repeating: 1)) {
        let pitch = simd_quatf(angle: x, axis: SIMD3(1, 0, 0))
        let yaw = simd_quatf(angle: y, axis: SIMD3(0, 1, 0))
        let roll = simd_quatf(angle: z, axis: SIMD3(0, 0, 1))
        self.init(pitch * yaw * roll)
        columns.0 *= scale.x
        columns.1 *= scale.y
        columns.2 *= scale.z
        position = translation
    }

    func transform(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let world = self * SIMD4(point, 1)
        return SIMD3(world.x, world.y, world.z)
    }

    static func camera(aspect: Float) -> Self {
        let eye = SIMD3<Float>(2.50, 4.90, 9.40)
        let direction = normalize(eye - SIMD3(-0.04, 1.48, 0.34))
        let right = normalize(cross(SIMD3(0, 1, 0), direction))
        let up = cross(direction, right)
        let view = simd_float4x4(rows: [
            SIMD4(right, -dot(right, eye)), SIMD4(up, -dot(up, eye)),
            SIMD4(direction, -dot(direction, eye)), SIMD4(0, 0, 0, 1),
        ])
        let halfHeight = max(2.10, 2.86 / aspect)
        let near: Float = 0.1
        let far: Float = 45
        let projection = simd_float4x4(
            SIMD4(1 / (halfHeight * aspect), 0, 0, 0),
            SIMD4(0, 1 / halfHeight, 0, 0),
            SIMD4(0, 0, 1 / (near - far), 0),
            SIMD4(0, 0, near / (near - far), 1)
        )
        return projection * view
    }
}

func damp(_ value: Float, towards target: Float, rate: Float, dt: Float) -> Float {
    value + (target - value) * (1 - exp(-rate * dt))
}

func clamp(_ value: Float, _ magnitude: Float) -> Float {
    max(-magnitude, min(magnitude, value))
}

func smoothstep(_ value: Float, from lower: Float, to upper: Float) -> Float {
    let amount = min(1, max(0, (value - lower) / (upper - lower)))
    return amount * amount * (3 - 2 * amount)
}
