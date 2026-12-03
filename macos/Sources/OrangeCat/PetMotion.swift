import Foundation
import simd

struct SceneFrame {
    var camera: simd_float4x4
    var rightArm: simd_float4x4
    var leftArm: simd_float4x4
    var tailBend: SIMD4<Float>
    var mouthOpening: Float = 0
    var sleepProgress: Float = 0
    var closedEyes: UInt32 = 0
}

struct PressBubble {
    let label: String
    let point: SIMD3<Float>
}

typealias ForepawTransforms = (right: simd_float4x4, left: simd_float4x4)

final class PetMotion {
    private(set) var modelTargets: (right: SIMD3<Float>?, left: SIMD3<Float>?) = (nil, nil)
    private var mouseTarget = SIMD2<Float>.zero
    private var mouseOffset = SIMD2<Float>.zero
    private var mouseActive = false
    private var mouseIdleTime: Float = 0
    private var pawPositions: [SIMD3<Float>] = [
        SIMD3(-0.58, 0.70, 0.16), SIMD3(0.56, 0.70, 0.16),
    ]
    private var keyDepth: [String: Float] = [:]
    private var buttonDepth: [UInt8: Float] = [:]
    private var lean: Float = 0
    private var leanSide: Float = 0
    private var headTurn: Float = 0
    private var headPitch: Float = 0
    private var headRoll: Float = 0
    private var tailPhase: Float = 0
    private var activity: Float = 0
    private var tailLean: Float = 0
    private var earTurns: [Float] = [0, 0]
    private var age: Float = 0
    private var lastTailPress: Float = -.infinity
    private var lastEarPress: Float = -.infinity

