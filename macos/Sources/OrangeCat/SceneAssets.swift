import AppKit
import Metal
import simd

struct MeshManifest: Decodable {
    struct IndexRange: Decodable {
        let start: Int
        let count: Int
    }

    struct Part: Decodable {
        let name: String
        let parent: String?
        let matrix: [Float]
        let bubble: String?
        let componentRange: IndexRange?
    }

    let version: Int
    let vertexCount: Int
    let indexCount: Int
    let opaqueIndexCount: Int
    let baseOpaqueIndexCount: Int?
    let labels: [String]
    let shoulders: [SIMD3<Float>]?
    let mouseContact: SIMD3<Float>?
    let musicNoteAnchors: [SIMD3<Float>]?
    let tailVertexStart: Int?
    let tailVertexCount: Int?
    let bubbleLabels: [String: String]?
    let characterRange: IndexRange?
    let keyboardOffset: Float?
    let parts: [Part]
}

enum PetError: LocalizedError {
    case resource(String)
    case metal(String)

    var errorDescription: String? {
        switch self {
        case .resource(let name): return "无法读取桌宠资源（\(name)）。"
        case .metal(let operation): return "Metal 初始化失败（\(operation)）。"
        }
    }
}

final class MeshAsset {
    let manifest: MeshManifest
    let geometry: MTLBuffer
    let indexOffset: Int
    let baseOpaqueIndexCount: Int
    let componentRanges: [String: MeshManifest.IndexRange]
    let slots: [String: Int]
    let local: [simd_float4x4]
    let parents: [Int?]
    let legends: MTLTexture

    init(_ name: String, at directory: URL, device: MTLDevice) throws {
        let base = directory.appendingPathComponent(name)
        manifest = try JSONDecoder().decode(
            MeshManifest.self, from: Data(contentsOf: base.appendingPathExtension("json"))
        )
        guard manifest.version == 2, manifest.vertexCount > 0, manifest.vertexCount <= 1_000_000,
              manifest.indexCount > 0, manifest.indexCount <= 3_000_000, manifest.indexCount % 3 == 0,
              (0...manifest.indexCount).contains(manifest.opaqueIndexCount), manifest.opaqueIndexCount % 3 == 0,
              !manifest.parts.isEmpty, manifest.parts.count <= 256, manifest.labels.count <= 256
        else { throw PetError.resource(name) }
        let baseEnd = manifest.baseOpaqueIndexCount ?? manifest.opaqueIndexCount
        guard (0...manifest.opaqueIndexCount).contains(baseEnd), baseEnd % 3 == 0
        else { throw PetError.resource(name) }
        baseOpaqueIndexCount = baseEnd
        var ranges: [String: MeshManifest.IndexRange] = [:]
        var nextStart = baseEnd
        var slots: [String: Int] = [:]
        var matrices: [simd_float4x4] = []
        var parents: [Int?] = []
        for (index, part) in manifest.parts.enumerated() {
            guard part.matrix.count == 16, part.matrix.allSatisfy({ $0.isFinite }),
                  slots[part.name] == nil, part.parent.map({ slots[$0] != nil }) ?? true
            else { throw PetError.resource(name) }
            if let range = part.componentRange {
                guard range.start == nextStart, range.count > 0, range.count % 3 == 0,
                      range.count <= manifest.opaqueIndexCount - nextStart
                else { throw PetError.resource(name) }
                ranges[part.name] = range
                nextStart += range.count
            }
            parents.append(part.parent.flatMap { slots[$0] })
            slots[part.name] = index
            let v = part.matrix
            matrices.append(simd_float4x4(
                SIMD4(v[0], v[1], v[2], v[3]), SIMD4(v[4], v[5], v[6], v[7]),
                SIMD4(v[8], v[9], v[10], v[11]), SIMD4(v[12], v[13], v[14], v[15])
            ))
        }
        guard nextStart == manifest.opaqueIndexCount else { throw PetError.resource(name) }
        componentRanges = ranges
        self.slots = slots
        self.local = matrices
        self.parents = parents
        indexOffset = manifest.vertexCount * 52
        let bytes = try Data(contentsOf: base.appendingPathExtension("mesh"), options: .mappedIfSafe)
        guard bytes.count == indexOffset + manifest.indexCount * 4,
              let geometry = bytes.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count) }
              })
        else { throw PetError.resource(name) }
        self.geometry = geometry
        legends = try Self.makeLegends(manifest.labels, device: device)
    }

    func worldMatrices(from transforms: [simd_float4x4]) -> [simd_float4x4] {
        var result = transforms
        for (index, parent) in parents.enumerated() {
            if let parent { result[index] = result[parent] * transforms[index] }
        }
        return result
    }

    private static func makeLegends(_ labels: [String], device: MTLDevice) throws -> MTLTexture {
        let cell = 128
        let width = labels.isEmpty ? 1 : cell * 16
        let height = labels.isEmpty ? 1 : cell * ((labels.count + 15) / 16)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: height, mipmapped: !labels.isEmpty
        )
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data
        else { throw PetError.metal("键帽纹理") }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 94, weight: .bold), .foregroundColor: NSColor.white,
        ]
        for (index, label) in labels.enumerated() {
            let title = NSAttributedString(string: label, attributes: attributes)
            let bounds = title.size()
            let x = CGFloat(index % 16 * cell)
            let y = CGFloat(height - (index / 16 + 1) * cell)
            let scale = min(1, CGFloat(cell) * 0.92 / bounds.width)
            context.saveGState()
            context.translateBy(x: x + (CGFloat(cell) - bounds.width * scale) / 2,
                                y: y + (CGFloat(cell) - bounds.height) / 2)
            context.scaleBy(x: scale, y: 1)
            title.draw(at: .zero)
            context.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: width)
        return texture
    }
}
