import SwiftUI

// ─────────────────────────────────────────────────────────────
//  «Возможности»: что умеет агент, какая модель у суб-агентов
//  и как глубоко он копает. Один экран вместо простыни настроек.
// ─────────────────────────────────────────────────────────────

struct ToolsScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var showModels = false

    private struct Tool: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
        let tint: Color
    }

    private let tools: [Tool] = [
        .init(icon: "folder.fill", title: "Файлы проекта",
              detail: "создать, прочитать, переписать, переименовать, удалить", tint: Theme.mint),
        .init(icon: "magnifyingglass", title: "Поиск по проекту",
              detail: "находит строку во всех файлах и показывает номер строки", tint: Theme.accent),
        .init(icon: "square.and.pencil", title: "Точечные правки",
              detail: "replace меняет только нужный фрагмент, не ломая остальное", tint: Theme.accent),
        .init(icon: "person.2.fill", title: "Суб-агенты",
              detail: "отдельный исполнитель читает файлы и возвращает выжимку", tint: Theme.accent2),
        .init(icon: "chart.pie", title: "Статистика",
              detail: "сколько файлов и сколько места занимает проект", tint: Theme.amber),
        .init(icon: "play.rectangle.fill", title: "Превью",
              detail: "index.html открывается сразу, с локальными стилями и скриптами", tint: Theme.rose),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    toolsCard
                    subagentCard
                    depthCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(AppBackground().ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { store.flushSettings(); dismiss() }
                        .fontWeight(.semibold)
                        .tint(Theme.accent)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Возможности")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Theme.text)
            Text("Агент работает с файлами на устройстве: сам читает проект, правит файлы и показывает результат в превью.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private var toolsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(tools.enumerated()), id: \.element.id) { index, tool in
                HStack(alignment: .top, spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(tool.tint.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: tool.icon)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(tool.tint)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text(tool.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.mint.opacity(0.8))
                        .padding(.top, 3)
                }
                .padding(.vertical, 10)

                if index < tools.count - 1 {
                    Divider().overlay(Theme.strokeSoft).padding(.leading, 43)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                .fill(Theme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }

    private var subagentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent2)
                Text("Модель суб-агентов")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                if !store.settings.subagentModel.isEmpty {
                    Button("сбросить") {
                        var next = store.settings
                        next.subagentModel = ""
                        store.settings = next
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMute)
                }
            }

            Text("Суб-агент получает узкую задачу и свою модель — удобно взять быструю и дешёвую, пока основной агент думает большой.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                withAnimation(.easeOut(duration: 0.18)) { showModels.toggle() }
            } label: {
                HStack {
                    Text(store.settings.subagentModel.isEmpty
                         ? "как основная · \(store.settings.model)"
                         : store.settings.subagentModel)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.textMute)
                        .rotationEffect(.degrees(showModels ? 180 : 0))
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.bgSoft)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)

            if showModels {
                VStack(spacing: 1) {
                    modelRow("как основная · \(store.settings.model)", value: "")
                    ForEach(store.models, id: \.self) { id in
                        modelRow(id, value: id)
                    }
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.bgSoft)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                .fill(Theme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }

    private func modelRow(_ title: String, value: String) -> some View {
        let active = store.settings.subagentModel == value
        return Button {
            Haptics.tap()
            var next = store.settings
            next.subagentModel = value
            store.settings = next
            withAnimation(.easeOut(duration: 0.16)) { showModels = false }
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(active ? Theme.accent : Theme.textDim)
                    .lineLimit(1)
                Spacer()
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? Theme.panelHigh : .clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var depthCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Глубина работы")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text("\(store.settings.maxRounds) шагов")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
            }
            Slider(value: roundsBinding, in: 4...40, step: 2)
                .tint(Theme.accent)
            Text("Сколько кругов «подумал → сделал» агент может пройти за один запрос. Больше — длиннее задачи, но и дольше ожидание.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                .fill(Theme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }

    private var roundsBinding: Binding<Double> {
        Binding(
            get: { Double(store.settings.maxRounds) },
            set: { value in
                var next = store.settings
                next.maxRounds = Int(value)
                store.settings = next
            }
        )
    }
}