    func update(input: InputFrame, dt: Float, mouseOnLeft: Bool, keyboardFacesScreen: Bool,
                bubbles: Bool, scene: MeshAsset, keyboard: MeshAsset, camera: simd_float4x4, workstationScale: Float,
                sleepProgress: Float = 0)
        -> (SceneFrame, [simd_float4x4], [simd_float4x4], [PressBubble]) {
        let side: Float = mouseOnLeft ? 1 : -1
        var desk = scene.local
        var board = keyboard.local
        var pressBubbles: [PressBubble] = []
        let boardIndex = keyboard.slots["keyboard"]!
        let boardShift = keyboard.manifest.keyboardOffset ?? 0.80
        let workstation = simd_float4x4(translation: SIMD3(0, 0.42 * (1 - workstationScale), 0),
            scale: SIMD3(repeating: workstationScale))
        board[boardIndex] = simd_float4x4(
            rotationX: 0, y: keyboardFacesScreen ? 0.07 : 0.07 + .pi,
            translation: SIMD3(-side * boardShift, 0.42, 1.00)
        )
        board[boardIndex] = workstation * board[boardIndex]
        let padIndex = scene.slots["mouse pad"]!
        let mousePart = scene.slots["mouse"]!
        desk[padIndex].position = SIMD3(1.42 * side, 0.42, 1.02)
        desk[padIndex] = workstation * desk[padIndex]
        desk[scene.slots["desk"]!] = workstation * desk[scene.slots["desk"]!]
        if let shadow = scene.slots["shadow workstation"] {
            desk[shadow] = workstation * desk[shadow]
        }
        if sleepProgress == 1 {
            modelTargets = (nil, nil)
            let pose = sleepingPose(scene: scene, camera: camera, desk: &desk)
            return (pose, scene.worldMatrices(from: desk), keyboard.worldMatrices(from: board), [])
        }

        age += dt
        let mouseIndex = mouseOnLeft ? 1 : 0
        let keyboardIndex = 1 - mouseIndex
        let keys = Set(input.keys).union(input.presses)
        let buttons = input.buttons | input.clicks
        if !input.presses.isEmpty || input.clicks != 0 {
            if age - lastTailPress >= 0.36 { lastTailPress = age }
            if age - lastEarPress >= 0.33 { lastEarPress = age }
        }
        updateMouse(input: input, dt: dt)
        let x = mouseOffset.x * (mouseOnLeft ? -1 : 1)
        let z = mouseOffset.y
        for index in board.indices where keyboard.manifest.parts[index].bubble != nil {
            let code = keyboard.manifest.parts[index].name
            let depth = damp(keyDepth[code] ?? 0, towards: keys.contains(code) ? 0.054 : 0, rate: 35, dt: dt)
            keyDepth[code] = depth
            board[index].position.y -= depth
        }

        for code in input.presses.suffix(8) where bubbles {
            let index = keyboard.slots[code] ?? boardIndex
            let label = keyboard.manifest.parts[index].bubble ?? scene.manifest.bubbleLabels?[code] ?? code
            let point = index == boardIndex ? board[boardIndex].position : board[boardIndex].transform(board[index].position)
            pressBubbles.append(PressBubble(label: label, point: point))
        }
        var reaches = pawPositions
        let typing = input.presses.last(where: { keyboard.slots[$0] != nil }) ?? input.keys.last
        let keyIndex = typing.flatMap { keyboard.slots[$0] }
        reaches[keyboardIndex] = keyIndex.map {
            board[boardIndex].transform(board[$0].position) + SIMD3(0, 0.16 * workstationScale, 0)
        } ?? SIMD3(-side * 0.56, 0.70, 0.16)

        desk[mousePart].position = SIMD3(x, 0, z)
        let mouseWorld = desk[padIndex] * desk[mousePart]
        var contact = scene.manifest.mouseContact!
        var pressedX: Float = 0
        var pressedCount: Float = 0
        for mask: UInt8 in [1, 2, 4] {
            let index = scene.slots["button\(mask)"]!
            let down = (buttons & mask) != 0
            let travel: Float = mask == 4 ? 0.039 : 0.031
            let depth = damp(buttonDepth[mask] ?? 0, towards: down ? travel : 0, rate: 42, dt: dt)
            buttonDepth[mask] = depth
            desk[index].position.y -= depth
            if down {
                pressedX += desk[index].position.x
                pressedCount += 1
            }
            if bubbles && (input.clicks & mask) != 0, let label = scene.manifest.parts[index].bubble {
                pressBubbles.append(PressBubble(label: label, point: mouseWorld.transform(desk[index].position)))
            }
        }
        if pressedCount > 0 { contact += SIMD3(pressedX * 0.68 / pressedCount, -0.031, 0.075) }
        reaches[mouseIndex] = mouseActive ? mouseWorld.transform(contact) : SIMD3(side * 0.58, 0.70, 0.16)
        var externalTargets: [SIMD3<Float>?] = [nil, nil]
        if keyIndex != nil {
            externalTargets[keyboardIndex] = reaches[keyboardIndex] - SIMD3(0, 0.105 * workstationScale, 0)
        }
        if mouseActive {
            externalTargets[mouseIndex] = reaches[mouseIndex] - SIMD3(0, 0.122 * workstationScale, 0)
        }
        modelTargets = (externalTargets[0], externalTargets[1])

        let bodyIndex = scene.slots["body"]!
        let headIndex = scene.slots["head"]!
        let tailIndex = scene.slots["tail"]!
        let shoulders = scene.manifest.shoulders!
        let keyboardTarget = reaches[keyboardIndex]
        let difference = keyboardTarget - (scene.local[bodyIndex].position + shoulders[keyboardIndex])
        let stretch = keyIndex == nil ? 0 : smoothstep(simd_length(SIMD2(difference.x, difference.z)), from: 1, to: 2.42)
        let across = clamp((keyboardTarget.x - 0.045) / 1.65, 1) * stretch
        lean = damp(lean, towards: stretch, rate: 9, dt: dt)
        leanSide = damp(leanSide, towards: across, rate: 9, dt: dt)
        var bodyPosition = scene.local[bodyIndex].position
        bodyPosition.x += 0.23 * leanSide
        let lowerBody = smoothstep(sleepProgress, from: 0.06, to: 0.91)
        bodyPosition += (scene.local[bodyIndex].position - bodyPosition) * lowerBody
        let body = simd_float4x4(rotationX: interpolate(0.17 * lean, 0.23, lowerBody),
            z: -0.13 * leanSide * (1 - lowerBody), translation: bodyPosition,
            scale: SIMD3(1, 1, 1) + SIMD3(0.02, -0.26, 0.05) * lowerBody)
        desk[bodyIndex] = body
        headTurn = damp(headTurn, towards: x * 0.27, rate: 15, dt: dt)
        headPitch = damp(headPitch, towards: 0.06 * stretch, rate: 18, dt: dt)
        headRoll = damp(headRoll, towards: -0.10 * across, rate: 18, dt: dt)
        var headPosition = scene.local[headIndex].position
        headPosition.y += sin(age * 2) * 0.026
        let lowerHead = smoothstep(sleepProgress, from: 0.14, to: 0.98)
        headPosition += (SIMD3(0.04, 1.76, 0.02) - headPosition) * lowerHead
        desk[headIndex] = simd_float4x4(
            rotationX: interpolate(headPitch, 0.06, lowerHead), y: interpolate(headTurn, 0.05, lowerHead),
            z: interpolate(headRoll, -0.17, lowerHead),
            translation: headPosition, scale: SIMD3(0.82, 0.87, 0.86)
        )

        let flick = twitch(age - lastTailPress, duration: 0.36)
        let blink = max(0, 1 - abs(age.truncatingRemainder(dividingBy: 4.6) - 4.30) / 0.115)
        let closeEyes = smoothstep(sleepProgress, from: 0.35, to: 0.83)
        let earMotion = 1 - smoothstep(sleepProgress, from: 0.18, to: 0.9)
        for (index, name) in ["right ear", "left ear"].enumerated() {
            let sign: Float = index == 0 ? -1 : 1
            let offset: Float = index == 0 ? 0.8 : 3.9
            let sway = sin(age * 1.55 + offset)
            let idle = twitch((age + offset).truncatingRemainder(dividingBy: 7.1), duration: 0.29)
            let twitchAfterPress = twitch(age - lastEarPress - Float(index) * 0.048, duration: 0.26)
            let pointer = mouseActive ? clamp(x / 0.45, 1) : 0
            let turn = pointer * (pointer * sign >= 0 ? 0.14 : 0.07)
            earTurns[index] = damp(earTurns[index], towards: turn, rate: 9, dt: dt)
            let earIndex = scene.slots[name]!
            desk[earIndex] = simd_float4x4(
                rotationX: (0.025 * sway + 0.13 * twitchAfterPress - 0.16 * idle) * earMotion,
                y: sign * 0.17 + (earTurns[index] + sign * 0.075 * idle) * earMotion,
                z: -sign * 0.24 + (0.018 * sway + sign * (0.075 * twitchAfterPress - 0.13 * idle)) * earMotion,
                translation: scene.local[earIndex].position, scale: SIMD3(sign, 0.88, 1)
            )
            let eye = scene.slots["eye\(index)"]!
            desk[eye].columns.1 *= 1 - min(0.96, max(0.91 * blink, closeEyes))
            if closeEyes >= 0.96 { desk[eye].position.x += 100 }
        }
        activity = damp(activity, towards: mouseActive || !keys.isEmpty ? 1 : 0, rate: 5, dt: dt)
        tailPhase += (1.70 + activity * 1.35) * dt
        let pointerLean = mouseActive ? clamp(x / 0.5, 1) * 0.10 : 0
        tailLean = damp(tailLean, towards: pointerLean, rate: 8, dt: dt)
        let settleTail = smoothstep(sleepProgress, from: 0.24, to: 0.97)
        desk[tailIndex] = simd_float4x4(
            rotationX: 0.02 * settleTail,
            y: interpolate(sin(tailPhase) * (0.14 + 0.08 * activity) - tailLean, -0.13, settleTail),
            z: -0.58 * settleTail,
            translation: scene.local[tailIndex].position
        )
        let swing = sin(tailPhase - 0.6) * (0.46 + 0.17 * activity) + 0.34 * flick
        let curl = sin(tailPhase * 0.73 + 0.78) * 0.32 + 0.78 * flick
        let tailBend = SIMD4(interpolate(swing, 0.22, settleTail), interpolate(curl, 0.72, settleTail),
            Float(scene.manifest.tailVertexStart!), Float(scene.manifest.tailVertexCount!))
        let inverseBody = simd_inverse(body)
        let foldPaws = smoothstep(sleepProgress, from: 0, to: 0.78)
        var arms: [simd_float4x4] = []
        for index in 0..<2 {
            let rate: Float = index == mouseIndex ? 45 : 31
            pawPositions[index] += (reaches[index] - pawPositions[index]) * (1 - exp(-rate * dt))
            let side: Float = index == 0 ? -1 : 1
            let restingPaw = SIMD3<Float>(side * 0.30, 0.57, 0.57)
            let paw = inverseBody.transform(pawPositions[index] + (restingPaw - pawPositions[index]) * foldPaws)
            let direction = paw - shoulders[index]
            desk[scene.slots["paw\(index)"]!] = simd_float4x4(
                rotationX: 0, y: interpolate(clamp(atan2(direction.x, max(0.30, direction.z)) * 0.30, 0.34),
                    -side * 0.30, foldPaws),
                translation: paw
            )
            arms.append(Self.armCurve(from: shoulders[index], to: paw, outward: side))
        }
        return (
            SceneFrame(camera: camera, rightArm: arms[0], leftArm: arms[1], tailBend: tailBend,
                sleepProgress: sleepProgress, closedEyes: closeEyes >= 0.96 ? 1 : 0),
            scene.worldMatrices(from: desk), keyboard.worldMatrices(from: board), pressBubbles
        )
    }

