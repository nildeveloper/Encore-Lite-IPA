import Foundation
import Compression
import CryptoKit
import ZIPFoundation

struct JobError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum ArchiveIO {
    static let fm = FileManager.default
    private static let budget: UInt64 = 16 << 30

    static func sha256(_ url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        while let part = try input.read(upToCount: 1 << 20), !part.isEmpty {
            hash.update(data: part)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // Apple's LZMA decoder accepts an XZ stream. Keep the full ZIP off the heap.
    static func decodeXZ(_ source: URL, to destination: URL, expected: Int) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let decoder = try InputFilter(.decompress, using: .lzma) { size in
            try input.read(upToCount: size)
        }
        guard fm.createFile(atPath: destination.path, contents: nil) else {
            throw JobError("无法创建兼容组件临时文件")
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var remaining = expected
        while let chunk = try decoder.readData(ofLength: 128 << 10), !chunk.isEmpty {
            guard chunk.count <= remaining else { throw JobError("兼容组件解压超出预期大小") }
            try output.write(contentsOf: chunk)
            remaining -= chunk.count
        }
        guard remaining == 0 else { throw JobError("兼容组件解压不完整") }
    }

    // Only a picker-owned copy in our temporary directory can be relocated.
    // An open-in-place URL always goes through coordinated reading.
    static func stageInput(_ source: URL, pickerCopy: Bool, to target: URL) throws {
        func validate(_ url: URL) throws {
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else {
                throw JobError("请选择本地文件或已下载的云端文件。")
            }
        }
        // Coordination can resolve links. Check the incoming path as well as the delivered file.
        if (try? source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw JobError("请选择 IPA 原文件，不支持符号链接。")
        }
        if pickerCopy {
            var relationship = FileManager.URLRelationship.other
            try? fm.getRelationship(&relationship, ofDirectoryAt: fm.temporaryDirectory, toItemAt: source)
            if relationship == .contains {
                try validate(source)
                try fm.moveItem(at: source, to: target)
                return
            }
        }
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            result = Result {
                try validate(url)
                try fm.copyItem(at: url, to: target)
            }
        }
        if let error = coordinationError { throw error }
        guard let result else { throw JobError("无法访问所选文件") }
        try result.get()
    }

    static func safeName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") &&
        !name.contains("\\") && !name.contains("\0")
    }

    // The upstream exporter reserves room for the unpacked app, a second copy
    // and 300 MiB of scratch data. The input ZIP is already on disk here.
    static func checkSpace(_ bytes: UInt64, available: UInt64) throws {
        guard bytes <= budget else { throw JobError("压缩包超出处理范围") }
        let required = bytes * 2 + (300 << 20)
        guard available >= required else {
            let gap = (required - available + (1 << 20) - 1) >> 20
            throw JobError("可用空间不足，请再释放约 \(gap) MiB 后重试")
        }
    }

    // Reject links and case/Unicode aliases. Nothing is extracted outside the fresh job directory.
    static func unpack(_ file: URL, into root: URL, prefix: String) throws {
        let zip = try Archive(url: file, accessMode: .read)
        if prefix == "Payload/" {
            var bytes: UInt64 = 0
            for entry in zip where entry.path.hasPrefix("Payload/") && entry.type == .file {
                guard entry.uncompressedSize <= budget - bytes else { throw JobError("压缩包超出处理范围") }
                bytes += entry.uncompressedSize
            }
            if let disk = try? fm.attributesOfFileSystem(forPath: file.path),
               let available = disk[.systemFreeSize] as? NSNumber {
                try checkSpace(bytes, available: available.uint64Value)
            }
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        var paths = Set<String>()
        var total: UInt64 = 0
        for entry in zip {
            if !entry.path.hasPrefix(prefix) { continue }
            let name = entry.type == .directory && entry.path.hasSuffix("/")
                ? String(entry.path.dropLast()) : entry.path
            let components = name.components(separatedBy: "/")
            guard components.count <= 96, components.allSatisfy(safeName),
                  paths.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  paths.count <= 100_000, entry.type != .symlink else {
                throw JobError("压缩包存在重复路径、链接或无效条目 \(name)")
            }
            let target = components.reduce(root) { $0.appendingPathComponent($1) }
            if entry.type == .directory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            let size = entry.uncompressedSize
            guard size <= budget - total, size < UInt64(UInt32.max) else { throw JobError("压缩包超出处理范围") }
            total += size
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !fm.fileExists(atPath: target.path), fm.createFile(atPath: target.path, contents: nil) else {
                throw JobError("无法创建文件 \(name)")
            }
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            var written: UInt64 = 0
            let crc = try zip.extract(entry, bufferSize: 128 * 1024) { data in
                let count = UInt64(data.count)
                guard count <= size - written else { throw JobError("文件长度不符 \(name)") }
                try handle.write(contentsOf: data)
                written += count
            }
            guard written == size, crc == entry.checksum else { throw JobError("文件校验失败 \(name)") }
            let mode = (entry.fileAttributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
            try fm.setAttributes([.posixPermissions: mode & 0o111 == 0 ? 0o644 : 0o755], ofItemAtPath: target.path)
        }
        guard !paths.isEmpty else { throw JobError("未找到可处理的文件") }
    }

    static func verify(_ ipa: URL, app: URL) throws {
        // Match the entire staging file list and independently check the output ZIP's contents.
        let prefix = "Payload/" + app.lastPathComponent + "/"
        let expected = try fm.subpathsOfDirectory(atPath: app.path).filter {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: app.appendingPathComponent($0).path, isDirectory: &isDir) && !isDir.boolValue
        }
        var pending = Set(expected.map { prefix + $0 })
        let zip = try Archive(url: ipa, accessMode: .read)
        for entry in zip where entry.type != .directory {
            guard entry.type == .file, pending.remove(entry.path) != nil else { throw JobError("输出包文件清单不一致") }
            var size: UInt64 = 0
            let crc = try zip.extract(entry, bufferSize: 128 * 1024) { size += UInt64($0.count) }
            guard crc == entry.checksum, size == entry.uncompressedSize else {
                throw JobError("输出校验失败 \(entry.path)")
            }
        }
        guard pending.isEmpty else { throw JobError("输出缺少 \(pending.count) 个文件") }
    }
}
