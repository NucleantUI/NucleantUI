//
//  RenderTexture.swift
//  NucleantUI
//
//  A view tree rendered into a GPU texture a model can hold — the FBO of this
//  framework.
//
//  Everything else GPU-side here is keyed to a view and retired when the view
//  is not seen in a pass (`ShaderSlotRegistry.endPass`,
//  `RenderNodeManager.retireUnused`). A texture a data model holds has no
//  view, so its owner is the Swift reference: while the object is alive its
//  image is alive, and when the last reference goes the image is recycled at
//  the top of the next frame (`RenderTextureManager.releasePending`) — the
//  same detach-now, free-later rule, for the same MoltenVK use-after-free
//  reason.
//
//  Its view tree is a *snapshot*, not a second live one. It is built and
//  laid out when it is asked to be (`render()`, `update { }`) and at no other
//  time: see `OffscreenRender` for why, and `renderImage` for the equivalent
//  that needs no window at all.
//
//  What the tree is drawn onto is the same thing a window's is. The views
//  Skia draws go into the texture's canvas; a `Shader`, a `.shader` effect, a
//  `TextureView`, a `ThorCanvas` or another texture shown inside is a render
//  node of its own, laid out under the texture's own registry and composited
//  over the canvas into the texture's image (`RenderTextureTarget`). Those
//  nodes draw frame by frame as they do in a window — a shader's clock runs —
//  without the tree being walked again.
//

import CVulkan
import NucleantVulkan

/// A view tree drawn into a texture of its own, for showing anywhere in the
/// tree and for feeding to a shader.
///
/// ```swift
/// @MainActor @Observable
/// final class Layer {
///     let art = renderTexture(size: Size(width: 512, height: 512), scale: 2) {
///         Badge(level: 3)
///     }
/// }
///
/// layer.art.view()                    // show it, anywhere, as often as you like
/// layer.art.update { Badge(level: 4) } // new content, same image
/// ```
///
/// The texture is the size it was made at, in points, at `scale` pixels per
/// point — it is never resized, so a 4000×4000 one is a 64MB image for as
/// long as it is held.
///
/// What a texture is not: a live view. Nothing inside it has input or hit
/// testing, its `onAppear` never runs, and it does not re-render when state
/// it read changes — `@State` inside it keeps its value across renders, but
/// only an explicit `render()` or `update { }` builds and lays the tree out
/// again.
///
/// What is inside is drawn as it is in a window. A `Shader`, a `.shader(_:)`
/// effect, a `TextureView`, a `ThorCanvas` and another texture's `view()` each
/// draw into the texture at their frame, in paint order with the views around
/// them, and a shader that reads the clock keeps running between renders:
/// everything showing or sampling the texture sees each of its frames. A
/// `.drawingGroup()` inside draws straight into the texture, which is a
/// drawing group already.
///
/// A window has to be up for that: a texture rendered before the first one
/// holds only what its views draw themselves, and is rendered again, whole,
/// the first time it is shown or sampled.
@MainActor
public final class RenderTexture {

    /// Its size in points, and the backing-store pixels per point it was
    /// rasterized at.
    public let size: Size
    public let scale: Double

    public var pixelWidth: Int { max(0, Int((size.width * scale).rounded())) }
    public var pixelHeight: Int { max(0, Int((size.height * scale).rounded())) }

    /// Whether the texture's image holds pixels — false until the first
    /// render that found a GPU to render into.
    public private(set) var hasContent = false

    /// Bumped by every render. A shader sampling this texture re-dispatches
    /// when it changes, which is what makes a static shader over a texture
    /// show the texture's new pixels rather than the ones it was built with.
    private(set) var generation = 0

    /// The tree, kept across renders: a second render reuses the views that
    /// are still equivalent, so the `@State` inside them survives.
    private let tree: OffscreenRender

