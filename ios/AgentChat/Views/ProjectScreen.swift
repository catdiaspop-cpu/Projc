import SwiftUI
import WebKit
import UIKit

// ─────────────────────────────────────────────────────────────
//  Проект агентского чата: файлы слева в списке, содержимое и
//  превью — на весь экран. Один экран вместо трёх нажатий.
// ─────────────────────────────────────────────────────────────

struct ProjectScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Tab = .files
    @State private var path: String?
    @State private var relPath: String = ""
    @State private var newFile = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var reloadToken = 0

    enum Tab: String, CaseIterable { case files = "Файлы", preview = "Превью" }

    private var workspace: String? { store.activeChat?.workspaceID }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                picker
                Divider().overlay(Theme.strokeSoft)
                content
            }
            .background(Theme.bgSoft.ignoresSafeArea())
            .navigationTitle(store.activeChat?.displayTitle ?? "Проект")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                        .foregroundStyle(Theme.textDim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Menu {
                        Button {
                            newName = ""
                            newFile = true
                        } label: { Label("Новый файл", systemImage: "doc.badge.plus") }
                        Button {
                            reloadToken += 1
                        } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(Theme.textDim)
                    }
                }
            }
            .alert("Новый файл", isPresented: $newFile) {
                TextField("src/App.jsx", text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Создать") { createFile() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Путь можно с папками. Файл появится в проекте сразу.")
            }
            .confirmationDialog("Удалить проект?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить все файлы", role: .destructive) {
                    if let workspace {
                        WorkspaceService.deleteWorkspace(workspace)
                        WorkspaceService.ensure(workspace)
                        path = nil
                        reloadToken += 1
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Папка проекта очистится. История чата останется.")
            }
        }
    }

    // ── Переключатель ────────────────────────────────────────
    private var picker: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { tab = item }
                    Haptics.tap()
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tab == item ? .white : Theme.textDim)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(tab == item ? Theme.accent.opacity(0.9) : Theme.panel)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if tab == .preview {
                Button {
                    reloadToken += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textMute)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if let workspace {
            if tab == .files {
                if let path {
                    fileViewer(workspace: workspace, path: path)
                } else {
                    fileBrowser(workspace: workspace)
                }
            } else {
                previewView(workspace: workspace)
            }
        } else {
            EmptyState(text: "Этот чат не агентский — файлов у него нет")
        }
    }

    // ── Список файлов ────────────────────────────────────────
    private func fileBrowser(workspace: String) -> some View {
        let entries = WorkspaceService.list(workspace, path: relPath)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if !relPath.isEmpty {
                    Button {
                        relPath = relPath.contains("/")
                            ? String(relPath.dropLast(relPath.split(separator: "/").last!.count + 1))
                            : ""
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textDim)
                    }
                    .buttonStyle(.plain)
                }
                Text(relPath.isEmpty ? "корень проекта" : relPath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
                    .lineLimit(1)
                Spacer()
                Text("\(WorkspaceService.fileCount(workspace)) файлов")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMute)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            if entries.isEmpty {
                EmptyState(text: "Пока пусто.\nПопроси агента сделать сайт — файлы появятся здесь.")
            } else {
                List {
                    ForEach(entries) { entry in
                        Button {
                            Haptics.tap()
                            if entry.isDirectory { relPath = entry.path } else { path = entry.path }
                        } label: {
                            row(entry)
                        }
                        .listRowBackground(Theme.bgSoft)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                WorkspaceService.delete(workspace, path: entry.path)
                                reloadToken += 1
                            } label: { Label("Удалить", systemImage: "trash") }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            if WorkspaceService.isWebProject(workspace) {
                Button {
                    withAnimation { tab = .preview }
                } label: {
                    Label("Открыть превью", systemImage: "play.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(14)
            }
        }
    }

    private func row(_ entry: WorkspaceService.Entry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder.fill" : icon(for: entry.name))
                .font(.system(size: 13))
                .foregroundStyle(entry.isDirectory ? Theme.amber : Theme.accent)
                .frame(width: 18)
            Text(entry.name)
                .font(.system(size: 14, design: .monospaced))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer()
            if !entry.isDirectory {
                Text(size(entry.size))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMute)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textMute)
            }
        }
        .padding(.vertical, 2)
    }

    // ── Просмотр файла ───────────────────────────────────────
    private func fileViewer(workspace: String, path: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    self.path = nil
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textDim)
                }
                .buttonStyle(.plain)
                Text(path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    UIPasteboard.general.string = WorkspaceService.read(workspace, path: path) ?? ""
                    Haptics.success()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMute)
                }
                .buttonStyle(.plain)
                Button(role: .destructive) {
                    WorkspaceService.delete(workspace, path: path)
                    self.path = nil
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.rose)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            ScrollView([.vertical, .horizontal]) {
                Text(WorkspaceService.read(workspace, path: path) ?? "файл пуст")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.panel.opacity(0.4))
        }
    }

    // ── Превью ───────────────────────────────────────────────
    private func previewView(workspace: String) -> some View {
        Group {
            if let entry = WorkspaceService.entryPoint(workspace),
               let html = WorkspaceService.read(workspace, path: entry) {
                WebPreview(html: html, base: WorkspaceService.url(for: workspace), token: reloadToken)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                EmptyState(text: "Нет index.html — превью показать нечего.\nПопроси агента: «сделай стартовую страницу».")
            }
        }
    }

    // ── Мелочи ───────────────────────────────────────────────
    private func createFile() {
        guard let workspace, !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        WorkspaceService.write(workspace, path: newName, content: "")
        path = newName
        tab = .files
        Haptics.success()
    }

    private func icon(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "html", "htm": return "chevron.left.forwardslash.chevron.right"
        case "css": return "paintbrush"
        case "js", "jsx", "ts", "tsx": return "curlybraces"
        case "json": return "list.bullet.indent"
        case "md": return "text.alignleft"
        case "png", "jpg", "jpeg", "svg", "webp": return "photo"
        default: return "doc"
        }
    }

    private func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) Б" }
        if bytes < 1024 * 1024 { return String(format: "%.1f КБ", Double(bytes) / 1024) }
        return String(format: "%.1f МБ", Double(bytes) / 1_048_576)
    }
}

struct EmptyState: View {
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: 26))
                .foregroundStyle(Theme.textMute)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textMute)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

// ── Превью на WebKit ────────────────────────────────────────
/// Рендерим HTML прямо из папки проекта: относительные ссылки на css/js
/// работают, потому что baseURL — это папка чата.
struct WebPreview: UIViewRepresentable {
    let html: String
    let base: URL
    let token: Int

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = UIColor(red: 0.043, green: 0.059, blue: 0.086, alpha: 1)
        view.scrollView.backgroundColor = view.backgroundColor
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.lastToken != token || context.coordinator.lastHTML != html else { return }
        context.coordinator.lastToken = token
        context.coordinator.lastHTML = html
        view.loadHTMLString(html, baseURL: base)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastToken = -1
        var lastHTML = ""
    }
}
