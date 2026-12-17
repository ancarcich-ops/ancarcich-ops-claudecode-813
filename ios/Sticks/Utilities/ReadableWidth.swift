//
//  ReadableWidth.swift
//  Sticks
//
//  Wide displays (the unfolded iPhone Duo, landscape) get a centered
//  column instead of edge-to-edge stretched cards. On a phone-width
//  window the cap never bites, so layouts there are unchanged.
//

import SwiftUI

private struct ReadableWidthModifier: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
            .background(Color.sticksBg.ignoresSafeArea())
    }
}

extension View {
    /// Caps the content at a readable column width, centered, on the
    /// cream background. Sized from the container, never the device.
    func sticksReadableWidth(_ maxWidth: CGFloat = 640) -> some View {
        modifier(ReadableWidthModifier(maxWidth: maxWidth))
    }
}
