//
//  CommentSectionView.swift
//
//  One target's comments + composer — rendered below that target's
//  reaction row (round-level under the round row, hole-level inside
//  each highlight row). Backed by docs/comments-spec.md via the match
//  detail view model; the section itself only appears when the server
//  ships comments (MatchDetail.commentsEnabled).
//

import SwiftUI

struct CommentSection: View {
    /// Oldest first, as sent — never re-sorted client-side.
    let comments: [MatchComment]
    /// Nil hides the composer (read-only contexts).
    var onPost: ((String) -> Void)? = nil
    var onDelete: ((MatchComment) -> Void)? = nil

    @State private var draft = ""

    private static let maxLength = 500
    private var trimmed: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(comments) { comment in
                commentRow(comment)
            }
            if let onPost {
                composer(onPost: onPost)
            }
        }
    }

    // MARK: - Rows

    private func commentRow(_ comment: MatchComment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            CommentAvatar(comment: comment)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(comment.displayName)
                        .font(SticksFont.sans(12, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)
                    if let when = Self.relativeTime(comment.createdAt) {
                        Text(when)
                            .font(SticksFont.mono(9))
                            .foregroundStyle(Color.sticksMuted)
                    }
                }
                Text(comment.text)
                    .font(SticksFont.sans(13))
                    .foregroundStyle(Color.sticksInk.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .contextMenu {
            if comment.mine, let onDelete {
                Button(role: .destructive) {
                    onDelete(comment)
                } label: {
                    Label("Delete comment", systemImage: "trash")
                }
            }
        }
    }

    private var composerOnPostEnabled: Bool {
        !trimmed.isEmpty && trimmed.unicodeScalars.count <= Self.maxLength
    }

    private func composer(onPost: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            TextField("Add a comment…", text: $draft)
                .font(SticksFont.sans(13))
                .foregroundStyle(Color.sticksInk)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(Color.sticksPanel2)
                .clipShape(.rect(cornerRadius: 10))
                .onChange(of: draft) { _, value in
                    if value.count > Self.maxLength {
                        draft = String(value.prefix(Self.maxLength))
                    }
                }
                .onSubmit {
                    guard composerOnPostEnabled else { return }
                    onPost(trimmed)
                    draft = ""
                }
            Button("Post") {
                onPost(trimmed)
                draft = ""
            }
            .font(SticksFont.sans(13, weight: .semibold))
            .foregroundStyle(composerOnPostEnabled ? Color.sticksGreen : Color.sticksMuted)
            .disabled(!composerOnPostEnabled)
        }
    }

    // MARK: - Time

    /// "now" / "5m" / "2h" / "3d", then a short date. Nil hides the
    /// stamp (missing or unparsable createdAt).
    private static func relativeTime(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        guard let date = fractional.date(from: iso) ?? plain.date(from: iso) else { return nil }
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600))h" }
        if seconds < 604_800 { return "\(Int(seconds / 86_400))d" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }
}

/// Small round avatar: the author's photo when they have one, else
/// their initial on a stable color — the MemberAvatar pattern.
private struct CommentAvatar: View {
    let comment: MatchComment
    private let size: CGFloat = 26

    var body: some View {
        Group {
            if let urlString = comment.avatarUrl, let url = URL(string: urlString) {
                RemoteAvatarImage(url: url) {
                    initialsBubble
                }
            } else {
                initialsBubble
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }

    private var initialsBubble: some View {
        ZStack {
            GroupIdentity.color(for: comment.authorUserId ?? comment.id)
            Text(initial)
                .font(SticksFont.label(size * 0.42, weight: .bold))
                .foregroundStyle(Color.sticksCream)
        }
    }

    private var initial: String {
        comment.displayName.first.map { String($0).uppercased() } ?? "?"
    }
}
