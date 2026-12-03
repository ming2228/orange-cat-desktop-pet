import AppKit
import Metal
import QuartzCore
import simd

struct PetOverlayFrame {
    var presses: [(String, CGPoint)] = []
    var musicAnchors: [CGPoint] = []
    var sleepIconAnchor: CGPoint?
}

final class PetRenderer {
    static let keyboardTypes = ["64", "mac", "84", "87", "100", "104", "108"]
    let layer = CAMetalLayer()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let library: MTLLibrary
    private var modelPipeline: MTLRenderPipelineState?
    private(set) var externalPet: ExternalPet?
    private let depthState: MTLDepthStencilState
    private let translucentDepthState: MTLDepthStencilState
    private let wood: MTLTexture
    private let lighting: MTLTexture
    private let tailNormals: MTLBuffer
    private let sampleCount: Int
    private let resources: URL
    private let scene: MeshAsset
    let appearance: AppearanceCatalog
    private let appearanceDirectory: URL
    private(set) var selectedSkin: String
    private var skinTexture: MTLTexture?
    private(set) var visibleComponents = Set<String>()
    var hasMusicNoteAnchors: Bool {
        externalPet?.hasMusicNoteAnchors ?? (builtInHeadphones && scene.manifest.musicNoteAnchors?.count == 2)
    }
    var microphoneHeadphonesVisible: Bool { externalPet == nil && builtInMicrophoneHeadphones }
    private var builtInHeadphones = false
    private var builtInMicrophoneHeadphones = false
    private var mouth = MouthMotion()
    private var activeComponentRanges: [MeshManifest.IndexRange] = []
    private var keyboard: MeshAsset
    private var keyboardType = "64"
    private let motion = PetMotion()
    private var sleepTransition = SleepTransition()
    private var wakeInput = WakeInput()
    var isFullyAsleep: Bool { sleepTransition.finishedSleeping }
    private static let inFlightFrames = 2
    private let freeBuffers = DispatchSemaphore(value: PetRenderer.inFlightFrames)
    private var transformBuffers: [MTLBuffer] = []
    private var nextBuffer = 0
    private var windowTargets: RenderTargets?
    private let colorFormat: MTLPixelFormat = .bgra8Unorm
    private let keyboardOffset = 256 * MemoryLayout<simd_float4x4>.stride

    private struct RenderTargets {
        let depth: MTLTexture
        let multisample: MTLTexture?
    }

