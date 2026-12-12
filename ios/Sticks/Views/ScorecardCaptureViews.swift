//
//  ScorecardCaptureViews.swift
//  Sticks
//
//  Getting the card to fill the frame before it's read. Real tests showed
//  the reader is perfect whenever the card fills the image and fails on
//  whole-frame cart/car photos, so import offers:
//  - ScorecardCameraView: live camera with a card-shaped frame guide;
//    the shot opens in the crop view already trimmed to the guide.
//  - ScorecardCropView: drag-the-corners crop (plus rotate) on any photo.
//  Crops run on the full-resolution image; the upload downscale to
//  2400px happens afterwards, so the digits keep their pixels.
//

@preconcurrency import AVFoundation
import SwiftUI
import UIKit

// MARK: - Image helpers

extension UIImage {
    /// Crops to a rect given in 0…1 of the upright image, at full
    /// resolution (orientation is baked in by drawing).
    nonisolated func croppedToNormalized(_ rect: CGRect) -> UIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let target = CGRect(
            x: rect.minX * size.width,
            y: rect.minY * size.height,
            width: rect.width * size.width,
            height: rect.height * size.height
        ).integral.intersection(bounds)
        guard target.width > 8, target.height > 8,
              target.size != bounds.size else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: target.size, format: format).image { _ in
            draw(at: CGPoint(x: -target.minX, y: -target.minY))
        }
    }

    /// Quarter turn clockwise, upright result.
    nonisolated func rotatedClockwise() -> UIImage {
        let newSize = CGSize(width: size.height, height: size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: newSize, format: format).image { context in
            let cg = context.cgContext
            cg.translateBy(x: newSize.width / 2, y: newSize.height / 2)
            cg.rotate(by: .pi / 2)
            draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
    }
}

// MARK: - Crop view

/// Full-screen crop: drag the corners (or the box) onto the card's
/// edges. Dark, like the Photos editor, so the card is what you see.
struct ScorecardCropView: View {
    let onDone: (UIImage) -> Void
    let onCancel: () -> Void

    @State private var image: UIImage
    @State private var rect: CGRect
    @State private var dragStart: CGRect?
    private let initialRect: CGRect
    private let minSide: CGFloat = 0.12

    private enum Handle { case topLeft, topRight, bottomLeft, bottomRight, body }

