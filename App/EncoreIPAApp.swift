import SwiftUI
import UIKit

@main
@MainActor
struct EncoreIPAApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct DeviceStatus {
    let title: String
    let detail: String
    let support: String
    let status: String
    let isAvailable: Bool

    init() {
        let probe = ELBridge.inspectDevice()
        title = (probe["target"] as? String).map { "iOS " + $0 } ?? "无法识别系统"
        var edition = ""
        do {
            let manifest = try ComponentManifest.load()
            edition = manifest.componentKeys == ["15"] ? "iOS 15 专用版 · 15.0～15.8.x" :
                "常规版 · iOS 16.x、17.0～17.3.x"
            let target = try manifest.target(from: probe)
            let images = probe["images"] as? Int ?? 0
            let checks = probe["checks"] as? Int ?? 0
            detail = "\(target.device) · \(target.build) · 组件 \(target.key)"
            status = "本机可用 · \(images) 个镜像 · \(checks) 项自检通过"
            isAvailable = true
        } catch {
            detail = [probe["machine"] as? String, probe["build"] as? String].compactMap { $0 }.joined(separator: " · ")
            status = error.localizedDescription
            isAvailable = false
        }
        support = edition
    }
}

@MainActor
final class ExportModel: ObservableObject {
    @Published private(set) var device: DeviceStatus?
    @Published private(set) var input: ImportedIPA?
    @Published private(set) var result: IPAResult?
    @Published private(set) var activity = JobActivity.idle
    @Published private(set) var importError: String?
    @Published var error: String?

    var busy: Bool { activity != .idle }
    var canExport: Bool { !busy && input != nil && device?.isAvailable == true }

    init() { refresh() }

    func refresh() {
        device = nil
        Task {
            device = await Task.detached(priority: .userInitiated) { DeviceStatus() }.value
        }
    }

    func importIPA(_ url: URL?) {
        guard !busy else {
            importError = "正在处理其他文件，完成后请重新导入。"
            return
        }
        guard let url, url.isFileURL else {
            importError = "没有收到文件，请从「文件」分享 IPA 到 Encore IPA。"
            return
        }
        activity = .importing
        importError = nil
        // Acquire access before returning to the document picker or Files.
        let scoped = url.startAccessingSecurityScopedResource()
        Task {
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
                activity = .idle
            }
            do {
                input = try await Task.detached(priority: .userInitiated) { [previous = self.input] in
                    let copy = try ImportedIPA(source: url)
                    previous?.discard()
                    return copy
                }.value
                result = nil
            } catch {
                importError = "导入失败，\(error.localizedDescription)"
                reconcileCache()
            }
        }
    }

    func export() {
        guard canExport, let input else { return }
        let id = UUID()
        activity = .exporting(id, "准备处理", 0)
        let previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = previousIdleSetting
                activity = .idle
            }
            do {
                // Keep the last good result available if a retry fails.
                result = try await Task.detached(priority: .userInitiated) { [self] in
                    try IPAJob.run(input) { step, fraction in
                        DispatchQueue.main.async {
                            self.activity.updateExport(id, step, fraction)
                        }
                    }
                }.value
            } catch {
                reconcileCache()
                self.error = result == nil ? error.localizedDescription :
                    "重新处理失败，仍可保存上次结果。\n\(error.localizedDescription)"
            }
        }
    }

    func clean() async -> Bool {
        guard !busy else { return false }
        activity = .cleaning
        defer { activity = .idle }
        do {
            try await Task.detached(priority: .userInitiated) { try IPAJob.clean() }.value
            result = nil
            input = nil
            importError = nil
            return true
        } catch {
            reconcileCache()
            self.error = "清理未完成，\(error.localizedDescription)"
            return false
        }
    }

    // iOS can evict temporary files while the app is in the background.
    func checkCacheOnReturn() {
        guard !busy else { return }
        let hadResult = result != nil
        reconcileCache()
        if hadResult && result == nil {
            error = input == nil ? "导出缓存已失效，请重新选择 IPA。" : "导出缓存已失效，请重新处理。"
        }
    }

    private func reconcileCache() {
        if let input, !input.isAvailable {
            self.input = nil
            importError = "导入缓存已失效，请重新选择 IPA。"
        }
        if let result, !result.isAvailable { self.result = nil }
    }
}