    /// How to produce the display list again, the tree laid out under the
    /// registry given — the texture's own, or none before a window is up.
    /// Replaced by `update { }`.
    private var draw: @MainActor (ShaderSlotRegistry<NucleantRenderNode>?) -> DisplayList

    /// What the last render produced, in the texture's own coordinates.
    /// Kept so the texture can be drawn again when it finally finds a GPU —
    /// a texture made before the window's engine exists is perfectly legal.
    private(set) var content = DisplayList()

    /// The pooled canvas node the content is rasterized into, once a registry
    /// exists. Recycled a frame after this object goes away.
    private var canvas: RenderNodeManager<NucleantRenderNode>.CanvasNode?

    /// The registry the tree is laid out under and the composite of the
    /// render nodes it places — taken with the canvas. It holds an image only
    /// while the tree has such nodes.
    private var target: RenderTextureTarget<NucleantRenderNode>?

    /// The tree was last walked with no registry to lay it out under: no
    /// window was up, so a shader or a node inside claimed nothing and drew
    /// nothing. Walked again when the texture takes its canvas.
    private var walkedWithoutRegistry = false

    /// The image a placement borrows and a shader samples: the composite of
    /// the canvas and the tree's render nodes while it has any, the canvas
    /// itself otherwise. Both are the texture's size, and which one it is
    /// changes only when a render's tree gains its first node or loses its
    /// last — whoever holds the view is pointed at the other then
    /// (`ShaderSlotRegistry.textureImageDidChange`).
    var gpuImage: (image: VkImage, view: VkImageView, width: Int, height: Int)? {
        guard let canvas else { return nil }
        if let composed = target?.image {
            return (composed.image, composed.view, canvas.width, canvas.height)
        }
        return (canvas.node.image, canvas.node.imageView, canvas.width, canvas.height)
    }

    /// The container id the image is published under — what
    /// `engine.renderDevice.readable` is keyed by, and so how `image()` knows
    /// the GPU has drawn it: the composite's, or the canvas's.
    var canvasID: Int? { target?.containerID ?? canvas?.container.id }

    /// A shader asked to render into this texture (`shader.render(into:)`):
    /// its module and its input's bytes as they were when it was asked. Run
    /// at the top of the next frame its canvas has been drawn by — see
    /// `ShaderSlotRegistry.renderPendingShaders`.
    var pendingShader: (words: [UInt32], bytes: [UInt8])?

    public convenience init<Content: View>(
        size: Size,
        scale: Double = 1,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(size: size, scale: scale, unrendered: content)
        render()
    }

    /// The texture with nothing drawn into it yet: whoever makes it renders
    /// it.
    private init<Content: View>(
        size: Size,
        scale: Double,
        unrendered content: @escaping () -> Content
    ) {
        var environment = EnvironmentValues()
        environment.displayScale = scale
        let tree = OffscreenRender(environment: environment)
        self.size = size
        self.scale = scale
        self.tree = tree
        self.draw = { registry in tree.list(of: content(), size: size, registry: registry) }
    }

    /// `RenderTexture(size:scale:content:)` with the view as a value.
    public convenience init<Content: View>(size: Size, scale: Double = 1, content: Content) {
        self.init(size: size, scale: scale, content: { content })
    }

    // MARK: - Rendering

    /// Draw the content again — the same view, re-evaluated, so a model it
    /// reads shows its current values.
    ///
    /// Called during a layout pass, the render is queued and run at the end of
    /// that pass rather than nested inside it: one tree at a time is a hard
    /// rule, not a preference (`OffscreenRender`).
    public func render() {
        guard pixelWidth > 0, pixelHeight > 0 else { return }
        if let pass = ShaderHost.current {
            pass.renderTextures.queue { [weak self] in self?.drawNow() }
            return
        }
        drawNow()
    }

    /// New content, same texture: replaces the view and renders it.
    public func update<Content: View>(@ViewBuilder _ content: @escaping () -> Content) {
        let tree = self.tree
        let size = self.size
        draw = { registry in tree.list(of: content(), size: size, registry: registry) }
        render()
    }

