import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// ─────────────────────────────────────────────────────────────
//  Вложения в интерфейсе: полка выбранного над полем ввода,
//  кнопка «плюс», плитки внутри пузыря, полноэкранный просмотр.
// ─────────────────────────────────────────────────────────────

/// Что уже выбрано, но ещё не отправлено.
struct PendingAttachment: Identifiable, Equatable {
    let id = UUID()
    let attachment: Attachment
    var thumbnail: UIImage?
}

extension ChatMessage {
    var hasImages: Bool { attachments.contains { $0.isImage } }
}

// ── Полка выбранных файлов ──────────────────────────────────
struct AttachmentShelf: View {
    let items: [PendingAttachment]
    let onRemove: (PendingAttachment) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    tile(item)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
        .frame(height: 74)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func tile(_ item: PendingAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image = item.thumbnail {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    VStack(spacing: 3) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.accent)
                        Text(item.attachment.name)
                            .font(.system(size: 8.5))
                            .foregroundStyle(Theme.textDim)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.panelHigh)
                }
            }
            .frame(width: 62, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )

            Button {
                Haptics.tap()
                onRemove(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.black.opacity(0.75)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .offset(x: 5, y: -5)
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }
}

// ── Плитки вложений в сообщении ─────────────────────────────
struct MessageAttachments: View {
    let attachments: [Attachment]
    @State private var preview: Attachment?

    var body: some View {
        let images = attachments.filter(\.isImage)
        let files = attachments.filter { !$0.isImage }

        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(images) { item in
                        Button {
                            Haptics.tap()
                            preview = item
                        } label: {
                            imageTile(item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ForEach(files) { item in
                HStack(spacing: 7) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(item.sizeText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMute)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.white.opacity(0.14))
                )
            }
        }
        .fullScreenCover(item: $preview) { item in
            ImagePreview(attachment: item)
        }
    }

    private func imageTile(_ item: Attachment) -> some View {
        Group {
            if let data = AttachmentStore.data(for: item), let ui = UIImage(data: data) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Theme.panelHigh
                    Image(systemName: "photo")
                        .foregroundStyle(Theme.textMute)
                }
            }
        }
        .frame(width: 110, height: 110)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// ── Полноэкранный просмотр ──────────────────────────────────
struct ImagePreview: View {
    let attachment: Attachment
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let data = AttachmentStore.data(for: attachment), let ui = UIImage(data: data) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { zoom = max(1, min($0, 4)) }
                            .onEnded { _ in withAnimation(.spring(response: 0.3)) { zoom = 1 } }
                    )
            }

            VStack {
                HStack {
                    Text(attachment.name)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(.white.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                Spacer()
            }
        }
    }
}