    private func sleepingPose(scene: MeshAsset, camera: simd_float4x4, desk: inout [simd_float4x4]) -> SceneFrame {
        let bodyIndex = scene.slots["body"]!
        let body = simd_float4x4(rotationX: 0.23, translation: scene.local[bodyIndex].position,
            scale: SIMD3(1.02, 0.74, 1.05))
        desk[bodyIndex] = body
        desk[scene.slots["head"]!] = simd_float4x4(rotationX: 0.06, y: 0.05, z: -0.17,
            translation: SIMD3(0.04, 1.76, 0.02), scale: SIMD3(0.82, 0.87, 0.86))
        let tail = scene.slots["tail"]!
        desk[tail] = simd_float4x4(rotationX: 0.02, y: -0.13, z: -0.58, translation: scene.local[tail].position)
        let inverseBody = simd_inverse(body)
        var arms: [simd_float4x4] = []
        for index in 0..<2 {
            let side: Float = index == 0 ? -1 : 1
            desk[scene.slots["eye\(index)"]!].position.x += 100
            let paw = inverseBody.transform(SIMD3(side * 0.30, 0.57, 0.57))
            desk[scene.slots["paw\(index)"]!] = simd_float4x4(y: -side * 0.30, translation: paw)
            arms.append(Self.armCurve(from: scene.manifest.shoulders![index], to: paw, outward: side))
        }
        let tailBend = SIMD4<Float>(0.22, 0.72, Float(scene.manifest.tailVertexStart!), Float(scene.manifest.tailVertexCount!))
        return SceneFrame(camera: camera, rightArm: arms[0], leftArm: arms[1], tailBend: tailBend,
            sleepProgress: 1, closedEyes: 1)
    }

