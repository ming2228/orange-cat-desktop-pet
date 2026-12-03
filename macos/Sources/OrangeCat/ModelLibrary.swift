import Foundation
import CryptoKit

struct ModelLibrary {
    struct Item {
        let id: UUID
        let name: String?

        var isBuiltIn: Bool { id == ModelLibrary.yellowDog.id }
    }

    static let yellowDog = Item(id: UUID(uuidString: "A87D682D-FC1D-5D4C-8E7F-A11286C3E4F3")!, name: "小黄狗")
    let root: URL
    private let resources: URL?
    private let builtInCacheRoot: URL

    init(root: URL? = nil, resources: URL? = Bundle.main.resourceURL) {
        self.root = root ?? URL.applicationSupportDirectory
            .appendingPathComponent("local.orangecat.desktoppet.native/Models", isDirectory: true)
        builtInCacheRoot = root?.appendingPathComponent(".yellow-dog-cache", isDirectory: true) ?? URL.cachesDirectory
            .appendingPathComponent("local.orangecat.desktoppet.native/YellowDog", isDirectory: true)
        self.resources = resources
    }

    func items() -> [Item] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  id != Self.yellowDog.id,
                  folder.lastPathComponent == id.uuidString,
                  let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true
            else { return nil }
            let name = (try? ExternalModelPackage.read("model.json", from: folder, limit: 64 * 1024))
                .flatMap { try? JSONDecoder().decode(ManifestName.self, from: $0) }?
                .name.trimmingCharacters(in: .whitespacesAndNewlines)
            return Item(id: id, name: name == "" ? nil : name)
        }.sorted { ($0.name ?? $0.id.uuidString).localizedStandardCompare($1.name ?? $1.id.uuidString) == .orderedAscending }
    }

    func package(_ id: UUID) throws -> ExternalModelPackage {
        if id == Self.yellowDog.id {
            guard let resources else { throw PetError.resource("应用资源") }
            return try ExternalModelPackage(folder: resources.appendingPathComponent("yellow-dog", isDirectory: true))
        }
        return try ExternalModelPackage(folder: folder(for: id))
    }

    func loadModel(_ id: UUID, convert: (ExternalModelPackage) throws -> ExternalModelData,
                   prepare: (ExternalModelData) throws -> ExternalPet) throws -> ExternalPet {
        let bundled = id == Self.yellowDog.id ? try package(id) : nil
        let cache: URL
        if let bundled {
            cache = builtInCache(for: bundled)
        } else {
            cache = folder(for: id)
            let attributes = try cache.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw ExternalModelData.invalid }
        }
        if let prepared = try? ExternalModelData.read(from: cache) {
            do {
                return try prepare(prepared)
            } catch is ModelImportError {
                // Some damaged resources are only detected when preparing them for Metal.
            }
        }
        let prepared = try convert(bundled ?? package(id))
        let model = try prepare(prepared)
        if bundled != nil {
            do {
                try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
                try prepared.write(to: cache)
            } catch {
                NSLog("无法保存内置模型缓存：%@", error.localizedDescription)
            }
        } else {
            try prepared.write(to: cache)
        }
        return model
    }

    func install(_ package: ExternalModelPackage, prepared: ExternalModelData? = nil) throws -> UUID {
        let id = UUID()
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".import-" + id.uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        try package.write(to: staging)
        try prepared?.write(to: staging)
        try files.moveItem(at: staging, to: folder(for: id))
        return id
    }

    func remove(_ id: UUID) throws {
        guard id != Self.yellowDog.id else { throw ModelImportError("内置模型无法移除。") }
        let files = FileManager.default
        let removed = root.appendingPathComponent(".removed-" + UUID().uuidString, isDirectory: true)
        try files.moveItem(at: folder(for: id), to: removed)
        try? files.removeItem(at: removed)
    }

    private func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func builtInCache(for package: ExternalModelPackage) -> URL {
        var hash = SHA256()
        hash.update(data: Data(package.manifest.utf8))
        hash.update(data: Data([0]))
        hash.update(data: package.glb)
        let fingerprint = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return builtInCacheRoot.appendingPathComponent(fingerprint, isDirectory: true)
    }
}

struct ManifestName: Decodable { let name: String }
