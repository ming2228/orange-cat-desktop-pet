import AppKit
import ImageIO
import MetalKit
import simd

struct ModelImportError: LocalizedError {
    let message: String
    let arguments: [String]

    init(_ message: String, _ arguments: String...) {
        self.init(message, arguments: arguments)
    }

    init(_ message: String, arguments: [String]) {
        self.message = message
        self.arguments = arguments
    }

    var errorDescription: String? {
        arguments.isEmpty ? message : String(format: message, arguments: arguments)
    }
}

struct ExternalModelPackage {
    let manifest: String
    let glb: Data

    init(folder: URL) throws {
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw ModelImportError("请选择包含 model.json 和 pet.glb 的模型文件夹。")
        }
        let bytes = try Self.read("model.json", from: folder, limit: 64 * 1024)
        guard let manifest = String(data: bytes, encoding: .utf8) else {
            throw ModelImportError("model.json 必须是 UTF-8 文本。")
        }
        self.manifest = manifest
        glb = try Self.read("pet.glb", from: folder, limit: 25 * 1024 * 1024)
    }

    static func read(_ name: String, from folder: URL, limit: Int) throws -> Data {
        let url = folder.appendingPathComponent(name)
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true, let size = values?.fileSize else {
            throw ModelImportError("模型文件夹中缺少有效的 %@。", name)
        }
        guard size > 0, size <= limit else { throw ModelImportError("%@ 为空或超出大小限制。", name) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard !data.isEmpty, data.count <= limit else { throw ModelImportError("%@ 为空或超出大小限制。", name) }
        return data
    }

    var name: String {
        return (try? JSONDecoder().decode(ManifestName.self, from: Data(manifest.utf8)))?
            .name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "外部模型"
    }

    func write(to folder: URL) throws {
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("model.json"))
        try glb.write(to: folder.appendingPathComponent("pet.glb"))
    }
}

final class ExternalPet {
    struct Appearance: Codable {
        struct Skin: Codable { let id: String; let name: String }
        struct Component: Codable { let id: String; let name: String; let defaultVisible: Bool }
        let skins: [Skin]
        let components: [Component]
        let defaultSkin: String
    }

    struct Surface: Codable {
        static let usesVertexFacing: UInt32 = 1 << 2
        static let isDoubleSided: UInt32 = 1 << 3
        static let preservesColor: UInt32 = 1 << 4

        var emissive: SIMD3<Float>
        var roughness: Float
        var metalness: Float
        var alphaTest: Float
        var textures: UInt32
        var flags: UInt32
        var normalScale: SIMD2<Float>
        var occlusion: Float
    }

    struct TextureMap {
        let image: MTLTexture?
        let sampler: MTLSamplerState
    }

    struct Primitive {
        let vertices: MTLBuffer
        let indices: MTLBuffer
        let matrixOffset: Int
        let deltas: MTLBuffer?
        let morphLayout: SIMD3<UInt32>
        let textures: [TextureMap]
        let alternateMaps: [String: TextureMap]
        let componentIDs: Set<String>
        let surface: Surface
        let transparent: Bool
        let doubleSided: Bool
        let usesVertexFacing: Bool
        let curveArm: ExternalModelData.CurveArm?
        let depthPoints: [DepthPoint]
    }

    struct DepthPoint {
        let matrixIndex: Int
        let weightedPosition: SIMD4<Float>
        let weightedMorphDeltas: [SIMD3<Float>]
    }

    let workstationScale: Float
    let primitives: [Primitive]
    let poseBuffers: [MTLBuffer]
    let appearance: Appearance
    private(set) var selectedSkin: String
    private(set) var visibleComponents: Set<String>
    private let componentGroups: Set<Set<String>>
    private var renderedComponents = Set<String>()
    private let rig: ExternalModelRig
    private let layouts: [PrimitiveLayout]
    private let matrixCount: Int
    let usesCurveArms: Bool
    var armCurves: ForepawTransforms? { rig.armCurves }

    struct PrimitiveLayout {
        let matrixOffset: Int
        let morphOffset: Int
    }

    init(data: ExternalModelData, device: MTLDevice, frameCount: Int) throws {
        let matrixFloats = data.matrixCount * 16
        let length = data.poseLength * MemoryLayout<Float>.stride
        rig = try ExternalModelRig(data.rig, poseLength: data.poseLength)
        layouts = data.primitives.map { PrimitiveLayout(matrixOffset: $0.matrixOffset, morphOffset: $0.morphOffset) }
        matrixCount = data.matrixCount
        usesCurveArms = data.primitives.contains { $0.curveArm != nil }
        appearance = data.appearance
        selectedSkin = appearance.defaultSkin
        visibleComponents = Set(appearance.components.filter(\.defaultVisible).map(\.id))
        componentGroups = Set(data.primitives.map(\.componentIDs).filter { !$0.isEmpty })
        workstationScale = data.workstationScale
        poseBuffers = try (0..<frameCount).map { _ in
            guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
                throw PetError.metal("模型骨骼缓冲")
            }
            return buffer
        }

