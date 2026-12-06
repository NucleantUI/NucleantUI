//
//  ShaderSlotRegistry.swift
//  NucleantUI
//
//  A `Shader` view does not draw into the shared window canvas — it cannot,
//  the canvas is a 2D vector surface. It gets its own GPU node, composited
//  into its own rect of the swapchain, which is what `RenderContainerNode`'s
//  `compositeRect` is for.
//
//  That means slots have a *lifetime tied to the view tree*: created when a
//  Shader view first appears, moved and resized as it is laid out, destroyed
//  when it goes away. This registry is that bookkeeping, and the one place in
//  the framework where the view layer reaches the engine directly.
//
//  A `.shader(_:)` effect is the same slot with one more piece: a canvas
//  of its own that the view is drawn into, bound to the compute
//  shader as a texture. Two engine nodes, then — the canvas, which is never
//  composited, and the effect's output, which is — updated in that order.
//
//  A module with a vertex + fragment pair is the same slot again with a
//  graphics pipeline in place of the compute one: its image is a colour
//  attachment drawn by a render pass, and composited exactly like the others.
//
//  The canvases themselves — a `.shader` layer's, the per-view nodes of
//  `.drawingGroup()`, and `ThorCanvas`'s — are `RenderNodeManager`'s, which
//  this registry owns and drives through the same pass lifecycle; layers and
//  drawing groups share one pool of the build's canvases (`CanvasBackend`). Slots and nodes are composited in the order
//  the tree placed them (`nextPaintOrder`), not the order they were built.
//

import CVulkan
import VulkanCore
import NucleantVulkan
import NucleantThorVG
import Dispatch
import Observation

@MainActor
final class ShaderSlotRegistry<N: NucleantContainerNode> {

    /// What a slot draws with: a compute dispatch or a vertex + fragment pass.
    @MainActor
    enum Backend {
        case compute(ComputeShaderNode<N>, ShaderPipeline)
        case graphics(VertFragShaderNode<N>, VertexShaderPipeline)

        var argumentCapacity: Int {
            switch self {
            case .compute(_, let pipeline): return pipeline.argumentCapacity
            case .graphics(_, let pipeline): return pipeline.argumentCapacity
            }
        }

        /// How many bytes of input binding 3 covers.
        var argumentBytes: Int {
            switch self {
            case .compute(_, let pipeline): return pipeline.argumentBytes
            case .graphics(_, let pipeline): return pipeline.argumentBytes
            }
        }

        func update(_ uniforms: ShaderUniforms) {
            switch self {
            case .compute(_, let pipeline): pipeline.update(uniforms)
            case .graphics(_, let pipeline): pipeline.update(uniforms)
            }
        }

        func updateArguments(bytes: [UInt8]) {
            switch self {
            case .compute(_, let pipeline): pipeline.updateArguments(bytes: bytes)
            case .graphics(_, let pipeline): pipeline.updateArguments(bytes: bytes)
            }
        }
    }

    /// What a view asks its slot to be: a `ShaderProtocol`'s module,
    /// dispatched or drawn by what its entry points say.
    struct Request {
        let words: [UInt32]
        let stages: SpirvEntryPoints
        let draw: ShaderDraw
        let isAnimated: Bool
        let withLayer: Bool
    }

    /// One live shader view's GPU state.
    @MainActor
    final class Slot {
        let backend: Backend
        let container: N
        /// For a `.shader(_:)` effect: the canvas the view is drawn into,
        /// which the shader samples. `nil` for a generative `Shader` view —
        /// and for a retired effect slot whose canvas has been handed on.
        var layer: Layer?
        /// For a `.shader(_:)` over a `ThorCanvas` / `ThorCanvasRender`: that
        /// view's own canvas node, whose image the shader samples in place of
        /// a layer. Borrowed — `RenderNodeManager` keeps and frees it — and
        /// `canvasView` is the image view the pipeline was bound to, so a
        /// node that got a new image gets a new slot.
        let canvas: RenderNodeManager<N>.ThorCanvasNode?
        let canvasView: VkImageView?
        /// For `tex.shader(_:)`: the `RenderTexture` whose image is what the
        /// shader samples as its content, in place of a layer. Borrowed the
        /// same way — the texture owns the image and frees it — so a texture
        /// that got a new one gets a new slot.
        let contentTexture: RenderTexture?
        var contentTextureView: VkImageView?
        /// That texture's `generation` when the shader last ran, so a texture
        /// that rendered again re-dispatches a static shader over it.
        var contentGeneration: Int
        /// Pixel size the node was built at — a resize rebuilds it.
        var width: Int
        var height: Int
        /// The module it was built from; a different one rebuilds.
        var words: [UInt32]
        /// Its input: which object, how to pack it, and the bytes last
        /// uploaded. A change to anything `pack` reads is noticed by
        /// observation and uploaded at the next `tick`, with no pass.
        var inputID: ObjectIdentifier?
        var pack: (() -> [UInt8])?
        var packedBytes: [UInt8] = []
        /// The named textures compiled in, and every image the descriptor set
        /// was written with (content first, then the textures in binding
        /// order).
        ///
        /// The names are part of the compiled shader, so a change there
        /// rebuilds the slot. A texture that merely has a *different image* is
        /// a descriptor rebind instead (`ShaderPipeline.rebindDescriptors`) —
        /// which needs the whole list, since a set can only be rewritten with
        /// the bindings it was built for.
        var textureSignature: String
        var boundInputs: [ShaderImageInput]
        /// The textures themselves, so a render that lands *after* the slot
        /// was placed can still be noticed — see `endPass`.
        var textures: ShaderTextures
        /// Each texture's `generation` when the shader last ran.
        var textureGenerations: [Int]

        /// The image views bound at binding 4 and up — the named textures,
        /// without the content.
        var textureViews: [VkImageView] {
            boundInputs.filter { $0.binding >= 4 }.map(\.imageView)
        }
        /// Whether the source reads the clock or the pointer. If not, one
        /// dispatch is all it needs until its input changes.
        let isAnimated: Bool
        /// Seen during the current layout pass. Anything not seen has left
        /// the tree and is torn down.
        var used = true
        /// Seconds since this shader appeared, fed to the `time` uniform.
        var elapsed: Double = 0
        /// Frames drawn since it appeared — ShaderToy's `iFrame`.
        var frame: Int = 0
        /// Where the view last showed, in points: its frame under its
        /// transform — the pointer uniform is relative to it.
        var rect: Rect = .zero
        /// `rect`'s origin snapped to a whole pixel, in points: where the
        /// image is actually composited, and so where a layer's content is
        /// drawn from, so that texels land on pixels rather than between
        /// them (a fractional origin bilinearly blurs the whole layer).
        var pixelOrigin: Point = .zero

