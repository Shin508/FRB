import SwiftUI
import ImageIO

enum ImageThumbnail {
    static func make(from data: Data, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

struct ProfilePhoto: Identifiable {
    let id = UUID()
    let image: CGImage

    init(data: Data) throws {
        guard let image = ImageThumbnail.make(from: data, maxPixels: 2048) else {
            throw FRBError("Scegli una foto valida.")
        }
        self.image = image
    }

    var size: CGSize { CGSize(width: image.width, height: image.height) }

    func jpeg(crop: PhotoCrop) throws -> Data {
        guard let square = image.cropping(to: crop.rect(in: size)) else {
            throw FRBError("Impossibile ritagliare questa foto.")
        }
        return Self.render(square, side: 512, quality: 0.88)
    }

    // Redraw even a previous local crop. Never upload the original file or its metadata.
    static func forAccount(_ crop: Data) throws -> Data {
        guard let square = ImageThumbnail.make(from: crop, maxPixels: 512), square.width == square.height else {
            throw FRBError("Ritaglia di nuovo la foto.")
        }
        for (side, quality) in [(512, 0.80), (448, 0.68), (384, 0.58), (320, 0.45), (256, 0.35)] {
            let data = render(square, side: CGFloat(side), quality: CGFloat(quality))
            if validAccountJPEG(data) { return data }
        }
        throw FRBError("Non riesco a preparare la foto. Scegli un’altra immagine.")
    }

    static func validAccountJPEG(_ data: Data) -> Bool {
        guard (128...65536).contains(data.count), data.starts(with: [0xff, 0xd8, 0xff]),
              data.suffix(2).elementsEqual([0xff, 0xd9]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...512).contains(width),
              properties[kCGImagePropertyPixelHeight] as? Int == width else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }

    private static func render(_ square: CGImage, side: CGFloat, quality: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        let output = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: output, format: format).jpegData(withCompressionQuality: quality) { _ in
            UIImage(cgImage: square).draw(in: CGRect(origin: .zero, size: output))
        }
    }
}

// Store the centre in source pixels so rotation and resizing preserve the crop.
struct PhotoCrop {
    var zoom: CGFloat = 1
    var offset: CGSize = .zero

    func rect(in size: CGSize) -> CGRect {
        let side = max(1, (min(size.width, size.height) / zoom).rounded())
        let x = ((size.width - side) / 2 - offset.width).rounded()
        let y = ((size.height - side) / 2 - offset.height).rounded()
        return CGRect(x: min(max(0, x), size.width - side), y: min(max(0, y), size.height - side),
                      width: side, height: side)
    }

    func adjusted(in size: CGSize, zoom: CGFloat, drag: CGSize = .zero, diameter: CGFloat = 1) -> Self {
        var next = self
        next.zoom = min(5, max(1, zoom))
        let scale = next.rect(in: size).width / max(1, diameter)
        next.offset.width += drag.width * scale
        next.offset.height += drag.height * scale
        let visible = next.rect(in: size)
        next.offset = CGSize(width: size.width / 2 - visible.midX, height: size.height / 2 - visible.midY)
        return next
    }
}

struct PhotoCropEditor: View {
    let photo: ProfilePhoto
    let apply: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var crop = PhotoCrop()
    @State private var start: PhotoCrop?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { geo in
                    let diameter = max(1, min(geo.size.width, geo.size.height) - 36)
                    let rect = crop.rect(in: photo.size)
                    let scale = diameter / rect.width
                    ZStack {
                        Image(decorative: photo.image, scale: 1)
                            .resizable()
                            .frame(width: photo.size.width * scale, height: photo.size.height * scale)
                            .offset(x: (photo.size.width / 2 - rect.midX) * scale,
                                    y: (photo.size.height / 2 - rect.midY) * scale)
                        Color.black.opacity(0.65)
                            .overlay { Circle().frame(width: diameter, height: diameter).blendMode(.destinationOut) }
                            .compositingGroup()
                        Circle().stroke(.white, lineWidth: 2).frame(width: diameter, height: diameter)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped().contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).simultaneously(with: MagnifyGesture())
                        .onChanged { gesture in
                            let initial = start ?? crop
                            start = initial
                            crop = initial.adjusted(in: photo.size,
                                zoom: initial.zoom * (gesture.second?.magnification ?? 1),
                                drag: gesture.first?.translation ?? .zero, diameter: diameter)
                        }
                        .onEnded { _ in start = nil })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Inquadratura della foto")
                    .accessibilityIdentifier("cropPreview")
                }
                VStack(spacing: 14) {
                    Text("Sposta la foto e regola lo zoom per centrarla nel cerchio.")
                        .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Image(systemName: "minus.magnifyingglass")
                        Slider(value: Binding(get: { crop.zoom }, set: {
                            crop = crop.adjusted(in: photo.size, zoom: $0)
                        }), in: 1...5)
                        .accessibilityLabel("Zoom").accessibilityValue("\(Int(crop.zoom * 100))%")
                        Image(systemName: "plus.magnifyingglass")
                    }
                    Button("Ripristina") { crop = PhotoCrop() }
                }.frame(maxWidth: 440).padding(.horizontal, 24).padding(.bottom)
            }
            .background(.black)
            .navigationTitle("Ritaglia foto").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Usa foto") {
                        do {
                            apply(try photo.jpeg(crop: crop))
                            dismiss()
                        } catch { failed = true }
                    }
                }
            }
            .alert("Impossibile salvare il ritaglio", isPresented: $failed) { Button("OK") {} }
        }
        .preferredColorScheme(.dark)
        .tint(.cyan)
    }
}
