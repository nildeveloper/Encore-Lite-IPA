import Foundation
import UniformTypeIdentifiers

enum IPAPickerMode: String, Identifiable {
    case open, copy, folder
    var id: String { rawValue }
    var asCopy: Bool { self == .copy }

    var contentTypes: [UTType] {
        if self == .folder { return [.folder] }
        // Files and installed IPA handlers may disagree about the preferred type.
        // Accept ordinary items too. Validate the actual filename after handoff.
        var types: [UTType] = [.item, .data]
        for type in UTType.types(tag: "ipa", tagClass: .filenameExtension, conformingTo: nil)
            where !types.contains(type) {
            types.append(type)
        }
        return types
    }
}

// Keep the user's folder grant only while choosing and copying a single file.
final class IPAFolder {
    private let directory: URL
    private let scoped: Bool

    init(_ directory: URL) {
        self.directory = directory
        scoped = directory.startAccessingSecurityScopedResource()
    }

    deinit {
        if scoped { directory.stopAccessingSecurityScopedResource() }
    }

    func files() throws -> [URL] {
        guard directory.isFileURL else { throw JobError("请选择本地文件夹。") }
        var error: NSError?
        var result: Result<[URL], Error>?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: [], error: &error) { folder in
            result = Result {
                let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
                let items = try ArchiveIO.fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                               options: [.skipsHiddenFiles])
                return items.filter { item in
                    guard ImportedIPA.acceptsName(item), let values = try? item.resourceValues(forKeys: keys)
                    else { return false }
                    return values.isRegularFile == true && values.isSymbolicLink == false
                }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }
        }
        if let error { throw error }
        guard let result else { throw JobError("无法读取所选文件夹。") }
        return try result.get()
    }
}

struct ExportTarget {
    let version, device, build, key: String
    let code: UInt32

    init(version: String, device: String, build: String) throws {
        let packed = ELBridge.versionNumber(version)
        guard packed != 0, version.contains(".") else {
            throw JobError("无法识别系统版本 \(version)")
        }
        guard let key = ELBridge.componentKey(packed) else {
            throw JobError("独立 IPA 导出不支持 iOS \(version)，支持范围为 15.0～15.8.x、16.x 和 17.0～17.3.x")
        }
        self.version = version
        self.device = device
        self.build = build
        self.code = packed
        self.key = key
    }
}

struct ComponentManifest: Decodable {
    let componentsHash, packageVersion: String
    let componentKeys: [String]
    let archiveSize: Int

    func unpack(_ target: ExportTarget, into folder: URL) throws {
        let payload = try Self.resource("xz")
        guard archiveSize > 0, archiveSize <= 64 << 20,
              try ArchiveIO.sha256(payload) == componentsHash else {
            throw JobError("内置兼容库校验失败")
        }
        let zip = folder.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? ArchiveIO.fm.removeItem(at: zip) }
        try ArchiveIO.decodeXZ(payload, to: zip, expected: archiveSize)
        try ArchiveIO.unpack(zip, into: folder, prefix: target.key + "/")
    }

    func target(from probe: [String: Any]) throws -> ExportTarget {
        guard probe["available"] as? Bool == true,
              let version = probe["target"] as? String, let device = probe["machine"] as? String,
              let build = probe["build"] as? String else {
            throw JobError(probe["reason"] as? String ?? "无法读取本机系统符号")
        }
        let system = try ExportTarget(version: version, device: device, build: build)
        guard componentKeys.contains(system.key) else {
            let edition = system.key == "15" ? "iOS 15 专用版" : "常规版"
            throw JobError("本包不含 iOS \(version) 组件，请安装 Encore IPA \(edition)。")
        }
        return system
    }

    static func load() throws -> ComponentManifest {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: Data(contentsOf: resource("json")))
    }

    private static func resource(_ ext: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: "Components", withExtension: ext) else {
            throw JobError("应用缺少 Components.\(ext)")
        }
        return url
    }
}