        init(
            backend: Backend,
            container: N,
            layer: Layer?,
            canvas: RenderNodeManager<N>.ThorCanvasNode?,
            contentTexture: RenderTexture?,
            inputs: [ShaderImageInput],
            width: Int,
            height: Int,
            request: Request,
            textures: ShaderTextures
        ) {
            self.backend = backend
            self.container = container
            self.layer = layer
            self.canvas = canvas
            self.canvasView = canvas?.node.imageView
            self.contentTexture = contentTexture
            self.contentTextureView = contentTexture?.gpuImage?.view
            self.contentGeneration = contentTexture?.generation ?? 0
            self.width = width
            self.height = height
            self.words = request.words
            self.textureSignature = textures.signature
            self.boundInputs = inputs
            self.textures = textures
            self.textureGenerations = textures.generations
            self.isAnimated = request.isAnimated
        }
    }

    /// The view side of a `.shader(_:)` slot: a canvas the size of the
    /// view, rasterized whenever the view draws something different, and
    /// sampled by the slot's compute shader as `uContent`. A per-view canvas
    /// node that is never composited — `content` is what it holds, in its
    /// own space (`DisplayList.heldByLayer(at:)`); a view that draws that
    /// again, wherever on the window, is not drawn again.
    typealias Layer = RenderNodeManager<N>.CanvasNode

    private unowned let engine: VulkanRenderEngine<N>

    /// The per-view render nodes (and the canvas pool the layers share),
    /// the painter that fills the automatic image nodes, and the
    /// boundaries a pass's drawing splits at.
    let renderNodes: RenderNodeManager<N>
    let painter: NodePainter<N>
    let boundaries: RenderBoundaries<N>
    /// The `TextureView` nodes, whose pixels their sources write.
    let textures: TextureNodeManager<N>
    /// The `RenderTexture` canvases, and the containers that show one in the
    /// tree. Unlike everything else here, a texture's lifetime is its owner's
    /// Swift reference rather than the pass.
    let renderTextures: RenderTextureManager<N>

    /// By the view's render slot — held by its position as its `@State` is
    /// — so a shader keeps its pipeline across rebuilds and loses it only
    /// when the view itself goes away.
    private var slots: [RenderSlot: Slot] = [:]

    /// Backing-store pixels per point.
    var scale: Double = 1 {
        didSet {
            renderNodes.scale = scale
            painter.scale = scale
        }
    }

    /// Slots detached from the engine but not yet freed — see `endPass`.
    private var pendingDestroy: [Slot] = []

    /// The slots whose `ShaderProtocol` input changed since it was last
    /// packed, set by observation and served by `tick`.
    private var changedInputs: Set<RenderSlot> = []

    /// What renders a shader into a `RenderTexture`, per texture — see
    /// `renderPendingShaders`.
    private var textureShaders: [ObjectIdentifier: TextureShader] = [:]

    init(engine: VulkanRenderEngine<N>) {
        self.engine = engine
        self.renderNodes = RenderNodeManager(engine: engine)
        self.painter = NodePainter(engine: engine, nodes: renderNodes)
        self.boundaries = RenderBoundaries(nodes: renderNodes, painter: painter)
        self.textures = TextureNodeManager(engine: engine, renderNodes: renderNodes)
        self.renderTextures = RenderTextureManager(engine: engine, renderNodes: renderNodes)
        // What a `RenderTexture` made outside any pass reaches for.
        ShaderHost.attached = self as? ShaderSlotRegistry<NucleantRenderNode>
    }

    /// The registry of a tree drawn into a `RenderTexture`: everything a
    /// window's has — slots, canvases, image nodes, texture views, texture
    /// placements — with its nodes in a list of their own, which the
    /// texture's `RenderTextureTarget` draws and composites into the
    /// texture's image. On `window`'s engine, at the texture's own `scale`.
    ///
    /// A texture's canvas is still the window registry's: `ShaderHost.attached`
    /// stays the window's, and this one is only ever the registry of a pass
    /// (`ShaderHost.current`).
    init(textureIn window: ShaderSlotRegistry<N>, scale: Double) {
        self.engine = window.engine
        self.renderNodes = RenderNodeManager(textureIn: window.renderNodes)
        self.painter = NodePainter(engine: engine, nodes: renderNodes)
        self.boundaries = RenderBoundaries(nodes: renderNodes, painter: painter)
        self.textures = TextureNodeManager(engine: engine, renderNodes: renderNodes)
        self.textures.window = window.textures.window
        self.renderTextures = RenderTextureManager(engine: engine, renderNodes: renderNodes)
        self.scale = scale
        // `didSet` does not run for a property set in `init`.
        renderNodes.scale = scale
        painter.scale = scale
    }

    // MARK: - Layout-pass lifecycle

    /// `windowSize` is the window's content size in points — what bounds a
    /// per-view node's image.
    func beginPass(windowSize: Size) {
        for slot in slots.values { slot.used = false }
        renderNodes.beginPass(windowSize: windowSize)
        boundaries.beginPass()
        textures.beginPass()
        renderTextures.beginPass()
    }

    /// Called from `ShaderModuleContent.place`: the slot for a
    /// `ShaderProtocol`'s module, with `input` packed into its argument
    /// buffer. Under a `.shader(_:)` effect it is handed the content it
    /// samples at binding 2 as well: `layer`, what the view drew this pass,
    /// or `canvas`, the one canvas node the view is (`changed` when it was
    /// rasterized again), or — `tex.shader(_:)` — `texture`.
    ///
    /// The input is packed under observation here only when it is new or
    /// changed; otherwise a change to it is noticed by observation and
    /// uploaded by `tick`, without the view tree. Its values are packed as
    /// they are: a `Color` in it is the color it was given.
    ///
    /// `rect` is the view's frame, which the slot's image is the size of;
    /// `shown` is where the frame shows under the view's transform
    /// (`DrawContext.compositeFrame(of:)`), which the image is composited
    /// into — moved with it, and stretched when the transform scales it.
    func useModule<Input: ShaderInput>(
        slot key: RenderSlot,
        words: [UInt32],
        input: Input,
        isAnimated: Bool,
        draw: ShaderDraw,
        textures: ShaderTextures,
        rect: Rect,
        shown: Rect,
        clip: Rect?,
        layer content: DisplayList? = nil,
        canvas: RenderNodeManager<N>.ThorCanvasNode? = nil,
        changed: Bool = false,
        texture: RenderTexture? = nil
    ) {
        let stages = SpirvEntryPoints(words)
        let existing = slots[key]
        let inputID = ObjectIdentifier(input)
        let pack = {
            var bytes: [UInt8] = []
            input.pack(into: &bytes)
            return bytes
        }
        var bytes = existing?.packedBytes ?? []
        let repack = existing == nil || existing?.inputID != inputID
            || existing?.words != words
            || changedInputs.contains(key)
        if repack {
            changedInputs.remove(key)
            bytes = track(pack, at: key)
        }
        guard let slot = slot(
            at: key,
            request: Request(
                words: words, stages: stages, draw: draw, isAnimated: isAnimated,
                withLayer: content != nil || canvas != nil || texture != nil
            ),
            inputBytes: bytes.count,
            textures: textures,
            rect: rect,
            shown: shown,
            clip: clip,
            canvas: canvas,
            texture: texture
        ) else { return }
        slot.inputID = inputID
        slot.pack = pack
        upload(bytes, to: slot)
        if stages.isGraphics {
            redraw(slot, covering: draw)
        }
        if let content {
            rasterize(layerContent(content, rect: rect, shown: shown, in: slot), into: slot)
        }
        if changed {
            slot.container.needsRender = true
        }
        if let texture, slot.contentGeneration != texture.generation {
            slot.contentGeneration = texture.generation
            slot.container.needsRender = true
        }
    }

