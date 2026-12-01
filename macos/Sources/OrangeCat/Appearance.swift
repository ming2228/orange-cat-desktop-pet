import AppKit
import ImageIO
import Metal

struct AppearanceCatalog: Decodable {
    struct Skin: Decodable {
        let id: String
        let name: String
        let texture: String?
    }

    struct Component: Decodable {
        let id: String
        let name: String
        let parts: [String]
        let exclusiveGroup: String?
        let defaultVisible: Bool
    }

    let model: String
    let defaultSkin: String
    let skins: [Skin]
    let components: [Component]

    static func load(from directory: URL, componentParts: Set<String>) throws -> Self {
        let path = directory.appendingPathComponent("appearance.json")
        let catalog = try JSONDecoder().decode(Self.self, from: Data(contentsOf: path))
        let skinIDs = Set(catalog.skins.map(\.id))
        let componentIDs = Set(catalog.components.map(\.id))
        let parts = Set(catalog.components.flatMap(\.parts))
        guard !catalog.model.isEmpty,
              skinIDs.count == catalog.skins.count, skinIDs.contains(catalog.defaultSkin),
              componentIDs.count == catalog.components.count,
              parts == componentParts, catalog.components.allSatisfy({ !$0.parts.isEmpty })
        else { throw PetError.resource("外观配置") }
        return catalog
    }

    func resolveComponents(_ requested: Set<String>) -> Set<String> {
        var takenGroups = Set<String>()
        var selected = Set<String>()
        // The later entry wins when loading conflicting choices saved by older builds.
        for component in components.reversed() where requested.contains(component.id) {
            if let group = component.exclusiveGroup, !takenGroups.insert(group).inserted { continue }
            selected.insert(component.id)
        }
        return selected
    }

    func loadTexture(for skin: Skin, from directory: URL, device: MTLDevice) throws -> MTLTexture? {
        guard let filename = skin.texture else { return nil }
        guard filename.hasSuffix(".png"), !filename.contains("/"), !filename.contains("\\"),
              let source = CGImageSourceCreateWithURL(directory.appendingPathComponent(filename) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw PetError.resource(skin.name + "贴图") }
        let width = image.width, height = image.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: true
        )
        descriptor.usage = .shaderRead
        let rowBytes = width * 4
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let texture = device.makeTexture(descriptor: descriptor),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: rowBytes, space: rgb, bitmapInfo: format),
              let pixels = context.data
        else { throw PetError.resource(skin.name + "贴图") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: rowBytes)
        return texture
    }
}