// The export reads only our staged file. The external URL may expire immediately after import.
struct ImportedIPA {
    let url: URL
    let bytes: Int64

    static func acceptsName(_ source: URL) -> Bool {
        source.isFileURL && source.pathExtension.lowercased() == "ipa" && ArchiveIO.safeName(source.lastPathComponent)
    }

    init(source: URL, pickerCopy: Bool) throws {
        guard Self.acceptsName(source) else { throw JobError("请选择扩展名为 .ipa 的文件。") }
        let fm = ArchiveIO.fm
        let folder = IPAJob.scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(source.lastPathComponent, isDirectory: false)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try ArchiveIO.stageInput(source, pickerCopy: pickerCopy, to: file)
            let metadata = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
                  let size = metadata.fileSize, size > 0 else { throw JobError("文件为空或无法读取，请重新选择。") }
            url = file
            bytes = Int64(size)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    func discard() {
        try? ArchiveIO.fm.removeItem(at: url.deletingLastPathComponent())
    }
}

struct IPAResult {
    let ipa: URL
    let report: URL
    let summary: String
}

enum IPAJob {
    typealias Progress = (String, Double) -> Void
    static let scratch = fm.temporaryDirectory.appendingPathComponent("EncoreJobs", isDirectory: true)
    static let results = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("EncoreExports", isDirectory: true)
    private static let fm = ArchiveIO.fm

    static func clean() throws {
        for folder in [scratch, results] where fm.fileExists(atPath: folder.path) {
            try fm.removeItem(at: folder)
        }
    }

    static func readInfo(_ bundle: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: bundle.appendingPathComponent("Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw JobError("无法读取 \(bundle.lastPathComponent) 的 Info.plist")
        }
        return info
    }

    // iOS 15 reads per-language files. Preserve the original tables and any existing translations.
    private static func expandTables(in app: URL) throws -> Int {
        var count = 0
        for path in try fm.subpathsOfDirectory(atPath: app.path) where path.hasSuffix(".loctable") {
            let file = app.appendingPathComponent(path)
            guard let table = NSDictionary(contentsOf: file) as? [String: Any] else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            for (language, entry) in table {
                guard language != "LocProvenance", ArchiveIO.safeName(language),
                      language.rangeOfCharacter(from: .controlCharacters) == nil,
                      let strings = entry as? [String: Any] else { continue }
                let folder = file.deletingLastPathComponent().appendingPathComponent(language + ".lproj", isDirectory: true)
                let groups = [("strings", strings.filter { $0.value is String }),
                              ("stringsdict", strings.filter { $0.value is [String: Any] })]
                for (ext, values) in groups where !values.isEmpty {
                    let output = folder.appendingPathComponent(name + "." + ext)
                    guard !fm.fileExists(atPath: output.path) else { continue }
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
                    try data.write(to: output, options: .withoutOverwriting)
                    count += 1
                }
            }
        }
        return count
    }

