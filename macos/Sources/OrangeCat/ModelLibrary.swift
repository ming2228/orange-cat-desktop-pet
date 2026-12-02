import Foundation

struct ModelLibrary {
    struct Item {
        let id: UUID
        let name: String?
    }

    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? URL.applicationSupportDirectory
            .appendingPathComponent("local.orangecat.desktoppet.native/Models", isDirectory: true)
    }

    func items() -> [Item] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent),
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
        try ExternalModelPackage(folder: folder(for: id))
    }

    func loadModel(_ id: UUID, convert: (ExternalModelPackage) throws -> ExternalModelData,
                   prepare: (ExternalModelData) throws -> ExternalPet) throws -> ExternalPet {
        let folder = folder(for: id)
        let attributes = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw ExternalModelData.invalid }
        if let prepared = try? ExternalModelData.read(from: folder) {
            do {
                return try prepare(prepared)
            } catch is ModelImportError {
                // Some damaged resources are only detected when preparing them for Metal.
            }
        }
        let prepared = try convert(package(id))
        let model = try prepare(prepared)
        try prepared.write(to: folder)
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
        let files = FileManager.default
        let removed = root.appendingPathComponent(".removed-" + UUID().uuidString, isDirectory: true)
        try files.moveItem(at: folder(for: id), to: removed)
        try? files.removeItem(at: removed)
    }

    private func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }
}

struct ManifestName: Decodable { let name: String }
