import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct SaveFiles: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: files, asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

struct ContentView: View {
    @StateObject private var model = ExportModel()
    @State private var importing = false
    @State private var saving = false
    @State private var confirmClean = false
    @State private var cleanNotice: UUID?
    @State private var started = false
    private let tint = Color(red: 0.05, green: 0.47, blue: 0.49)

    var body: some View {
        NavigationStack {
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
                    Text("自动读取本机系统符号，支持 iOS 16.x 和 17.0～17.3.x。")
                }
                Section {
                    Button {
                        importing = true
                    } label: {
                        HStack {
                            Image(systemName: "doc.badge.plus")
                            Text(model.input?.lastPathComponent ?? "从文件选择 IPA").lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("输入文件")
                } footer: {
                    Text("只处理你有权修改的未加密 IPA。全程本地处理，保留原文件，不安装或运行目标应用。")
                }

                if model.busy {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(model.step).font(.subheadline)
                            ProgressView(value: model.fraction)
                            Text("请保持应用在前台").font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 5)
                    }
                } else if let result = model.result {
                    Section {
                        Label("已打包，需重新签名", systemImage: "checkmark.seal").font(.headline)
                        Text(result.summary).font(.footnote).foregroundStyle(.secondary)
                        Button { saving = true } label: { Label("将 IPA 和报告存入文件", systemImage: "folder.badge.plus") }
                        ShareLink(item: result.ipa) { Label("分享 IPA", systemImage: "square.and.arrow.up") }
                        ShareLink(item: result.report) { Label("分享 JSON 报告", systemImage: "doc.text") }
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
                .disabled(model.input == nil || model.busy || model.target == nil)
                .padding().background(.bar)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { selection in
                do {
                    let url = try selection.get()
                    guard url.pathExtension.lowercased() == "ipa" else { throw JobError("请选择 .ipa 文件") }
                    model.input = url
                    model.result = nil
                } catch { model.error = error.localizedDescription }
            }
            .sheet(isPresented: $saving) {
                if let result = model.result { SaveFiles(files: [result.ipa, result.report]) }
            }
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
        .tint(tint)
    }
}
