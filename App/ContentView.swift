import SwiftUI
import UIKit

private struct ImportPicker: UIViewControllerRepresentable {
    let onPick: (URL?) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: ImportedIPA.pickerTypes, asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: ImportPicker
        init(_ parent: ImportPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

private struct SaveFiles: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: files, asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

private struct ShareFile: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
struct ContentView: View {
    private enum Sheet: Hashable, Identifiable {
        case pick, save([URL]), share(URL)
        var id: Self { self }
    }

    @StateObject private var model = ExportModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var sheet: Sheet?
    @State private var confirmClean = false
    @State private var cleanNotice: UUID?
    private let accent = Color(red: 0.04, green: 0.42, blue: 0.44)
    private var tint: Color { colorScheme == .dark ? .teal : accent }

    var body: some View {
        Group {
            if #available(iOS 16, *) {
                NavigationStack { screen }
            } else {
                NavigationView { screen }.navigationViewStyle(.stack)
            }
        }
        .tint(tint)
        .sheet(item: $sheet) { item in
            switch item {
            case .pick:
                ImportPicker(onPick: receiveIPA, onCancel: { sheet = nil })
            case .save(let files): SaveFiles(files: files)
            case .share(let url): ShareFile(url: url)
            }
        }
        .onOpenURL { receiveIPA($0) }
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.checkCacheOnReturn() }
        }
        .alert("无法完成操作", isPresented: Binding(get: { model.error != nil },
                                               set: { if !$0 { model.error = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(model.error ?? "") }
    }

    private func receiveIPA(_ url: URL?) {
        // Acquire access in the import callback before dismissing the picker.
        model.importIPA(url)
        sheet = nil
    }

    private var screen: some View {
        List {
            deviceSection
            inputSection
            if !model.busy, let result = model.result { resultSection(result) }
            cacheSection
        }
        .navigationTitle("Encore IPA")
        .navigationBarTitleDisplayMode(.large)
        .disabled(model.busy)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if let notice = cleanNotice {
                    Label("处理缓存已清理", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .task(id: notice) {
                            UIAccessibility.post(notification: .announcement, argument: "处理缓存已清理")
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            if !Task.isCancelled && cleanNotice == notice { cleanNotice = nil }
                        }
                }
                primaryAction
            }
            .frame(maxWidth: .infinity)
            .padding().background(.bar)
        }
    }

    private var deviceSection: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: "shippingbox.fill")
                    .font(.title).foregroundStyle(tint)
                    .frame(width: 52, height: 52)
                    .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.device?.title ?? "正在识别系统").font(.title2.bold())
                    if let device = model.device, !device.detail.isEmpty {
                        Text(device.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)

            if let device = model.device {
                if device.isAvailable {
                    Label(device.status, systemImage: "checkmark.circle.fill")
                        .font(.footnote).foregroundStyle(tint)
                } else {
                    warning(device.status)
                    if model.input == nil {
                        Button("重新检测本机系统") { model.refresh() }
                    }
                }
            } else {
                HStack {
                    ProgressView()
                    Text("正在检查系统组件…").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text("本机系统").layoutPriority(1)
                Spacer()
                if let version = IPAJob.toolVersion, let build = IPAJob.toolBuild {
                    Text("v\(version) · 构建 \(build)").font(.caption).textCase(nil)
                }
            }
        } footer: {
            if let device = model.device, !device.support.isEmpty { Text(device.support) }
        }
    }

    private var inputSection: some View {
        Section {
            if let input = model.input {
                Button { sheet = .pick } label: {
                    HStack(spacing: 12) {
                        fileIcon
                        VStack(alignment: .leading, spacing: 4) {
                            Text(input.url.lastPathComponent).lineLimit(2).truncationMode(.middle)
                            Text("已导入 · \(ByteCountFormatter.string(fromByteCount: input.bytes, countStyle: .file))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("更换").font(.subheadline).fixedSize()
                    }
                }
            } else {
                HStack(spacing: 12) {
                    fileIcon
                    Text(model.activity == .importing ? "正在复制所选文件…" : "未选择 IPA")
                        .foregroundStyle(.secondary)
                }
            }
            if let problem = model.importError {
                warning(problem)
                if model.input != nil { Text("仍使用上次选择的 IPA。").font(.footnote) }
            }
        } header: {
            Text("输入文件")
        } footer: {
            VStack(alignment: .leading, spacing: 3) {
                if model.input == nil && model.activity != .importing {
                    Text("也可从「文件」分享 IPA 到 Encore IPA。")
                }
                Text("仅处理你有权修改的未加密 IPA，保留原文件。")
            }
        }
    }

    private var fileIcon: some View {
        let color: Color = model.input == nil ? .secondary : tint
        return Image(systemName: model.input == nil ? "doc" : "doc.fill")
            .font(.title3).foregroundStyle(color)
            .frame(width: 36, height: 36)
            .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private var cacheSection: some View {
        Section {
            Button(role: .destructive) { confirmClean = true } label: {
                Label("清理缓存", systemImage: "trash").labelStyle(.titleAndIcon)
            }
            .confirmationDialog("清理导入副本和所有未另存的结果？原始 IPA 不受影响。",
                                isPresented: $confirmClean, titleVisibility: .visible) {
                Button("清理缓存", role: .destructive) {
                    Task { if await model.clean() { cleanNotice = UUID() } }
                }
            }
        }
    }

    private func resultSection(_ result: IPAResult) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("已打包，安装前需重新签名", systemImage: "shippingbox").font(.headline)
                Text(result.ipa.lastPathComponent).font(.footnote).lineLimit(2).truncationMode(.middle)
                if result.needsReview {
                    warning("存在兼容性风险，请查看检查摘要。")
                }
            }
            DisclosureGroup("检查摘要") {
                Text(result.summary).font(.footnote).textSelection(.enabled)
            }
            shareButton(result.ipa, title: "分享 IPA", icon: "square.and.arrow.up")
            shareButton(result.report, title: "分享 JSON 报告", icon: "doc.text")
            if model.canExport {
                Button { model.export() } label: { Label("重新处理", systemImage: "arrow.clockwise") }
            }
        } header: {
            Text("导出结果")
        } footer: {
            Text("更换 IPA 前请先另存结果。打包成功不保证目标应用能启动或正常使用。")
        }
    }

    private func warning(_ message: String) -> some View {
        Label {
            Text(message).foregroundStyle(.primary)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.subheadline)
    }

    @ViewBuilder
    private func shareButton(_ url: URL, title: String, icon: String) -> some View {
        let label = Label(title, systemImage: icon)
        if #available(iOS 16, *) {
            ShareLink(item: url) { label }
        } else {
            Button { sheet = .share(url) } label: { label }
        }
    }

    @ViewBuilder
    private var primaryAction: some View {
        switch model.activity {
        case .importing: ProgressView("正在导入 IPA")
        case .cleaning: ProgressView("正在清理缓存")
        case let .exporting(_, step, fraction):
            ProgressView(value: fraction) {
                HStack {
                    Text(step).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Text("\(Int(fraction * 100))%").monospacedDigit()
                }
            }
            Text("请保持应用在前台").font(.caption).foregroundStyle(.secondary)
        case .idle:
            if let result = model.result {
                primaryButton("将 IPA 和报告存入文件", icon: "folder.badge.plus") { sheet = .save(result.files) }
            } else if model.input == nil {
                primaryButton("从文件选择 IPA", icon: "folder") { sheet = .pick }
            } else if model.canExport {
                primaryButton("处理并导出", icon: "arrow.down.doc.fill") { model.export() }
            } else if model.device == nil {
                ProgressView("正在检测本机系统")
            } else {
                primaryButton("重新检测本机系统", icon: "arrow.clockwise") { model.refresh() }
            }
        }
    }

    private func primaryButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                .multilineTextAlignment(.center)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(accent)
        .foregroundColor(.white)
    }
}
