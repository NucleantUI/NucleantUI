//
//  RenderTextureTarget.swift
//  NucleantUI
//
//  What makes a `RenderTexture` a place a whole view tree can be drawn, the
//  way a window is: a registry and a node list of the texture's own, and a
//  composite of that list into the texture's image.
//
//  A window's picture is not one image. The canvas holds what Skia draws;
//  every `Shader`, `.shader` effect, `TextureView`, `ThorCanvas` and shown
//  texture is a node with an image of its own, and the engine composites
//  them, in paint order, onto the swapchain. A texture's tree is laid out
//  under a registry like the window's (`ShaderSlotRegistry.init(textureIn:)`),
//  so its views claim their slots and nodes the same way — and this is the
//  composite: the texture's canvas first, then each node at its rect, into an
//  image that is the texture's while its tree has nodes.
//
//  A tree with no node in it costs nothing here: the texture's image stays
//  its canvas, and no composite is made.
//
//  The composite is one node in the *window's* list (`RenderTextureNode`
//  with a `draw`). Its update draws the texture's nodes and then composites
//  them, in the device's command buffer for the frame — after the texture's
//  canvas, before anything in the window that shows or samples the texture.
//  So a shader inside a texture animates as one in the window does, with no
//  pass over the texture's tree.
//

import CVulkan
import VulkanCore
import NucleantVulkan

@MainActor
final class RenderTextureTarget<N: NucleantContainerNode> {

    /// The slots and nodes of the texture's tree — the registry of its pass.
    let registry: ShaderSlotRegistry<N>

    /// The texture this draws for. Weak: the texture is the owner.
    weak var texture: RenderTexture?

    private unowned let engine: VulkanRenderEngine<N>
    /// The window's nodes, which the composite is one of.
    private unowned let window: RenderNodeManager<N>
    /// The pass and pipeline every texture's composite draws with.
    private unowned let manager: RenderTextureManager<N>
    /// The texture's canvas: what its tree draws that no node holds, under
    /// every node.
    private let base: RenderNodeManager<N>.CanvasNode

    /// The image's size, in pixels: the texture's.
    let width: Int
    let height: Int

    /// The image the nodes are composited into, the framebuffer over it, and
    /// the node in the window's list that draws it.
    private struct Composite {
        let image: VkImage
        let view: VkImageView
        let memory: VkDeviceMemory
        let framebuffer: VkFramebuffer
        let node: RenderTextureNode<N>
        let container: N
    }

    /// Standing while the tree has nodes; `nil` for a tree that has none.
    private var composite: Composite?
    /// The one a pass just did away with, until whoever read its image has
    /// been pointed at the texture's canvas again (`releaseRetired`).
    private var retired: Composite?

    /// A descriptor set per composited node, by container id, with the image
    /// view it was written with: a node that has another image now gets
    /// another set, as a window's composite gives it.
    private var sets: [Int: (set: VkDescriptorSet, view: VkImageView, pool: VkDescriptorPool)] = [:]

    /// How many textures deep this one reads: one more than the deepest
    /// texture with nodes of its own that its tree shows or samples. The
    /// composites are drawn in this order, so each finds what it reads
    /// already drawn this frame.
    var depth = 0

    /// A pass retired nodes that the next frame's tick frees.
    private var owesTick = false

    private var warned = false

    init(
        texture: RenderTexture,
        base: RenderNodeManager<N>.CanvasNode,
        scale: Double,
        window: ShaderSlotRegistry<N>,
        manager: RenderTextureManager<N>,
        engine: VulkanRenderEngine<N>
    ) {
        self.texture = texture
        self.base = base
        self.width = base.width
        self.height = base.height
        self.registry = ShaderSlotRegistry(textureIn: window, scale: scale)
        self.window = window.renderNodes
        self.manager = manager
        self.engine = engine
    }

    // MARK: - What the texture reads

    /// The image the tree is composited into, while it has nodes.
    var image: (image: VkImage, view: VkImageView)? {
        composite.map { ($0.image, $0.view) }
    }

    /// The id the composite is published under (`VulkanRenderDevice.readable`).
    var containerID: Int? { composite?.container.id }

