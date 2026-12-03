//
//  OffscreenRender.swift
//  NucleantUI
//
//  One view tree driven with no window: built, laid out at a given size, and
//  placed into a display list. What `RenderTexture` and `renderImage` both
//  stand on.
//
//  The tree is placed under a registry of its own when it is given one — a
//  `RenderTexture`'s, on a window's GPU — and then a `Shader`, a `.shader`
//  effect, a `TextureView`, a `ThorCanvas` or a shown texture inside claims
//  its slot or node there, exactly as in a window's pass. Given none
//  (`renderImage`, or a texture before any window is up) those draw nothing,
//  and the list is everything there is.
//
//  This is the only place a tree runs outside `ViewHost`, and it is
//  deliberately a *snapshot* rather than a second live host. It renders from
//  inside a window's pass, where `ShaderHost.current`, the registry of the
//  pass being laid out, is the window's: a live tree would nest a pass inside
//  a pass. And a live tree needs a host to take its writes from
//  `Invalidator.shared`, which files every write under the tree it was made
//  in. So an offscreen tree renders when it is asked to and at no other time,
//  and its paths are rooted at `rootIndex` — a slot no window tree can
//  produce — so that nothing it reads files work no one would take.
//
//  What it keeps across renders is the tree itself: the same records, so a second render reuses the views that are equivalent and the
//  `@State` inside them keeps its value. What it does not do is re-run for
//  that state. See `RenderTexture` for what that means in practice.
//

@MainActor
final class OffscreenRender {

    /// The root slot every offscreen path starts at. `Int.min` because a
    /// window tree's paths are built from child indices (0, 1, 2 …) and can
    /// never reach it: `@State` keys cannot collide with a window's, and
    /// `Invalidator` drops a dirty path that starts here (see its
    /// `invalidate(owner:)`).
    static let rootIndex = Int.min

    /// Everything a build pass needs, kept for the life of the tree rather
    /// than per render — this is what makes a re-render a rebuild of the same
    /// tree instead of a fresh one.
    private let effects = EffectQueue()
    private let animations = AnimationStore()
    private let records = RebuildRecords()

    /// What the tree inherits. The display scale belongs to whoever is
    /// rendering — a texture's own scale, not the window's.
    var environment: EnvironmentValues

    init(environment: EnvironmentValues = EnvironmentValues()) {
        self.environment = environment
        // A snapshot has no frames after this one: a view is in it or not,
        // never on its way.
        animations.runsTransitions = false
    }

    /// Build `view`, lay it out at `size` points, and place it — the display
    /// list in the tree's own coordinates, its origin at (0, 0).
    ///
    /// `registry` is the registry of this pass (`ShaderHost.current` for the
    /// walk): what a `Shader`, a `.shader` effect, a `TextureView`, a
    /// `ThorCanvas` or a shown texture inside claims its slot or node from,
    /// at its frame in the tree's own coordinates. The list returned is then
    /// what is left for the canvas under those nodes; what the tree paints
    /// over one of them has left it for a node of its own, as it leaves a
    /// window's canvas. With no registry they have nothing to reach for and
    /// draw nothing.
    ///
    /// Drawing groups and the automatic per-view nodes are flattened either
    /// way (`flattensRenderNodes`): a `.drawingGroup()` inside draws into
    /// this list rather than claiming a node of its own.
    func list<Content: View>(
        of view: Content,
        size: Size,
        registry: ShaderSlotRegistry<NucleantRenderNode>? = nil
    ) -> DisplayList {
        guard size.width > 0, size.height > 0 else { return DisplayList() }

        // Saved and restored rather than set and cleared: a render queued to
        // `endPass` runs with the window's own globals already down, but a
        // texture rendered from inside another texture's content would nest,
        // and this is what keeps that honest.
        let outerAnimations = AnimationStore.current
        let outerHost = ShaderHost.current
        AnimationStore.current = animations
        ShaderHost.current = registry
        registry?.beginPass(windowSize: size)
        defer {
            AnimationStore.current = outerAnimations
            ShaderHost.current = outerHost
            // After the registry of the walk is put back, as a window ends
            // its pass: a texture rendered from inside this tree draws now,
            // in a pass of its own.
            registry?.endPass()
        }

        animations.beginFrame()
        animations.beginPass(transaction: nil, isCommit: true)

        records.beginRebuild()
        var context = BuildContext(
            environment: environment,
            effects: effects,
            animations: animations,
            records: records
        )
        context.move(to: [Self.rootIndex])
        let node = buildNode(view, &context)
        releaseDeparted()

        var draw = DrawContext()
        // The list is the texture: a drawing group inside draws into it.
        draw.flattensRenderNodes = true
        var list = DisplayList()
        node.place(
            in: Rect(origin: .zero, size: size),
            proposal: ProposedSize(size),
            context: draw,
            into: &list
        )
        // Whatever the tree paints over a node placed before it leaves the
        // canvas for a node of its own, composited after that one.
        registry?.boundaries.endRootFrame(&list)
        animations.endPass()
        // `effects` is deliberately not drained: there is no appearance to
        // report. An `onAppear` body is for a view that is on screen and
        // routinely writes state — running it here would dirty the window's
        // frame for a tree the window cannot see.
        return list
    }

    /// Let go of what a render did not put back — the same bookkeeping
    /// `ViewHost` does after a rebuild, so a texture whose content changed
    /// shape does not keep the old subtree's reader registrations alive.
    /// Its state went with its positions.
    private func releaseDeparted() {
        let departed = records.endRebuild()
        guard !departed.isEmpty else { return }
        let paths = Set(departed.entries.map { $0.0 })
        effects.forget(paths: paths, disappearing: departed.disappearing)
        animations.forget(exits: departed.exits)
    }
}
