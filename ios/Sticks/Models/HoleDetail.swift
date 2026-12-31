//
//  HoleDetail.swift
//  Sticks
//
//  The caller's own per-hole detail for a round — fairway direction,
//  where the approach finished, putts, chips, sand, penalties and a
//  private note. Additive only: no score, leaderboard or recap reads
//  any of it, and a round plays identically with none recorded.
//
//  The save payload is tri-state per field, because the server treats
//  the three states differently: a key left out means "leave it as
//  it is", a value means "set it", and an explicit null means
//  "clear it". Collapsing omit into clear would let a partial edit
//  wipe a fuller record.
//

import Foundation

/// One hole's recorded detail, as the server returns it. Every field
/// past `hole` is optional — untouched fields come back as null (or
/// absent), never invented.
nonisolated struct HoleDetail: Decodable {
    let hole: Int
    let fairwayHit: Bool?
    let fairwayMiss: String?
    let gir: Bool?
    let greenMiss: String?
    let putts: Int?
    let chipShots: Int?
    let sandShots: Int?
    let penalties: Int?
    let note: String?

    private enum CodingKeys: String, CodingKey {
        case hole, fairwayHit, fairwayMiss, gir, greenMiss
        case putts, chipShots, sandShots, penalties, note
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hole = (try? container.decodeIfPresent(Int.self, forKey: .hole)) ?? 0
        fairwayHit = try? container.decodeIfPresent(Bool.self, forKey: .fairwayHit)
        fairwayMiss = try? container.decodeIfPresent(String.self, forKey: .fairwayMiss)
        gir = try? container.decodeIfPresent(Bool.self, forKey: .gir)
        greenMiss = try? container.decodeIfPresent(String.self, forKey: .greenMiss)
        putts = try? container.decodeIfPresent(Int.self, forKey: .putts)
        chipShots = try? container.decodeIfPresent(Int.self, forKey: .chipShots)
        sandShots = try? container.decodeIfPresent(Int.self, forKey: .sandShots)
        penalties = try? container.decodeIfPresent(Int.self, forKey: .penalties)
        note = try? container.decodeIfPresent(String.self, forKey: .note)
    }
}

nonisolated struct HoleDetailListResponse: Decodable {
    let holes: [HoleDetail]

    private enum CodingKeys: String, CodingKey {
        case holes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        holes = (try? container.decodeIfPresent([HoleDetail].self, forKey: .holes)) ?? []
    }
}

/// What sending one field means: nothing (leave the stored value),
/// a value (set it), or an explicit clear (send null).
enum DetailField<Value> {
    case omit
    case set(Value)
    case clear
}

/// One hole's upsert. Only fields the player actually touched in the
/// sheet are sent; everything else is omitted, so saving putts can
/// never wipe a fairway recorded yesterday.
nonisolated struct HoleDetailUpdate: Encodable {
    let hole: Int
    var fairwayHit: DetailField<Bool> = .omit
    var fairwayMiss: DetailField<String> = .omit
    var gir: DetailField<Bool> = .omit
    var greenMiss: DetailField<String> = .omit
    var putts: DetailField<Int> = .omit
    var chipShots: DetailField<Int> = .omit
    var sandShots: DetailField<Int> = .omit
    var penalties: DetailField<Int> = .omit
    var note: DetailField<String> = .omit

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hole, forKey: .hole)
        try encode(fairwayHit, into: &container, forKey: .fairwayHit)
        try encode(fairwayMiss, into: &container, forKey: .fairwayMiss)
        try encode(gir, into: &container, forKey: .gir)
        try encode(greenMiss, into: &container, forKey: .greenMiss)
        try encode(putts, into: &container, forKey: .putts)
        try encode(chipShots, into: &container, forKey: .chipShots)
        try encode(sandShots, into: &container, forKey: .sandShots)
        try encode(penalties, into: &container, forKey: .penalties)
        try encode(note, into: &container, forKey: .note)
    }

    private func encode<T: Encodable>(
        _ field: DetailField<T>,
        into container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        switch field {
        case .omit:
            break
        case .set(let value):
            try container.encode(value, forKey: key)
        case .clear:
            try container.encodeNil(forKey: key)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case hole, fairwayHit, fairwayMiss, gir, greenMiss
        case putts, chipShots, sandShots, penalties, note
    }
}

nonisolated struct HoleDetailSaveRequest: Encodable {
    let holes: [HoleDetailUpdate]
}
