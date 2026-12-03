//
//  RenderNodeList.swift
//  NucleantUI
//
//  The list a registry's render nodes are in: drawn in its order each frame,
//  and composited in its order, later on top, onto whatever the list is for.
//
//  There are two things a tree is drawn onto. A window's is the swapchain, and
//  its list is the engine's own (`VulkanRenderEngine.nodes`), which the engine
//  draws and composites. A `RenderTexture`'s is the texture's image, and its
//  list is kept here: `RenderTextureTarget` draws and composites it. Every
//  node manager files its nodes through this, so a `Shader`, a `.shader`
//  layer or a `TextureView` is the same code in a texture as in a window.
//

import NucleantVulkan

@MainActor
final class RenderNodeList<N: NucleantContainerNode> {

    private unowned let engine: VulkanRenderEngine<N>

    /// A texture's nodes. `nil` for a window's list, which is the engine's.
    private var held: [N]?

    /// The window's list: the engine's own.
    init(windowOf engine: VulkanRenderEngine<N>) {
        self.engine = engine
        self.held = nil
    }

    /// A list of its own, for a tree drawn into a texture. The engine never
    /// sees these nodes: whoever holds the list draws and composites them.
    init(textureOn engine: VulkanRenderEngine<N>) {
        self.engine = engine
        self.held = []
    }

    /// The nodes, in the order they are drawn and composited.
    var nodes: [N] {
        get { held ?? engine.nodes }
        set {
            if held != nil {
                held = newValue
            } else {
                engine.nodes = newValue
            }
        }
    }

    var isEmpty: Bool { held?.isEmpty ?? engine.nodes.isEmpty }

    func append(_ node: N) {
        if held != nil {
            held?.append(node)
        } else {
            engine.append(node)
        }
    }

    /// Take the node out of the list, which stops it compositing at once, and
    /// drop what was kept against its id. The node itself is its owner's to
    /// free, later, outside any recording.
    func remove(id: Int) {
        if held != nil {
            held?.removeAll { $0.id == id }
        } else {
            engine.nodes.removeAll { $0.id == id }
        }
        invalidateComposite(id: id)
    }

    /// The node at `id` has another image, or none: nothing samples it until
    /// its next update publishes one. A window keeps a descriptor set per
    /// node, dropped here; a texture's target compares the image view it
    /// wrote its set with, and needs no telling.
    func invalidateComposite(id: Int) {
        if held != nil {
            engine.renderDevice.readable.remove(id)
        } else {
            engine.invalidateComposite(id: id)
        }
    }
}
