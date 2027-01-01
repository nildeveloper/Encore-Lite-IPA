// Host checks use an in-memory test double. No output app is run.
import Foundation
import UniformTypeIdentifiers

@main
struct TargetTests {
    static let fm = FileManager.default
    static let swift = "/usr/lib/swift/libswiftCore.dylib"
    static let observation = "/usr/lib/swift/libswiftObservation.dylib"
    static let span = "@rpath/libswiftCompatibilitySpan.dylib"
    static let swiftUI = "/System/Library/Frameworks/SwiftUI.framework/SwiftUI"

    // Enough load commands to exercise both regular and version-specific provider selection.
    static func fixture(key: String) -> Data {
        let ios16 = key == "16"
        var data = Data(count: 4096)
        func put(_ offset: Int, _ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.replaceSubrange(offset..<offset + 4, with: $0) }
        }
        func string(_ offset: Int, _ name: String) {
            data.replaceSubrange(offset..<offset + name.utf8.count, with: name.utf8)
        }
        var libraries = [swift, observation, "/usr/lib/swift/libswiftSynchronization.dylib",
                         "/System/Library/Frameworks/ImagePlayground.framework/ImagePlayground",
                         "/System/Library/Frameworks/ContactProvider.framework/ContactProvider", span, swiftUI]
        if ios16 { libraries.append("/System/Library/Frameworks/WorkoutKit.framework/WorkoutKit") }
        put(0, 0xfeedfacf); put(4, 0x0100000c); put(12, 2)
        put(16, UInt32(libraries.count + 3))
        var at = 32
        for name in libraries {
            put(at, name == swiftUI ? 0x80000018 : 12); put(at + 4, 112); put(at + 8, 24); string(at + 24, name)
            at += 112
        }
        // One Swift field with its reflection name omitted.
        put(at, 0x19); put(at + 4, 152); string(at + 8, "__TEXT")
        put(at + 32, 2048); put(at + 48, 2048); put(at + 64, 1)
        string(at + 72, "__swift5_fieldmd"); string(at + 88, "__TEXT")
        put(at + 104, 1536); put(at + 112, 28); put(at + 120, 1536)
        put(1544, 12 << 16); put(1548, 1)
        at += 152
        put(at, 0x32); put(at + 4, 24); put(at + 8, 2); put(at + 12, 0x110200)
        at += 24
        put(at, 0x80000034); put(at + 4, 16); put(at + 8, 2048); put(at + 12, 1024)
        put(20, UInt32(at + 16 - 32))
        let imports = [
            (swift, "_swift_getGenericMetadata"), (swift, "_swift_getWitnessTable"),
            (swift, "_swift_getTypeByMangledNameInContext2"), (swift, "_fixtureMissing"),
            (swift, "_fixtureInvalid#Name"), (span, "_$ss4SpanVMn"), (swiftUI, "_$s7SwiftUI3TabVMn"),
            key == "15" ? (swiftUI, "_$s7SwiftUI15NavigationStackVMn") :
                (ios16 ? libraries.last! : swift, ios16 ? "_$s10WorkoutKit0A4PlanVN" : "_swift_task_immediate")
        ]
        put(2056, 32); put(2060, 128); put(2064, UInt32(imports.count)); put(2068, 1)
        for (i, entry) in imports.enumerated() {
            let (library, name) = entry
            let ordinal = libraries.firstIndex(of: library)! + 1
            let weak = name == "_$s7SwiftUI3TabVMn" ? 0x100 : 0
            put(2080 + 4 * i, UInt32((i * 80) << 9 | weak | ordinal))
            string(2176 + 80 * i, name)
        }
        return data
    }

    static func pickerTests() throws {
        let types = IPAPickerMode.open.contentTypes
        precondition(types.contains(.item) && types.contains(.data))
        precondition(Set(types).count == types.count)
        let associations = UTType.types(tag: "ipa", tagClass: .filenameExtension, conformingTo: nil)
        precondition(Set(associations).isSubset(of: Set(types)))
        precondition(!IPAPickerMode.open.asCopy && IPAPickerMode.copy.asCopy)
        precondition(IPAPickerMode.copy.contentTypes == types)
        precondition(IPAPickerMode.folder.contentTypes == [.folder] && !IPAPickerMode.folder.asCopy)

        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let grant = IPAFolder(folder)
        let empty = try grant.files()
        precondition(empty.isEmpty)
        let data = Data("selected file".utf8)
        let subdirectory = folder.appendingPathComponent("not-a-file.ipa", isDirectory: true)
        try fm.createDirectory(at: subdirectory, withIntermediateDirectories: false)
        try data.write(to: subdirectory.appendingPathComponent("nested.ipa"))
        for file in ["App10.IpA", "App2.ipa", "Test.ipa.zip", ".hidden.ipa", "demo.tipa", "note.txt"] {
            try data.write(to: folder.appendingPathComponent(file))
        }
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link.ipa"),
                                  withDestinationURL: folder.appendingPathComponent("App2.ipa"))
        let files = try grant.files()
        precondition(files.map { $0.lastPathComponent } == ["App2.ipa", "App10.IpA"])
        let imported = try ImportedIPA(source: files[0], pickerCopy: IPAPickerMode.open.asCopy)
        defer { imported.discard() }
        let copy = try Data(contentsOf: imported.url)
        let source = try Data(contentsOf: files[0])
        precondition(imported.url != files[0] && copy == data && source == data)
        print("Picker types, copy modes, folder filtering and original file preservation OK")
    }

    static func importTests() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let source = folder.appendingPathComponent("示例 App.IPA")
        let original = Data("first selection".utf8)
        try original.write(to: source)

        // A shared URL must never be moved, even if the sender is inside the temporary directory.
        let first = try ImportedIPA(source: source, pickerCopy: false)
        defer { first.discard() }
        precondition(first.bytes == Int64(original.count) && first.url.lastPathComponent == source.lastPathComponent)
        precondition(first.url != source && fm.fileExists(atPath: source.path))
        try fm.removeItem(at: source)
        let privateCopy = try Data(contentsOf: first.url)
        precondition(privateCopy == original)

        let previous = try fm.contentsOfDirectory(atPath: IPAJob.scratch.path).sorted()
        let empty = folder.appendingPathComponent("empty.ipa")
        try Data().write(to: empty)
        let directory = folder.appendingPathComponent("folder.ipa", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let link = folder.appendingPathComponent("alias.ipa")
        try fm.createSymbolicLink(at: link, withDestinationURL: first.url)
        let wrongType = folder.appendingPathComponent("wrong.zip")
        try original.write(to: wrongType)
        for invalid in [URL(string: "https://example.invalid/app.ipa")!, source, empty, directory, wrongType, link] {
            for mode in [IPAPickerMode.open, .copy] {
                precondition((try? ImportedIPA(source: invalid, pickerCopy: mode.asCopy)) == nil)
            }
        }
        precondition(fm.fileExists(atPath: wrongType.path))
        let remaining = try fm.contentsOfDirectory(atPath: IPAJob.scratch.path).sorted()
        precondition(remaining == previous && fm.fileExists(atPath: first.url.path))

        // UIKit supplies a disposable copy. Replacing a same-named IPA must not overwrite the old selection.
        let replacement = Data("replacement".utf8)
        try replacement.write(to: source)
        let next = try ImportedIPA(source: source, pickerCopy: true)
        defer { next.discard() }
        precondition(!fm.fileExists(atPath: source.path) && next.url != first.url)
        let unchanged = try Data(contentsOf: first.url)
        precondition(unchanged == original)
        first.discard()
        let selected = try Data(contentsOf: next.url)
        precondition(selected == replacement && !fm.fileExists(atPath: first.url.path))
        next.discard()
        precondition(!fm.fileExists(atPath: next.url.deletingLastPathComponent().path))
        print("IPA picker copies, shared URLs, replacement, rejected inputs and cleanup OK")
    }

    static func bundleTests(_ root: URL, target: ExportTarget) throws {
        let app = root.appendingPathComponent("Metadata.app")
        func bundle(_ rel: String, _ properties: [String: Any]) throws {
            let folder = app.appendingPathComponent(rel)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: properties, format: .xml, options: 0)
            try data.write(to: folder.appendingPathComponent("Info.plist"))
        }
        try bundle(".", ["CFBundleIdentifier":"local.fixture", "CFBundleExecutable":"Test",
                         "MinimumOSVersion":"18.0", "UISupportedDevices":["fixture-model"]])
        let widget = "PlugIns/Widget.appex", other = "Extensions/Other.appex"
        try bundle(widget, ["NSExtension":["NSExtensionPointIdentifier":"com.apple.widgetkit-extension"],
                            "UISupportedDevices":["fixture-model"], "MinimumOSVersion":"15.0"])
        try bundle(other, ["NSExtension":["NSExtensionPointIdentifier":""], "MinimumOSVersion":"18.0",
                           "EncoreMinimumOSVersion":"19.0", "EXAppExtensionAttributes":["EXExtensionPointIdentifier":"custom.data"]])
        try bundle("PlugIns/Invalid.appex", [:])
        try bundle("Extensions/Removed.appex",
                   ["EXAppExtensionAttributes":["EXExtensionPointIdentifier":"com.apple.financekit.background-delivery"]])
        let residue = [".jbroot", ".original", ".tweaked", ".prelib", "Frameworks/Example.framework/.rebuild"]
        for path in residue + ["SC_Info", "PlugIns/Widget.appex/SC_Info", "Frameworks/Example.framework/_CodeSignature", "Watch", ".original-data"] {
            try fm.createDirectory(at: app.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let (_, report) = try IPAJob.prepare(app, target: target)
        let main = try IPAJob.readInfo(app)
        precondition(main["MinimumOSVersion"] as? String == "17.3" && main["EncoreMinimumOSVersion"] as? String == "18.0")
        let kept = try IPAJob.readInfo(app.appendingPathComponent(widget))
        precondition(kept["MinimumOSVersion"] as? String == "15.0" && kept["UISupportedDevices"] == nil)
        let modern = try IPAJob.readInfo(app.appendingPathComponent(other))
        precondition(modern["MinimumOSVersion"] as? String == "17.3" && modern["EncoreMinimumOSVersion"] as? String == "19.0")
        let statuses = report["extension_points"] as! [String:[String:String]]
        precondition(statuses[other]?["status"] == "unverified" && statuses[widget]?["status"] == "unverified")
        let xml = try Data(contentsOf: app.appendingPathComponent("Info.plist"))
        precondition(main["UISupportedDevices"] == nil && xml.starts(with: "<?xml".utf8))
        let paths = try fm.subpathsOfDirectory(atPath: app.path)
        let stale = report["stale_metadata_removed"] as! [String]
        precondition(residue.allSatisfy { stale.contains($0) && !paths.contains($0) })
        precondition(paths.contains(".original-data"))
        for name in ["SC_Info", "_CodeSignature", "Watch", "Invalid.appex", "Removed.appex"] {
            precondition(!paths.contains { $0.hasSuffix(name) })
        }
        try ArchiveIO.checkSpace(512, available: (300 << 20) + 1024)
        do {
            try ArchiveIO.checkSpace(512, available: (300 << 20) + 1023)
            preconditionFailure("disk space check did not fire")
        } catch let error as JobError { precondition(error.message.contains("可用空间不足")) }
        print("Bundle metadata, extension handling, nested cleanup and disk space checks OK")
    }

    static func localizationTest(_ app: URL, target: ExportTarget) throws {
        let table: [String: Any] = [
            "zh-Hans": ["Hello":"你好", "Items":["NSStringLocalizedFormatKey":"%#@items@"]],
            "en": ["Hello":"New"], "LocProvenance": ["Test":"Skip"], "../escaped": ["Hello":"Skip"]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0)
        try data.write(to: app.appendingPathComponent("Localizable.loctable"))
        let existing = app.appendingPathComponent("en.lproj/Localizable.strings")
        try fm.createDirectory(at: existing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Original".utf8).write(to: existing)
        let (_, info) = try IPAJob.prepare(app, target: target)
        let preserved = try Data(contentsOf: existing)
        precondition(preserved == Data("Original".utf8))
        precondition(!fm.fileExists(atPath: app.deletingLastPathComponent().appendingPathComponent("escaped.lproj").path))
        let plain = app.appendingPathComponent("zh-Hans.lproj/Localizable.strings")
        if target.key == "15" {
            precondition(info["localized_files_added"] as? Int == 2)
            let counted = app.appendingPathComponent("zh-Hans.lproj/Localizable.stringsdict")
            let plural = NSDictionary(contentsOf: counted)?["Items"] as? [String: String]
            precondition(plural?["NSStringLocalizedFormatKey"] == "%#@items@")
            precondition(NSDictionary(contentsOf: plain)?["Hello"] as? String == "你好")
        } else {
            precondition(!fm.fileExists(atPath: plain.path))
        }
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try pickerTests()
        try importTests()
        let manifest = try ComponentManifest.load()
        let invalid = root.appendingPathComponent("bad-components")
        let legacy = manifest.componentKeys == ["15"]
        let wrong: [String: Any] = ["available":true, "machine":"fixture", "build":"fixture",
                                     "target":legacy ? "16.5.1" : "15.8.8"]
        precondition((try? manifest.target(from: wrong)) == nil)
        let testTarget = try ExportTarget(version: legacy ? "15.8.8" : "17.3.1", device: "fixture", build: "fixture")
        for (hash, size) in [("invalid", manifest.archiveSize),
                             (manifest.componentsHash, manifest.archiveSize - 1),
                             (manifest.componentsHash, manifest.archiveSize + 1)] {
            let bad = ComponentManifest(componentsHash: hash, packageVersion: manifest.packageVersion,
                                        componentKeys: manifest.componentKeys, archiveSize: size)
            do {
                try bad.unpack(testTarget, into: invalid)
                preconditionFailure("Incorrect component digest or size accepted")
            } catch is JobError {
                precondition(!fm.fileExists(atPath: invalid.path))
            }
        }
        let leaked = try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".zip") }
        precondition(leaked.isEmpty)
        print("Invalid component hashes and sizes rejected, temporary archives removed")
        let versions = legacy ? [("15.0","15"), ("15.3.1","15"), ("15.6","15"), ("15.8.8","15")] :
            [("16.0","16"), ("16.5.1","16"), ("16.7.12","16"), ("17.0.3","17.0"),
             ("17.1.2","17.1"), ("17.2","17.2"), ("17.3.1","17.3")]
        for (version, key) in versions {
            let probe: [String: Any] = ["available":true, "machine":"test-device", "build":"test-build", "target":version]
            let target = try manifest.target(from: probe)
            precondition(target.key == key && target.version == version)
            let job = root.appendingPathComponent(version)
            let app = job.appendingPathComponent("Test.app")
            let folder = job.appendingPathComponent("assets")
            try fm.createDirectory(at: app, withIntermediateDirectories: true)
            try manifest.unpack(target, into: folder)
            let leftovers = try fm.contentsOfDirectory(atPath: job.path).filter { $0.hasSuffix(".zip") }
            precondition(leftovers.isEmpty)
            let unpacked = try fm.contentsOfDirectory(atPath: folder.path)
            precondition(unpacked == [key])
            if key.hasPrefix("17.") { setenv("TEST_IOS17", "1", 1) } else { unsetenv("TEST_IOS17") }
            let info: [String: Any] = ["CFBundleIdentifier":"local.fixture", "CFBundleExecutable":"Test",
                                       "MinimumOSVersion":"18.0"]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            try data.write(to: app.appendingPathComponent("Info.plist"))
            try localizationTest(app, target: target)
            let updated = try IPAJob.readInfo(app)
            precondition(updated["MinimumOSVersion"] as? String == version.split(separator: ".").prefix(2).joined(separator: "."))
            try fixture(key: key).write(to: app.appendingPathComponent("Test"))
            let output = job.appendingPathComponent("result.ipa")
            let details = ELBridge.process(app.path, executable: "Test", assets: folder.appendingPathComponent(key).path,
                                           version: target.code, output: output.path) { _,_ in }
            if let message = details["error"] as? String { throw JobError(message) }
            try ArchiveIO.verify(output, app: app)
            let names = Set(try fm.contentsOfDirectory(atPath: app.appendingPathComponent("Frameworks/e").path))
            precondition(details["component_key"] as? String == key && names.contains("EncoreApps16.dylib"))
            precondition(Set(details["embedded_libraries"] as! [String]) == names)
            precondition((details["embedded_loads_checked"] as! Int) > 0)
            let missing = details["missing_symbols"] as! [String:[String]]
            precondition(missing["Test"] == ["_fixtureMissing"])
            let named = details["swift_fields_named"] as! [String:Int]
            let rewritten = try Data(contentsOf: app.appendingPathComponent("Test"))
            precondition(named["Test"] == 1 && rewritten[1560..<1564].elementsEqual([0xf7, 0xff, 0xff, 0xff]))
            let changes = details["import_changes"] as! [[String:Any]]
            for (symbol, weak) in [("_$ss4SpanVMn", false), ("_$s7SwiftUI3TabVMn", true)] {
                precondition(changes.contains {
                    $0["source_symbol"] as? String == symbol && $0["symbol"] as? String == symbol &&
                    ($0["provider"] as? String)?.hasSuffix("/e/EncoreApps16.dylib") == true &&
                    $0["was_weak"] as? Bool == weak && $0["weak"] as? Bool == weak
                })
            }
            let newSymbol = key == "15" ? "_$s7SwiftUI15NavigationStackVMn" :
                (key == "16" ? "_$s10WorkoutKit0A4PlanVN" : "_swift_task_immediate")
            precondition(changes.contains {
                $0["source_symbol"] as? String == newSymbol &&
                ($0["provider"] as? String)?.hasSuffix("/e/EncoreApps16.dylib") == true &&
                $0["weak"] as? Bool == false
            })
            let newer = details["newer_binary_minimums"] as! [String:String]
            precondition((newer["Test"] != nil) == (target.code < 0x110200))
            let lookups = details["swift_type_lookups"] as! [String:Any]
            let routes = details["swift_pack_redirects"] as! Int
            if key == "16" || key == "15" {
                precondition(names.contains("EncoreUIKit16.dylib") == (key == "16"))
                precondition(names.isSuperset(of: ["libswiftObservation.dylib",
                    "libswiftSynchronization.dylib", "ContactProvider", "ImagePlayground"]))
                precondition(routes == 2)
                for symbol in ["_swift_getGenericMetadata", "_swift_getWitnessTable"] {
                    precondition(changes.contains {
                        $0["source_provider"] as? String == swift && $0["source_symbol"] as? String == symbol &&
                        $0["symbol"] as? String == symbol && $0["weak"] as? Bool == false &&
                        ($0["provider"] as? String)?.hasSuffix("/e/EncoreApps16.dylib") == true
                    })
                }
            } else {
                precondition(!names.contains("EncoreUIKit16.dylib") && !names.contains("libswiftObservation.dylib"))
                precondition(routes == 0 && lookups["version2_routed"] as? Int == 1)
                precondition(changes.contains {
                    $0["source_symbol"] as? String == "_swift_getTypeByMangledNameInContext2" &&
                    $0["symbol"] as? String == "_swift_getTypeByMangledNameInContext2"
                })
            }
            if version == "16.0" || version == "15.0" {
                let invalid = job.appendingPathComponent("invalid.ipa")
                func reject(_ code: UInt32, _ reason: String) {
                    let error = ELBridge.process(app.path, executable: "Test", assets: folder.appendingPathComponent(key).path,
                                                 version: code, output: invalid.path) { _,_ in }
                    precondition((error["error"] as? String)?.contains(reason) == true && !fm.fileExists(atPath: invalid.path))
                }
                reject(0x110000, "目标系统与兼容组件不匹配")
                setenv("TEST_MISSING_EXPORT", "1", 1)
                reject(target.code, "导出表自检未通过")
                unsetenv("TEST_MISSING_EXPORT")
            }
            print("iOS \(version) -> \(key), \(names.count) embedded files, ZIP verified")
        }
        for invalid in ["14.8", "15.9", "17.4", "18.0", "26.1", "17.3.1.2", "17..1", "16", "16.+1", "17.0000", "16.256"] {
            precondition((try? ExportTarget(version: invalid, device: "a", build: "b")) == nil)
        }
        let failed: [String: Any] = ["available":false, "machine":"test-device", "build":"test-build",
                                     "target":"17.3.1", "reason":"共享缓存不可用"]
        do {
            _ = try manifest.target(from: failed)
            preconditionFailure("An unavailable device cache must stop the export")
        } catch let error as JobError { precondition(error.message == "共享缓存不可用") }
        precondition((try? manifest.target(from: ["available":true])) == nil)
        try bundleTests(root, target: ExportTarget(version:"17.3.1", device:"test-device", build:"test-build"))
        print("Unsupported targets and missing device cache correctly rejected")
    }
}
