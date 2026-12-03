import Foundation
import simd

struct ExternalModelRigData: Codable {
    struct Node: Codable {
        let parent: Int
        var position: [Float]
        var rotation: [Float]
        var scale: [Float]
        var weights: [Float]
    }

    struct Skin: Codable {
        let joints: [Int]
        let inverseBinds: [[Float]]
        let bind: [Float]
        let detachedInverse: [Float]?
    }

    struct Mesh: Codable {
        let node: Int
        let skin: Skin?
    }

    struct Arm: Codable {
        let nodes: [Int]
        let followForearm: Bool
    }

    struct Clip: Codable {
        struct Track: Codable {
            enum Property: String, Codable { case position, rotation, scale, weights }
            enum Interpolation: String, Codable { case step, linear, cubic }
            let node: Int
            let property: Property
            let interpolation: Interpolation
            let times: [Float]
            let values: [Float]

            func sample(at time: Float, width: Int) -> [Float] {
                var lower = 0
                var upper = times.count
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if times[middle] <= time { lower = middle + 1 } else { upper = middle }
                }
                let first = max(0, lower - 1)
                let second = min(times.count - 1, lower)
                let stride = interpolation == .cubic ? 3 * width : width
                let offset = interpolation == .cubic ? width : 0
                let from = first * stride + offset
                let to = second * stride + offset
                let length = times[second] - times[first]
                if length == 0 || time <= times[0] || interpolation == .step {
                    return Array(values[from..<from + width])
                }
                let amount = (time - times[first]) / length
                if interpolation == .linear {
                    return ExternalModelRig.blend(Array(values[from..<from + width]),
                        Array(values[to..<to + width]), amount, rotation: property == .rotation)
                }
                let squared = amount * amount
                let cubed = squared * amount
                let result = (0..<width).map { i in
                    (2 * cubed - 3 * squared + 1) * values[from + i]
                    + (cubed - 2 * squared + amount) * length * values[from + width + i]
                    + (-2 * cubed + 3 * squared) * values[to + i]
                    + (cubed - squared) * length * values[to - width + i]
                }
                return property == .rotation ? ExternalModelRig.quaternion(result).vector.array : result
            }
        }
        let duration: Float
        let tracks: [Track]
    }

    struct TriggerAnimations: Codable {
        struct Binding: Codable {
            enum Event: String, Codable { case componentShown, musicPlaying }
            let trigger: Event
            let component: String
            let clip: Int
        }

        let bindings: [Binding]
        let clips: [Clip]
    }

    struct MusicNoteAnchors: Codable {
        let component: String
        let nodes: [Int]
    }

    let nodes: [Node]
    let meshes: [Mesh]
    let arms: [Arm]
    let idle: Clip?
    let sleep: Clip?
    let triggerAnimations: TriggerAnimations?
    let musicNoteAnchors: [MusicNoteAnchors]?

    func validate() throws {
        func contents(_ values: [Float], count: Int) -> Bool { values.count == count && values.allSatisfy(\.isFinite) }
        guard !nodes.isEmpty, nodes.count <= 100_000, arms.count == 2 else { throw ExternalModelData.invalid }
        for (index, node) in nodes.enumerated() {
            guard (index == 0 ? node.parent == -1 : (0..<index).contains(node.parent)),
                  contents(node.position, count: 3), contents(node.rotation, count: 4), contents(node.scale, count: 3),
                  node.weights.count <= 64, node.weights.allSatisfy(\.isFinite),
                  simd_length_squared(SIMD4(node.rotation[0], node.rotation[1], node.rotation[2], node.rotation[3])) > 0
            else { throw ExternalModelData.invalid }
        }
        for arm in arms {
            guard arm.nodes.count == 4, arm.nodes.allSatisfy(nodes.indices.contains),
                  zip(arm.nodes, arm.nodes.dropFirst()).allSatisfy({ nodes[$0.1].parent == $0.0 })
            else { throw ExternalModelData.invalid }
        }
        for mesh in meshes {
            guard nodes.indices.contains(mesh.node) else { throw ExternalModelData.invalid }
            if let skin = mesh.skin {
                guard !skin.joints.isEmpty, skin.joints.allSatisfy(nodes.indices.contains),
                      skin.inverseBinds.count == skin.joints.count, skin.inverseBinds.allSatisfy({ contents($0, count: 16) }),
                      contents(skin.bind, count: 16), skin.detachedInverse.map({ contents($0, count: 16) }) ?? true
                else { throw ExternalModelData.invalid }
            }
        }
        if let animations = triggerAnimations {
            let shown = animations.bindings.filter { $0.trigger == .componentShown }.map(\.component)
            let music = animations.bindings.filter { $0.trigger == .musicPlaying }.map(\.component)
            guard (1...64).contains(animations.bindings.count),
                  (1...animations.bindings.count).contains(animations.clips.count),
                  Set(shown).count == shown.count, Set(music).count == music.count,
                  animations.bindings.allSatisfy({ animations.clips.indices.contains($0.clip) }),
                  animations.clips.allSatisfy({ $0.duration > 0 && !$0.tracks.isEmpty })
            else { throw ExternalModelData.invalid }
        }
        if let anchors = musicNoteAnchors {
            guard anchors.count <= 32, Set(anchors.map(\.component)).count == anchors.count,
                  anchors.allSatisfy({ Set($0.nodes).count == 2 && $0.nodes.count == 2 && $0.nodes.allSatisfy(nodes.indices.contains) })
            else { throw ExternalModelData.invalid }
        }
        for clip in [idle, sleep].compactMap({ $0 }) + (triggerAnimations?.clips ?? []) {
            guard clip.duration.isFinite, clip.duration >= 0 else { throw ExternalModelData.invalid }
            for track in clip.tracks {
                guard nodes.indices.contains(track.node), !track.times.isEmpty,
                      track.times.allSatisfy({ $0.isFinite && $0 >= 0 }),
                      zip(track.times, track.times.dropFirst()).allSatisfy({ $0.0 <= $0.1 })
                else { throw ExternalModelData.invalid }
                let width = nodes[track.node][track.property].count
                let stride = width * (track.interpolation == .cubic ? 3 : 1)
                guard stride > 0, track.values.count / stride == track.times.count,
                      track.values.count % stride == 0, track.values.allSatisfy(\.isFinite)
                else { throw ExternalModelData.invalid }
            }
        }
    }
}

