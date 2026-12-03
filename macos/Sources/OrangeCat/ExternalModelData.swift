import Foundation
import JavaScriptCore
import simd

struct ExternalModelData: Codable {
    enum CurveArm: UInt32, Codable, CaseIterable { case right = 1, left = 2 }

    struct Map: Codable {
        struct Sampling: Codable, Hashable {
            enum Wrap: Int, Codable { case repeating = 1000, clamp, mirror }
            enum Minification: Int, Codable {
                case nearest = 1003, nearestMipmapNearest, nearestMipmapLinear
                case linear, linearMipmapNearest, linearMipmapLinear
            }
            enum Magnification: Int, Codable { case nearest = 1003, linear = 1006 }
            let wrapS: Wrap
            let wrapT: Wrap
            let minification: Minification
            let magnification: Magnification

            static let standard = Self(wrapS: .repeating, wrapT: .repeating,
                minification: .linearMipmapLinear, magnification: .linear)
        }

        let image: Int?
        let sampling: Sampling
    }

    struct Primitive: Codable {
        let vertices: Data
        let indices: Data
        let deltas: Data?
        let vertexCount: Int
        let matrixOffset: Int
        let jointCount: Int
        let morphCount: Int
        let morphOffset: Int
        let maps: [Map]
        let alternateMaps: [String: Map]
        let componentIDs: Set<String>
        let surface: ExternalPet.Surface
        let transparent: Bool
        let doubleSided: Bool
        let curveArm: CurveArm?
    }

    static let version = 4
    static let filename = "prepared-model.plist"
    private static let maximumFileSize = 256 * 1024 * 1024
    static var invalid: ModelImportError { ModelImportError("转换后的模型数据无效。") }

    let version: Int
    let primitives: [Primitive]
    let matrixCount: Int
    let poseLength: Int
    let workstationScale: Float
    let appearance: ExternalPet.Appearance
    let rig: ExternalModelRigData
    let images: [Int: Data]

    static func read(from folder: URL) throws -> Self {
        let data = try ExternalModelPackage.read(filename, from: folder, limit: maximumFileSize)
        let result = try PropertyListDecoder().decode(Self.self, from: data)
        try result.validate()
        return result
    }

    func write(to folder: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumFileSize else {
            throw ModelImportError("%@ 为空或超出大小限制。", Self.filename)
        }
        try data.write(to: folder.appendingPathComponent(Self.filename), options: .atomic)
    }