    private func drawNow() {
        // The view is what was asked for last, over any shader before it.
        pendingShader = nil
        // Before the walk: the tree is laid out under the texture's own
        // registry, which comes with its canvas.
        attach()
        content = draw(target?.registry)
        walkedWithoutRegistry = target == nil
        // Counted here, not after the canvas draw: the content is what a
        // shader reading this texture is behind, and a texture rendered
        // before any window existed has new content just the same.
        generation += 1
        guard let canvas else { return }
        canvas.render(content, at: "texture")
        hasContent = true
        if let target { settle(target, imageChanged: target.passDidEnd()) }
        // Placements already put down this pass were told `hasContent` as it
        // was *before* this render; a queued render lands after them.
        ShaderHost.attached?.renderTextures.textureDidRender(self)
    }

    /// After a pass over the tree, or its nodes being taken out: the target
    /// draws in the frames that follow, in its order among the others, and if
    /// the texture has another image now — its tree gained its first render
    /// node or lost its last — everything holding the old one is pointed at
    /// the new before the old is freed.
    private func settle(_ target: RenderTextureTarget<NucleantRenderNode>, imageChanged: Bool) {
        guard let window = ShaderHost.attached else { return }
        window.renderTextures.targetDidPass(target)
        guard imageChanged else { return }
        window.textureImageDidChange(self)
        target.releaseRetired()
    }

    /// The window whose GPU the texture was drawn on has gone, and the
    /// canvas and the target with it. The texture is as one made before any
    /// window was up: it keeps its tree and its display list, and takes a
    /// canvas again — and is walked again — when another window shows it.
    func detach() {
        canvas = nil
        target = nil
        hasContent = false
        walkedWithoutRegistry = true
    }

    /// Take the render nodes out of the tree: the texture is its canvas
    /// alone again. For a shader rendered into the texture, which replaces
    /// what the view tree drew.
    func dropNodes() {
        guard let target else { return }
        settle(target, imageChanged: target.clear())
    }

    /// One of the tree's render nodes draws this frame, and the composite
    /// with it: new pixels, for whatever shows or samples the texture.
    func targetWillDraw() {
        hasContent = true
        generation += 1
    }

    /// Make sure there is an image to bind, without walking the view tree.
    ///
    /// A shader sampling this texture needs a `VkImageView` before its
    /// descriptor set can be written, and `ShaderModuleContent.place` asks for one
    /// from *inside* a layout pass — where a render is queued rather than run
    /// (`render()`), so the image would not exist until the pass was over.
    /// Taking the canvas is not a render, though, and rasterizing the display
    /// list the texture already holds is a backend draw like a `.shader`
    /// layer's: both are safe here, and both leave the image in the layout a
    /// sampler reads from rather than an untouched allocation.
    func prepareImage() {
        guard canvas == nil, pixelWidth > 0, pixelHeight > 0 else { return }
        attach()
        guard let canvas else { return }
        canvas.render(content, at: "texture")
        hasContent = !content.commands.isEmpty
        generation += 1
        // The list held is from a walk no registry stood behind: whatever
        // draws through a render node is missing from it. Walked again, at
        // the end of the pass this is called from — unless a shader has been
        // rendered into the texture since, which is what it holds then.
        guard walkedWithoutRegistry else { return }
        if let pass = ShaderHost.current {
            pass.renderTextures.queue { [weak self] in
                guard let self, self.pendingShader == nil else { return }
                self.drawNow()
            }
        } else {
            drawNow()
        }
    }

    /// A shader's output was copied into the image: it holds pixels, and
    /// whatever shows or samples it has new ones to show.
    func shaderDidRender() {
        hasContent = true
        generation += 1
        ShaderHost.attached?.renderTextures.textureDidRender(self)
    }