private extension ExternalModelRigData.Node {
    subscript(property: ExternalModelRigData.Clip.Track.Property) -> [Float] {
        get {
            switch property {
            case .position: position
            case .rotation: rotation
            case .scale: scale
            case .weights: weights
            }
        }
        set {
            switch property {
            case .position: position = newValue
            case .rotation: rotation = newValue
            case .scale: scale = newValue
            case .weights: weights = newValue
            }
        }
    }

    var transform: simd_float4x4 {
        var matrix = simd_float4x4(ExternalModelRig.quaternion(rotation))
        matrix.columns.0 *= scale[0]
        matrix.columns.1 *= scale[1]
        matrix.columns.2 *= scale[2]
        matrix.position = SIMD3(position[0], position[1], position[2])
        return matrix
    }
}

private extension SIMD4 where Scalar == Float {
    var array: [Float] { [x, y, z, w] }
}

final class ExternalModelRig {
    private struct AnimationTarget: Hashable {
        let node: Int
        let property: ExternalModelRigData.Clip.Track.Property
    }

    private struct Skin {
        let joints: [Int]
        let inverseBinds: [simd_float4x4]
        let bind: simd_float4x4
        let detachedInverse: simd_float4x4?
    }

    private let data: ExternalModelRigData
    private let skins: [Skin?]
    private var nodes: [ExternalModelRigData.Node]
    private var world: [simd_float4x4]
    private var aimed: [SIMD3<Float>] = [.zero, .zero]
    private var armLengths: [SIMD2<Float>] = []
    private var idleTime: Float = 0
    private var lastSleep: Float = 0
    private let shownBindings: [String: Int]
    private let musicBindings: [Int]
    private var triggerTimes: [Float?]
    private var pose: [Float]
    private(set) var armCurves: ForepawTransforms?

