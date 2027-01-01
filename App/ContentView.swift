import SwiftUI
import UIKit

private struct ImportPicker: UIViewControllerRepresentable {
    let mode: IPAPickerMode
    let onPick: (URL?) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: mode.contentTypes, asCopy: mode.asCopy)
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

private struct ShareFile: UIViewControllerRepresentable, Identifiable {
    let id: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [id], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ContentView: View {
    @StateObject private var model = ExportModel()
    @State private var pickerMode: IPAPickerMode?
    @State private var saving = false
    @State private var sharing: ShareFile?
    @State private var confirmClean = false
    @State private var cleanNotice: UUID?
    @State private var started = false
    private let tint = Color(red: 0.05, green: 0.47, blue: 0.49)

    var body: some View {
        Group {
            if #available(iOS 16, *) {
                NavigationStack { screen }
            } else {
                NavigationView { screen }.navigationViewStyle(.stack)
            }
        }
        .tint(tint)
    }

    private var screen: some View {
        Group {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "shippingbox.fill")
                            .font(.title).foregroundStyle(tint)
                            .frame(width: 52, height: 52)
                            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(model.systemTitle).font(.title2.bold())
                            Text(model.systemDetail).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 6)
                    Label(model.deviceStatus, systemImage: model.target != nil ? "checkmark.circle.fill" : "info.circle")
                        .font(.footnote).foregroundStyle(model.target != nil ? tint : .secondary)
                    if model.target == nil {
                        Button("重新检测本机系统") { model.refresh() }
                    }
                } header: {
                    Text("本机系统")
                } footer: {
                    Text(model.supportText)
                }
                Section {
                    if model.folderFiles.isEmpty {
                        fileSelection
                    } else {
                        Button("关闭文件夹") { model.closeFolder() }
                        ForEach(model.folderFiles, id: \.self) { file in
                            Button { model.importIPA(file) } label: {
                                Label(file.lastPathComponent, systemImage: "doc").lineLimit(2)
                            }
                        }
                    }
                    if let problem = model.importError {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text(model.folderFiles.isEmpty ? "输入文件" : "选择文件夹中的 IPA")
                } footer: {
                    if model.folderFiles.isEmpty {
                        Text("IPA 灰色不可选时，请选取所在文件夹，或在「文件」中长按 IPA，选择「分享」→「Encore IPA」。只处理你有权修改的未加密 IPA，保留原文件。")
                    } else {
                        Text("只显示当前文件夹中的 IPA。导入完成或关闭列表后会释放文件夹访问权限。")
                    }
                }

                if model.busy {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(model.step).font(.subheadline)
                            if model.importing { ProgressView() }
                            else { ProgressView(value: model.fraction) }
                            Text("请保持应用在前台").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    }
                } else if let result = model.result {
                    Section {
                        Label("已打包，需重新签名", systemImage: "checkmark.seal").font(.headline)
                        Text(result.summary).font(.footnote).foregroundStyle(.secondary)
                        Button { saving = true } label: { Label("将 IPA 和报告存入文件", systemImage: "folder.badge.plus") }
                        if #available(iOS 16, *) {
                            ShareLink(item: result.ipa) { Label("分享 IPA", systemImage: "square.and.arrow.up") }
                            ShareLink(item: result.report) { Label("分享 JSON 报告", systemImage: "doc.text") }
                        } else {
                            Button { sharing = ShareFile(id: result.ipa) } label: {
                                Label("分享 IPA", systemImage: "square.and.arrow.up")
                            }
                            Button { sharing = ShareFile(id: result.report) } label: {
                                Label("分享 JSON 报告", systemImage: "doc.text")
                            }
                        }
                    } header: {
                        Text("导出结果")
                    } footer: {
                        Text("结果保存在缓存中，请及时另存。打包成功不保证目标应用能启动或正常使用。")
                    }
                }
                Section {
                    Button("清理处理缓存", role: .destructive) { confirmClean = true }
                }
            }
            .navigationTitle("Encore IPA")
            .disabled(model.busy)
            .safeAreaInset(edge: .bottom) {
                Button { model.export() } label: {
                    Label("处理并导出", systemImage: "arrow.down.doc.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.input == nil || model.busy || model.target == nil || !model.folderFiles.isEmpty)
                .padding().background(.bar)
            }
            .sheet(item: $pickerMode) { mode in
                ImportPicker(mode: mode, onPick: { url in
                    model.importIPA(url, mode: mode)
                    pickerMode = nil
                }, onCancel: { pickerMode = nil })
            }
            .onOpenURL { url in
                pickerMode = nil
                model.importIPA(url)
            }
            .sheet(isPresented: $saving) {
                if let result = model.result { SaveFiles(files: [result.ipa, result.report]) }
            }
            .sheet(item: $sharing) { $0 }
            .alert("无法完成操作", isPresented: Binding(get: { model.error != nil },
                                                  set: { if !$0 { model.error = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(model.error ?? "") }
            .confirmationDialog("清理所有未另存的结果和临时文件？原始 IPA 不受影响。", isPresented: $confirmClean, titleVisibility: .visible) {
                Button("清理", role: .destructive) {
                    cleanNotice = model.clean() ? UUID() : nil
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = cleanNotice {
                    Label("处理缓存已清理", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .padding(.bottom, 94)
                        .allowsHitTesting(false)
                        .task(id: notice) {
                            UIAccessibility.post(notification: .announcement, argument: "处理缓存已清理")
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            guard !Task.isCancelled, cleanNotice == notice else { return }
                            cleanNotice = nil
                        }
                }
            }
            .animation(.easeOut(duration: 0.18), value: cleanNotice)
            .onAppear {
                guard !started else { return }
                started = true
                model.refresh()
            }
        }
    }

    @ViewBuilder
    private var fileSelection: some View {
        Button { pickerMode = .open } label: {
            HStack {
                Image(systemName: "doc.badge.plus")
                if let input = model.input {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(input.url.lastPathComponent).lineLimit(2)
                        Text("已导入 · \(ByteCountFormatter.string(fromByteCount: input.bytes, countStyle: .file))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("从文件选择 IPA")
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
        }
        Button { pickerMode = .folder } label: {
            Label("从文件夹选取 IPA", systemImage: "folder")
        }
        Button { pickerMode = .copy } label: {
            Label("使用系统副本导入", systemImage: "doc.on.doc")
        }
    }
}
