import Foundation

struct ModelLibrary {
    struct Item {
        let id: UUID
        let name: String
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
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let data = try? ExternalModelPackage.read("model.json", from: folder, limit: 64 * 1024),
                  let manifest = try? JSONDecoder().decode(ManifestName.self, from: data)
            else { return nil }
            return Item(id: id, name: manifest.name.trimmingCharacters(in: .whitespacesAndNewlines))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func package(_ id: UUID) throws -> ExternalModelPackage {
        try ExternalModelPackage(folder: folder(for: id))
    }

    func install(_ package: ExternalModelPackage) throws -> UUID {
        let id = UUID()
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".import-" + id.uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        try package.write(to: staging)
        try files.moveItem(at: staging, to: folder(for: id))
        return id
    }

    private func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }
}

struct ManifestName: Decodable { let name: String }