    init(image: UIImage, initialRect: CGRect? = nil, onDone: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
        let start = initialRect ?? CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        _image = State(initialValue: image)
        _rect = State(initialValue: start)
        self.initialRect = start
        self.onDone = onDone
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            GeometryReader { proxy in
                let frame = fittedFrame(for: image.size, in: proxy.size)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)

                    cropOverlay(in: frame)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)

            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden()
    }

    private var topBar: some View {
        VStack(spacing: 6) {
            Text("CROP TO THE CARD")
                .font(SticksFont.mono(11))
                .kerning(1.5)
                .foregroundStyle(Color.sticksGreen.mix(with: .white, by: 0.35))
            Text("Drag the corners to the card's edges. Leave out the cart, the wheel and your thumb.")
                .font(SticksFont.sans(13.5))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 32)
        .padding(.top, 14)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button("Cancel", action: onCancel)
                .font(SticksFont.sans(16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(minWidth: 64, alignment: .leading)

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                let turned = image.rotatedClockwise()
                // Rotate the box with the photo so the user's crop survives.
                withAnimation(.easeOut(duration: 0.2)) {
                    image = turned
                    rect = CGRect(x: 1 - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
                }
            } label: {
                Image(systemName: "rotate.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: .circle)
            }
            .accessibilityLabel("Rotate")

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.snappy(duration: 0.25)) { rect = CGRect(x: 0, y: 0, width: 1, height: 1) }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: .circle)
            }
            .accessibilityLabel("Use the whole photo")

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onDone(image.croppedToNormalized(rect))
            } label: {
                Text("Done")
                    .font(SticksFont.sans(16, weight: .bold))
                    .foregroundStyle(Color.sticksCream)
                    .padding(.horizontal, 20)
                    .frame(height: 40)
                    .background(Color.sticksGreen, in: .capsule)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    // MARK: Overlay

    private func cropOverlay(in frame: CGRect) -> some View {
        let box = CGRect(
            x: frame.minX + rect.minX * frame.width,
            y: frame.minY + rect.minY * frame.height,
            width: rect.width * frame.width,
            height: rect.height * frame.height
        )
        return ZStack(alignment: .topLeading) {
            // Dim everything outside the box.
            Path { path in
                path.addRect(frame)
                path.addRect(box)
            }
            .fill(Color.black.opacity(0.58), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Thirds grid + border.
            Path { path in
                for i in 1 ... 2 {
                    let x = box.minX + box.width * CGFloat(i) / 3
                    let y = box.minY + box.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: box.minY)); path.addLine(to: CGPoint(x: x, y: box.maxY))
                    path.move(to: CGPoint(x: box.minX, y: y)); path.addLine(to: CGPoint(x: box.maxX, y: y))
                }
            }
            .stroke(.white.opacity(0.28), lineWidth: 0.6)
            .allowsHitTesting(false)

            Rectangle()
                .stroke(.white.opacity(0.9), lineWidth: 1.2)
                .frame(width: box.width, height: box.height)
                .contentShape(.rect)
                .offset(x: box.minX, y: box.minY)
                .gesture(drag(.body, frame: frame))

            corner(.topLeft, at: CGPoint(x: box.minX, y: box.minY), rotation: 0, frame: frame)
            corner(.topRight, at: CGPoint(x: box.maxX, y: box.minY), rotation: 90, frame: frame)
            corner(.bottomRight, at: CGPoint(x: box.maxX, y: box.maxY), rotation: 180, frame: frame)
            corner(.bottomLeft, at: CGPoint(x: box.minX, y: box.maxY), rotation: 270, frame: frame)
        }
    }

    private func corner(_ handle: Handle, at point: CGPoint, rotation: Double, frame: CGRect) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 22, y: 42))
            path.addLine(to: CGPoint(x: 22, y: 22))
            path.addLine(to: CGPoint(x: 42, y: 22))
        }
        .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        .frame(width: 48, height: 48)
        .rotationEffect(.degrees(rotation))
        .contentShape(.rect)
        .offset(x: point.x - 24, y: point.y - 24)
        .gesture(drag(handle, frame: frame))
        .shadow(color: .black.opacity(0.4), radius: 3)
    }

    private func drag(_ handle: Handle, frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStart == nil { dragStart = rect }
                guard let start = dragStart, frame.width > 0, frame.height > 0 else { return }
                let dx = value.translation.width / frame.width
                let dy = value.translation.height / frame.height
                var minX = start.minX, minY = start.minY, maxX = start.maxX, maxY = start.maxY
                switch handle {
                case .body:
                    let x = min(max(0, start.minX + dx), 1 - start.width)
                    let y = min(max(0, start.minY + dy), 1 - start.height)
                    rect = CGRect(x: x, y: y, width: start.width, height: start.height)
                    return
                case .topLeft:
                    minX = min(max(0, start.minX + dx), maxX - minSide)
                    minY = min(max(0, start.minY + dy), maxY - minSide)
                case .topRight:
                    maxX = max(min(1, start.maxX + dx), minX + minSide)
                    minY = min(max(0, start.minY + dy), maxY - minSide)
                case .bottomLeft:
                    minX = min(max(0, start.minX + dx), maxX - minSide)
                    maxY = max(min(1, start.maxY + dy), minY + minSide)
                case .bottomRight:
                    maxX = max(min(1, start.maxX + dx), minX + minSide)
                    maxY = max(min(1, start.maxY + dy), minY + minSide)
                }
                rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            .onEnded { _ in
                dragStart = nil
                UISelectionFeedbackGenerator().selectionChanged()
            }
    }

    private func fittedFrame(for imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

// MARK: - Camera

/// Live camera with a frame guide. The captured photo opens in the crop
/// view pre-trimmed to the guide, so a well-aimed shot is one tap.
struct ScorecardCameraView: View {
    /// The upright photo and the guide's rect in 0…1 of that photo.
    let onCapture: (UIImage, CGRect) -> Void
    let onCancel: () -> Void
    let onChoosePhoto: () -> Void

    @State private var camera = ScorecardCamera()
    @State private var viewSize: CGSize = .zero
    @State private var flash = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch camera.state {
            case .starting:
                ProgressView().tint(.white)
            case .ready, .capturing:
                GeometryReader { proxy in
                    ZStack {
                        CameraPreview(session: camera.session)
                        frameGuide(in: proxy.size)
                        if flash { Color.white.opacity(0.7).allowsHitTesting(false) }
                    }
                    .onAppear { viewSize = proxy.size }
                    .onChange(of: proxy.size) { _, size in viewSize = size }
                }
                .ignoresSafeArea()
            case .denied:
                message(
                    icon: "camera.fill",
                    title: "Camera access is off",
                    body: "Turn on camera access for Sticks in Settings to photograph your card, or pick a photo you already took.",
                    primary: ("Open Settings", {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    })
                )
            case .unavailable:
                message(
                    icon: "camera.badge.ellipsis",
                    title: "No camera found",
                    body: "This device doesn't have a camera Sticks can use. Pick a photo of the card instead.",
                    primary: nil
                )
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task { await camera.start() }
        .onDisappear { camera.stop() }
    }

    /// The guide: most of the screen, card-shaped. Scorecards are wide, so
    /// the copy suggests turning the phone sideways.
    private func guideRect(in size: CGSize) -> CGRect {
        let insetX = size.width * 0.06
        let top = size.height * 0.16
        let bottom = size.height * 0.24
        return CGRect(x: insetX, y: top, width: size.width - insetX * 2, height: size.height - top - bottom)
    }

    private func frameGuide(in size: CGSize) -> some View {
        let guide = guideRect(in: size)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRoundedRect(in: guide, cornerSize: CGSize(width: 14, height: 14))
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))

            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.sticksCream.opacity(0.95), style: StrokeStyle(lineWidth: 2, dash: [10, 6]))
                .frame(width: guide.width, height: guide.height)
                .offset(x: guide.minX, y: guide.minY)

            Text("Fill the frame with the card")
                .font(SticksFont.sans(14, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.black.opacity(0.55), in: .capsule)
                .frame(width: size.width)
                .offset(y: guide.maxY + 14)
        }
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .font(SticksFont.sans(16, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Text("PHOTOGRAPH THE CARD")
                .font(SticksFont.mono(11))
                .kerning(1.5)
                .foregroundStyle(.white.opacity(0.8))
            Spacer()
            Color.clear.frame(width: 56, height: 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            if camera.state == .ready || camera.state == .capturing {
                Text("Lay it flat, in good light. Turn your phone sideways for a wide card.")
                    .font(SticksFont.sans(13))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            HStack {
                Button(action: onChoosePhoto) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(.white.opacity(0.14), in: .circle)
                }
                .accessibilityLabel("Choose a photo instead")
                Spacer()
                Button(action: shoot) {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 74, height: 74)
                        Circle().fill(.white).frame(width: 60, height: 60)
                            .scaleEffect(camera.state == .capturing ? 0.85 : 1)
                    }
                }
                .disabled(camera.state != .ready)
                .opacity(camera.state == .ready || camera.state == .capturing ? 1 : 0.35)
                .accessibilityLabel("Take photo")
                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .padding(.top, 8)
    }

    private func message(icon: String, title: String, body: String, primary: (String, () -> Void)?) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Color.sticksGold)
                .frame(width: 68, height: 68)
                .background(Color.sticksGold.opacity(0.15), in: .circle)
            Text(title)
                .font(SticksFont.display(22, weight: .bold))
                .foregroundStyle(.white)
            Text(body)
                .font(SticksFont.sans(14.5))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
            if let primary {
                Button(primary.0, action: primary.1)
                    .font(SticksFont.sans(15, weight: .bold))
                    .foregroundStyle(Color.sticksCream)
                    .padding(.horizontal, 22)
                    .frame(height: 44)
                    .background(Color.sticksGreen, in: .capsule)
                    .padding(.top, 4)
            }
            Button("Choose a photo instead", action: onChoosePhoto)
                .font(SticksFont.sans(15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 36)
    }

    private func shoot() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeOut(duration: 0.25)) { flash = false }
        }
        let size = viewSize
        let guide = guideRect(in: size)
        Task {
            guard let photo = await camera.capture() else { return }
            onCapture(photo, Self.normalizedGuide(guide, view: size, photo: photo.size))
        }
    }

    /// Maps the on-screen guide to the photo: the preview is aspect-fill,
    /// so the photo is scaled to cover the view and centred.
    static func normalizedGuide(_ guide: CGRect, view: CGSize, photo: CGSize) -> CGRect {
        guard view.width > 0, view.height > 0, photo.width > 0, photo.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let scale = max(view.width / photo.width, view.height / photo.height)
        let shown = CGSize(width: photo.width * scale, height: photo.height * scale)
        let offset = CGPoint(x: (view.width - shown.width) / 2, y: (view.height - shown.height) / 2)
        // A little slack around the guide so a card edge on the line survives.
        let padded = guide.insetBy(dx: -guide.width * 0.03, dy: -guide.height * 0.03)
        let rect = CGRect(
            x: (padded.minX - offset.x) / shown.width,
            y: (padded.minY - offset.y) / shown.height,
            width: padded.width / shown.width,
            height: padded.height / shown.height
        )
        return rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}

