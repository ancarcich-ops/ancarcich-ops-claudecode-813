//
//  UpdateBannerView.swift
//  Sticks
//
//  The soft update nudge: a green strip above the tab bar offering
//  the App Store. Shown only while UpdateCheckService reports a
//  newer live version; the close button suppresses it for three
//  days (see the service). Tapping Update also counts as a
//  dismissal so bouncing straight back from the store does not nag.
//

import SwiftUI

struct UpdateBannerView: View {
    let version: String
    let storeURL: URL?
    var onDismiss: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Color.sticksCream)

            VStack(alignment: .leading, spacing: 1) {
                Text("A new version is available")
                    .font(SticksFont.sans(13.5, weight: .semibold))
                    .foregroundStyle(Color.sticksCream)
                Text("Version \(version) is ready to download")
                    .font(SticksFont.sans(12))
                    .foregroundStyle(Color.sticksCream.opacity(0.75))
            }

            Spacer(minLength: 8)

            Button {
                if let storeURL { openURL(storeURL) }
                onDismiss()
            } label: {
                Text("Update")
                    .font(SticksFont.sans(13, weight: .bold))
                    .foregroundStyle(Color.sticksGreen)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.sticksCream)
                    .clipShape(.rect(cornerRadius: 999))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Update to version \(version) in the App Store")

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.sticksCream.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss for now")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.sticksGreen)
    }
}

#Preview {
    UpdateBannerView(
        version: "2.2.0",
        storeURL: URL(string: "https://apps.apple.com/us/app/id6787467352"),
        onDismiss: {}
    )
}
