import SwiftUI
import UIKit

@main
struct EncoreIPAApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

@MainActor
final class ExportModel: ObservableObject {
    @Published var input: URL?
    @Published var result: IPAResult?
    @Published var target: ExportTarget?
    @Published var systemTitle = "正在识别系统"
    @Published var systemDetail = ""
    @Published var deviceStatus = "尚未检测"
    @Published var busy = false
    @Published var step = ""
    @Published var fraction = 0.0
    @Published var error: String?
    private var taskID = UUID()

    func refresh() {
        let probe = ELBridge.inspectDevice()
        let system = probe["target"] as? String
        systemTitle = system.map { "iOS " + $0 } ?? "无法识别系统"
        systemDetail = [probe["machine"] as? String, probe["build"] as? String].compactMap { $0 }.joined(separator: " · ")
        do {
            let selected = try ComponentManifest.load().target(from: probe)
            target = selected
            systemDetail = "\(selected.device) · \(selected.build) · 组件 \(selected.key)"
            let count = probe["images"] as? Int ?? 0
            let checks = probe["checks"] as? Int ?? 0
            deviceStatus = "本机可用 · \(count) 个镜像 · \(checks) 项自检通过"
        } catch {
            target = nil
            deviceStatus = error.localizedDescription
        }
    }

    func export() {
        guard let input, target != nil, !busy else { return }
        let id = UUID()
        taskID = id
        busy = true
        step = "准备处理"
        fraction = 0
        result = nil
        let previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = previousIdleSetting
                busy = false
            }
            do {
                result = try await Task.detached(priority: .userInitiated) { [self] in
                    try IPAJob.run(input) { stage, value in
                        DispatchQueue.main.async {
                            guard self.taskID == id && self.busy else { return }
                            self.step = stage
                            self.fraction = value
                        }
                    }
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }

    func clean() -> Bool {
        guard !busy else { return false }
        do {
            try IPAJob.clean()
            result = nil
            input = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
