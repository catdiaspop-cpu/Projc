import SwiftUI

/// История чатов: выезжает слева, сгруппирована по времени,
/// сверху — две кнопки нового чата (обычный и агент).
struct DrawerOverlay: View {
    @EnvironmentObject private var store: AppStore
    @Binding var isOpen: Bool
    var onSettings: () -> Void = {}
    @State private var offset: CGFloat = 0
    @State private var confirmWipe = false

    private var width: CGFloat { min(UIScreen.main.bounds.width * 0.84, 340) }

    private var groups: [(String, [Chat])] {
        let sorted = store.chats.sorted { $0.lastActivity > $1.lastActivity }
        let cal = Calendar.current
        var today: [Chat] = []
        var week: [Chat] = []
        var older: [Chat] = []

        for chat in sorted {
            if cal.isDateInToday(chat.lastActivity) { today.append(chat) }
            else if let days = cal.dateComponents([.day], from: chat.lastActivity, to: Date()).day, days < 7 {
                week.append(chat)
            } else { older.append(chat) }
        }

        var out: [(String, [Chat])] = []
        if !today.isEmpty { out.append(("Сегодня", today)) }
        if !week.isEmpty { out.append(("На этой неделе", week)) }
        if !older.isEmpty { out.append(("Раньше", older)) }
        return out
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("История")
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.textDim)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Theme.panel))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 14)

                // новые чаты — двумя понятными кнопками вместо меню
                HStack(spacing: 8) {
                    newButton(title: "Чат", system: "bubble.left.and.text.bubble.right", mode: .chat)
                    newButton(title: "Агент", system: "sparkles", mode: .agent)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)

                if store.chats.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(Theme.textMute)
                        Text("Пока ни одного чата")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textMute)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(groups, id: \.0) { title, chats in
                                Text(title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.textMute)
                                    .padding(.horizontal, 16)
                                    .padding(.top, 10)
                                    .padding(.bottom, 2)
                                ForEach(chats) { chat in
                                    ChatRow(
                                        chat: chat,
                                        isActive: chat.id == store.activeChatID,
                                        onSelect: { store.select(chat.id); close() },
                                        onDelete: {
                                            withAnimation(.easeOut(duration: 0.2)) { store.delete(chat.id) }
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    }
                }

                Spacer(minLength: 0)

                Divider().overlay(Theme.strokeSoft)

                Button {
                    Haptics.tap()
                    isOpen = false
                    onSettings()
                } label: {
                    row(icon: "gearshape", title: "Настройки")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.top, 6)

                if !store.messages.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            store.clearActive()
                            close()
                        }
                    } label: {
                        row(icon: "erasable", title: "Очистить этот чат", tint: Theme.textDim)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                }

                Button {
                    confirmWipe = true
                } label: {
                    row(icon: "trash", title: "Удалить всю историю", tint: Theme.rose)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(
                Theme.bgSoft
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Theme.strokeSoft).frame(width: 1)
                    }
                    .ignoresSafeArea()
            )
            .offset(x: offset)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        offset = min(0, value.translation.width)
                    }
                    .onEnded { value in
                        if value.translation.width < -80 { close() }
                        else { withAnimation(.spring(response: 0.3)) { offset = 0 } }
                    }
            )
        }
        .confirmationDialog("Удалить всю историю?", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Удалить всё", role: .destructive) {
                store.deleteAllChats()
                close()
            }
            Button("Отмена", role: .cancel) {}
        }
    }

    private func newButton(title: String, system: String, mode: Chat.Mode) -> some View {
        Button {
            Haptics.tap()
            _ = store.newChat(mode: mode)
            close()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: system).font(.system(size: 12.5, weight: .medium))
                Text(title).font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func row(icon: String, title: String, tint: Color = Theme.text) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .frame(width: 18)
            Text(title).font(.system(size: 14))
            Spacer()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .frame(height: 44)
        .contentShape(Rectangle())
    }

    private func close() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { isOpen = false }
    }
}

private func plural(_ n: Int) -> String {
    let tail = n % 100
    if (11...14).contains(tail) { return "сообщений" }
    switch n % 10 {
    case 1: return "сообщение"
    case 2, 3, 4: return "сообщения"
    default: return "сообщений"
    }
}

private func shortDate(_ date: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(date) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
    if cal.isDateInYesterday(date) { return "вчера" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = "d MMM"
    return f.string(from: date)
}

struct ChatRow: View {
    @EnvironmentObject private var store: AppStore
    let chat: Chat
    let isActive: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                Image(systemName: chat.isAgent ? "sparkles" : "bubble.left")
                    .font(.system(size: 12, weight: chat.isAgent ? .semibold : .regular))
                    .foregroundStyle(chat.isAgent ? Theme.accent2 : Theme.textMute)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.displayTitle)
                        .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? Theme.text : Theme.textDim)
                        .lineLimit(1)
                    if !chat.messages.isEmpty {
                        Text("\(chat.messages.count) \(plural(chat.messages.count)) · \(shortDate(chat.lastActivity))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMute)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if store.isGenerating(chat.id) {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.accent).frame(width: 6, height: 6)
                        Text("идёт ответ")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isActive ? Theme.panel : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { onDelete() } label: {
                Label("Удалить чат", systemImage: "trash")
            }
        }
    }
}