// MARK: Camera model

@Observable
final class ScorecardCamera: NSObject {
    enum State: Equatable { case starting, ready, capturing, denied, unavailable }

    var state: State = .starting
    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCapturePhotoOutput()
    @ObservationIgnored private let queue = DispatchQueue(label: "sticks.scorecard.camera")
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var pending: CheckedContinuation<UIImage?, Never>?

    func start() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        default:
            state = .denied
            return
        }
        if !configured {
            guard configure() else { state = .unavailable; return }
            configured = true
        }
        let session = self.session
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                if !session.isRunning { session.startRunning() }
                done.resume()
            }
        }
        state = .ready
    }

    func stop() {
        let session = self.session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    /// Back wide camera first; `.external` covers the cloud simulator's
    /// injected webcam and USB cameras on iPad.
    private func configure() -> Bool {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(iOS 17.0, *) { types.append(.external) }
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        guard let device = devices.first(where: { $0.position == .back }) ?? devices.first,
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        if device.isFocusModeSupported(.continuousAutoFocus), (try? device.lockForConfiguration()) != nil {
            device.focusMode = .continuousAutoFocus
            device.unlockForConfiguration()
        }
        return true
    }

    /// One upright (portrait-orientation) photo, or nil if capture failed.
    func capture() async -> UIImage? {
        guard state == .ready else { return nil }
        state = .capturing
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .balanced
        let image = await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            pending = continuation
            output.capturePhoto(with: settings, delegate: self)
        }
        state = .ready
        return image
    }
}

extension ScorecardCamera: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            let image = data.flatMap(UIImage.init(data:))
            self.pending?.resume(returning: image)
            self.pending = nil
        }
    }
}

// MARK: Preview layer

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        if let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

// MARK: - Camera → crop flow

/// Camera, then the crop view pre-trimmed to the guide. Cancel on the
/// crop goes back to the camera to retake.
struct ScorecardCaptureFlow: View {
    let onFinish: (UIImage) -> Void
    let onCancel: () -> Void
    let onChoosePhoto: () -> Void

    @State private var shot: (image: UIImage, guide: CGRect)?

    var body: some View {
        if let shot {
            ScorecardCropView(
                image: shot.image,
                initialRect: shot.guide,
                onDone: onFinish,
                onCancel: { self.shot = nil }
            )
            .transition(.opacity)
        } else {
            ScorecardCameraView(
                onCapture: { image, guide in
                    withAnimation(.easeOut(duration: 0.2)) { shot = (image, guide) }
                },
                onCancel: onCancel,
                onChoosePhoto: onChoosePhoto
            )
            .transition(.opacity)
        }
    }
}