    /// The node in the window's list that draws the composite.
    var container: N? { composite?.container }

    /// The node of the texture's canvas, drawn before the composite.
    var canvasContainer: N { base.container }

    /// Whether this has anything to do in a frame: a composite to draw, or
    /// nodes a pass retired to free.
    var needsTick: Bool { composite != nil || owesTick }

    /// Every other texture this one's tree shows or samples.
    var reads: [RenderTexture] {
        registry.sampledTextures + registry.renderTextures.placedTextures
    }

    // MARK: - The pass

    /// After a pass over the texture's tree: take an image to composite into
    /// if the tree placed nodes and there is none, give it up if it placed
    /// none, and draw again either way. Returns whether the texture has
    /// another image than before — `releaseRetired` follows, once whoever
    /// read the old one reads the new.
    func passDidEnd() -> Bool {
        owesTick = true
        let placed = registry.renderNodes.placedNodesThisPass
        if placed, composite == nil {
            guard let made = makeComposite() else { return false }
            composite = made
            window.list.append(made.container)
            window.stand(made.container, at: depth)
            return true
        }
        if !placed, let standing = composite {
            composite = nil
            retired = standing
            window.list.remove(id: standing.container.id)
            window.endStanding(id: standing.container.id)
            return true
        }
        // The canvas under the nodes was drawn again, or a node moved.
        composite?.container.needsRender = true
        return false
    }

    /// Stand at `depth` among the window's composites (`depth`).
    func stand(at depth: Int) {
        self.depth = depth
        if let composite { window.stand(composite.container, at: depth) }
    }

    /// Free the image a pass gave up. Nothing in flight may still sample it,
    /// so it goes once every frame submitted so far has finished.
    func releaseRetired() {
        guard let retired else { return }
        self.retired = nil
        release(retired)
    }

    /// Take every node out of the tree: the texture is its canvas again.
    /// For content that is not a view tree's — a shader rendered into the
    /// texture (`ShaderProtocol.render(into:)`). Returns whether the
    /// texture's image changed, as `passDidEnd` does.
    func clear() -> Bool {
        guard composite != nil || !registry.renderNodes.list.isEmpty else { return false }
        registry.beginPass(windowSize: Size(
            width: Double(width) / registry.scale,
            height: Double(height) / registry.scale
        ))
        registry.endPass()
        return passDidEnd()
    }

    // MARK: - The frame

    /// The texture's part of a frame: its shaders' clocks and changed
    /// inputs, as the window's get theirs. Returns whether the composite
    /// draws this frame — a node of the tree has something new, or the tree
    /// was passed over.
    func tick(_ delta: Double, pointer: Point) -> Bool {
        owesTick = false
        // What this tree reads may have drawn — earlier this frame, when it
        // is a texture standing before this one.
        registry.noteTextureRenders()
        registry.tick(delta, pointer: pointer)
        guard let composite else { return false }
        if !composite.container.needsRender {
            guard registry.renderNodes.list.nodes.contains(where: { $0.needsRender }) else { return false }
            composite.container.needsRender = true
        }
        return true
    }

