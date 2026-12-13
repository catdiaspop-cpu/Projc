import SwiftUI

/// Выдвижная панель со списком чатов.
struct DrawerOverlay: View {
    @EnvironmentObject private var store: AppStore
    @Binding var isOpen: Bool
    @State private var offset: CGFloat = 0

    private var width: CGFloat { min(UIScreen.main.bounds.width * 0.82, 330) }

    var body: some View {
        ZStack(alignment: .leading) {
            // затемнение
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Чаты")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.textMute)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Theme.panel))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 12)

                Menu {
                    Button {
                        _ = store.newChat(mode: .chat)
                        close()
                    } label: { Label("Обычный чат", systemImage: "bubble.left.and.bubble.right") }
                    Button {
                        _ = store.newChat(mode: .agent)
                        close()
                    } label: { Label("Агент: файлы и превью", systemImage: "sparkles") }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                        Text("Новый чат")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.textMute)
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.panel)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Theme.stroke, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.chats) { chat in
                            ChatRow(
                                chat: chat,
                                isActive: chat.id == store.activeChatID,
                                onSelect: { store.select(chat.id); close() },
                                onDelete: { withAnimation(.easeOut(duration: 0.2)) { store.delete(chat.id) } }
                            )
                        }
                    }
                    .padding(.horizontal, 8)
                }

                Spacer(minLength: 0)

                if !store.messages.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            store.clearActive()
                            close()
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "erasable")
                                .font(.system(size: 11))
                            Text("Очистить этот чат")
                                .font(.system(size: 12.5))
                        }
                        .foregroundStyle(Theme.textMute)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 14)
                }

                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("сборка 0.3 · нативная")
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(Theme.textMute)
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(
                Theme.bgSoft
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Theme.stroke).frame(width: 1)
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
                        if value.translation.width < -80 { close() } else { withAnimation(.spring(response: 0.3)) { offset = 0 } }
                    }
            )
        }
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
    let chat: Chat
    let isActive: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if chat.isAgent {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.accent2)
                        }
                        Text(chat.displayTitle)
                            .font(.system(size: 14.5, weight: isActive ? .semibold : .regular))
                    }
                        .foregroundStyle(isActive ? Theme.text : Theme.textDim)
                        .lineLimit(1)
                    if !chat.messages.isEmpty {
                        Text("\(chat.messages.count) \(plural(chat.messages.count)) · \(shortDate(chat.createdAt))")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMute)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textMute.opacity(0.7))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isActive ? Theme.panelHigh : .clear)
        )
    }
}
