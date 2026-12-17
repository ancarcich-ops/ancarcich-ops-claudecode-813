//
//  UserProfile.swift
//  Sticks
//
//  Shapes for GET /me/profile — the caller's editable profile. Decoded
//  tolerantly (counts default to 0, optionals stay nil) so additive
//  server changes never break clients.
//

import Foundation

/// The caller's profile as returned by GET/POST /me/profile.
nonisolated struct UserProfile: Equatable {
    let username: String
    /// Nil or empty means "no custom name" — fall back to @username.
    let displayName: String?
    let ghin: String?
    let avatarUrl: String?
    /// The player's self-set index goal — nil when unset.
    let targetIndex: Double?
    /// Read-only auto-computed Sticks index — nil until enough rounds.
    let computedIndex: Double?
    let indexFromRounds: Int
    let totalRounds: Int
}

extension UserProfile: Decodable {
    private enum CodingKeys: String, CodingKey {
        case username, displayName, ghin, avatarUrl, targetIndex
        case computedIndex, indexFromRounds, totalRounds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        // GHIN may arrive as a string or a number.
        if let string = try? container.decodeIfPresent(String.self, forKey: .ghin) {
            ghin = string
        } else if let number = try? container.decodeIfPresent(Int.self, forKey: .ghin) {
            ghin = String(number)
        } else {
            ghin = nil
        }
        avatarUrl = try container.decodeIfPresent(String.self, forKey: .avatarUrl)
        // Indexes may arrive as strings ("11.1") — a strict Double
        // decode would throw and sink the whole profile, fallback
        // prefill included. Accept either shape.
        targetIndex = Self.flexibleDouble(in: container, forKey: .targetIndex)
        computedIndex = Self.flexibleDouble(in: container, forKey: .computedIndex)
        indexFromRounds = try container.decodeIfPresent(Int.self, forKey: .indexFromRounds) ?? 0
        totalRounds = try container.decodeIfPresent(Int.self, forKey: .totalRounds) ?? 0
    }

    private static func flexibleDouble<K: CodingKey>(in container: KeyedDecodingContainer<K>, forKey key: K) -> Double? {
        if let value = (try? container.decodeIfPresent(Double.self, forKey: key)) ?? nil {
            return value
        }
        if let text = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil,
           let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) {
            return value
        }
        return nil
    }
}

nonisolated struct ProfileResponse: Decodable {
    let profile: UserProfile
}
