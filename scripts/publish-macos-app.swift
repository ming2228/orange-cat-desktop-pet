import Darwin
import Foundation

enum PublishError: LocalizedError {
    case signature

    var errorDescription: String? { "最终应用包验签失败。" }
}

func renameBundle(from source: String, to destination: String, replacing: Bool) throws {
    let operation = replacing ? RENAME_SWAP : RENAME_EXCL
    guard renameatx_np(AT_FDCWD, source, AT_FDCWD, destination, UInt32(operation)) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else { exit(EX_USAGE) }
let incoming = arguments[1]
let destination = arguments[2]
let replacing = FileManager.default.fileExists(atPath: destination)

do {
    // Swapping leaves a signed app at the destination throughout replacement.
    try renameBundle(from: incoming, to: destination, replacing: replacing)
    do {
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", "--strict", destination]
        try verify.run()
        verify.waitUntilExit()
        guard verify.terminationStatus == 0 else { throw PublishError.signature }
    } catch {
        try renameBundle(from: destination, to: incoming, replacing: replacing)
        throw error
    }
} catch {
    FileHandle.standardError.write(Data(("发布应用包失败。 " + error.localizedDescription + "\n").utf8))
    exit(EXIT_FAILURE)
}