    init(_ data: ExternalModelRigData, poseLength: Int) throws {
        try data.validate()
        self.data = data
        let bindings = data.triggerAnimations?.bindings ?? []
        shownBindings = Dictionary(uniqueKeysWithValues: bindings.enumerated().compactMap { index, binding in
            binding.trigger == .componentShown ? (binding.component, index) : nil
        })
        musicBindings = bindings.indices.filter { bindings[$0].trigger == .musicPlaying }
        triggerTimes = Array(repeating: nil, count: bindings.count)
        nodes = data.nodes
        world = Array(repeating: matrix_identity_float4x4, count: nodes.count)
        pose = Array(repeating: 0, count: poseLength)
        skins = data.meshes.map { mesh in
            mesh.skin.map { Skin(joints: $0.joints, inverseBinds: $0.inverseBinds.map(Self.matrix),
                bind: Self.matrix($0.bind), detachedInverse: $0.detachedInverse.map(Self.matrix)) }
        }
        rebuildWorld()
        for (index, arm) in data.arms.enumerated() {
            let start = world[arm.nodes[0]].position
            let elbow = world[arm.nodes[1]].position
            let wrist = world[arm.nodes[2]].position
            let lengths = SIMD2(simd_distance(start, elbow), simd_distance(elbow, wrist))
            guard lengths.x.isFinite, lengths.y.isFinite, min(lengths.x, lengths.y) >= 0.001 else {
                throw ExternalModelData.invalid
            }
            armLengths.append(lengths)
            aimed[index] = world[arm.nodes[3]].position
        }
    }

    var hasPendingComponentAnimation: Bool {
        shownBindings.values.contains { triggerTimes[$0] != nil }
    }

    func observesMusic(visibleComponents: Set<String>) -> Bool {
        guard let animations = data.triggerAnimations else { return false }
        return musicBindings.contains { visibleComponents.contains(animations.bindings[$0].component) }
    }

    func visibleMusicNoteAnchors(_ components: Set<String>) -> ExternalModelRigData.MusicNoteAnchors? {
        data.musicNoteAnchors?.first { components.contains($0.component) }
    }

    func musicNotePositions(_ anchors: ExternalModelRigData.MusicNoteAnchors) -> [SIMD3<Float>] {
        anchors.nodes.map { world[$0].position }
    }

    func updateComponentVisibility(from previous: Set<String>, to visible: Set<String>, animate: Bool) {
        guard let animations = data.triggerAnimations else { return }
        for index in animations.bindings.indices {
            let binding = animations.bindings[index]
            let isVisible = visible.contains(binding.component)
            guard isVisible != previous.contains(binding.component) else { continue }
            triggerTimes[index] = animate && isVisible && binding.trigger == .componentShown ? 0 : nil
        }
    }