    func validate() throws {
        guard version == Self.version, (1...8192).contains(matrixCount), !primitives.isEmpty,
              primitives.count <= 512, rig.meshes.count == primitives.count, (0.75...1).contains(workstationScale),
              images.keys.allSatisfy({ (0...Int(Int32.max)).contains($0) })
        else { throw Self.invalid }
        try rig.validate()
        let curveArms = primitives.compactMap(\.curveArm)
        guard curveArms.isEmpty ||
            (curveArms.count == CurveArm.allCases.count && Set(curveArms) == Set(CurveArm.allCases))
        else { throw Self.invalid }
        let componentIDs = Set(appearance.components.map(\.id))
        let effectComponents = (rig.triggerAnimations?.bindings.map(\.component) ?? []) +
            (rig.musicNoteAnchors?.map(\.component) ?? [])
        guard effectComponents.allSatisfy(componentIDs.contains) else { throw Self.invalid }
        let indexSize = MemoryLayout<UInt32>.stride
        var joints = 0, weights = 0, vertices = 0, indices = 0, morphBytes = 0
        for (primitive, mesh) in zip(primitives, rig.meshes) {
            let count = primitive.vertexCount
            let targets = primitive.morphCount
            let indexCount = primitive.indices.count / indexSize
            guard (1...1_000_000).contains(count), (0...64).contains(targets),
                  primitive.indices.count % (3 * indexSize) == 0, indexCount > 0,
                  primitive.vertices.count == count * 28 * 4,
                  (primitive.deltas?.count ?? 0) == targets * count * 6 * 4,
                  primitive.matrixOffset == joints, primitive.morphOffset == weights,
                  primitive.jointCount == (mesh.skin?.joints.count ?? 1),
                  rig.nodes[mesh.node].weights.count == targets,
                  primitive.maps.count == 5,
                  (primitive.maps + Array(primitive.alternateMaps.values)).allSatisfy({
                      $0.image.map { images[$0] != nil } ?? true
                  })
            else { throw Self.invalid }
            if primitive.curveArm != nil {
                guard mesh.skin != nil, !primitive.transparent, targets == 0,
                      primitive.maps.allSatisfy({ $0.image == nil }), primitive.alternateMaps.isEmpty
                else { throw Self.invalid }
            }
            joints += primitive.jointCount
            weights += targets
            vertices += count
            indices += indexCount
            morphBytes += primitive.deltas?.count ?? 0
            guard joints <= 8192, vertices <= 1_000_000, indices <= 3_000_000, morphBytes <= 32_000_000
            else { throw Self.invalid }
            try primitive.indices.withUnsafeBytes { bytes in
                for offset in stride(from: 0, to: bytes.count, by: indexSize) {
                    let index = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                    guard index < UInt32(count) else { throw Self.invalid }
                }
            }
            let floatSize = MemoryLayout<Float>.stride
            let jointLimit = Float(primitive.jointCount)
            try primitive.vertices.withUnsafeBytes { bytes in
                func value(at floatIndex: Int) -> Float {
                    let bits = bytes.loadUnaligned(fromByteOffset: floatIndex * floatSize, as: UInt32.self)
                    return Float(bitPattern: UInt32(littleEndian: bits))
                }
                for vertex in 0..<count {
                    let start = vertex * 28
                    for slot in 0..<4 {
                        let index = value(at: start + 10 + slot)
                        guard index >= 0, index < jointLimit, index == index.rounded(.towardZero)
                        else { throw Self.invalid }
                    }
                    if primitive.curveArm != nil {
                        guard (0...1).contains(value(at: start + 18)), (0...1).contains(value(at: start + 19))
                        else { throw Self.invalid }
                    }
                }
            }
        }
        guard joints == matrixCount, poseLength == matrixCount * 16 + weights else { throw Self.invalid }
    }

