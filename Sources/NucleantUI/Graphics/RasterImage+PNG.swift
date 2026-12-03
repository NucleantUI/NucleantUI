//
//  RasterImage+PNG.swift
//  NucleantUI
//
//  Writing an image out as a PNG: Skia's encoder, on every platform. Skia
//  draws everything here, so it is there wherever NucleantUI runs, and one
//  implementation serves all of them. (Reading a file is per platform:
//  RasterImage+Apple.swift, RasterImage+Skia.swift.)
//

import Foundation
import NucleantSkia

extension RasterImage {

    /// The image as a PNG file's bytes — `UIImage.pngData()`.
    ///
    /// ```swift
    /// let picture = renderImage(size: size, scale: 2) { Poster(model: model) }
    /// try picture.pngData()?.write(to: url)
    /// ```
    ///
    /// A PNG holds its colours unmultiplied, and the pixels here are
    /// premultiplied by their alpha: a translucent pixel read back from the
    /// file can differ by one step a channel from the one written. An opaque
    /// pixel is written as it is.
    ///
    /// `nil` for an image with no pixels, or when the encoder fails.
    public func pngData() -> Data? {
        guard width > 0, height > 0,
              // Premultiplied ARGB words are BGRA bytes on every platform
              // NucleantUI runs on: all of them are little-endian.
              let image = SkImages.rasterFromPixmapCopy(
                  pixels,
                  size: SIMD2(Int32(width), Int32(height)),
                  colorType: .bgra8888,
                  alphaType: .premul
              ),
              let bytes = image.encode(.png)
        else { return nil }
        return Data(bytes)
    }

    /// Write the image to `url` as a PNG file, replacing what is there.
    /// False when the image could not be encoded or the file not written.
    @discardableResult
    public func writePNG(to url: URL) -> Bool {
        guard let data = pngData() else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