    /// Draw the tree's nodes, then composite them over the canvas into the
    /// image: what a window's frame does with its own list and its
    /// swapchain. Called from the composite node's update, in the device's
    /// command buffer for the frame.
    private func record(_ device: VulkanRenderDevice<N>, _ cmd: VkCommandBuffer) -> Bool {
        guard let composite, let shared = manager.compositeResources() else { return false }
        let nodes = registry.renderNodes.list.nodes
        // In list order, as the engine updates a window's: a `.shader`
        // layer's canvas before the shader sampling it, the painter before
        // the images copied out of it.
        for node in nodes {
            node.update(device: device, cmd: cmd)
        }

        shared.pass.begin(cmd, framebuffer: composite.framebuffer, width: width, height: height)
        shared.pipeline.bind(commandBuffer: cmd)
        var used: Set<Int> = []
        var area: (viewport: VkViewport, scissor: VkRect2D)?
        func draw(id: Int, view: VkImageView, rect: SIMD4<Double>?, clip: SIMD4<Double>?) {
            guard let nodeArea = Self.compositeArea(rect: rect, clip: clip, width: width, height: height),
                  let set = descriptorSet(id: id, view: view, pipeline: shared.pipeline)
            else { return }
            used.insert(id)
            if area.map({ !Self.sameArea($0, nodeArea) }) ?? true {
                shared.pipeline.setArea(commandBuffer: cmd, viewport: nodeArea.viewport, scissor: nodeArea.scissor)
                area = nodeArea
            }
            shared.pipeline.draw(commandBuffer: cmd, descriptorSet: set)
        }
        // The canvas is the window's node, drawn before this one; it fills
        // the image, as a window's canvas fills the window.
        if device.readable.contains(base.container.id) {
            draw(id: base.container.id, view: base.node.imageView, rect: nil, clip: nil)
        }
        for node in nodes {
            // As in a window: a node with no image to composite is a canvas
            // behind another node, and one not published has drawn nothing.
            guard let view = node.getImageView(), device.readable.contains(node.id) else { continue }
            draw(id: node.id, view: view, rect: node.compositeRect, clip: node.compositeScissor)
        }
        vkCmdEndRenderPass(cmd)

        // The sets of nodes that have left the tree.
        if sets.count > used.count {
            for (id, cached) in sets where !used.contains(id) {
                releasePool(cached.pool)
                sets[id] = nil
            }
        }
        return true
    }

    /// The set sampling `view`, for the node at `id`. A node whose image was
    /// swapped — a resize, a texture with another image — gets a new one: the
    /// old may be bound in a frame still in flight.
    private func descriptorSet(id: Int, view: VkImageView, pipeline: CompositePipeline) -> VkDescriptorSet? {
        if let cached = sets[id] {
            if cached.view == view { return cached.set }
            releasePool(cached.pool)
            sets[id] = nil
        }
        guard let allocated = try? pipeline.allocateNodeDescriptorSet() else { return nil }
        pipeline.updateDescriptorSet(allocated.set, imageViews: [view])
        sets[id] = (allocated.set, view, allocated.pool)
        return allocated.set
    }

    private func releasePool(_ pool: VkDescriptorPool) {
        let device = engine.device
        engine.renderDevice.releaseAfterInFlightWork { vkDestroyDescriptorPool(device, pool, nil) }
    }

    // MARK: - Where a node composites

    /// Where a node composites in an image `width × height`, or `nil` when
    /// it covers no pixel of it — the rule a window's composite follows for
    /// its swapchain. A node with a rect draws into that part of the image;
    /// one without fills it. A clip narrows the scissor only, so the node's
    /// image stays mapped to its whole rect and is cut rather than squeezed.
    static func compositeArea(
        rect: SIMD4<Double>?,
        clip: SIMD4<Double>?,
        width: Int,
        height: Int
    ) -> (viewport: VkViewport, scissor: VkRect2D)? {
        let viewport: VkViewport
        var scissor: VkRect2D
        if let rect, rect.z > 0, rect.w > 0 {
            viewport = VkViewport(
                x: Float(rect.x), y: Float(rect.y),
                width: Float(rect.z), height: Float(rect.w),
                minDepth: 0, maxDepth: 1
            )
            scissor = clamped(x: rect.x, y: rect.y, width: rect.z, height: rect.w, to: width, height)
        } else {
            viewport = VkViewport(x: 0, y: 0, width: Float(width), height: Float(height), minDepth: 0, maxDepth: 1)
            scissor = VkRect2D(
                offset: VkOffset2D(x: 0, y: 0),
                extent: VkExtent2D(width: UInt32(width), height: UInt32(height))
            )
        }
        if let clip {
            scissor = clamped(x: clip.x, y: clip.y, width: clip.z, height: clip.w, to: width, height)
        }
        guard scissor.extent.width > 0, scissor.extent.height > 0 else { return nil }
        // A pixel is drawn when its centre is inside the viewport, so one
        // lying wholly outside the scissor reaches none of them.
        let minX = Float(scissor.offset.x), maxX = minX + Float(scissor.extent.width)
        let minY = Float(scissor.offset.y), maxY = minY + Float(scissor.extent.height)
        guard viewport.x < maxX, viewport.x + viewport.width > minX,
              viewport.y < maxY, viewport.y + viewport.height > minY
        else { return nil }
        return (viewport, scissor)
    }