    static func convert(_ package: ExternalModelPackage, resources: URL) throws -> Self {
        guard let context = JSContext() else { throw ModelImportError("无法初始化模型动作引擎。") }
        let decode: @convention(block) (JSValue) -> Any = { value in
            guard let data = bytes(value), let string = String(data: data, encoding: .utf8) else { return NSNull() }
            return string
        }
        context.setObject(decode, forKeyedSubscript: "decodeModelUTF8" as NSString)
        let script = try String(contentsOf: resources.appendingPathComponent("model-rig.js"), encoding: .utf8)
        context.evaluateScript(script)
        guard let load = context.objectForKeyedSubscript("loadNativeModel"), !load.isUndefined else {
            throw ModelImportError(context.exception?.toString() ?? "无法加载模型动作引擎。")
        }

        var result: JSValue?
        var error: ModelImportError?
        let accept: @convention(block) (JSValue) -> Void = { result = $0 }
        let reject: @convention(block) (String, [String]) -> Void = { error = ModelImportError($0, arguments: $1) }
        let allocation = UnsafeMutableRawPointer.allocate(byteCount: package.glb.count, alignment: 16)
        package.glb.copyBytes(to: allocation.assumingMemoryBound(to: UInt8.self), count: package.glb.count)
        guard let buffer = JSObjectMakeArrayBufferWithBytesNoCopy(context.jsGlobalContextRef, allocation, package.glb.count,
            { pointer, _ in pointer?.deallocate() }, nil, nil)
        else { throw ModelImportError("无法准备 pet.glb 数据。") }
        load.call(withArguments: [package.manifest, JSValue(jsValueRef: buffer, in: context)!, accept, reject])
        guard let result else { throw error ?? ModelImportError(context.exception?.toString() ?? "无法解析模型包。") }

        func decodeObject<T: Decodable>(_ key: String, as type: T.Type) throws -> T {
            let dictionary = result.forProperty(key).toDictionary() ?? [:]
            return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: dictionary))
        }

        var images: [Int: Data] = [:]
        func map(_ value: JSValue) throws -> Map {
            guard !value.isNull else { return Map(image: nil, sampling: .standard) }
            let source = value.forProperty("image")!
            let index = Int(source.forProperty("index").toInt32())
            if images[index] == nil {
                guard let pixels = bytes(source.forProperty("data")) else { throw Self.invalid }
                images[index] = pixels
            }
            guard let wrapS = Map.Sampling.Wrap(rawValue: Int(value.forProperty("wrapS").toInt32())),
                  let wrapT = Map.Sampling.Wrap(rawValue: Int(value.forProperty("wrapT").toInt32())),
                  let min = Map.Sampling.Minification(rawValue: Int(value.forProperty("minFilter").toInt32())),
                  let mag = Map.Sampling.Magnification(rawValue: Int(value.forProperty("magFilter").toInt32()))
            else { throw Self.invalid }
            return Map(image: index, sampling: .init(wrapS: wrapS, wrapT: wrapT, minification: min, magnification: mag))
        }

        let meshes = result.forProperty("primitives")!
        let primitives = try (0..<Int(meshes.forProperty("length").toInt32())).map { index in
            let entry = meshes.atIndex(index)!
            func value(_ key: String) -> JSValue { entry.forProperty(key) }
            func integer(_ key: String) -> Int { Int(value(key).toInt32()) }
            func number(_ key: String) -> Float { Float(value(key).toDouble()) }
            func geometry(_ key: String) throws -> Data {
                guard let data = bytes(value(key)) else { throw Self.invalid }
                return data
            }

            let maps = try (0..<5).map { try map(value("maps").atIndex($0)) }
            let alternatives = value("alternateMaps")
            var alternateMaps: [String: Map] = [:]
            for slot in 0..<Int(alternatives.forProperty("length").toInt32()) {
                let entry = alternatives.atIndex(slot)!
                alternateMaps[entry.forProperty("id").toString()] = try map(entry)
            }
            let emissive = value("emissive")
            let normalScale = value("normalScale")
            let transparent = value("transparent").toBool()
            var flags: UInt32 = (value("unlit").toBool() ? 1 : 0) | (transparent ? 2 : 0)
            if value("preserveColor").toBool() { flags |= ExternalPet.Surface.preservesColor }
            let surface = ExternalPet.Surface(
                emissive: SIMD3(Float(emissive.atIndex(0).toDouble()), Float(emissive.atIndex(1).toDouble()),
                    Float(emissive.atIndex(2).toDouble())),
                roughness: number("roughness"), metalness: number("metalness"), alphaTest: number("alphaTest"),
                textures: 0, flags: flags,
                normalScale: SIMD2(Float(normalScale.atIndex(0).toDouble()), Float(normalScale.atIndex(1).toDouble())),
                occlusion: number("occlusion"))
            return Primitive(vertices: try geometry("vertices"), indices: try geometry("indices"),
                deltas: value("deltas").isNull ? nil : try geometry("deltas"), vertexCount: integer("vertexCount"),
                matrixOffset: integer("matrixOffset"), jointCount: integer("jointCount"),
                morphCount: integer("morphCount"), morphOffset: integer("morphOffset"), maps: maps,
                alternateMaps: alternateMaps, componentIDs: Set(value("componentIDs").toArray() as? [String] ?? []),
                surface: surface, transparent: transparent, doubleSided: value("doubleSided").toBool(),
                curveArm: CurveArm(rawValue: value("curveArm").toUInt32()))
        }
        let prepared = Self(version: version, primitives: primitives, matrixCount: Int(result.forProperty("matrixCount").toInt32()),
            poseLength: Int(result.forProperty("poseLength").toInt32()),
            workstationScale: Float(result.forProperty("workstationScale").toDouble()),
            appearance: try decodeObject("appearance", as: ExternalPet.Appearance.self),
            rig: try decodeObject("rigData", as: ExternalModelRigData.self), images: images)
        try prepared.validate()
        return prepared
    }

    private static func bytes(_ value: JSValue) -> Data? {
        let runtime = value.context.jsGlobalContextRef!
        let object = JSValueToObject(runtime, value.jsValueRef, nil)
        let length = JSObjectGetTypedArrayByteLength(runtime, object, nil)
        let offset = JSObjectGetTypedArrayByteOffset(runtime, object, nil)
        guard length > 0, let pointer = JSObjectGetTypedArrayBytesPtr(runtime, object, nil) else { return nil }
        return Data(bytes: pointer.advanced(by: offset), count: length)
    }
}