    /// Take a canvas from the registry the first time there is one to take.
    /// A texture built before the window's engine exists keeps its display
    /// list and gets its image here instead.
    private func attach() {
        guard canvas == nil, let registry = ShaderHost.attached else { return }
        guard let backing = registry.renderTextures.makeBacking(
            for: self,
            width: pixelWidth,
            height: pixelHeight,
            scale: scale,
            window: registry
        ) else { return }
        canvas = backing.canvas
        target = backing.target
    }

    // MARK: - Out

    /// The texture's pixels, read back from the GPU.
    ///
    /// Blocking: it drains a copy through the device and waits for it. This is
    /// for export and for tests, never a frame path. `nil` when the texture
    /// has no image yet, or when the engine has not drawn its canvas since
    /// the last render — the pixels only exist once a frame has run. The
    /// headless equivalent, which needs no engine at all, is
    /// `renderImage(size:scale:content:)`.
    public func image() -> RasterImage? {
        guard hasContent, let registry = ShaderHost.attached else { return nil }
        return registry.renderTextures.readback(of: self)
    }

    /// `content` drawn on the window's GPU and read back before this returns:
    /// what `renderImage` gives while a window is up. `nil` when there is no
    /// window, or its GPU gave no image.
    ///
    /// A texture made for the one image and let go of. It is drawn here and
    /// now — never queued to the end of a pass, as `render()` is, since the
    /// caller is waiting for pixels — which a walk under a registry of its
    /// own allows from anywhere, a window's pass included. Its nodes are
    /// then drawn and composited at once, outside any frame
    /// (`RenderTextureManager.drawNow`), and the image read back.
    static func image<Content: View>(of content: Content, size: Size, scale: Double) -> RasterImage? {
        guard let window = ShaderHost.attached else { return nil }
        let texture = RenderTexture(size: size, scale: scale, unrendered: { content })
        guard texture.pixelWidth > 0, texture.pixelHeight > 0 else { return nil }
        texture.drawNow()
        guard let target = texture.target else { return nil }
        window.renderTextures.drawNow(target)
        return window.renderTextures.readback(of: texture)
    }

    /// The texture as a view: its image composited into the frame.
    ///
    /// Drawn at its own size in points, like `Image` — `.resizable()` takes
    /// whatever it is offered instead. The same texture may be placed as many
    /// times as you like; each placement borrows the one image.
    public func view(_viewID: ViewID = #viewID) -> RenderTextureView {
        RenderTextureView(texture: self, _viewID: _viewID)
    }
}

extension RenderTexture: ViewInput {
    /// By identity: the object is the texture, and its pixels changing is not
    /// a reason to rebuild the views showing it — a placement re-places every
    /// pass and samples the image as it then stands.
    public func _isEquivalent(to other: RenderTexture) -> Bool { self === other }
}

/// `content` laid out at `size` points and drawn into a texture of its own at
/// `scale` pixels per point — see `RenderTexture`.
///
/// ```swift
/// let tex = renderTexture(size: Size(width: 256, height: 256), scale: 2) {
///     Dial(value: 0.7)
/// }
/// ```
@MainActor
public func renderTexture<Content: View>(
    size: Size,
    scale: Double = 1,
    @ViewBuilder content: @escaping () -> Content
) -> RenderTexture {
    RenderTexture(size: size, scale: scale, content: content)
}

extension View {

    /// This view, drawn into a texture of its own — the trailing form of
    /// `renderTexture(size:scale:content:)`.
    ///
    /// Not a `ViewModifier`: it returns a texture, not a view. `panel.texture(size:)`
    /// reads like one and is not — nothing in a view tree changes by calling
    /// it, and the result is an object to hold, like SwiftUI's
    /// `ImageRenderer`. The view is evaluated once per render, so hold the
    /// texture and call `render()` rather than calling this again.
    @MainActor
    public func texture(size: Size, scale: Double = 1) -> RenderTexture {
        RenderTexture(size: size, scale: scale, content: self)
    }
}