    private func interpolate(_ from: Float, _ to: Float, _ amount: Float) -> Float {
        from + (to - from) * amount
    }

    private func updateMouse(input: InputFrame, dt: Float) {
        if input.protected {
            mouseTarget = .zero
            mouseOffset = .zero
            mouseActive = false
            mouseIdleTime = 0
            return
        }
        let moved = input.dx != 0 || input.dy != 0
        mouseIdleTime = moved || input.clicks != 0 ? 0 : mouseIdleTime + dt
        if moved || input.buttons != 0 || input.clicks != 0 { mouseActive = true }
        let returning = mouseIdleTime > 0.65 && input.buttons == 0
        if moved {
            mouseTarget.x = clamp(mouseTarget.x - input.dx * 0.008, 0.37)
            mouseTarget.y = clamp(mouseTarget.y - input.dy * 0.008, 0.30)
        } else if returning {
            mouseTarget *= exp(-4 * dt)
        }
        mouseOffset += (mouseTarget - mouseOffset) * (1 - exp(-29 * dt))
        if returning && simd_length(mouseOffset) <= 0.015 {
            mouseTarget = .zero
            mouseOffset = .zero
            mouseActive = false
        }
    }

    static func armCurve(from shoulder: SIMD3<Float>, to paw: SIMD3<Float>, outward: Float) -> simd_float4x4 {
        let exit = shoulder + SIMD3(0.19 * outward, -0.14, 0.23)
        let length = simd_distance(paw, shoulder)
        let bend = smoothstep(length, from: 0.08, to: 0.62)
        let wrist = paw + SIMD3(0, 0.025 * bend, -0.065 * bend + (length < 0.05 ? 0.05 : 0))
        let forearm = shoulder + (wrist - shoulder) * 0.72 + SIMD3(0.09 * outward * bend, 0.10 * bend, 0)
        return simd_float4x4(SIMD4(shoulder, 0), SIMD4(exit, 0), SIMD4(forearm, 0), SIMD4(wrist, 0))
    }

    private func twitch(_ age: Float, duration: Float) -> Float {
        guard age >= 0 && age < duration else { return 0 }
        let amount = sin(.pi * age / duration)
        return amount * amount
    }
}
