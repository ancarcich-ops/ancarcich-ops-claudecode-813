//
//  Comments.swift
//
//  Round + hole comments — the text companion to slice 93 reactions.
//  Shaped by docs/comments-spec.md; until the server ships it, detail
//  payloads carry no `comments` key and every comments UI stays hidden
//  (MatchDetail.comments is nil), so the server owns the rollout.
//
//  Targets mirror reactions exactly: "round", or
//  "hole:<matchPlayerId>:<hole>" — a highlight's reactionKey works
//  as the comment target unchanged. Lists arrive oldest first and
//  render as sent.
//

import Foundation

/// One comment on a round (or one player's scored hole). Decoded
/// tolerantly like ReactionUser — missing identity fields fall back
/// rather than failing the whole detail payload.
nonisolated struct MatchComment: Codable, Hashable, Identifiable {
    let id: String
    let authorUserId: String?
    let displayName: String
    let handle: String?
    let avatarUrl: String?
    let text: String
    /// ISO timestamp as sent — rendered relative by the row.
    let createdAt: String?
    /// True when the caller authored it (enables delete).
    let mine: Bool

    init(
        id: String,
        authorUserId: String? = nil,
        displayName: String,
        handle: String? = nil,
        avatarUrl: String? = nil,
        text: String,
        createdAt: String? = nil,
        mine: Bool
    ) {
        self.id = id
        self.authorUserId = authorUserId
        self.displayName = displayName
        self.handle = handle
        self.avatarUrl = avatarUrl
        self.text = text
        self.createdAt = createdAt
        self.mine = mine
    }

    private enum CodingKeys: String, CodingKey {
        case id, authorUserId, displayName, handle, avatarUrl, text, createdAt, mine
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? ""
        authorUserId = try? container.decodeIfPresent(String.self, forKey: .authorUserId)
        handle = try? container.decodeIfPresent(String.self, forKey: .handle)
        displayName = ((try? container.decodeIfPresent(String.self, forKey: .displayName)) ?? handle) ?? "Someone"
        avatarUrl = try? container.decodeIfPresent(String.self, forKey: .avatarUrl)
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        createdAt = try? container.decodeIfPresent(String.self, forKey: .createdAt)
        mine = (try? container.decodeIfPresent(Bool.self, forKey: .mine)) ?? false
    }
}

/// POST /matches/:id/comments body — nil fields are omitted, so the
/// round-level post sends `text` alone and hole-level sends
/// matchPlayerId + hole together (the server 400s any other mix).
nonisolated struct CommentRequest: Encodable {
    let text: String
    let matchPlayerId: String?
    let hole: Int?
}

/// POST/DELETE comments response — the target's FULL post-write list,
/// oldest first, so callers reconcile instead of appending locally.
nonisolated struct CommentListResponse: Decodable {
    let ok: Bool
    let comments: [MatchComment]
}