    func update(right: SIMD3<Float>?, left: SIMD3<Float>?, dt: Float, sleep: Float, musicPlaying: Bool,
                curvePaws: ForepawTransforms? = nil,
                visibleComponents: Set<String>,
                primitives: [ExternalPet.PrimitiveLayout], matrixCount: Int, into destination: UnsafeMutableRawPointer) {
        if sleep != 1 || lastSleep != 1 {
            nodes = data.nodes
            updateAnimation(dt: dt, sleep: sleep)
            updateTriggeredAnimations(dt: dt, awake: sleep == 0, musicPlaying: musicPlaying,
                visibleComponents: visibleComponents)
            rebuildWorld()
            if let curvePaws {
                applyCurvePaws(curvePaws)
            } else if data.sleep == nil || sleep == 0 {
                let step = sleep == 1 ? 1 : dt
                let leftChanged = solveArm(0, target: sleep > 0 ? nil : left, dt: step)
                let rightChanged = solveArm(1, target: sleep > 0 ? nil : right, dt: step)
                if leftChanged || rightChanged { rebuildWorld() }
            } else if lastSleep == 0 {
                for (index, arm) in data.arms.enumerated() { aimed[index] = world[arm.nodes[3]].position }
            }
            writePose(primitives, matrixCount: matrixCount)
            lastSleep = sleep
        }
        pose.withUnsafeBytes { destination.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
    }

    private func updateAnimation(dt: Float, sleep: Float) {
        var weights: [AnimationTarget: Float] = [:]
        func apply(_ clip: ExternalModelRigData.Clip, time: Float, weight: Float) {
            guard weight > 0 else { return }
            for track in clip.tracks {
                let key = AnimationTarget(node: track.node, property: track.property)
                let current = nodes[key.node][key.property]
                let sampled = track.sample(at: time, width: current.count)
                let total = weights[key, default: 0] + weight
                nodes[key.node][key.property] = Self.blend(current, sampled, weight / total,
                    rotation: key.property == .rotation)
                weights[key] = total
            }
        }
        let sleepingWeight = data.sleep == nil ? 0 : smoothstep(sleep, from: 0, to: 0.25)
        if let idle = data.idle {
            idleTime = idle.duration > 0 ? (idleTime + dt).truncatingRemainder(dividingBy: idle.duration) : 0
            apply(idle, time: idleTime, weight: 1 - sleepingWeight)
        }
        if let clip = data.sleep { apply(clip, time: clip.duration * sleep, weight: sleepingWeight) }
        for (key, weight) in weights where weight < 1 {
            nodes[key.node][key.property] = Self.blend(data.nodes[key.node][key.property],
                nodes[key.node][key.property], weight, rotation: key.property == .rotation)
        }
    }

    private func updateTriggeredAnimations(dt: Float, awake: Bool, musicPlaying: Bool,
                                           visibleComponents: Set<String>) {
        guard let animations = data.triggerAnimations else { return }
        func apply(_ clip: ExternalModelRigData.Clip, at time: Float) {
            for track in clip.tracks {
                nodes[track.node][track.property] = track.sample(at: time,
                    width: nodes[track.node][track.property].count)
            }
        }
        for index in musicBindings {
            let binding = animations.bindings[index]
            let puttingOn = shownBindings[binding.component].map { triggerTimes[$0] != nil } ?? false
            guard awake, musicPlaying, visibleComponents.contains(binding.component), !puttingOn else {
                triggerTimes[index] = nil
                continue
            }
            let clip = animations.clips[binding.clip]
            let time = triggerTimes[index] ?? 0
            apply(clip, at: time)
            triggerTimes[index] = (time + dt).truncatingRemainder(dividingBy: clip.duration)
        }
        guard awake else { return }
        // Apply one-shots last so they take priority over loops on shared tracks.
        for index in animations.bindings.indices where animations.bindings[index].trigger == .componentShown {
            guard let time = triggerTimes[index] else { continue }
            let clip = animations.clips[animations.bindings[index].clip]
            apply(clip, at: time)
            triggerTimes[index] = time == clip.duration ? nil : min(time + dt, clip.duration)
        }
    }

    private func rebuildWorld() {
        for (index, node) in nodes.enumerated() {
            world[index] = node.parent < 0 ? node.transform : world[node.parent] * node.transform
        }
    }

    private func applyCurvePaws(_ paws: ForepawTransforms) {
        for (arm, paw) in zip(data.arms, [paws.left, paws.right]) {
            let wrist = arm.nodes[2]
            let parent = world[nodes[wrist].parent]
            let position = simd_inverse(parent).transform(paw.position)
            nodes[wrist].position = [position.x, position.y, position.z]
            nodes[wrist].rotation = (Self.rotation(parent).inverse * Self.rotation(paw)).vector.array
        }
        rebuildWorld()
        armCurves = (
            right: PetMotion.armCurve(from: world[data.arms[1].nodes[0]].position, to: paws.right.position, outward: -1),
            left: PetMotion.armCurve(from: world[data.arms[0].nodes[0]].position, to: paws.left.position, outward: 1)
        )
    }

    private func solveArm(_ index: Int, target: SIMD3<Float>?, dt: Float) -> Bool {
        let arm = data.arms[index]
        let shoulder = arm.nodes[0], elbow = arm.nodes[1], wrist = arm.nodes[2], contact = arm.nodes[3]
        let start = world[shoulder].position, joint = world[elbow].position, end = world[wrist].position
        let restingContact = world[contact].position
        aimed[index] += ((target ?? restingContact) - aimed[index]) * (1 - exp(-27 * dt))
        guard simd_length_squared(aimed[index] - restingContact) >= 1e-8 else { return false }

        var wristOrientation = Self.rotation(world[wrist])
        var offset = restingContact - end
        if arm.followForearm {
            let rest = restingContact - joint, aimed = aimed[index] - joint
            let angle = atan2(aimed.x, aimed.z) - atan2(rest.x, rest.z)
            let turn = simd_quatf(angle: clamp(atan2(sin(angle), cos(angle)), 0.70), axis: SIMD3(0, 1, 0))
            offset = turn.act(offset)
            wristOrientation = turn * wristOrientation
        }
        let displacement = aimed[index] - offset - start
        let distance = simd_length(displacement)
        let direction = Self.normalized(distance < 1e-6 ? end - start : displacement)
        let lengths = armLengths[index]
        let reach = min(lengths.x + lengths.y - 1e-5, max(abs(lengths.x - lengths.y) + 1e-5, distance))
        let projection = (lengths.x * lengths.x - lengths.y * lengths.y + reach * reach) / (2 * reach)
        let height = sqrt(max(0, lengths.x * lengths.x - projection * projection))
        var bend = joint - start - direction * simd_dot(joint - start, direction)
        if simd_length_squared(bend) < 1e-8 {
            let fallback = SIMD3<Float>(index == 0 ? 0.65 : -0.65, -1, 0)
            bend = fallback - direction * simd_dot(fallback, direction)
        }
        if simd_length_squared(bend) < 1e-8 { bend = simd_cross(direction, SIMD3(0, 0, 1)) }
        point(shoulder, next: elbow, at: start + direction * projection + Self.normalized(bend) * height)
        point(elbow, next: wrist, at: start + direction * reach)
        nodes[wrist].rotation = (Self.rotation(world[elbow]).inverse * wristOrientation).vector.array
        return true
    }

    private func point(_ bone: Int, next: Int, at target: SIMD3<Float>) {
        let pivot = world[bone].position
        let from = Self.normalized((world[bone] * nodes[next].transform).position - pivot)
        let to = Self.normalized(target - pivot)
        let parent = world[nodes[bone].parent]
        let delta = Self.turn(from: from, to: to)
        nodes[bone].rotation = (Self.rotation(parent).inverse * delta * Self.rotation(world[bone])).vector.array
        world[bone] = parent * nodes[bone].transform
        world[next] = world[bone] * nodes[next].transform
    }

    private func writePose(_ primitives: [ExternalPet.PrimitiveLayout], matrixCount: Int) {
        pose.withUnsafeMutableBytes { buffer in
            for (index, mesh) in data.meshes.enumerated() {
                let primitive = primitives[index]
                let offset = primitive.matrixOffset * MemoryLayout<simd_float4x4>.stride
                if let skin = skins[index] {
                    let meshWorld = world[mesh.node]
                    let root = skin.detachedInverse.map { meshWorld * $0 }
                        ?? (simd_determinant(meshWorld) == 0 ? simd_float4x4(diagonal: .zero) : matrix_identity_float4x4)
                    for (joint, node) in skin.joints.enumerated() {
                        let matrix = root * world[node] * skin.inverseBinds[joint] * skin.bind
                        buffer.storeBytes(of: matrix, toByteOffset: offset + joint * 64, as: simd_float4x4.self)
                    }
                } else {
                    buffer.storeBytes(of: world[mesh.node], toByteOffset: offset, as: simd_float4x4.self)
                }
                for (target, value) in nodes[mesh.node].weights.enumerated() {
                    buffer.storeBytes(of: value, toByteOffset: (matrixCount * 16 + primitive.morphOffset + target) * 4,
                        as: Float.self)
                }
            }
        }
    }

    fileprivate static func blend(_ a: [Float], _ b: [Float], _ amount: Float, rotation: Bool) -> [Float] {
        if amount == 1 { return b }
        if rotation { return simd_slerp(quaternion(a), quaternion(b), amount).vector.array }
        return zip(a, b).map { $0.0 + ($0.1 - $0.0) * amount }
    }

    fileprivate static func quaternion(_ xyzw: [Float]) -> simd_quatf {
        let vector = SIMD4(xyzw[0], xyzw[1], xyzw[2], xyzw[3])
        return simd_length_squared(vector) > 0 ? simd_quatf(vector: simd_normalize(vector)) : simd_quatf()
    }

    private static func matrix(_ values: [Float]) -> simd_float4x4 {
        simd_float4x4(columns: (SIMD4(values[0], values[1], values[2], values[3]),
            SIMD4(values[4], values[5], values[6], values[7]), SIMD4(values[8], values[9], values[10], values[11]),
            SIMD4(values[12], values[13], values[14], values[15])))
    }

    private static func normalized(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        simd_length_squared(vector) > 1e-12 ? simd_normalize(vector) : SIMD3(0, 0, 1)
    }

    private static func rotation(_ matrix: simd_float4x4) -> simd_quatf {
        let (x, y, z, _) = matrix.columns
        return simd_normalize(simd_quatf(simd_float3x3(columns: (
            normalized(SIMD3(x.x, x.y, x.z)), normalized(SIMD3(y.x, y.y, y.z)), normalized(SIMD3(z.x, z.y, z.z))))))
    }

    private static func turn(from: SIMD3<Float>, to: SIMD3<Float>) -> simd_quatf {
        let w = 1 + simd_dot(from, to)
        if w < 1e-6 {
            let axis = abs(from.x) > abs(from.z) ? SIMD3(-from.y, from.x, 0) : SIMD3(0, -from.z, from.y)
            return simd_quatf(vector: SIMD4(simd_normalize(axis), 0))
        }
        return simd_quatf(vector: simd_normalize(SIMD4(simd_cross(from, to), w)))
    }
}