    static func prepare(_ app: URL, target: ExportTarget) throws -> (String, [String: Any]) {
        var removed: [String] = []
        let main = try readInfo(app)
        guard let executable = main["CFBundleExecutable"] as? String, ArchiveIO.safeName(executable),
              let identifier = main["CFBundleIdentifier"] as? String, !identifier.isEmpty else {
            throw JobError("主程序或 Bundle ID 无效")
        }
        for item in ["Frameworks/e", "Frameworks/encore-lite"] where fm.fileExists(atPath: app.appendingPathComponent(item).path) {
            throw JobError("应用已处理过或占用 \(item)，请使用原始 IPA")
        }
        for name in ["Watch", "WatchKitSupport2", "com.apple.WatchPlaceholder"] {
            let item = app.appendingPathComponent(name)
            if fm.fileExists(atPath: item.path) {
                try fm.removeItem(at: item)
                removed.append(name)
            }
        }
        var details = ELBridge.prepareBundles(app.path, version: target.code)
        if let failure = details["error"] as? String { throw JobError(failure) }
        removed += details["removed"] as? [String] ?? []
        // Remove obsolete signatures and metadata from the copy, including nested bundles.
        let stale = try fm.subpathsOfDirectory(atPath: app.path).filter {
            guard let name = $0.split(separator: "/").last else { return false }
            return name == "_CodeSignature" || name == "embedded.mobileprovision" || name == "SC_Info"
                || (name.hasPrefix(".") && ELBridge.isRootHideMetadata(String(name)))
        }
        for path in stale.sorted(by: { $0.count > $1.count }) {
            try fm.removeItem(at: app.appendingPathComponent(path))
        }
        details["bundle_id"] = identifier
        if target.key == "15" { details["localized_files_added"] = try expandTables(in: app) }
        details["removed"] = removed
        details["stale_metadata_removed"] = stale.sorted()
        return (executable, details)
    }

    static func run(_ input: ImportedIPA, progress: @escaping Progress) throws -> IPAResult {
        let manifest = try ComponentManifest.load()
        let id = UUID().uuidString
        let work = scratch.appendingPathComponent(id, isDirectory: true)
        let export = results.appendingPathComponent(id, isDirectory: true)
        var completed = false
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: work)
            if !completed { try? fm.removeItem(at: export) }
        }

        progress("检查本机系统符号", 0.02)
        let probe = ELBridge.inspectDevice()
        let selected = try manifest.target(from: probe)
        let folder = work.appendingPathComponent("Components")
        progress("加载 iOS \(selected.key) 兼容组件", 0.08)
        try manifest.unpack(selected, into: folder)
        let assets = folder.appendingPathComponent(selected.key)
        let source = input.url
        progress("校验输入文件", 0.10)
        guard fm.isReadableFile(atPath: source.path) else { throw JobError("导入缓存已失效，请重新选择 IPA。") }
        let inputHash = try ArchiveIO.sha256(source)
        let root = work.appendingPathComponent("Unpacked")
        progress("解压并检查应用目录", 0.17)
        try ArchiveIO.unpack(source, into: root, prefix: "Payload/")
        let apps = try fm.contentsOfDirectory(at: root.appendingPathComponent("Payload"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first else { throw JobError("需要且仅允许一个 Payload/*.app") }
        let (executable, info) = try prepare(app, target: selected)

        try fm.createDirectory(at: export, withIntermediateDirectories: true)
        let stem = String(source.deletingPathExtension().lastPathComponent.prefix(40)) + "-Encore-" + selected.version
        let ipa = export.appendingPathComponent(stem + ".ipa")
        let report = export.appendingPathComponent(stem + ".report.json")
        var details = ELBridge.process(app.path, executable: executable, assets: assets.path,
                                       version: selected.code, output: ipa.path) { step, fraction in
            progress(step, 0.23 + fraction * 0.62)
        }
        if let failure = details["error"] as? String { throw JobError(failure) }
        progress("核对输出文件及 CRC", 0.88)
        try ArchiveIO.verify(ipa, app: app)
        details["input"] = source.lastPathComponent
        details["input_sha256"] = inputHash
        details["output_sha256"] = try ArchiveIO.sha256(ipa)
        details["target"] = selected.version
        details["build"] = selected.build
        details["device"] = selected.device
        details["package_version"] = manifest.packageVersion
        details["tool_version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        details["reference"] = "device"
        details["probe"] = probe
        details["application"] = info
        details["signing"] = "requires_resigning"
        details["verification"] = "file list and CRC, no launch or signature validation"
        let json = try JSONSerialization.data(withJSONObject: details, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: report, options: .atomic)
        completed = true
        progress("导出完成", 1)
        return IPAResult(ipa: ipa, report: report, summary: details["summary"] as? String ?? "")
    }
}