        let loader = MTKTextureLoader(device: device)
        var images: [Int: MTLTexture] = [:]
        var imagePixels = 0
        func texture(_ index: Int, sRGB: Bool) throws -> MTLTexture {
            let key = index * 2 + (sRGB ? 1 : 0)
            if let cached = images[key] { return cached }
            let invalidImage = ModelImportError("模型贴图无效、单边超过 4096 像素，或总像素数超出限制。")
            guard let data = data.images[index],
                  let image = CGImageSourceCreateWithData(data as CFData, nil),
                  let dimensions = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let width = dimensions[kCGImagePropertyPixelWidth] as? Int,
                  let height = dimensions[kCGImagePropertyPixelHeight] as? Int,
                  (1...4096).contains(width), (1...4096).contains(height),
                  imagePixels + width * height <= 32_000_000
            else { throw invalidImage }
            imagePixels += width * height
            let texture: MTLTexture
            do {
                texture = try loader.newTexture(data: data, options: [
                    .SRGB: sRGB, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft.rawValue,
                ])
            } catch { throw invalidImage }
            images[key] = texture
            return texture
        }
        var samplers: [ExternalModelData.Map.Sampling: MTLSamplerState] = [:]
        func textureMap(_ map: ExternalModelData.Map, sRGB: Bool) throws -> TextureMap {
            let image = try map.image.map { try texture($0, sRGB: sRGB) }
            let sampling = map.sampling
            if let sampler = samplers[sampling] { return TextureMap(image: image, sampler: sampler) }
            let addressModes: [ExternalModelData.Map.Sampling.Wrap: MTLSamplerAddressMode] = [
                .repeating: .repeat, .clamp: .clampToEdge, .mirror: .mirrorRepeat,
            ]
            let filters: [ExternalModelData.Map.Sampling.Minification: (MTLSamplerMinMagFilter, MTLSamplerMipFilter)] = [
                .nearest: (.nearest, .notMipmapped), .linear: (.linear, .notMipmapped),
                .nearestMipmapNearest: (.nearest, .nearest), .linearMipmapNearest: (.linear, .nearest),
                .nearestMipmapLinear: (.nearest, .linear), .linearMipmapLinear: (.linear, .linear),
            ]
            let descriptor = MTLSamplerDescriptor()
            (descriptor.minFilter, descriptor.mipFilter) = filters[sampling.minification]!
            descriptor.magFilter = sampling.magnification == .nearest ? .nearest : .linear
            descriptor.sAddressMode = addressModes[sampling.wrapS]!
            descriptor.tAddressMode = addressModes[sampling.wrapT]!
            guard let sampler = device.makeSamplerState(descriptor: descriptor) else {
                throw PetError.metal("外部模型贴图采样")
            }
            samplers[sampling] = sampler
            return TextureMap(image: image, sampler: sampler)
        }
        func geometry(_ data: Data) throws -> MTLBuffer {
            guard let buffer = data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
            else { throw PetError.metal("外部模型网格") }
            return buffer
        }
        primitives = try data.primitives.map { primitive in
            let maps = try primitive.maps.enumerated().map { try textureMap($0.element, sRGB: $0.offset == 0 || $0.offset == 3) }
            var surface = primitive.surface
            for (index, map) in maps.enumerated() where map.image != nil { surface.textures |= 1 << index }
            let usesVertexFacing = primitive.jointCount > 1
            if usesVertexFacing { surface.flags |= Surface.usesVertexFacing }
            if primitive.doubleSided { surface.flags |= Surface.isDoubleSided }
            return Primitive(vertices: try geometry(primitive.vertices), indices: try geometry(primitive.indices),
                matrixOffset: primitive.matrixOffset, deltas: try primitive.deltas.map(geometry),
                morphLayout: SIMD3(UInt32(primitive.morphCount), UInt32(primitive.vertexCount),
                    UInt32(matrixFloats + primitive.morphOffset)), textures: maps,
                alternateMaps: try primitive.alternateMaps.mapValues { try textureMap($0, sRGB: true) },
                componentIDs: primitive.componentIDs, surface: surface, transparent: primitive.transparent,
                doubleSided: primitive.doubleSided, usesVertexFacing: usesVertexFacing, curveArm: primitive.curveArm,
                depthPoints: try Self.depthPoints(for: primitive))
        }
        renderedComponents = visibleGeometryComponents(for: visibleComponents)
    }

    private static func depthPoints(for primitive: ExternalModelData.Primitive) throws -> [DepthPoint] {
        guard primitive.transparent else { return [] }
        var sums = Array(repeating: SIMD4<Float>.zero, count: primitive.jointCount)
        let morphCount = primitive.morphCount
        let floatSize = MemoryLayout<Float>.stride
        var morphSums = Array(repeating: SIMD3<Float>.zero, count: primitive.jointCount * morphCount)
        var vertexMorphs = Array(repeating: SIMD3<Float>.zero, count: morphCount)
        try primitive.vertices.withUnsafeBytes { bytes in
            try (primitive.deltas ?? Data()).withUnsafeBytes { deltas in
                for vertex in 0..<primitive.vertexCount {
                    let start = vertex * 28 * floatSize
                    func scalar(_ field: Int) -> Float {
                        bytes.loadUnaligned(fromByteOffset: start + field * floatSize, as: Float.self)
                    }
                    let position = SIMD4(scalar(0), scalar(1), scalar(2), 1)
                    for target in 0..<morphCount {
                        let base = (target * primitive.vertexCount + vertex) * 6 * floatSize
                        vertexMorphs[target] = SIMD3(
                            deltas.loadUnaligned(fromByteOffset: base, as: Float.self),
                            deltas.loadUnaligned(fromByteOffset: base + floatSize, as: Float.self),
                            deltas.loadUnaligned(fromByteOffset: base + 2 * floatSize, as: Float.self))
                    }
                    for influence in 0..<4 {
                        let weight = scalar(14 + influence)
                        guard weight.isFinite else { throw ExternalModelData.invalid }
                        if weight == 0 { continue }
                        let joint = scalar(10 + influence)
                        guard joint >= 0, joint < Float(sums.count), joint == joint.rounded(.towardZero)
                        else { throw ExternalModelData.invalid }
                        let index = Int(joint)
                        sums[index] += position * weight
                        for target in 0..<morphCount {
                            morphSums[index * morphCount + target] += vertexMorphs[target] * weight
                        }
                    }
                }
            }
        }
        return sums.enumerated().compactMap { offset, sum in
            guard sum.w != 0 else { return nil }
            let count = Float(primitive.vertexCount)
            let start = offset * morphCount
            return DepthPoint(matrixIndex: primitive.matrixOffset + offset,
                weightedPosition: sum / count,
                weightedMorphDeltas: morphSums[start..<start + morphCount].map { $0 / count })
        }
    }

    func drawOrder(translucent: Bool, camera: simd_float4x4,
                   matrices: UnsafePointer<simd_float4x4>) -> [Primitive] {
        let visible = primitives.filter {
            $0.transparent == translucent && $0.componentIDs.isSubset(of: visibleComponents)
        }
        guard translucent else { return visible }
        return visible.map { primitive in
            // The weights occupy the float tail of the same pose buffer read by Metal.
            let weights = UnsafeRawPointer(matrices).advanced(by: Int(primitive.morphLayout.z) * MemoryLayout<Float>.stride)
            let center = primitive.depthPoints.reduce(SIMD4<Float>.zero) { center, point in
                var position = point.weightedPosition
                for (target, delta) in point.weightedMorphDeltas.enumerated() {
                    let weight = weights.load(fromByteOffset: target * MemoryLayout<Float>.stride, as: Float.self)
                    position += SIMD4(delta * weight, 0)
                }
                return center + matrices[point.matrixIndex] * position
            }
            let depth = (camera * center).z
            return (primitive, depth.isFinite ? depth : 0)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func visibleGeometryComponents(for selection: Set<String>) -> Set<String> {
        componentGroups.reduce(into: Set<String>()) { visible, group in
            if group.isSubset(of: selection) { visible.formUnion(group) }
        }
    }

    var observesMusic: Bool { rig.observesMusic(visibleComponents: renderedComponents) }
    var hasMusicNoteAnchors: Bool { rig.visibleMusicNoteAnchors(renderedComponents) != nil }
    var musicNotePositions: [SIMD3<Float>] {
        guard let anchors = rig.visibleMusicNoteAnchors(renderedComponents) else { return [] }
        return rig.musicNotePositions(anchors)
    }
    var hasPendingComponentAnimation: Bool { rig.hasPendingComponentAnimation }

    func selectAppearance(skin: String?, components: [String]?, animateComponentChanges: Bool = false) {
        if let skin, skin == "original" || appearance.skins.contains(where: { $0.id == skin }) {
            selectedSkin = skin
        } else {
            selectedSkin = appearance.defaultSkin
        }
        let allowed = Set(appearance.components.map(\.id))
        let visible = components.map { Set($0).intersection(allowed) }
            ?? Set(appearance.components.filter(\.defaultVisible).map(\.id))
        if visible != visibleComponents {
            let rendered = visibleGeometryComponents(for: visible)
            rig.updateComponentVisibility(from: renderedComponents, to: rendered, animate: animateComponentChanges)
            renderedComponents = rendered
        }
        visibleComponents = visible
    }

    func update(right: SIMD3<Float>?, left: SIMD3<Float>?, dt: Float, buffer index: Int, sleepProgress: Float = 0,
                musicPlaying: Bool = false, curvePaws: ForepawTransforms? = nil) {
        rig.update(right: right, left: left, dt: dt, sleep: sleepProgress, musicPlaying: musicPlaying,
            curvePaws: curvePaws,
            visibleComponents: renderedComponents, primitives: layouts,
            matrixCount: matrixCount, into: poseBuffers[index].contents())
    }
}
