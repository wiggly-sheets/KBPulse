//
//  ThemeIdentityCard.swift
//  KBPulseApp
//
//  Identity summary (name, author, links) for a theme.
//

import SwiftUI

struct ThemeIdentityCard: View {
    let theme: Theme
    /// Preview image is fetched only after an explicit user action, never
    /// on appear: the URL comes from an imported theme file, and an
    /// automatic fetch would leak the user's IP and visit time to the
    /// theme author's server.
    @State private var showPreview = false

    private var details: [String] {
        [theme.author, theme.version].compactMap { $0 }.filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// Loadable preview URL: https only. Any other scheme (http, file,
    /// custom) is shown as text and never fetched.
    private var httpsPreviewURL: URL? {
        guard let url = theme.url(for: .previewImage),
              url.scheme?.lowercased() == "https",
              url.host != nil else { return nil }
        return url
    }

    /// Raw preview string when it is set but not loadable (non-https or
    /// invalid), shown as text only.
    private var unloadedPreviewText: String? {
        guard httpsPreviewURL == nil,
              let raw = theme.previewImageURL?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return theme.url(for: .previewImage)?.absoluteString ?? raw
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let previewURL = httpsPreviewURL {
                if showPreview {
                    AsyncImage(url: previewURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .empty:
                            ProgressView().controlSize(.small)
                        case .failure:
                            placeholder("exclamationmark.triangle")
                        @unknown default:
                            placeholder("photo")
                        }
                    }
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Button {
                        showPreview = true
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "photo")
                            Text("Load preview")
                                .font(.caption2)
                        }
                        .foregroundStyle(.secondary)
                        .frame(width: 72, height: 72)
                    }
                    .buttonStyle(.borderless)
                    .help("Load preview image from \(previewURL.absoluteString)")
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(theme.name.isEmpty ? "Untitled theme" : theme.name)
                    .font(.title3.bold())
                if !details.isEmpty {
                    Text(details.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let comment = theme.comment, !comment.isEmpty {
                    Text(comment)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let unloadedPreviewText {
                    Text(unloadedPreviewText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let homepageURL = theme.url(for: .homepage) {
                    Button("Open Homepage") { NSWorkspace.shared.open(homepageURL) }
                        .buttonStyle(.link)
                        .help(homepageURL.absoluteString)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .onChange(of: httpsPreviewURL?.absoluteString) { _, _ in
            showPreview = false
        }
    }

    private func placeholder(_ symbol: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }
}
