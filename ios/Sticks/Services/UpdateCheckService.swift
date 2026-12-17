//
//  UpdateCheckService.swift
//  Sticks
//
//  Soft "a new version is available" check: queries Apple's public
//  lookup for the live App Store version and compares it with the
//  installed CFBundleShortVersionString. No SDK, no server dependency
//  — the lookup can lag a few hours behind a release going live,
//  which is fine for a nudge banner.
//
//  Dismissing the banner suppresses it for the SAME version for
//  three days; a newer release re-arms it immediately.
//

import Foundation

private nonisolated struct StoreLookupResponse: Decodable, Sendable {
    let results: [Result]
    struct Result: Decodable, Sendable {
        let version: String
        let trackViewUrl: String?
    }
}

@Observable
final class UpdateCheckService {
    static let shared = UpdateCheckService()

    /// The live version waiting to be installed, when one is newer
    /// than what is running and the user has not recently dismissed it.
    private(set) var availableVersion: String?
    private(set) var storeURL: URL?

    private var didCheck = false

    // App Store Connect id for Sticks: Golf GPS & Scoring.
    private static let appStoreId = 6787467352
    private static let dismissVersionKey = "sticks.updateDismissedVersion.v1"
    private static let dismissDateKey = "sticks.updateDismissedAt.v1"
    private static let suppressionInterval: TimeInterval = 3 * 24 * 60 * 60

    private init() {}

    /// One check per launch. Safe to call repeatedly; later calls no-op.
    func check() async {
        guard !didCheck else { return }
        didCheck = true

        // Released builds only: dev/preview builds carry the project's
        // placeholder version (1.0.0), which would falsely nag about
        // whatever is live on the App Store.
        #if DEBUG
        return
        #endif

        guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(Self.appStoreId)"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let lookup = try? JSONDecoder().decode(StoreLookupResponse.self, from: data),
              let latest = lookup.results.first
        else { return }

        let installed = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
        guard Self.isNewer(latest.version, than: installed) else { return }

        // Recently dismissed this exact version? Stay quiet until the
        // suppression window lapses (or a newer version ships).
        let defaults = UserDefaults.standard
        if defaults.string(forKey: Self.dismissVersionKey) == latest.version,
           let dismissedAt = defaults.object(forKey: Self.dismissDateKey) as? Date,
           Date() < dismissedAt.addingTimeInterval(Self.suppressionInterval) {
            return
        }

        availableVersion = latest.version
        storeURL = URL(string: latest.trackViewUrl ?? "")
            ?? URL(string: "https://apps.apple.com/us/app/id\(Self.appStoreId)")
    }

    /// Hide the banner and do not re-show this version for three days.
    func dismiss() {
        guard let availableVersion else { return }
        let defaults = UserDefaults.standard
        defaults.set(availableVersion, forKey: Self.dismissVersionKey)
        defaults.set(Date(), forKey: Self.dismissDateKey)
        self.availableVersion = nil
        storeURL = nil
    }

    /// Dotted-numeric comparison, missing components count as 0
    /// ("2.2" == "2.2.0" < "2.2.1").
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        func parts(_ value: String) -> [Int] {
            value.split(separator: ".").map { Int($0) ?? 0 }
        }
        let latestParts = parts(candidate)
        let installedParts = parts(installed)
        for index in 0..<max(latestParts.count, installedParts.count) {
            let latest = index < latestParts.count ? latestParts[index] : 0
            let current = index < installedParts.count ? installedParts[index] : 0
            if latest != current { return latest > current }
        }
        return false
    }
}