    /// A rect cut to the image. Vulkan rejects a negative scissor offset and
    /// one running past the framebuffer; what is left of a rect wholly
    /// outside is an empty one.
    private static func clamped(
        x: Double, y: Double, width: Double, height: Double,
        to imageWidth: Int, _ imageHeight: Int
    ) -> VkRect2D {
        let minX = max(0.0, x)
        let minY = max(0.0, y)
        let maxX = min(Double(imageWidth), x + width)
        let maxY = min(Double(imageHeight), y + height)
        let clampedWidth = max(0, maxX - minX), clampedHeight = max(0, maxY - minY)
        guard clampedWidth > 0, clampedHeight > 0 else {
            return VkRect2D(offset: VkOffset2D(x: 0, y: 0), extent: VkExtent2D(width: 0, height: 0))
        }
        return VkRect2D(
            offset: VkOffset2D(x: Int32(minX), y: Int32(minY)),
            extent: VkExtent2D(width: UInt32(clampedWidth), height: UInt32(clampedHeight))
        )
    }

    private static func sameArea(
        _ a: (viewport: VkViewport, scissor: VkRect2D),
        _ b: (viewport: VkViewport, scissor: VkRect2D)
    ) -> Bool {
        a.viewport.x == b.viewport.x && a.viewport.y == b.viewport.y
            && a.viewport.width == b.viewport.width && a.viewport.height == b.viewport.height
            && a.scissor.offset.x == b.scissor.offset.x && a.scissor.offset.y == b.scissor.offset.y
            && a.scissor.extent.width == b.scissor.extent.width
            && a.scissor.extent.height == b.scissor.extent.height
    }

    // MARK: - Building and freeing

    /// The image, its framebuffer and the node that draws it. RGBA8, as a
    /// texture's canvas is, so the texture reads back the same either way.
    private func makeComposite() -> Composite? {
        guard let shared = manager.compositeResources() else { return nil }
        do {
            let image = try registry.makeImage(width: width, height: height, usage: .colorAttachment)
            let framebuffer: VkFramebuffer
            do {
                framebuffer = try shared.pass.makeFramebuffer(imageView: image.view, width: width, height: height)
            } catch {
                vkDestroyImageView(engine.device, image.view, nil)
                vkDestroyImage(engine.device, image.image, nil)
                vkFreeMemory(engine.device, image.memory, nil)
                throw error
            }
            let node = RenderTextureNode<N>(
                width: UInt32(width),
                height: UInt32(height),
                image: image.image,
                imageView: image.view
            )
            node.draw = { [weak self] device, cmd in
                self?.record(device, cmd) ?? false
            }
            let container = N(id: Int.random(in: Int.min...Int.max), context: .renderTexture(node))
            container.observeContext()
            // Shown through the texture's placements and samplers, never as
            // a node of the window's own.
            container.compositesToWindow = false
            return Composite(
                image: image.image,
                view: image.view,
                memory: image.memory,
                framebuffer: framebuffer,
                node: node,
                container: container
            )
        } catch {
            if !warned {
                warned = true
                nucleantLogError(
                    "NucleantUI: render texture composite (\(width)x\(height)) failed: \(error) — "
                    + "the shaders and nodes inside it are not drawn\n"
                )
            }
            return nil
        }
    }

    private func release(_ composite: Composite) {
        composite.node.draw = nil
        for cached in sets.values { releasePool(cached.pool) }
        sets.removeAll()
        let device = engine.device
        engine.renderDevice.releaseAfterInFlightWork {
            vkDestroyFramebuffer(device, composite.framebuffer, nil)
            vkDestroyImageView(device, composite.view, nil)
            vkDestroyImage(device, composite.image, nil)
            vkFreeMemory(device, composite.memory, nil)
        }
    }

    /// The texture is gone, or its window is: every node of the tree, and
    /// the composite.
    func destroy() {
        registry.destroyAll()
        if let standing = composite {
            composite = nil
            window.list.remove(id: standing.container.id)
            window.endStanding(id: standing.container.id)
            release(standing)
        }
        releaseRetired()
    }
}
