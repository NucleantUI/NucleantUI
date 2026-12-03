//
//  RenderImage.swift
//  NucleantUI
//
//  A view tree rendered to a bitmap — SwiftUI's `ImageRenderer`, as a
//  function.
//
//  While a window is up it is a `RenderTexture` made for the one image:
//  drawn on the window's GPU, shaders and render nodes included, and read
//  back before the call returns (`RenderTexture.image(of:size:scale:)`).
//
//  With no window there is no engine to draw those nodes: the tree is laid
//  out by `OffscreenRender`, and the display list is drawn on the GPU by
//  Skia, through the same `SkiaDisplayRenderer` the window uses, on a
//  windowless Vulkan device of its own (`OffscreenGPU`), then read back.
//  That is what runs in a test target and before any window exists.
//
//  `RenderTexture` is its sibling for pixels that stay on the GPU, for a
//  view to show and a shader to sample.
//

/// `content` laid out at `size` points and rasterized at `scale` pixels per
/// point.
///
/// ```swift
/// let badge = renderImage(size: Size(width: 64, height: 64), scale: 2) {
///     Badge(level: level)
/// }
/// Image(badge)          // 128×128 pixels, drawn at 64×64 points
/// ```
///
/// The tree is laid out exactly as it would be on screen at that size, and
/// then it is over: the view is a snapshot. It has no input, no hit testing
/// and no lifecycle — `onAppear` does not run — and it does not re-render for
/// its own state. Call this again for a new image.
///
/// While a window is up, the image is the window's own drawing of the tree:
/// a `Shader`, a `.shader(_:)` effect, a `ThorCanvas` and a
/// `RenderTexture`'s `view()` inside are drawn at their frames, in paint
/// order with the views around them, as in a ``RenderTexture``. A shader is
/// drawn as at its first frame, its clock at zero; one that should show a
/// moment takes that moment as input.
///
/// With no window — before the first one, in a test — it is drawn by Skia
/// on a Vulkan device of its own, and only what the views draw themselves
/// is in it: a `Shader`, `TextureView` or `ThorCanvas` draws nothing, and
/// the view under a `.shader(_:)` is drawn without the effect.
///
/// A non-positive size gives an empty image.
@MainActor
public func renderImage<Content: View>(
    size: Size,
    scale: Double = 1,
    @ViewBuilder content: () -> Content
) -> RasterImage {
    renderImage(size: size, scale: scale, content: content())
}

/// `renderImage(size:scale:content:)` with the view as a value.
@MainActor
public func renderImage<Content: View>(
    size: Size,
    scale: Double = 1,
    content: Content
) -> RasterImage {
    // On the window's GPU when there is one: its engine is what draws a
    // shader or any other render node in the tree.
    if let image = RenderTexture.image(of: content, size: size, scale: scale) {
        return image
    }
    var environment = EnvironmentValues()
    environment.displayScale = scale
    let tree = OffscreenRender(environment: environment)
    return OffscreenRaster.image(
        of: tree.list(of: content, size: size),
        size: size,
        scale: scale
    )
}

extension View {

    /// This view, laid out at `size` and rasterized — see
    /// `renderImage(size:scale:content:)`, which this is the trailing form of.
    ///
    /// Not a `ViewModifier`: it returns an image, not a view, the way
    /// SwiftUI's `ImageRenderer` is an object of its own rather than something
    /// applied to a view. `panel.image(size:)` reads like a modifier and is
    /// not one — nothing in a view tree changes by calling it.
    @MainActor
    public func image(size: Size, scale: Double = 1) -> RasterImage {
        renderImage(size: size, scale: scale, content: self)
    }
}

/// The display list → pixels step, on the GPU.
@MainActor
enum OffscreenRaster {

    /// `list` (in point coordinates, origin at the top-left) drawn into an
    /// image `size × scale` pixels. Transparent when there is no GPU to draw
    /// on, which `OffscreenGPU` reports.
    static func image(of list: DisplayList, size: Size, scale: Double) -> RasterImage {
        let width = max(0, Int((size.width * scale).rounded()))
        let height = max(0, Int((size.height * scale).rounded()))
        guard width > 0, height > 0 else { return RasterImage(width: 0, height: 0, pixels: []) }
        return OffscreenGPU.shared.image(of: list, width: width, height: height, scale: scale)
            ?? RasterImage(width: width, height: height, pixels: Array(repeating: 0, count: width * height))
    }
}