    init(resources: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
        else { throw PetError.metal("设备") }
        self.device = device
        self.queue = queue
        self.resources = resources
        let assetDirectory = resources.appendingPathComponent("orange-cat", isDirectory: true)
        let scene = try MeshAsset("scene", at: assetDirectory, device: device)
        let keyboard = try MeshAsset("keyboard-64", at: assetDirectory, device: device)
        let required = [
            "desk", "body", "head", "tail", "right ear", "left ear", "eye0", "eye1", "paw0", "paw1",
            "arm0", "arm1", "sleeping-eyes", "mouse pad", "mouse", "button1", "button2", "button4",
        ]
        guard required.allSatisfy({ scene.slots[$0] != nil }), scene.manifest.shoulders?.count == 2,
              scene.manifest.mouseContact != nil, keyboard.slots["keyboard"] == 0,
              let tailStart = scene.manifest.tailVertexStart, let tailCount = scene.manifest.tailVertexCount,
              tailStart >= 0, tailCount > 0, tailStart <= scene.manifest.vertexCount - tailCount
        else { throw PetError.resource("场景布局") }
        let normals = try Data(contentsOf: assetDirectory.appendingPathComponent("tail-normals.bin"))
        guard normals.count == tailCount * 24,
              let tailNormals = normals.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count) }
              })
        else { throw PetError.resource("尾巴法线") }
        self.tailNormals = tailNormals
        self.scene = scene
        self.keyboard = keyboard
        let appearanceDirectory = assetDirectory.appendingPathComponent("appearance", isDirectory: true)
        let appearance = try AppearanceCatalog.load(from: appearanceDirectory,
            componentParts: Set(scene.componentRanges.keys))
        self.appearanceDirectory = appearanceDirectory
        self.appearance = appearance
        selectedSkin = appearance.defaultSkin
        if let defaultSkin = appearance.skins.first(where: { $0.id == appearance.defaultSkin }) {
            skinTexture = try appearance.loadTexture(for: defaultSkin, from: appearanceDirectory, device: device)
        }
        let sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        self.sampleCount = sampleCount
        wood = try Self.loadTexture("wood.rgba", at: assetDirectory, side: 128, format: .rgba8Unorm_srgb,
                                    mipmapped: true, device: device)
        lighting = try Self.loadTexture("dfg.rg16f", at: assetDirectory, side: 16, format: .rg16Float,
                                        mipmapped: false, device: device)
        let library = try device.makeLibrary(
            source: String(contentsOf: resources.appendingPathComponent("Pet.metal"), encoding: .utf8),
            options: nil
        )
        self.library = library
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "petVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "petFragment")
        descriptor.rasterSampleCount = sampleCount
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = colorFormat
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        descriptor.depthAttachmentPixelFormat = .depth32Float
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depth) else { throw PetError.metal("深度缓冲") }
        self.depthState = depthState
        depth.isDepthWriteEnabled = false
        guard let translucent = device.makeDepthStencilState(descriptor: depth) else { throw PetError.metal("透明层深度") }
        translucentDepthState = translucent
        layer.device = device
        layer.pixelFormat = colorFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.maximumDrawableCount = Self.inFlightFrames

        for _ in 0..<Self.inFlightFrames {
            guard let buffer = device.makeBuffer(length: keyboardOffset * 2, options: .storageModeShared)
            else { throw PetError.metal("动画缓冲") }
            transformBuffers.append(buffer)
        }
        generateMipmaps([wood, keyboard.legends])
        if let skinTexture { generateMipmaps([skinTexture]) }
        selectComponents(Set(appearance.components.filter(\.defaultVisible).map(\.id)))
    }

    func selectSkin(_ id: String) throws {
        guard id != selectedSkin, let skin = appearance.skins.first(where: { $0.id == id }) else { return }
        let texture = try appearance.loadTexture(for: skin, from: appearanceDirectory, device: device)
        if let texture { generateMipmaps([texture]) }
        skinTexture = texture
        selectedSkin = id
    }

    func setComponent(_ id: String, visible: Bool) {
        guard let component = appearance.components.first(where: { $0.id == id }) else { return }
        var selected = visibleComponents
        if visible {
            if let group = component.exclusiveGroup {
                selected.subtract(appearance.components.filter { $0.exclusiveGroup == group }.map(\.id))
            }
            selected.insert(id)
        } else {
            selected.remove(id)
        }
        selectComponents(selected)
    }

    func selectComponents(_ requested: Set<String>) {
        visibleComponents = appearance.resolveComponents(requested)
        let drawnParts = Set(appearance.components.filter { visibleComponents.contains($0.id) }.flatMap(\.parts))
        activeComponentRanges = drawnParts.compactMap { scene.componentRanges[$0] }.sorted { $0.start < $1.start }
        builtInHeadphones = drawnParts.contains("headphones")
        builtInMicrophoneHeadphones = drawnParts.contains("headphones-boom")
        if !microphoneHeadphonesVisible { mouth = MouthMotion() }
    }

    func selectKeyboard(_ type: String) throws {
        guard type != keyboardType, Self.keyboardTypes.contains(type) else { return }
        let asset = try MeshAsset("keyboard-" + type, at: resources.appendingPathComponent("orange-cat"), device: device)
        guard asset.slots["keyboard"] == 0 else { throw PetError.resource("键盘布局") }
        generateMipmaps([asset.legends])
        keyboard = asset
        keyboardType = type
    }

    func convertExternalModel(_ package: ExternalModelPackage) throws -> ExternalModelData {
        try ExternalModelData.convert(package, resources: resources)
    }

    func prepareExternalModel(_ data: ExternalModelData) throws -> ExternalPet {
        guard let range = scene.manifest.characterRange, range.start >= 0, range.count > 0,
              range.start <= scene.baseOpaqueIndexCount - range.count
        else { throw PetError.resource("内置模型绘制范围") }
        if modelPipeline == nil {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "externalModelVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "externalModelFragment")
            descriptor.rasterSampleCount = sampleCount
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = colorFormat
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            modelPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        }
        let model = try ExternalPet(data: data, device: device, frameCount: Self.inFlightFrames)
        model.update(right: nil, left: nil, dt: 0, buffer: 0)
        return model
    }

    func useExternalModel(_ model: ExternalPet?) {
        externalPet = model
        mouth = MouthMotion()
    }

    func update(input: InputFrame, dt: Float, mouseOnLeft: Bool, keyboardFacesScreen: Bool,
                bubbles: Bool, music: Bool, microphoneActive: Bool, size: CGSize, sleeping: Bool = false,
                musicPlaying: Bool = false) -> PetOverlayFrame {
        guard size.width > 0, size.height > 0 else { return PetOverlayFrame() }
        // Input samples precede this frame, including the frame that finishes waking.
        let visualInput = wakeInput.forRendering(input, awake: !sleeping && sleepTransition.progress == 0)
        let progress = sleepTransition.advance(sleeping: sleeping, elapsed: dt)
        let camera = simd_float4x4.camera(aspect: Float(size.width / size.height))
        let (pose, body, keys, presses) = motion.update(
            input: visualInput, dt: dt, mouseOnLeft: mouseOnLeft, keyboardFacesScreen: keyboardFacesScreen,
            bubbles: bubbles, scene: scene, keyboard: keyboard, camera: camera,
            workstationScale: externalPet?.workstationScale ?? 1, sleepProgress: progress
        )
        var frame = pose
        if !sleeping && progress < 0.45 && microphoneHeadphonesVisible {
            frame.mouthOpening = mouth.update(microphoneActive: microphoneActive, dt: dt)
        }
        draw(frame: frame, body: body, keys: keys, dt: dt, musicPlaying: musicPlaying)
        return PetOverlayFrame(presses: locations(presses, camera: camera, size: size),
            musicAnchors: music && !sleeping && progress < 0.45 ? headphoneAnchors(body, camera: camera, size: size) : [],
            sleepIconAnchor: sleeping && isFullyAsleep ? sleepIconAnchor(body, camera: camera, size: size) : nil)
    }

    private func locations(_ presses: [PressBubble], camera: simd_float4x4, size: CGSize) -> [(String, CGPoint)] {
        presses.map { bubble in
            (bubble.label, project(bubble.point + SIMD3(0, 0.14, 0), camera: camera, size: size))
        }
    }

    private func headphoneAnchors(_ body: [simd_float4x4], camera: simd_float4x4, size: CGSize) -> [CGPoint] {
        if let externalPet {
            let points = externalPet.musicNotePositions.map { project($0, camera: camera, size: size) }
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return [] }
            return points.sorted { $0.x < $1.x }
        }
        guard hasMusicNoteAnchors, let index = scene.slots["headphones"], let anchors = scene.manifest.musicNoteAnchors
        else { return [] }
        return anchors.map { project(body[index].transform($0), camera: camera, size: size) }
    }

    private func sleepIconAnchor(_ body: [simd_float4x4], camera: simd_float4x4, size: CGSize) -> CGPoint {
        if externalPet != nil { return CGPoint(x: size.width * 0.72, y: size.height * 0.71) }
        let ear = body[scene.slots["left ear"]!].transform(SIMD3(0.16, 0.57, 0.06))
        let tip = project(ear, camera: camera, size: size)
        return CGPoint(x: tip.x + size.width * 0.042, y: tip.y + size.height * 0.018)
    }

    private func project(_ position: SIMD3<Float>, camera: simd_float4x4, size: CGSize) -> CGPoint {
        let point = camera.transform(position)
        return CGPoint(x: size.width * CGFloat(point.x + 1) / 2, y: size.height * CGFloat(point.y + 1) / 2)
    }

    private func draw(frame: SceneFrame, body: [simd_float4x4], keys: [simd_float4x4], dt: Float, musicPlaying: Bool) {
        guard freeBuffers.wait(timeout: .now()) == .success else { return }
        let gate = freeBuffers
        guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else {
            gate.signal()
            return
        }
        let color = drawable.texture
        if windowTargets?.depth.width != color.width || windowTargets?.depth.height != color.height {
            windowTargets = makeTargets(width: color.width, height: color.height)
        }
        guard let targets = windowTargets, encode(frame: frame, body: body, keys: keys,
             into: color, targets: targets, command: command, bufferIndex: nextBuffer, dt: dt, musicPlaying: musicPlaying)
        else {
            gate.signal()
            return
        }
        nextBuffer = (nextBuffer + 1) % transformBuffers.count
        command.addCompletedHandler { _ in gate.signal() }
        command.present(drawable)
        command.commit()
    }

    private func makeTargets(width: Int, height: Int) -> RenderTargets? {
        let description = MTLTextureDescriptor()
        description.width = width
        description.height = height
        description.textureType = sampleCount == 1 ? .type2D : .type2DMultisample
        description.sampleCount = sampleCount
        description.storageMode = sampleCount > 1 && device.supportsFamily(.apple7) ? .memoryless : .private
        description.usage = .renderTarget
        description.pixelFormat = .depth32Float
        guard let depth = device.makeTexture(descriptor: description) else { return nil }
        if sampleCount == 1 { return RenderTargets(depth: depth, multisample: nil) }
        description.pixelFormat = colorFormat
        guard let color = device.makeTexture(descriptor: description) else { return nil }
        return RenderTargets(depth: depth, multisample: color)
    }

    private func encode(frame: SceneFrame, body: [simd_float4x4], keys: [simd_float4x4],
                        into color: MTLTexture, targets: RenderTargets, command: MTLCommandBuffer,
                        bufferIndex: Int, dt: Float, musicPlaying: Bool) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targets.multisample ?? color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = targets.multisample == nil ? .store : .multisampleResolve
        if targets.multisample != nil { pass.colorAttachments[0].resolveTexture = color }
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.depthAttachment.texture = targets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        let model = externalPet
        let curvePaws: ForepawTransforms? = model?.usesCurveArms == true
            ? (right: body[scene.slots["paw0"]!], left: body[scene.slots["paw1"]!]) : nil
        model?.update(right: motion.modelTargets.right, left: motion.modelTargets.left,
            dt: dt, buffer: bufferIndex, sleepProgress: frame.sleepProgress, musicPlaying: musicPlaying, curvePaws: curvePaws)
        let buffer = transformBuffers[bufferIndex]
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
        var frame = frame
        if let curves = model?.armCurves {
            frame.rightArm = curves.right
            frame.leftArm = curves.left
        }
        encoder.setVertexBytes(&frame, length: MemoryLayout<SceneFrame>.stride, index: 1)
        encoder.setFragmentTexture(wood, index: 1)
        encoder.setFragmentTexture(lighting, index: 2)
        encoder.setFragmentTexture(skinTexture ?? wood, index: 3)
        var skinEnabled: UInt32 = skinTexture == nil ? 0 : 1
        for (matrices, offset) in [(body, 0), (keys, keyboardOffset)] {
            matrices.withUnsafeBytes { raw in
                buffer.contents().advanced(by: offset).copyMemory(from: raw.baseAddress!, byteCount: raw.count)
            }
        }
        for translucent in [false, true] {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setCullMode(.back)
            encoder.setVertexBuffer(tailNormals, offset: 0, index: 3)
            encoder.setFragmentBytes(&skinEnabled, length: MemoryLayout<UInt32>.stride, index: 0)
            encoder.setDepthStencilState(translucent ? translucentDepthState : depthState)
            for (asset, offset) in [(scene, 0), (keyboard, keyboardOffset)] {
                let start = translucent ? asset.manifest.opaqueIndexCount : 0
                let end = translucent ? asset.manifest.indexCount : asset.baseOpaqueIndexCount
                let drawsComponents = model == nil && !translucent && asset === scene && !activeComponentRanges.isEmpty
                guard end > start || drawsComponents else { continue }
                encoder.setVertexBuffer(asset.geometry, offset: 0, index: 0)
                encoder.setVertexBuffer(buffer, offset: offset, index: 2)
                encoder.setFragmentTexture(asset.legends, index: 0)
                func drawRange(_ from: Int, _ to: Int) {
                    if to > from {
                        encoder.drawIndexedPrimitives(type: .triangle, indexCount: to - from, indexType: .uint32,
                            indexBuffer: asset.geometry, indexBufferOffset: asset.indexOffset + from * 4)
                    }
                }
                if model != nil && asset === scene && !translucent, let range = asset.manifest.characterRange {
                    drawRange(start, range.start)
                    drawRange(range.start + range.count, end)
                } else {
                    drawRange(start, end)
                }
                if drawsComponents {
                    for range in activeComponentRanges {
                        encoder.drawIndexedPrimitives(type: .triangle, indexCount: range.count, indexType: .uint32,
                            indexBuffer: asset.geometry, indexBufferOffset: asset.indexOffset + range.start * 4)
                    }
                }
            }
            if let model, let modelPipeline {
                encoder.setRenderPipelineState(modelPipeline)
                let pose = model.poseBuffers[bufferIndex]
                encoder.setVertexBuffer(pose, offset: 0, index: 2)
                let matrices = UnsafePointer(pose.contents().assumingMemoryBound(to: simd_float4x4.self))
                for primitive in model.drawOrder(translucent: translucent, camera: frame.camera, matrices: matrices) {
                    var offset = UInt32(primitive.matrixOffset)
                    var surface = primitive.surface
                    let alternate = primitive.alternateMaps[model.selectedSkin]
                    if alternate != nil { surface.textures |= 1 }
                    var morphLayout = primitive.morphLayout
                    var curveArm = primitive.curveArm?.rawValue ?? 0
                    if primitive.usesVertexFacing {
                        // The shader resolves facing from the weighted vertex transform.
                        encoder.setFrontFacing(.counterClockwise)
                        encoder.setCullMode(.none)
                    } else {
                        let mirrored = simd_determinant(matrices[primitive.matrixOffset]) < 0
                        encoder.setFrontFacing(mirrored ? .clockwise : .counterClockwise)
                        encoder.setCullMode(primitive.doubleSided ? .none : .back)
                    }
                    encoder.setVertexBuffer(primitive.vertices, offset: 0, index: 0)
                    encoder.setVertexBytes(&offset, length: MemoryLayout<UInt32>.stride, index: 3)
                    encoder.setVertexBuffer(primitive.deltas ?? primitive.vertices, offset: 0, index: 4)
                    encoder.setVertexBytes(&morphLayout, length: MemoryLayout<SIMD3<UInt32>>.stride, index: 5)
                    encoder.setVertexBytes(&curveArm, length: MemoryLayout<UInt32>.stride, index: 6)
                    for (slot, original) in primitive.textures.enumerated() {
                        let map = slot == 0 ? alternate ?? original : original
                        encoder.setFragmentTexture(map.image ?? wood, index: 4 + slot)
                        encoder.setFragmentSamplerState(map.sampler, index: slot)
                    }
                    encoder.setFragmentBytes(&surface, length: MemoryLayout<ExternalPet.Surface>.stride, index: 0)
                    encoder.drawIndexedPrimitives(type: .triangle, indexCount: primitive.indices.length / 4,
                        indexType: .uint32, indexBuffer: primitive.indices, indexBufferOffset: 0)
                }
            }
        }
        encoder.endEncoding()
        return true
    }

    func snapshot(input: InputFrame, mouseOnLeft: Bool = false, dt: Float = 1 / 30,
                  music: Bool = false, mouthOpening: Float = 0, sleeping: Bool = false,
                  sleepProgress: Float? = nil, sleepIconTime: TimeInterval? = nil) throws -> NSBitmapImageRep {
        let progress = sleepProgress ?? (sleeping ? 1 : 0)
        let width = 440
        let height = 360
        let rowBytes = (width * 4 + 255) & ~255
        let camera = simd_float4x4.camera(aspect: Float(width) / Float(height))
        let (pose, body, keys, presses) = motion.update(
            input: input, dt: dt, mouseOnLeft: mouseOnLeft, keyboardFacesScreen: false,
            bubbles: true, scene: scene, keyboard: keyboard, camera: camera,
            workstationScale: externalPet?.workstationScale ?? 1, sleepProgress: progress
        )
        var frame = pose
        frame.mouthOpening = progress == 0 && microphoneHeadphonesVisible ? mouthOpening : 0
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: colorFormat, width: width, height: height, mipmapped: false
        )
        description.storageMode = .private
        description.usage = .renderTarget
        guard let color = device.makeTexture(descriptor: description), let targets = makeTargets(width: width, height: height),
              let pixels = device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let command = queue.makeCommandBuffer(),
              encode(frame: frame, body: body, keys: keys, into: color, targets: targets,
                     command: command, bufferIndex: 0, dt: dt, musicPlaying: music),
              let blit = command.makeBlitCommandEncoder()
        else { throw PetError.metal("离屏渲染") }
        blit.copy(from: color, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1), to: pixels, destinationOffset: 0,
                  destinationBytesPerRow: rowBytes, destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        let data = Data(bytes: pixels.contents(), count: rowBytes * height)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw PetError.metal("离屏图像") }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let anchors = music && progress == 0 ? headphoneAnchors(body, camera: camera, size: bounds.size) : []
        let showsSleepIcon = progress == 1 && sleepIconTime != nil
        guard !presses.isEmpty || !anchors.isEmpty || showsSleepIcon else { return NSBitmapImageRep(cgImage: image) }
        let overlay = PressBubbles()
        overlay.layer.frame = bounds
        for (label, point) in locations(presses, camera: camera, size: bounds.size) {
            overlay.add(label, at: point, scale: 2, animated: false)
        }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw PetError.metal("叠加效果截图") }
        context.draw(image, in: bounds)
        if !anchors.isEmpty {
            let notes = MusicNotes()
            notes.layer.frame = bounds
            notes.emit(from: anchors, at: 0, scale: 2, animated: false)
            notes.layer.render(in: context)
        }
        if showsSleepIcon, let sleepIconTime {
            let icon = SleepIcon()
            let overlay = CALayer()
            overlay.frame = bounds
            overlay.addSublayer(icon.layer)
            let anchor = sleepIconAnchor(body, camera: camera, size: bounds.size)
            icon.update(from: anchor, at: 0, in: bounds)
            icon.update(from: anchor, at: sleepIconTime, in: bounds)
            overlay.render(in: context)
        }
        overlay.layer.render(in: context)
        guard let merged = context.makeImage() else { throw PetError.metal("叠加效果截图") }
        return NSBitmapImageRep(cgImage: merged)
    }

    private func generateMipmaps(_ textures: [MTLTexture]) {
        guard let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else { return }
        for texture in textures where texture.mipmapLevelCount > 1 { blit.generateMipmaps(for: texture) }
        blit.endEncoding()
        command.commit()
    }

    private static func loadTexture(_ name: String, at directory: URL, side: Int, format: MTLPixelFormat,
                                    mipmapped: Bool, device: MTLDevice) throws -> MTLTexture {
        let data = try Data(contentsOf: directory.appendingPathComponent(name))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: side, height: side, mipmapped: mipmapped
        )
        descriptor.usage = .shaderRead
        guard data.count == side * side * 4, let texture = device.makeTexture(descriptor: descriptor)
        else { throw PetError.resource(name) }
        data.withUnsafeBytes { raw in
            texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0,
                            withBytes: raw.baseAddress!, bytesPerRow: side * 4)
        }
        return texture
    }
}