    /// Run `pack` under observation: the first change to anything it read
    /// files `key` for the next `tick`. The handler runs on whichever
    /// thread wrote, so it hops to the main queue the frames are served on.
    private func track(_ pack: () -> [UInt8], at key: RenderSlot) -> [UInt8] {
        withObservationTracking(pack) { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { _ = self?.changedInputs.insert(key) }
            }
        }
    }

    /// Hand the slot its input's bytes if they changed, and make it draw
    /// again.
    ///
    /// As many bytes as before is a copy into the buffer. A different number
    /// — a list that grew or shrank — has binding 3 written again over the
    /// new ones, so the shader counts the elements there are now; the set may
    /// still be bound in a command buffer in flight, so the device is drained
    /// first, as `rebind` does.
    private func upload(_ bytes: [UInt8], to slot: Slot) {
        guard bytes != slot.packedBytes else { return }
        if bytes.count != slot.backend.argumentBytes, slot.backend.argumentCapacity > 0 {
            vkDeviceWaitIdle(engine.device)
        }
        slot.backend.updateArguments(bytes: bytes)
        slot.packedBytes = bytes
        slot.container.needsRender = true
    }

    /// The per-frame half of a graphics slot: how much the next draw covers.
    /// No rebuild, just a redraw when it changes.
    private func redraw(_ slot: Slot, covering draw: ShaderDraw) {
        guard case .graphics(let node, _) = slot.backend else { return }
        let vertices = UInt32(draw.vertices), instances = UInt32(draw.instances)
        guard node.vertexCount != vertices || node.instanceCount != instances else { return }
        node.vertexCount = vertices
        node.instanceCount = instances
        slot.container.needsRender = true
    }

    /// What a `.shader(_:)` effect's view drew, as its layer holds it. The
    /// commands are where the view shows; the layer is the frame's size,
    /// from where it shows, and is stretched by the composite when the
    /// view is scaled — so a scaled view's commands are scaled back to the
    /// frame's size about that corner first.
    private func layerContent(_ content: DisplayList, rect: Rect, shown: Rect, in slot: Slot) -> DisplayList {
        guard shown.size != rect.size, shown.width > 0, shown.height > 0 else { return content }
        let unscale = Transform.around(
            slot.pixelOrigin,
            .scale(x: rect.width / shown.width, y: rect.height / shown.height)
        )
        return content.transformed(by: unscale)
    }

    /// Rasterize what a `.shader(_:)` effect's view drew into the slot's
    /// layer, if it is not what the layer already holds, and run the shader
    /// over it again.
    private func rasterize(_ content: DisplayList, into slot: Slot) {
        guard let layer = slot.layer else { return }
        // Compared in the layer's own space, as a drawing group's content
        // is: a view that moved by whole pixels drew what its layer holds,
        // and only where the image is composited changes.
        let held = content.heldByLayer(at: slot.pixelOrigin)
        guard layer.content != held else { return }
        if PerfTrace.isEnabled { PerfTrace.layersDrawn += 1 }
        // Top-down, as every image a module samples is stored — moved so the
        // view's corner lands at the image's.
        let scale = renderNodes.scale
        layer.renderer.render(packed: [(
            content,
            -Int((slot.pixelOrigin.x * scale).rounded()),
            -Int((slot.pixelOrigin.y * scale).rounded())
        )])
        layer.content = held
        // Rasterize the canvas, then resample it — whether or not the shader
        // itself is animated.
        layer.container.needsRender = true
        slot.container.needsRender = true
    }

    /// The slot standing at `path`, rebuilt if its size or module changed,
    /// created if there is none; sized by `rect` and composited at `shown`
    /// either way. `canvas` is the canvas node it samples instead of a layer
    /// of its own.
    private func slot(
        at key: RenderSlot,
        request: Request,
        inputBytes: Int,
        textures: ShaderTextures,
        rect: Rect,
        shown: Rect,
        clip: Rect?,
        canvas canvasInput: RenderNodeManager<N>.ThorCanvasNode? = nil,
        texture textureInput: RenderTexture? = nil
    ) -> Slot? {
        // What the input buffer has to hold, in floats.
        let argumentFloats = (inputBytes + 3) / 4
        // A slot sampling a canvas node or a texture has no layer of its own.
        let withLayer = request.withLayer && canvasInput == nil && textureInput == nil
        let pixelWidth = max(1, Int((rect.width * scale).rounded()))
        let pixelHeight = max(1, Int((rect.height * scale).rounded()))

        // Every image a descriptor is written with has to exist first. A
        // texture that has never rendered takes its canvas here, inside the
        // pass, rather than at the end of it — see `RenderTexture.prepareImage`.
        textures.prepare()
        textureInput?.prepareImage()
        guard let textureInputs = textures.imageInputs else {
            nucleantLogError(
                "NucleantUI: shader at \(key.pathDescription) samples \(textures.signature) — "
                + "no image for one of them, so nothing is drawn this frame\n"
            )
            return nil
        }

        // This slot's place in the composite order is where the tree placed
        // it, whether the GPU objects are kept or rebuilt below.
        let order = renderNodes.nextPaintOrder()
        var previous: Slot?
        var canvas: Layer?
        if let existing = slots[key] {
            existing.used = true
            // Both rects are read fresh by the engine every frame, so moving or
            // re-clipping a shader view is free; only a *resize*, a different
            // module, or an input the buffer can't hold needs the GPU objects
            // rebuilt.
            place(existing, rect: rect, shown: shown, clip: clip)
            if existing.width == pixelWidth,
               existing.height == pixelHeight,
               existing.words == request.words,
               existing.backend.argumentCapacity >= argumentFloats,
               existing.textureSignature == textures.signature,
               (existing.layer != nil) == withLayer,
               existing.canvas === canvasInput,
               existing.canvasView == canvasInput?.node.imageView,
               existing.contentTexture === textureInput,
               existing.contentTextureView == textureInput?.gpuImage?.view {
                // Same shader, same textures by name — but a `RenderTexture`
                // that was re-attached has a new image, and the descriptor
                // set snapshots the handle it was written with.
                if existing.textureViews != textureInputs.map(\.imageView) {
                    rebind(existing, to: existing.boundInputs.filter { $0.binding < 4 } + textureInputs)
                }
                // A texture that rendered again is new input to a shader that
                // may never dispatch on its own.
                existing.textures = textures
                if existing.textureGenerations != textures.generations {
                    existing.textureGenerations = textures.generations
                    existing.container.needsRender = true
                }
                composite(existing, at: order)
                return existing
            }
            // Retire it the way `endPass` does — detach now, free at the top
            // of the next frame. Freeing here, mid-frame, is the same
            // use-after-free §8 fixed for teardown: command buffers still in
            // flight reference the image, and the old container would stay
            // in `engine.nodes` for the composite pass to draw from freed
            // memory. Seen as a segfault inside MoltenVK on maximizing a
            // window with a shader on screen.
            //
            // Its canvas, though, is handed straight to the replacement: the
            // retargeting is in place, and the spare pool is only refilled
            // once the old GPU objects are freed, a frame from now.
            retire(existing)
            if withLayer {
                canvas = existing.layer
                existing.layer = nil
            }
            slots[key] = nil
            previous = existing
        }

        guard let slot = makeSlot(
            request: request,
            argumentFloats: argumentFloats,
            argumentBytes: inputBytes,
            textures: textures,
            textureInputs: textureInputs,
            width: pixelWidth,
            height: pixelHeight,
            layer: canvasInput.map { .canvas($0) }
                ?? textureInput.map { .texture($0) }
                ?? (withLayer ? .reuse(canvas) : .none)
        ) else {
            return nil
        }
        // Same view, new image: the animation continues rather than restarts.
        if let previous {
            slot.elapsed = previous.elapsed
            slot.frame = previous.frame
        }
        place(slot, rect: rect, shown: shown, clip: clip)
        composite(slot, at: order)
        slots[key] = slot
        return slot
    }

    /// File the slot — and its layer canvas just before it, so the engine
    /// draws the canvas before the shader samples it — at `order`.
    private func composite(_ slot: Slot, at order: Int) {
        if let layer = slot.layer {
            renderNodes.composite(layer.container, at: order, layer: true)
        }
        if let canvas = slot.canvas {
            renderNodes.composite(canvas.container, at: order, layer: true)
        }
        renderNodes.composite(slot.container, at: order)
    }

    /// Point a live slot's sampled-image descriptors at new handles.
    ///
    /// Same names, same bindings, different images — a `RenderTexture` that
    /// took its canvas after the slot was built, or was re-attached. The set
    /// may still be bound in a command buffer in flight, so the device is
    /// drained first; a set whose *shape* changed is a rebuild instead, which
    /// is what the texture signature in `slot(at:)` decides.
    private func rebind(_ slot: Slot, to inputs: [ShaderImageInput]) {
        vkDeviceWaitIdle(engine.device)
        switch slot.backend {
        case .compute(let node, let pipeline):
            pipeline.rebindDescriptors(inputs)
            node.inputs = inputs
            node.descriptorsNeedRebind = false
        case .graphics(_, let pipeline):
            pipeline.rebindDescriptors(inputs)
        }
        slot.boundInputs = inputs
        slot.container.needsRender = true
    }

    /// Point a slot at where its frame shows, and at whatever its container
    /// allows it to draw within. `rect` is the frame the image is the size
    /// of; `shown` is that frame under the view's transform.
    private func place(_ slot: Slot, rect: Rect, shown: Rect, clip: Rect?) {
        slot.rect = shown
        // Whole pixels, at the image's own size: a viewport that starts or
        // ends between pixels resamples the image, and a 1:1 mapping is what
        // keeps a layer's text as sharp as it was in the canvas. A scaled
        // view's image is stretched by the same factor as its frame.
        let x = (shown.minX * scale).rounded(.down)
        let y = (shown.minY * scale).rounded(.down)
        slot.pixelOrigin = Point(x: x / scale, y: y / scale)
        slot.container.compositeRect = SIMD4(
            x, y,
            Double(slot.width) * shown.width / rect.width,
            Double(slot.height) * shown.height / rect.height
        )
        // Intersected here rather than in the engine: `clip` is the container's
        // rect, and what the slot may draw is the part of *its own* frame that
        // falls inside it.
        slot.container.compositeScissor = clip.map { clip in
            let visible = shown.intersection(clip)
            return SIMD4(
                visible.minX * scale, visible.minY * scale,
                visible.width * scale, visible.height * scale
            )
        }
        if LayoutTrace.isEnabled {
            let s = slot.container.compositeScissor
            nucleantLogError(String(
                format: "[layout] shader  rect x=%7.2f y=%7.2f w=%7.2f h=%7.2f  scissor %@\n",
                shown.minX, shown.minY, shown.width, shown.height,
                s.map { String(format: "x=%.2f y=%.2f w=%.2f h=%.2f", $0.x, $0.y, $0.z, $0.w) }
                    ?? "none"
            ))
        }
    }

    /// Retire slots whose views have left the tree.
    ///
    /// Detach now, free later. This runs inside the layout pass, from
    /// `ViewHost.layoutAndRender` — the middle of a frame, with command buffers
    /// for frames still in flight holding references to the image. Freeing here
    /// segfaulted inside MoltenVK even behind a `vkDeviceWaitIdle`. Taking the
    /// slot out of `engine.nodes` stops it compositing immediately (which is
    /// all that has to happen *now*), and the GPU objects are released at the
    /// top of the next frame, outside any recording.
    func endPass() {
        let started = PerfTrace.isVerbose ? DispatchTime.now().uptimeNanoseconds : 0
        var retired = 0
        for (key, slot) in slots where !slot.used {
            retire(slot)
            slots[key] = nil
            changedInputs.remove(key)
            retired += 1
        }
        if retired > 0 {
            PerfTrace.trace("shader slots: retired \(retired) in \(PerfTrace.millis(since: started))")
        }
        // Retire the per-view nodes no view pulled, paint the images with
        // new content, then put the engine's list in this pass's paint
        // order — slots included.
        textures.endPass()
        // Renders a pass asked for run here, before the placements showing
        // them are retired — a texture rendered mid-walk draws now.
        renderTextures.endPass()
        // And a shader reading one of those textures has to be told, now that
        // they have drawn. `use` compared generations as they stood when the
        // view was placed, which is *before* a queued render ran: without
        // this a static composite shows the pixels its textures held when it
        // was built and never looks again. The texture's canvas is unplaced,
        // so the engine draws it before any shader samples it this frame.
        noteTextureRenders()
        renderNodes.retireUnused()
        boundaries.endPass()
        painter.paintPending()
        renderNodes.endPass()
    }

    /// Run again every shader reading a `RenderTexture` that has drawn since
    /// the shader last ran, and point it at the texture's image if that is
    /// another one now.
    ///
    /// A texture draws when it is asked to and, when its tree has render
    /// nodes of its own, whenever one of them does — neither of which is a
    /// pass over the view holding this shader. And a texture whose tree gains
    /// or loses its nodes changes image (`RenderTexture.gpuImage`): the
    /// descriptor set snapshots the handle it was written with, so it is
    /// written again here rather than left for a pass that may never come.
    func noteTextureRenders() {
        for slot in slots.values {
            guard !slot.textures.isEmpty || slot.contentTexture != nil else { continue }
            // Every binding is written together: a set is rewritten with the
            // bindings it was built for.
            if let named = slot.textures.imageInputs {
                let contentView = slot.contentTexture?.gpuImage?.view
                let contentMoved = contentView != nil && contentView != slot.contentTextureView
                if contentMoved || slot.textureViews != named.map(\.imageView) {
                    let content = contentMoved
                        ? contentView.map { [ShaderImageInput.content($0)] } ?? []
                        : slot.boundInputs.filter { $0.binding < 4 }
                    if contentMoved { slot.contentTextureView = contentView }
                    rebind(slot, to: content + named)
                }
            }
            if slot.textureGenerations != slot.textures.generations {
                slot.textureGenerations = slot.textures.generations
                slot.container.needsRender = true
            }
            if let texture = slot.contentTexture, slot.contentGeneration != texture.generation {
                slot.contentGeneration = texture.generation
                slot.container.needsRender = true
            }
        }
    }

    /// `texture` has another image than it had: its tree took its first
    /// render node, or lost its last (`RenderTexture.gpuImage`). Every
    /// placement and every shader holding the old one — in this registry's
    /// tree and in every texture's — is pointed at the new, now: the old is
    /// freed next.
    func textureImageDidChange(_ texture: RenderTexture) {
        renderTextures.textureDidRender(texture)
        noteTextureRenders()
        renderTextures.forEachTargetRegistry { $0.noteTextureRenders() }
    }

    /// Every `RenderTexture` a slot of this registry reads: the ones its
    /// shaders sample by name, and the ones they run over.
    var sampledTextures: [RenderTexture] {
        var found: [RenderTexture] = []
        for slot in slots.values {
            found.append(contentsOf: slot.textures.inputs.map(\.texture))
            if let texture = slot.contentTexture { found.append(texture) }
        }
        return found
    }

    /// Take a slot out of the engine now and queue its GPU objects for
    /// `releasePending`. Drops the engine's per-slot descriptor set, pool
    /// and readable marker — `remove(id:)` would do this too, but it also
    /// frees the node, which is exactly what is being deferred.
    private func retire(_ slot: Slot) {
        renderNodes.list.remove(id: slot.container.id)
        if let layer = slot.layer {
            renderNodes.list.remove(id: layer.container.id)
        }
        pendingDestroy.append(slot)
    }

    // MARK: - Per frame

    /// Advance every live shader's clock and hand it to the GPU, then flag the
    /// animated slots for redraw.
    ///
    /// A shader that reads the clock or the pointer wants a dispatch every
    /// frame — unlike the window canvas, that is the one thing on screen which
    /// is never idle. One that reads neither is left alone: its first dispatch
    /// (the slot starts `needsRender`) produced everything it will ever
    /// produce, until a `.shader` layer's content changes and `useModule`
    /// re-arms it. Returns true when at least one slot is live, so the window
    /// knows the frame was not free.
    @discardableResult
    func tick(_ delta: Double, pointer: Point) -> Bool {
        releasePending()
        // Before the node manager's: a canvas handed back by a texture that
        // was released reaches the pool in this same frame.
        renderTextures.releasePending()
        renderNodes.releasePending()
        textures.releasePending()
        painter.frameWillDraw()
        renderPendingShaders()
        // The textures whose trees have render nodes of their own: each is
        // a frame of its own inside this one — its shaders' clocks, its
        // changed inputs — and draws again when one of its nodes does. Before
        // this registry's slots, which may sample what those draw.
        let texturesDrew = renderTextures.tickTargets(delta, pointer: pointer)
        if texturesDrew { noteTextureRenders() }
        guard !slots.isEmpty else { return texturesDrew }
        uploadChangedInputs()
        for slot in slots.values {
            slot.elapsed += delta
            slot.frame += 1
            if slot.isAnimated {
                slot.container.needsRender = true
            }
            // The uniforms matter only to a dispatch: an animated slot's,
            // or a static one's first or re-armed one.
            guard slot.container.needsRender else { continue }
            // One pointer for every shader, in window pixels: two shaders
            // side by side read the same value and stay in step with each
            // other, which per-view coordinates never did.
            let local = Point(
                x: pointer.x * scale,
                y: pointer.y * scale
            )
            slot.backend.update(ShaderUniforms(
                time: Float(slot.elapsed),
                timeDelta: Float(delta),
                frame: Float(slot.frame),
                resolutionX: Float(slot.width),
                resolutionY: Float(slot.height),
                mouseX: Float(local.x),
                mouseY: Float(local.y),
                // zw is ShaderToy's "position while pressed"; there is no
                // press tracking on this path yet, so it mirrors xy.
                mouseClickX: Float(local.x),
                mouseClickY: Float(local.y)
            ))
        }
        return true
    }

    /// Pack again every `ShaderProtocol` input observation said changed, and
    /// upload it — the whole of what a changed input costs, with no pass
    /// and no view rebuilt. One that outgrew its buffer waits for a pass
    /// over its view instead, which rebuilds the slot with room for it.
    private func uploadChangedInputs() {
        guard !changedInputs.isEmpty else { return }
        for key in changedInputs {
            guard let slot = slots[key], let pack = slot.pack else {
                changedInputs.remove(key)
                continue
            }
            let bytes = track(pack, at: key)
            guard (bytes.count + 3) / 4 <= slot.backend.argumentCapacity else {
                if let position = key.standingPosition { Invalidator.shared.invalidate(owner: position) }
                continue
            }
            changedInputs.remove(key)
            upload(bytes, to: slot)
        }
    }

    func destroyAll() {
        for slot in slots.values {
            retire(slot)
        }
        slots.removeAll()
        changedInputs.removeAll()
        if !textureShaders.isEmpty {
            vkDeviceWaitIdle(engine.device)
            for shader in textureShaders.values { shader.destroy(engine) }
            textureShaders.removeAll()
        }
        releasePending()
        painter.destroy()
        textures.destroyAll()
        renderTextures.destroyAll()
        renderNodes.destroyAll()
        if ShaderHost.attached === self { ShaderHost.attached = nil }
    }

    /// Free everything retired by a previous pass. Called at the top of a
    /// frame, before anything is recorded.
    private func releasePending() {
        guard !pendingDestroy.isEmpty else { return }
        let retired = pendingDestroy
        pendingDestroy.removeAll(keepingCapacity: true)
        // One drain for the whole batch: nothing in flight may still reference
        // any of these images.
        vkDeviceWaitIdle(engine.device)
        for slot in retired { destroy(slot) }
    }

    // MARK: - Shaders rendered into textures

    /// The GPU side of `render(into:)` for one texture: a compute node and
    /// pipeline of its own at the texture's pixel size, never composited,
    /// whose output is copied into the texture's image. Kept while the
    /// texture lives, so a texture rendered again — an input that changed —
    /// dispatches the same pipeline again rather than building one.
    @MainActor
    final class TextureShader {
        weak var texture: RenderTexture?
        let words: [UInt32]
        let node: ComputeShaderNode<N>
        let pipeline: ShaderPipeline
        /// Carries the node through its `update`; never in the engine's list.
        let container: N
        /// The clock the module reads: seconds since its first render here.
        let started = DispatchTime.now().uptimeNanoseconds
        var frame = 0

        init(texture: RenderTexture, words: [UInt32], node: ComputeShaderNode<N>, pipeline: ShaderPipeline, container: N) {
            self.texture = texture
            self.words = words
            self.node = node
            self.pipeline = pipeline
            self.container = container
        }

        /// The caller drains the device first.
        func destroy(_ engine: VulkanRenderEngine<N>) {
            node.computePipeline = nil
            node.computeLayout = nil
            node.computeDescriptorSet = nil
            pipeline.destroy()
            node.destroyResources(engine.renderDevice)
        }
    }

    /// Run every shader a texture is waiting for: dispatch it into its own
    /// image and copy that into the texture's, in one submit.
    ///
    /// At the top of a frame, before anything is recorded, and only for a
    /// texture whose canvas the engine has drawn — the copy starts from the
    /// layout that draw left the image in. The submit is waited on, so the
    /// frame that follows samples the new pixels; it costs one dispatch and
    /// one copy, and only when something asked for it.
    private func renderPendingShaders() {
        if textureShaders.values.contains(where: { $0.texture == nil }) {
            // Nothing in flight uses these: every submit of theirs was waited on.
            for (key, shader) in textureShaders where shader.texture == nil {
                shader.destroy(engine)
                textureShaders[key] = nil
            }
        }
        var rendered = false
        for texture in renderTextures.waitingForShader {
            // The shader's output is the texture now: what its view tree
            // drew through render nodes of its own goes, as its canvas's does.
            texture.dropNodes()
            guard let request = texture.pendingShader,
                  let image = texture.gpuImage,
                  let canvasID = texture.canvasID,
                  engine.renderDevice.readable.contains(canvasID)
            else { continue }
            texture.pendingShader = nil
            let stages = SpirvEntryPoints(request.words)
            guard let entryPoint = stages.compute else {
                nucleantLogError("NucleantUI: render(into:) runs a compute module; this one has no compute entry point\n")
                continue
            }
            guard let shader = textureShader(
                for: texture,
                words: request.words,
                entryPoint: entryPoint,
                width: image.width,
                height: image.height,
                argumentBytes: request.bytes.count,
                takesInput: stages.takesInput
            ) else { continue }

            shader.pipeline.update(ShaderUniforms(
                time: Float(Double(DispatchTime.now().uptimeNanoseconds - shader.started) / 1e9),
                frame: Float(shader.frame),
                resolutionX: Float(image.width),
                resolutionY: Float(image.height)
            ))
            shader.pipeline.updateArguments(bytes: request.bytes)
            shader.frame += 1
            engine.renderDevice.oneTimeSubmit { cmd in
                shader.container.needsRender = true
                shader.node.update(engine.renderDevice, slot: shader.container, cmd: cmd)
                copy(shader.node.image, into: image.image, width: image.width, height: image.height, cmd)
            }
            // `update` published the container, which is not composited.
            engine.renderDevice.readable.remove(shader.container.id)
            texture.shaderDidRender()
            rendered = true
        }
        guard rendered else { return }
        // A shader sampling one of those textures has new input, with no pass
        // to tell it — the same check `endPass` makes.
        noteTextureRenders()
    }

    /// The texture's shader node, rebuilt if the module, the size or the
    /// input's size outgrew what it was built for.
    private func textureShader(
        for texture: RenderTexture,
        words: [UInt32],
        entryPoint: String,
        width: Int,
        height: Int,
        argumentBytes: Int,
        takesInput: Bool
    ) -> TextureShader? {
        // What the input buffer has to hold, in floats.
        let argumentFloats = (argumentBytes + 3) / 4
        let key = ObjectIdentifier(texture)
        if let existing = textureShaders[key] {
            if existing.words == words,
               existing.node.width == UInt32(width),
               existing.node.height == UInt32(height),
               existing.pipeline.argumentCapacity >= argumentFloats {
                return existing
            }
            // Its last submit was waited on; nothing else uses it.
            existing.destroy(engine)
            textureShaders[key] = nil
        }
        do {
            let image = try makeImage(width: width, height: height, usage: .storage)
            let node = ComputeShaderNode<N>(
                width: UInt32(width),
                height: UInt32(height),
                image: image.image,
                imageView: image.view,
                memory: image.memory
            )
            let pipeline: ShaderPipeline
            do {
                pipeline = try ShaderPipeline(
                    engine: engine,
                    imageView: image.view,
                    spirv: words,
                    entryPoint: entryPoint,
                    // As `makeSlot` sizes it: there for a module that takes
                    // an input, even one that packs nothing yet.
                    argumentCapacity: argumentFloats == 0 && !takesInput ? 0 : max(256, argumentFloats * 3 / 2),
                    argumentBytes: argumentBytes
                )
            } catch {
                node.destroyResources(engine.renderDevice)
                throw error
            }
            node.computePipeline = pipeline.pipeline
            node.computeLayout = pipeline.pipelineLayout
            node.computeDescriptorSet = pipeline.descriptorSet
            let shader = TextureShader(
                texture: texture,
                words: words,
                node: node,
                pipeline: pipeline,
                container: N(id: Int.random(in: Int.min...Int.max), context: .compute(node))
            )
            textureShaders[key] = shader
            return shader
        } catch {
            nucleantLogError("NucleantUI: render(into:) build (\(width)x\(height)) failed: \(error)\n")
            return nil
        }
    }

    /// The shader's output into the texture's image, both left where their
    /// owners expect them: the output where the node's next dispatch starts
    /// from, the texture's where its placements and samplers read it.
    /// Both RGBA8, so a straight copy; both stored top-down.
    private func copy(_ source: VkImage, into destination: VkImage, width: Int, height: Int, _ cmd: VkCommandBuffer) {
        engineImageBarrier(
            cmd, image: source,
            srcLayout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            srcAccess: VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue),
            srcStage: VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
            dstLayout: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            dstAccess: VkAccessFlags(VK_ACCESS_TRANSFER_READ_BIT.rawValue),
            dstStage: VK_PIPELINE_STAGE_TRANSFER_BIT
        )
        engineImageBarrier(
            cmd, image: destination,
            srcLayout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            srcAccess: VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue),
            srcStage: VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
            dstLayout: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            dstAccess: VkAccessFlags(VK_ACCESS_TRANSFER_WRITE_BIT.rawValue),
            dstStage: VK_PIPELINE_STAGE_TRANSFER_BIT
        )
        let layers = VkImageSubresourceLayers(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            mipLevel: 0, baseArrayLayer: 0, layerCount: 1
        )
        var region = VkImageCopy()
        region.srcSubresource = layers
        region.dstSubresource = layers
        region.extent = VkExtent3D(width: UInt32(width), height: UInt32(height), depth: 1)
        vkCmdCopyImage(
            cmd,
            source, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            destination, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            1, &region
        )
        engineImageBarrier(
            cmd, image: destination,
            srcLayout: VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            srcAccess: VkAccessFlags(VK_ACCESS_TRANSFER_WRITE_BIT.rawValue),
            srcStage: VK_PIPELINE_STAGE_TRANSFER_BIT,
            dstLayout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            dstAccess: VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue),
            dstStage: VK_PIPELINE_STAGE_ALL_COMMANDS_BIT
        )
        engineImageBarrier(
            cmd, image: source,
            srcLayout: VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            srcAccess: VkAccessFlags(VK_ACCESS_TRANSFER_READ_BIT.rawValue),
            srcStage: VK_PIPELINE_STAGE_TRANSFER_BIT,
            dstLayout: VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            dstAccess: VkAccessFlags(VK_ACCESS_SHADER_READ_BIT.rawValue),
            dstStage: VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
        )
    }

    // MARK: - Building

    /// Whether a slot gets a canvas, and if so which one to start from.
    private enum LayerRequest {
        case none
        /// A canvas to retarget if given, a spare or a fresh one otherwise.
        case reuse(Layer?)
        /// No layer: sample this canvas node's own image.
        case canvas(RenderNodeManager<N>.ThorCanvasNode)
        /// No layer: sample this `RenderTexture`'s own image.
        case texture(RenderTexture)
    }

    private func makeSlot(
        request: Request,
        argumentFloats: Int,
        argumentBytes: Int,
        textures: ShaderTextures,
        textureInputs: [ShaderImageInput],
        width: Int,
        height: Int,
        layer layerRequest: LayerRequest
    ) -> Slot? {
        let started = PerfTrace.isVerbose ? DispatchTime.now().uptimeNanoseconds : 0
        let layer: Layer?
        let canvas: RenderNodeManager<N>.ThorCanvasNode?
        let contentTexture: RenderTexture?
        let withLayer: Bool
        switch layerRequest {
        case .none:
            layer = nil
            canvas = nil
            contentTexture = nil
            withLayer = false
        case .reuse(let handed):
            guard let made = makeLayer(width: width, height: height, reusing: handed) else { return nil }
            layer = made
            canvas = nil
            contentTexture = nil
            withLayer = true
        case .canvas(let node):
            layer = nil
            canvas = node
            contentTexture = nil
            withLayer = false
        case .texture(let texture):
            layer = nil
            canvas = nil
            contentTexture = texture
            withLayer = false
        }
        // The image the shader samples as `uContent`: the layer's, the canvas
        // node's own, or the texture's. Borrowed in every case — whoever made
        // it owns and frees it.
        let input: (image: VkImage, view: VkImageView)? = layer.map { ($0.node.image, $0.node.imageView) }
            ?? canvas.map { ($0.node.image, $0.node.imageView) }
            ?? contentTexture?.gpuImage.map { ($0.image, $0.view) }
        let canvasReady = PerfTrace.isVerbose ? DispatchTime.now().uptimeNanoseconds : 0
        defer {
            PerfTrace.trace("shader slot \(width)x\(height)\(withLayer ? " +layer" : ""): "
                + "\(PerfTrace.millis(since: started))"
                + (withLayer ? " (canvas \(PerfTrace.millis(from: started, to: canvasReady)))" : ""))
        }
        do {
            // Room for half again as many floats as there are now, so an
            // array that grows a little does not rebuild the slot each time.
            // A module that takes an input has its buffer even while the
            // input packs nothing: an empty list is a list of no elements,
            // not a shader with no binding 3.
            let capacity = argumentFloats == 0 && !request.stages.takesInput
                ? 0 : max(256, argumentFloats * 3 / 2)
            // What the slot runs: a compute entry point, or a vertex +
            // fragment pair — read before any GPU object is made, so a module
            // that has neither leaves nothing to clean up.
            let stages = request.stages
            let words = request.words
            guard stages.isGraphics || stages.compute != nil else {
                throw ShaderError.compileFailed(
                    "the module has neither a compute entry point nor a vertex + fragment pair"
                )
            }
            let backend: Backend
            let context: N.Context
            if let entryPoint = stages.compute, !stages.isGraphics {
                let image = try makeImage(width: width, height: height, usage: .storage)
                // Borrowed, as the node's contract says: the layer's node, the
                // canvas's, or the texture's owns the image and frees it. The
                // content comes first so binding 2 is written before 4 and up.
                let inputs = (input.map { [ShaderImageInput.content($0.view)] } ?? []) + textureInputs
                let node = ComputeShaderNode<N>(
                    width: UInt32(width),
                    height: UInt32(height),
                    image: image.image,
                    imageView: image.view,
                    memory: image.memory,
                    inputs: inputs
                )
                let pipeline = try ShaderPipeline(
                    engine: engine,
                    imageView: image.view,
                    inputs: inputs,
                    spirv: words,
                    entryPoint: entryPoint,
                    argumentCapacity: capacity,
                    argumentBytes: argumentBytes
                )
                node.computePipeline = pipeline.pipeline
                node.computeLayout = pipeline.pipelineLayout
                node.computeDescriptorSet = pipeline.descriptorSet
                node.dirty = true
                backend = .compute(node, pipeline)
                context = .compute(node)
            } else if let vertex = stages.vertex, let fragment = stages.fragment {
                let draw = request.draw
                let pass = try colorPass()
                let image = try makeImage(width: width, height: height, usage: .colorAttachment)
                let node = try VertFragShaderNode<N>(
                    width: UInt32(width),
                    height: UInt32(height),
                    image: image.image,
                    imageView: image.view,
                    memory: image.memory,
                    pass: pass,
                    vertexCount: UInt32(draw.vertices),
                    instanceCount: UInt32(draw.instances)
                )
                let pipeline: VertexShaderPipeline
                do {
                    pipeline = try VertexShaderPipeline(
                        engine: engine,
                        renderPass: pass.renderPass!,
                        inputs: (input.map { [ShaderImageInput.content($0.view)] } ?? []) + textureInputs,
                        spirv: words,
                        vertexEntryPoint: vertex,
                        fragmentEntryPoint: fragment,
                        argumentCapacity: capacity,
                        argumentBytes: argumentBytes
                    )
                } catch {
                    node.destroyResources(engine.renderDevice)
                    throw error
                }
                node.pipeline = pipeline.pipeline
                node.pipelineLayout = pipeline.pipelineLayout
                node.descriptorSet = pipeline.descriptorSet
                node.dirty = true
                backend = .graphics(node, pipeline)
                context = .vertexShader(node)
            } else {
                // The guard above let through only modules with one or the other.
                return nil
            }

            let container = N(
                id: Int.random(in: Int.min...Int.max),
                context: context
            )
            container.observeContext()
            // After the layer's canvas node, so the engine draws the canvas
            // before the shader samples it.
            renderNodes.list.append(container)

            return Slot(
                backend: backend,
                container: container,
                layer: layer,
                canvas: canvas,
                contentTexture: contentTexture,
                inputs: (input.map { [ShaderImageInput.content($0.view)] } ?? []) + textureInputs,
                width: width,
                height: height,
                request: request,
                textures: textures
            )
        } catch {
            nucleantLogError("NucleantUI: shader node build (\(width)x\(height)) failed: \(error)\n")
            if let layer {
                renderNodes.list.remove(id: layer.container.id)
                recycle(layer)
            }
            return nil
        }
    }

    /// The canvas half of a `.shader` slot: a canvas node the size of the
    /// view, in the engine's list so it is drawn each frame its content
    /// changed, but never composited — `compositesToWindow` is what keeps its
    /// image off the swapchain and its size off the window's.
    ///
    /// `reusing` (or a spare from the shared pool) is retargeted in place
    /// rather than rebuilt: the canvas keeps its renderer, gets a new image
    /// at the new size, and its slot keeps its identity in the engine.
    private func makeLayer(width: Int, height: Int, reusing handed: Layer?) -> Layer? {
        let acquired = renderNodes.acquire(width: width, height: height, reusing: handed)
        guard let layer = acquired else {
            return nil
        }
        layer.container.compositesToWindow = false
        return layer
    }

    /// Free one retired slot. The caller has already detached it from the
    /// engine and drained the device.
    ///
    /// The pipeline goes first: its descriptor set points at the node's image
    /// view, so nothing references the image by the time it is freed.
    /// `engine.remove(id:)` is deliberately *not* used — it frees the node's
    /// resources itself, and the slot is no longer in `engine.nodes` for it to
    /// find anyway.
    private func destroy(_ slot: Slot) {
        switch slot.backend {
        case .compute(let node, let pipeline):
            node.computePipeline = nil
            node.computeLayout = nil
            node.computeDescriptorSet = nil
            pipeline.destroy()
            node.destroyResources(engine.renderDevice)
        case .graphics(let node, let pipeline):
            node.pipeline = nil
            node.pipelineLayout = nil
            node.descriptorSet = nil
            pipeline.destroy()
            node.destroyResources(engine.renderDevice)
        }
        if let layer = slot.layer {
            recycle(layer)
        }
    }

    /// The render pass every vertex + fragment slot draws with — one per
    /// registry, made on first use; the format never varies.
    private var sharedColorPass: ColorAttachmentPass?

    private func colorPass() throws -> ColorAttachmentPass {
        if let sharedColorPass { return sharedColorPass }
        let pass = try ColorAttachmentPass(device: engine.device)
        sharedColorPass = pass
        return pass
    }

    /// How a slot's image is written.
    enum ImageUsage {
        /// By a compute dispatch: `STORAGE`, left in GENERAL.
        case storage
        /// By a render pass: `COLOR_ATTACHMENT`, left in UNDEFINED for the
        /// pass to take from.
        case colorAttachment
    }

    /// Hand a canvas that is no longer in use back to the shared pool,
    /// emptied of its paints; past the pool's limit it is freed.
    private func recycle(_ layer: Layer) {
        renderNodes.recycle(layer)
    }

    /// The image a slot's shader writes and the composite samples.
    ///
    /// `VulkanCore.createStorageImage` does much of this, but it is a method on
    /// the `VulkanCore` bootstrap class rather than on `VulkanContext`, so it
    /// isn't reachable from the render engine. RGBA8 rather than BGRA8: storage
    /// support for it is universal, and the composite samples through a view so
    /// the channel order never has to match the swapchain's.
    func makeImage(
        width: Int,
        height: Int,
        usage: ImageUsage
    ) throws -> (image: VkImage, view: VkImageView, memory: VkDeviceMemory) {
        var info = VkImageCreateInfo()
        info.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
        info.imageType = VK_IMAGE_TYPE_2D
        info.format = VK_FORMAT_R8G8B8A8_UNORM
        info.extent = VkExtent3D(width: UInt32(width), height: UInt32(height), depth: 1)
        info.mipLevels = 1
        info.arrayLayers = 1
        info.samples = VK_SAMPLE_COUNT_1_BIT
        info.tiling = VK_IMAGE_TILING_OPTIMAL
        // `TRANSFER_SRC` on every slot image, not just the ones read back
        // today: it costs nothing at creation, and without it a
        // shader-written image cannot be copied out at all — which is what
        // `tex.image()` and the texture-vs-`renderImage` test do.
        let readable = VK_IMAGE_USAGE_TRANSFER_SRC_BIT.rawValue
        switch usage {
        case .storage:
            info.usage = VkImageUsageFlags(
                VK_IMAGE_USAGE_STORAGE_BIT.rawValue | VK_IMAGE_USAGE_SAMPLED_BIT.rawValue | readable
            )
        case .colorAttachment:
            info.usage = VkImageUsageFlags(
                VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT.rawValue | VK_IMAGE_USAGE_SAMPLED_BIT.rawValue | readable
            )
        }
        info.sharingMode = VK_SHARING_MODE_EXCLUSIVE
        info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED

        var image: VkImage?
        guard vkCreateImage(engine.device, &info, nil, &image) == VK_SUCCESS, let image else {
            throw ShaderError.vulkan("vkCreateImage")
        }

        var requirements = VkMemoryRequirements()
        vkGetImageMemoryRequirements(engine.device, image, &requirements)

        var allocation = VkMemoryAllocateInfo()
        allocation.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
        allocation.allocationSize = requirements.size
        allocation.memoryTypeIndex = engine.findMemoryType(
            typeFilter: requirements.memoryTypeBits,
            properties: VkMemoryPropertyFlags(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT.rawValue)
        )

        var memory: VkDeviceMemory?
        guard vkAllocateMemory(engine.device, &allocation, nil, &memory) == VK_SUCCESS,
              let memory
        else {
            vkDestroyImage(engine.device, image, nil)
            throw ShaderError.vulkan("vkAllocateMemory")
        }
        vkBindImageMemory(engine.device, image, memory, 0)

        var viewInfo = VkImageViewCreateInfo()
        viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
        viewInfo.image = image
        viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D
        viewInfo.format = VK_FORMAT_R8G8B8A8_UNORM
        viewInfo.subresourceRange = VkImageSubresourceRange(
            aspectMask: VkImageAspectFlags(VK_IMAGE_ASPECT_COLOR_BIT.rawValue),
            baseMipLevel: 0, levelCount: 1, baseArrayLayer: 0, layerCount: 1
        )

        var view: VkImageView?
        guard vkCreateImageView(engine.device, &viewInfo, nil, &view) == VK_SUCCESS,
              let view
        else {
            vkFreeMemory(engine.device, memory, nil)
            vkDestroyImage(engine.device, image, nil)
            throw ShaderError.vulkan("vkCreateImageView")
        }

        // UNDEFINED → GENERAL once, so the very first dispatch has somewhere
        // valid to write. `ComputeShaderNode.update` starts its barrier from
        // its tracked layout, which the node initialises to GENERAL. A colour
        // attachment needs no transition: its render pass starts from
        // UNDEFINED and clears.
        guard usage == .storage else { return (image, view, memory) }
        engine.renderDevice.oneTimeSubmit { cmd in
            engineImageBarrier(
                cmd,
                image: image,
                srcLayout: VK_IMAGE_LAYOUT_UNDEFINED,
                srcAccess: 0,
                srcStage: VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                dstLayout: VK_IMAGE_LAYOUT_GENERAL,
                dstAccess: VkAccessFlags(VK_ACCESS_SHADER_WRITE_BIT.rawValue),
                dstStage: VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
            )
        }

        return (image, view, memory)
    }
}
