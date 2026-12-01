import AppKit
import ImageIO
import JavaScriptCore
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
    struct Surface {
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
        let surface: Surface
        let transparent: Bool
        let doubleSided: Bool
    }

    let workstationScale: Float
    let primitives: [Primitive]
    let poseBuffers: [MTLBuffer]
    private let engine: JSContext
    private let rig: JSValue

    init(package: ExternalModelPackage, resources: URL, device: MTLDevice, frameCount: Int) throws {
        guard let context = JSContext() else { throw ModelImportError("无法初始化模型动作引擎。") }
        let decode: @convention(block) (JSValue) -> Any = { [weak context] value in
            guard let context, let string = Self.bytes(value, in: context, { pointer, size in
                String(bytes: UnsafeRawBufferPointer(start: pointer, count: size), encoding: .utf8)
            }) ?? nil else { return NSNull() }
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
        let reject: @convention(block) (String, [String]) -> Void = { message, arguments in
            error = ModelImportError(message, arguments: arguments)
        }
        let bytes = UnsafeMutableRawPointer.allocate(byteCount: package.glb.count, alignment: 16)
        package.glb.copyBytes(to: bytes.assumingMemoryBound(to: UInt8.self), count: package.glb.count)
        guard let buffer = JSObjectMakeArrayBufferWithBytesNoCopy(context.jsGlobalContextRef, bytes, package.glb.count,
            { allocation, _ in allocation?.deallocate() }, nil, nil)
        else { throw ModelImportError("无法准备 pet.glb 数据。") }
        let argument = JSValue(jsValueRef: buffer, in: context)!
        load.call(withArguments: [package.manifest, argument, accept, reject])
        guard let result else {
            throw error ?? ModelImportError(context.exception?.toString() ?? "无法解析模型包。")
        }
        engine = context
        rig = result
        workstationScale = Float(result.forProperty("workstationScale").toDouble())
        let matrixFloats = result.forProperty("matrixCount").toUInt32() * 16
        let length = Int(result.forProperty("poseLength").toInt32()) * MemoryLayout<Float>.stride
        guard length > 0 else { throw ModelImportError("模型没有可用的变换数据。") }
        poseBuffers = try (0..<frameCount).map { _ in
            guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
                throw PetError.metal("模型骨骼缓冲")
            }
            return buffer
        }
        let meshes = result.forProperty("primitives")!
        let loader = MTKTextureLoader(device: device)
        var images: [Int: MTLTexture] = [:]
        var imagePixels = 0
        func texture(_ source: JSValue, sRGB: Bool) throws -> MTLTexture {
            let key = Int(source.forProperty("index").toInt32()) * 2 + (sRGB ? 1 : 0)
            if let cached = images[key] { return cached }
            guard let data = Self.bytes(source.forProperty("data"), in: context, { Data(bytes: $0, count: $1) }),
                  let image = CGImageSourceCreateWithData(data as CFData, nil),
                  let dimensions = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let width = dimensions[kCGImagePropertyPixelWidth] as? Int,
                  let height = dimensions[kCGImagePropertyPixelHeight] as? Int,
                  (1...4096).contains(width), (1...4096).contains(height),
                  imagePixels + width * height <= 32_000_000
            else { throw ModelImportError("模型贴图无效、单边超过 4096 像素，或总像素数超出限制。") }
            imagePixels += width * height
            let texture = try loader.newTexture(data: data, options: [
                .SRGB: sRGB, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft.rawValue,
            ])
            images[key] = texture
            return texture
        }
        var samplers: [Int: MTLSamplerState] = [:]
        func sampler(_ map: JSValue) throws -> MTLSamplerState {
            let addressModes: [Int: MTLSamplerAddressMode] = [1001: .clampToEdge, 1002: .mirrorRepeat]
            let s = map.isNull ? 1000 : Int(map.forProperty("wrapS").toInt32())
            let t = map.isNull ? 1000 : Int(map.forProperty("wrapT").toInt32())
            let key = s * 10 + t
            if let cached = samplers[key] { return cached }
            let descriptor = MTLSamplerDescriptor()
            descriptor.minFilter = .linear
            descriptor.magFilter = .linear
            descriptor.mipFilter = .linear
            descriptor.sAddressMode = addressModes[s] ?? .repeat
            descriptor.tAddressMode = addressModes[t] ?? .repeat
            guard let sampler = device.makeSamplerState(descriptor: descriptor) else {
                throw PetError.metal("外部模型贴图采样")
            }
            samplers[key] = sampler
            return sampler
        }
        primitives = try (0..<Int(meshes.forProperty("length").toInt32())).map { index in
            let entry = meshes.atIndex(index)!
            func value(_ key: String) -> JSValue { entry.forProperty(key) }
            func geometry(_ key: String) throws -> MTLBuffer {
                guard let buffer = Self.bytes(value(key), in: context, { pointer, size in
                    device.makeBuffer(bytes: pointer, length: size)
                }) ?? nil else { throw PetError.metal("外部模型网格") }
                entry.deleteProperty(key)
                return buffer
            }
            var textureMask: UInt32 = 0
            let maps = value("maps")
            let textures = try (0..<5).map { slot -> TextureMap in
                let map = maps.atIndex(slot)!
                let image = map.isNull ? nil : try texture(map.forProperty("image"), sRGB: slot == 0 || slot == 3)
                if image != nil { textureMask |= 1 << slot }
                return TextureMap(image: image, sampler: try sampler(map))
            }
            entry.deleteProperty("maps")
            let emissive = value("emissive")
            let normalScale = value("normalScale")
            return Primitive(vertices: try geometry("vertices"), indices: try geometry("indices"),
                matrixOffset: Int(value("matrixOffset").toInt32()),
                deltas: value("deltas").isNull ? nil : try geometry("deltas"),
                morphLayout: SIMD3(value("morphCount").toUInt32(), value("vertexCount").toUInt32(),
                    matrixFloats + value("morphOffset").toUInt32()),
                textures: textures,
                surface: Surface(
                    emissive: SIMD3(Float(emissive.atIndex(0).toDouble()), Float(emissive.atIndex(1).toDouble()),
                        Float(emissive.atIndex(2).toDouble())),
                    roughness: Float(value("roughness").toDouble()), metalness: Float(value("metalness").toDouble()),
                    alphaTest: Float(value("alphaTest").toDouble()), textures: textureMask,
                    flags: (value("unlit").toBool() ? 1 : 0) | (value("transparent").toBool() ? 2 : 0),
                    normalScale: SIMD2(Float(normalScale.atIndex(0).toDouble()), Float(normalScale.atIndex(1).toDouble())),
                    occlusion: Float(value("occlusion").toDouble())),
                transparent: value("transparent").toBool(), doubleSided: value("doubleSided").toBool())
        }
    }

    func update(right: SIMD3<Float>?, left: SIMD3<Float>?, dt: Float, buffer index: Int) -> Bool {
        func vector(_ point: SIMD3<Float>?) -> Any {
            guard let point else { return NSNull() }
            return [point.x, point.y, point.z]
        }
        guard let pose = rig.invokeMethod("update", withArguments: [vector(right), vector(left), dt]) else { return false }
        return Self.bytes(pose, in: engine) { data, size in
            guard size == poseBuffers[index].length else { return false }
            poseBuffers[index].contents().copyMemory(from: data, byteCount: size)
            return true
        } ?? false
    }

    private static func bytes<T>(_ value: JSValue, in context: JSContext,
                                 _ use: (UnsafeMutableRawPointer, Int) -> T) -> T? {
        let runtime = context.jsGlobalContextRef!
        let object = JSValueToObject(runtime, value.jsValueRef, nil)
        let length = JSObjectGetTypedArrayByteLength(runtime, object, nil)
        let offset = JSObjectGetTypedArrayByteOffset(runtime, object, nil)
        guard length > 0, let pointer = JSObjectGetTypedArrayBytesPtr(runtime, object, nil) else { return nil }
        return use(pointer.advanced(by: offset), length)
    }
}
