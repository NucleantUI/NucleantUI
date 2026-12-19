//
//  ViewHost.swift
//  NucleantUI
//
//  Owns one view tree: builds it, lays it out, hands the display list to the
//  renderer, and routes input into it. Everything here is platform-free — the
//  window feeds it sizes and events and asks it whether anything changed.
//

import Foundation
import Dispatch
import NucleantWindow

@MainActor
public final class ViewHost {

    private let root: AnyView

    private let effects = EffectQueue()
    private let animations = AnimationStore()

    /// The laid-out tree from the last build. Hit testing reads the frames it
    /// carries, so it outlives the build that produced it.
    private var rootNode: ViewNode?

    /// Values every view inherits — seeded by the window (display scale) and
    /// by whatever defaults the app sets.
    public var environment = EnvironmentValues()

    /// The window's content size in points.
    public private(set) var size: Size = .zero

    /// Where the display list goes. `nil` until the window's canvas
    /// exists, which is after the first `on_size` on some platforms.
    public var renderer: DisplayRenderer? {
        didSet { needsWindowRedraw = true }
    }

    /// GPU slots for `Shader` views — and the per-view render nodes — if the
    /// window has an engine yet.
    var shaderSlots: ShaderSlotRegistry<NucleantRenderNode>?

    /// What the window canvas holds. A pass whose list comes out identical
    /// — a change that landed entirely inside a per-view node — leaves the
    /// canvas alone: nothing redrawn, nothing rasterized.
    private(set) var windowContent: DisplayList?

    /// The canvas must be painted whatever the list says: it is new, or a
    /// new target after a resize, or the host was told to start over.
    private var needsWindowRedraw = true

    /// What the overlay slot (popovers, the context menu) drew this pass,
    /// composited as the topmost render node along with the drag preview.
    private let overlay = OverlayCapture()

    /// Everything needed to rebuild any single view in place.
    private let records = RebuildRecords()

    /// Forces the next `update()` to rebuild from the root.
    private var needsFullRebuild = true

    /// Which of the content's own sizes each pass that builds measures — set
    /// by the window from its scene's sizing. Nothing is measured that no
    /// limit is made of.
    var measuredContentSizes: ContentSizeLimits.Measurements = [] {
        didSet { needsFullRebuild = true }
    }

    /// The content's sizes as last measured.
    public private(set) var contentSizeLimits = ContentSizeLimits()

    /// Told after a pass whose measurement changed `contentSizeLimits`.
    var onContentSizeLimitsChange: ((ContentSizeLimits) -> Void)?

    /// Whether the views want the system's status bar: what
    /// `.statusBarHidden(_:)` and `.toolbarVisibility(_:for: .statusBar)`
    /// asked, as it reached the root. `.automatic` when nothing asked.
    public private(set) var statusBarVisibility = Visibility.automatic

    /// Whether the views want the system's persistent overlays (the Home
    /// indicator on iOS, the navigation bar on Android): what
    /// `.persistentSystemOverlays(_:)` asked, as it reached the root.
    /// `.automatic` when nothing asked.
    public private(set) var persistentSystemOverlays = Visibility.automatic

    /// Told after a pass that changed `statusBarVisibility` or
    /// `persistentSystemOverlays`.
    var onSystemBarsChange: (() -> Void)?

    /// A press in flight, from its pointer going down to its release. Held
    /// rather than re-hit-tested on release, so dragging off a button reaches
    /// the button that was actually pressed — and so a drag keeps reporting
    /// to its own view after the pointer has left it.
    private struct PressedGesture {
        var hit: HitResult
        /// Where it began, in the gesture view's own space.
        var start: Point
        /// Whether the pointer has moved far enough for a drag to start reporting.
        var passedThreshold: Bool
    }

    /// The presses in flight, by pointer id — every finger on a touch host
    /// gets its own; a mouse is always pointer 0.
    private var gestures: [Int: PressedGesture] = [:]

    /// The pointer that scrolls, drags a `.draggable` or holds for a context
    /// menu: the first one down. Later fingers only press and drag-gesture.
    private var primaryPointer: Int?

    /// The last primary pointer position, in view coordinates — scroll events
    /// carry a delta but no location on macOS.
    private var pointerLocation: Point = .zero

    /// The drag in flight, once a press on a `.draggable` has moved far
    /// enough (or, with a finger that could scroll instead, been held).
    private var dragSession: DragSession?

    /// The innermost `.draggable` under the press in flight — found on the
    /// way down, separately from the pointer target, so a card is draggable
    /// by the button on it as well as by its margins.
    private var dragSourceHit: Hit<DragSource>?

    /// Bumped on every press and release, so a hold timer can tell whether
    /// the press it was started for is still the one in flight.
    private var pressSerial = 0

    /// How long a finger rests on a draggable inside a scroll view before
    /// it is dragging rather than about to scroll — UIKit's figure.
    private static let dragHoldDelay = 0.5

    /// The tree is unchanged but must be painted again — the drag preview
    /// moved. Placement only; nothing is rebuilt.
    private var needsRepaint = false

    /// The context menu on screen: where it was opened and what it holds.
    /// Built into the tree's overlay slot on the next rebuild.
    private var contextMenu: (anchor: Point, controller: ContextMenuController)?

    /// The popovers on screen (`.popover(isPresented:content:)`): the
    /// modifiers keep the list in step with their bindings, the overlay
    /// slot draws from it.
    private let popoverPresenter = PopoverPresenter()

    /// The sheets and full-screen covers on screen (`.sheet`,
    /// `.fullScreenCover`): the modifiers keep the stack in step with
    /// their bindings, the overlay draws it, and the views under it take
    /// no input meanwhile.
    private let presentationPresenter = PresentationPresenter()

    /// The sheet whose card the press in flight went down on — its drag,
    /// if the press turns out to be one (`SheetInteraction`).
    private var sheetDragCandidate: SheetInteraction?
    /// The sheet the press in flight is dragging.
    private var sheetDrag: SheetInteraction?

    /// The innermost `.contextMenu` under the press in flight, for a touch
    /// host where a held press opens it.
    private var contextMenuHit: Hit<ContextMenuSource>?

    /// Whether a press held still opens the context menu under it — on for
    /// touch hosts, which have no right button.
    public var opensContextMenuOnLongPress = false

    /// The `.onHover` node the pointer is over, while no button is down.
    /// Compared by path, as a drop target is — the `true` it was told
    /// usually rebuilt it.
    private var hovered: Hit<HoverTarget>?

    /// The `TextureView` the pointer is over, while no button is down — told
    /// every move, and told when the pointer leaves it.
    private var textureHovered: Hit<TextureInputTarget>?

    /// The view keys go to — a `TextField`, a `TextureView` — known by its
    /// position: the last one pressed. A press anywhere else takes the keys
    /// away.
    private var focused: PositionHandle?

    /// The frame of the control most recently released — where a `Menu`
    /// pressed as a button opens its items.
    private var lastReleasedFrame: Rect?

    /// Whether a moving pointer scrolls the `ScrollView` under it. On for
    /// touch hosts, where a finger is the only way to scroll; off for a mouse,
    /// which scrolls with its wheel and drags only what asks for drags.
    public var scrollsOnDrag = false

    /// Whether the platform shows a keyboard on screen while a view that
    /// takes text has the keys — what a finger scrolling a scroll view
    /// puts away by taking them (`.scrollDismissesKeyboard`). Off where the
    /// keyboard is one you type on, which a scroll never takes the keys
    /// from.
    public var hasSoftKeyboard = false

    /// Whether the press in flight, on a scroll view's content with the
    /// on-screen keyboard up, takes the keys from the text field only once
    /// it lifts without having scrolled: a press elsewhere takes them as it
    /// goes down, but a scroll leaves the keyboard to the scroll view
    /// (`.scrollDismissesKeyboard`).
    private var clearsFocusOnLift = false

    /// The innermost scrollable node under the touch that is in flight, and
    /// whether that touch has turned into a scroll.
    private var scrollTarget: HitResult?
    private var isScrolling = false
    private var touchStart: Point = .zero

    /// The scroll targets under the touch in flight, innermost first — the
    /// one the touch scrolls is picked from them by the way it moves — and
    /// the one it scrolls, once it does.
    private var scrollChain: [HitTarget] = []
    private var activeScroll: HitTarget?

    /// The scroll view the touch in flight went down on, tracking it until
    /// it scrolls one or lifts.
    private var trackedScroller: Scroller?

    /// Whether the touch in flight went down on a scroll view moving on its
    /// own and stopped it — a press that is no tap, whatever follows.
    private var caughtScroll = false

    /// How far a finger travels before it is a scroll rather than a tap that
    /// wobbled. A drag-taking view (a fader) is never pre-empted by this; a
    /// press-only one (a button) is released without its tap once the finger
    /// is clearly scrolling, as UIKit does.
    private static let scrollSlop = 10.0

    /// The gestures attached with `.gesture` and its kin, and how they
    /// compete with each other and with the presses above.
    private let arena = GestureArena()

    /// Keys down now, by key code — a key down for one already here is a
    /// repeat.
    private var heldKeys: Set<UInt16> = []

    /// The write count of each focus state as the host last left it, so a
    /// write from a view (`focused = .email`) can be told from the host's.
    private var focusVersions: [ObjectIdentifier: UInt32] = [:]

    public init<Root: View>(root: Root) {
        self.root = AnyView(root)
        environment.menuPresenter = MenuPresenter { [weak self] items in
            self?.presentMenu(items)
        }
        environment.popoverPresenter = popoverPresenter
        environment.presentationPresenter = presentationPresenter
        // The view that had the keys is under what was just presented.
        presentationPresenter.onPresent = { [weak self] in
            self?.clearFocus()
        }
        arena.cancelPress = { [weak self] pointer, point in
            self?.cancelPress(pointer, at: point)
        }
        arena.didClaim = { [weak self] pointers in
            self?.gestureClaimed(pointers)
        }
    }

    // MARK: - Size

    public func setSize(_ size: Size) {
        guard size != self.size else { return }
        self.size = size
        // Every frame in the tree is derived from this, so layout has to run
        // from the root. The *views* are unchanged, though, so the rebuild
        // that starts there mostly reuses what is standing and re-places it.
        needsFullRebuild = true
        needsWindowRedraw = true
    }

    // MARK: - Safe area

    /// What the platform keeps clear at the window's edges — on iOS the
    /// status bar, the sensor housing, the home indicator and the rounded
    /// corners, on Android the system bars and the display cutout: the root
    /// view is laid out inside it, as the `.container` safe area.
    private(set) var containerSafeAreaInsets = EdgeInsets()

    /// The window's edges now keep `insets` clear: lay the tree out again
    /// inside them.
    func setSafeAreaInsets(_ insets: EdgeInsets) {
        guard insets != containerSafeAreaInsets else { return }
        containerSafeAreaInsets = insets
        Invalidator.shared.invalidate(tree: records.rootPosition)
    }

    /// How much of the window the on-screen keyboard covers, in points from
    /// its bottom edge up: the root view is laid out above it, as the
    /// `.keyboard` safe area.
    private(set) var keyboardHeight: Double = 0

    /// The keyboard now covers `height` of the window: lay the tree out
    /// again above it, moving with `animation` — the keyboard's own, so
    /// what sits on it rides along.
    func setKeyboardHeight(_ height: Double, animation: Animation?) {
        guard height != keyboardHeight else { return }
        keyboardHeight = height
        withTransaction(Transaction(animation: animation)) {
            Invalidator.shared.invalidate(tree: records.rootPosition)
        }
    }

    /// What the root view is laid out clear of: the window's edges, and the
    /// keyboard while it is up. The keyboard covers the bottom edge's inset
    /// too, so its element is what it covers beyond that: the two together
    /// are the keyboard's height. Not less than nothing — a keyboard lower
    /// than the home indicator leaves the edge's inset as it is.
    private var safeArea: SafeArea {
        var elements: [SafeArea.Element] = []
        if containerSafeAreaInsets != .zero {
            elements.append(SafeArea.Element(regions: .container, insets: containerSafeAreaInsets))
        }
        let overKeyboard = keyboardHeight - containerSafeAreaInsets.bottom
        if overKeyboard > 0 {
            elements.append(SafeArea.Element(regions: .keyboard, insets: EdgeInsets(bottom: overKeyboard)))
        }
        guard !elements.isEmpty else { return .none }
        let pixel = 1 / max(environment.displayScale, 1)
        return SafeArea(
            container: Rect(origin: .zero, size: size),
            elements: elements,
            tolerance: pixel * 0.5 + 0.001
        )
    }

    // MARK: - The frame tick

    /// Whether the last `update()` laid the tree out and placed it — the
    /// one thing that moves, reorders or retires render nodes. A frame with
    /// no pass and no node to render has nothing new to composite.
    public private(set) var didRunPass = false

    /// Rebuild and repaint if anything asked for it. Returns true when the
    /// window canvas was redrawn, so the window knows to mark its render
    /// node dirty — false when nothing changed, and also when what changed
    /// landed entirely in per-view render nodes, which mark themselves.
    @discardableResult
    public func update() -> Bool {
        didRunPass = false
        // One instant for the whole frame: everything placed in it is
        // sampled at the same time.
        AnimationStore.current = animations
        defer { AnimationStore.current = nil }
        animations.beginFrame()
        animations.invalidateScheduledRebuilds()

        // `withAnimation` completions whose animations are over — run last,
        // however this frame goes, so one that writes state marks the next.
        let completions = animations.takeDueCompletions()
        defer {
            for completion in completions { completion.run() }
        }

        let work = Invalidator.shared.consume(tree: records.rootPosition)
        let full = needsFullRebuild || work.full
        // Something still moving is laid out again even with nothing dirty.
        guard full || !work.paths.isEmpty || needsRepaint || work.placement || animations.wantsFrame else { return false }
        guard size.width > 0, size.height > 0 else { return false }
        needsFullRebuild = false
        needsRepaint = false
        didRunPass = true

        let builds = full || !work.paths.isEmpty
        animations.beginPass(transaction: builds ? work.transaction : nil, isCommit: builds)
        let transaction = work.transaction ?? Transaction()

        let started = PerfTrace.isEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        if PerfTrace.isEnabled { PerfTrace.reset() }

        // What actually happened, not what was planned — a scoped attempt may
        // fall back, and a trace that reported the plan would hide exactly the
        // case worth seeing.
        let kind: String
        if full {
            rebuildAll(dirty: work.paths, transaction: transaction)
            kind = "full"
        } else if work.paths.isEmpty {
            kind = "repaint"
        } else if rebuildScoped(work.paths, transaction: transaction) {
            kind = "scoped(\(work.paths.count))"
        } else {
            // A dirty path with no record, or one whose node has since been
            // detached: the tree is not the shape the record described, so the
            // only safe answer is to build it again.
            rebuildAll(dirty: work.paths, transaction: transaction)
            kind = "fallback"
        }

        // A hovered node the rebuild removed (a menu that closed under the
        // pointer) is forgotten without being told: its view is gone.
        if let hovered, hovered.value.owner.standingRecord == nil {
            self.hovered = nil
        }

        let built = PerfTrace.isEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        // In the background the tree is built — its `onChange`s and effects
        // run — but not placed. Placing is what makes, resizes and retires
        // render nodes, and out of sight nothing may reach the GPU: iOS
        // refuses the work and loses the device with it. The window's way
        // back changes the phase, so that pass rebuilds from the root and
        // lays everything out.
        let windowRedrawn = environment.scenePhase == .background ? false : layoutAndRender()
        animations.endPass()

        if PerfTrace.isEnabled {
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsed = Double(now - started) / 1_000_000
            let building = Double(built - started) / 1_000_000
            PerfTrace.log("\(kind) \(String(format: "%.1f", elapsed))ms "
                + "(build \(String(format: "%.1f", building))ms) "
                + "built=\(PerfTrace.nodesBuilt) reused=\(PerfTrace.nodesReused) "
                + "measured=\(PerfTrace.sizeCalls) text=\(PerfTrace.textMeasures)"
                + (PerfTrace.layersDrawn > 0 ? " layers=\(PerfTrace.layersDrawn)" : "")
                + (PerfTrace.nodesDrawn > 0 ? " nodes=\(PerfTrace.nodesDrawn)" : "")
                + (PerfTrace.placementsKept > 0 ? " kept=\(PerfTrace.placementsKept)" : "")
                + (PerfTrace.placementsMoved > 0 ? " moved=\(PerfTrace.placementsMoved)" : "")
                + (windowRedrawn ? " window" : ""))
        }

        // A `GeometryReader` builds its content while it is placed, so a pass
        // that only laid out can still have built views.
        let builtDuringLayout = effects.takeBuiltDuringLayout()

        // Deferred to here so an `onAppear` body can read the state it was
        // built alongside. One that writes state just marks the next frame
        // dirty — it does not re-enter this pass.
        for action in effects.endPass() {
            action()
        }
        if builds || builtDuringLayout, let rootNode {
            if !arena.isIdle {
                arena.refreshAttachments(from: rootNode)
            }
            applyFocusRequests()
        }
        // Only a pass that built can have changed a preference: every value
        // is set by a view, not by layout.
        if builds || builtDuringLayout {
            for action in effects.preferenceObservers.changes() {
                action()
            }
            readSystemBars()
        }
        if builds {
            measureContentSizeLimits()
        }
        return windowRedrawn
    }

    /// What the tree as it now stands asks of the system bars, and the
    /// window told if that changed.
    private func readSystemBars() {
        guard let rootNode else { return }
        let statusBar = rootNode.preference(StatusBarVisibilityKey.self) ?? .automatic
        let overlays = rootNode.preference(PersistentSystemOverlaysKey.self) ?? .automatic
        guard statusBar != statusBarVisibility || overlays != persistentSystemOverlays else { return }
        statusBarVisibility = statusBar
        persistentSystemOverlays = overlays
        onSystemBarsChange?()
    }

    /// The root's size offered zero, infinity and nothing in particular —
    /// whichever the window asked for. Only the views decide these, never the
    /// window's size, so only a pass that built can change them.
    private func measureContentSizeLimits() {
        // Slot `[0]` of the host root, which itself takes whatever the window
        // is: the app's own root view.
        guard !measuredContentSizes.isEmpty, let content = rootNode?.children.first else { return }
        DependencyTracker.shared.beginPlacement()
        defer { DependencyTracker.shared.endPlacement() }
        let limits = ContentSizeLimits(
            minimum: measuredContentSizes.contains(.minimum) ? content.sizeThatFits(.zero) : nil,
            maximum: measuredContentSizes.contains(.maximum) ? content.sizeThatFits(.infinity) : nil,
            ideal: measuredContentSizes.contains(.ideal) ? content.sizeThatFits(.unspecified) : nil
        )
        guard limits != contentSizeLimits else { return }
        contentSizeLimits = limits
        if LayoutTrace.isEnabled {
            nucleantLogError("[layout] content size limits: min=\(limits.minimum.map { "\($0.width)×\($0.height)" } ?? "-") "
                + "max=\(limits.maximum.map { "\($0.width)×\($0.height)" } ?? "-") "
                + "ideal=\(limits.ideal.map { "\($0.width)×\($0.height)" } ?? "-")\n")
        }
        onContentSizeLimitsChange?(limits)
    }

    /// Force a full rebuild on the next `update()`, and a repaint of the
    /// window canvas with it.
    public func invalidate() {
        needsFullRebuild = true
        needsWindowRedraw = true
        PlacementRecorder.shared.invalidateAll()
        Invalidator.shared.invalidate(tree: records.rootPosition)
    }

    // MARK: - Building

    /// Rebuild from the root. "Full" describes where the rebuild *starts*,
    /// not how much gets built: every child the root produces is still
    /// compared against what stood there, and kept if equivalent — which is
    /// why a resize, whose views are all unchanged, mostly reuses.
    private func rebuildAll(dirty: Set<[Int]>, transaction: Transaction) {
        records.beginRebuild()
        var context = BuildContext(
            environment: environment,
            effects: effects,
            animations: animations,
            records: records,
            dirtyPaths: dirty
        )
        context.transaction = transaction
        let overlay = _HostOverlay(
            presentations: presentationPresenter,
            safeArea: safeArea,
            popovers: popoverPresenter,
            contextMenu: contextMenu.map { menu in
                ContextMenuOverlay(anchor: menu.anchor, controller: menu.controller)
            }
        )
        rootNode = buildNode(
            _HostRoot(
                content: root,
                overlay: AnyView(overlay),
                capture: self.overlay,
                safeArea: safeArea,
                presentations: presentationPresenter
            ),
            &context
        )
        releaseDeparted()
    }

    /// Rebuild just the subtrees whose state actually changed.
    ///
    /// Returns false when any dirty path can't be served this way, leaving the
    /// tree untouched so the caller can fall back to a full rebuild.
    private func rebuildScoped(_ paths: Set<[Int]>, transaction: Transaction) -> Bool {
        guard rootNode != nil else { return false }

        // Outermost first, and skip any path already covered by an ancestor
        // being rebuilt — that rebuild subsumes it. Subsumed, not ignored:
        // the whole set travels down as `dirtyPaths`, so a view at one of
        // those paths can't be reused by the ancestor's rebuild either.
        // Views as deep as each other in the order of the tree, so what
        // their rebuilds queue — `onChange`s, a `ForEach`'s rows' — runs in
        // that order.
        let ordered = paths.sorted { a, b in
            a.count != b.count ? a.count < b.count : a.lexicographicallyPrecedes(b)
        }
        var rebuilt: [[Int]] = []

        for path in ordered {
            if rebuilt.contains(where: { path.starts(with: $0) }) { continue }
            guard let record = records.entry(for: path) else { return false }
            let old = record.node
            // The root has no parent to splice into; treat it as a full rebuild.
            guard let parent = old.parent else { return false }
            // Where it stands *now*, read before anything is rebuilt. The
            // rebuild below can re-parent `old` itself: a view that becomes
            // a render boundary this pass wraps the body node it just
            // reused — the very node standing here — in a boundary node,
            // and adopting a child rewrites that child's `parent` and
            // `indexInParent`. Read after, the slot is the one it has
            // inside its new wrapper (0), and the replacement is spliced
            // over whatever is first among its siblings.
            let slot = old.indexInParent

            records.beginRebuild()

            // The environment is the one captured when this view was first
            // built: nothing above it re-ran, so nothing above it changed.
            var context = BuildContext(
                environment: record.environment,
                    effects: effects,
                animations: animations,
                records: records,
                dirtyPaths: paths
            )
            context.transaction = transaction
            context.move(to: path)
            context.stackAxis = record.stackAxis
            // A view inside a lazy container rebuilds under the window it
            // was built under, not eagerly.
            context.lazyCursor = record.lazyKey.map {
                LazyBuildCursor(owner: $0.owner, window: $0.window, position: $0.start)
            }
            let replacement = record.view.rebuild(&context)
            releaseDeparted()
            // What it reads now, the views above it hold in their subtrees:
            // a change of it above them must not keep them standing.
            if let rebuiltEntry = records.entry(for: path) {
                records.addEnvironmentReads(rebuiltEntry.environmentReads, along: Array(path.dropLast()))
            }

            parent.replaceChild(at: slot, with: replacement)
            records.replaceNode(old, with: replacement, above: path)
            // Every ancestor cached a size computed from the subtree just
            // replaced — sizes that still hold when the new one measures as
            // the old one did: a label changed to one as wide, a toggle
            // flipped, a color changed.
            if replacement.measuresLike(old) {
                parent.invalidatePreferencesUpwards()
            } else {
                parent.invalidateMeasurementsUpwards()
            }
            rebuilt.append(path)
        }
        return true
    }

    /// Let go of everything held by views that a rebuild did not put back:
    /// their preference observers — and run their `onDisappear` actions.
    /// Their `@State`, what their effects kept and their reader
    /// registrations went with their positions.
    private func releaseDeparted() {
        let departed = records.endRebuild()
        guard !departed.isEmpty else { return }
        let paths = Set(departed.entries.map { $0.0 })
        effects.forget(paths: paths, disappearing: departed.disappearing)
        animations.forget(exits: departed.exits)
    }

    /// Lay the tree out and paint it. Returns whether the window canvas was
    /// redrawn.
    private func layoutAndRender() -> Bool {
        guard let node = rootNode else { return false }
        // State read from here on, outside a body, is read by layout or
        // drawing — see `StateStorage.isReadDuringPlacement`.
        DependencyTracker.shared.beginPlacement()
        defer { DependencyTracker.shared.endPlacement() }

        // Shader views and drawing groups claim their slots and nodes during
        // `place`; anything not claimed by the end of the pass has left the
        // tree.
        shaderSlots?.beginPass(windowSize: size)
        ShaderHost.current = shaderSlots
        defer {
            ShaderHost.current = nil
            shaderSlots?.endPass()
        }

        let window = Rect(origin: .zero, size: size)
        var list = DisplayList()
        overlay.list = DisplayList()
        overlay.order = nil
        var context = DrawContext()
        // What moved in the frame that built it moves the way the change
        // said; in the frames after, it only follows.
        if animations.isCommitPass {
            context.animation = animations.transaction.animation
        }
        node.place(
            in: window,
            proposal: ProposedSize(size),
            context: context,
            into: &list
        )
        // Over everything, and outside the tree: the preview is drawn, never
        // hit tested, so the destination under it is found through it.
        dragSession?.draw(into: &overlay.list)
        if let shaderSlots {
            // The overlay slot and the preview are the last thing painted,
            // so they are a node of their own, over every other node; an
            // empty list keeps no node at all.
            shaderSlots.boundaries.useBoundary(
                key: Self.overlayKey,
                clip: nil,
                frame: overlay.frame ?? RenderBoundaries<NucleantRenderNode>.Frame(primaryOrder: overlay.order ?? shaderSlots.renderNodes.nextPaintOrder()),
                content: overlay.list
            )
            // Whatever the window paints over a node placed before it
            // leaves the window canvas for a node of its own.
            shaderSlots.boundaries.endRootFrame(&list)
        } else {
            list.append(contentsOf: overlay.list)
        }
        if LayoutTrace.isEnabled {
            LayoutTrace.dump(list)
            if !overlay.list.isEmpty {
                nucleantLogError("[layout] overlay:\n")
                LayoutTrace.dump(overlay.list)
            }
        }
        guard needsWindowRedraw || windowContent != list else { return false }
        needsWindowRedraw = false
        windowContent = list
        renderer?.render(list)
        return true
    }

    /// The overlay node's identity: the root's second slot, whatever it
    /// holds.
    private static let overlayKey = RenderNodeKey(
        slot: RenderSlot(position: nil),
        identity: ViewIdentity(type: ObjectIdentifier(_HostOverlay.self), viewID: .unknown)
    )

    // MARK: - Input

    public func pointerDown(id: Int = 0, at point: Point, modifiers: EventModifiers = []) {
        // The press chain's start, found with the rest for the first pointer.
        var pressLeaf: Hit<ViewNode>??
        if primaryPointer == nil {
            primaryPointer = id
            pointerLocation = point
            PointerPress.modifiers = modifiers
            // What the press looks for under the point — the focus target,
            // the scroll target, the drag and menu sources, where the press
            // chain starts — found in one walk.
            let hits = rootNode?.pointerDownHits(
                at: point, scroll: scrollsOnDrag, contextMenu: opensContextMenuOnLongPress
            )
            let found = hits?.focus?.value
            clearsFocusOnLift = found == nil && hits?.scroll != nil
                && hasSoftKeyboard && focusedTextInput != .none
            if !clearsFocusOnLift { updateFocus(to: found) }
            touchStart = point
            isScrolling = false
            pressSerial += 1
            scrollTarget = hits?.scroll
            scrollChain = hits?.scroll?.scrollChain(at: point) ?? []
            activeScroll = nil
            dragSourceHit = hits?.dragSource
            contextMenuHit = hits?.contextMenu
            pressLeaf = .some(hits?.pressLeaf)
            // A finger on a scroll view still moving stops it, and the
            // press is the scroll view's: what is under it is not pressed
            // and not tapped, and moving the finger drags it on at once.
            // The gestures around still hear of the finger, for a second
            // one that pinches.
            let now = Scroller.now
            if let caught = scrollChain.first(where: { $0.scroller?.catchMotion(at: now) == true }) {
                InputTrace.log("down \(id) \(point) — caught a moving scroll view")
                activeScroll = caught
                isScrolling = true
                caughtScroll = true
                clearsFocusOnLift = false
                dragSourceHit = nil
                contextMenuHit = nil
                gestures[id] = nil
                let chain = rootNode?.pressChain(at: point) ?? PressChain()
                arena.pointerDown(id, at: point, chain: chain, pressReports: false)
                return
            }
            caughtScroll = false
            sheetDragCandidate = sheet(under: point)
            trackedScroller = scrollChain.first?.scroller
            trackedScroller?.beginTracking()
            if contextMenuHit != nil || (dragSourceHit != nil && scrollTarget != nil) {
                // A finger resting on a view with a menu opens it; on a
                // draggable row of a list, moving scrolls and resting drags.
                // The timer is the rest.
                let serial = pressSerial
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.dragHoldDelay) { [weak self] in
                    MainActor.assumeIsolated { self?.holdElapsed(serial) }
                }
            }
        }
        // The frontmost pointer target, as always — and the gestures
        // attached around it, which compete for the press in the arena.
        let chain: PressChain
        if let pressLeaf {
            chain = PressChain(from: pressLeaf, at: point)
        } else {
            chain = rootNode?.pressChain(at: point) ?? PressChain()
        }
        if !chain.gestures.isEmpty, id == primaryPointer, arena.timesHoldAhead(of: chain) {
            // A long press gesture is what a held press means here.
            contextMenuHit = nil
        }
        guard let hit = chain.press else {
            InputTrace.log("down \(id) \(point) — no target")
            gestures[id] = nil
            arena.pointerDown(id, at: point, chain: chain, pressReports: false)
            return
        }
        InputTrace.log("down \(id) \(point) — hit \(hit.frame)")
        let gesture = PressedGesture(
            hit: hit,
            start: hit.localPoint,
            passedThreshold: hit.target.minimumDragDistance <= 0
        )
        gestures[id] = gesture
        hit.target.onPress?(hit.localPoint)
        // A zero-threshold drag reports on press as well, so tapping a fader
        // jumps it to where you touched instead of waiting for movement.
        if gesture.passedThreshold {
            reportDrag(id: id, gesture: gesture, at: hit.localPoint, ended: false)
        }
        arena.pointerDown(
            id,
            at: point,
            chain: chain,
            pressReports: gesture.passedThreshold && hit.target.takesDrags
        )
    }

    public func pointerUp(id: Int = 0, at point: Point) {
        if id == primaryPointer {
            // A sheet let go of goes to where it was heading.
            if let drag = sheetDrag {
                sheetDrag = nil
                InputTrace.log("sheet drag ends at \(point)")
                drag.dragEnded(at: Scroller.now)
            }
            // A press that only stopped a scroll view taps nothing.
            if caughtScroll, activeScroll != nil {
                arena.cancelPointer(id)
            }
            // A press on a scroll view's content that never scrolled it
            // takes the keys now, as one anywhere else did going down.
            if clearsFocusOnLift { updateFocus(to: nil) }
            releasePrimary(at: point)
            if let session = dragSession {
                dragSession = nil
                let taken = session.drop(at: point, in: rootNode)
                InputTrace.log("drop \(session.payload.itemName) at \(point) — \(taken ? "taken" : "not taken")")
                needsRepaint = true
                return
            }
        }
        // A gesture this release completes goes before the press — a tap
        // gesture that wins lets the press go without its tap.
        arena.pointerUp(id, at: point)
        guard let gesture = gestures.removeValue(forKey: id) else {
            InputTrace.log("up \(id) \(point) — no gesture in flight")
            return
        }
        let inside = gesture.hit.contains(point)
        InputTrace.log("up \(id) \(point) — inside \(inside)")
        let local = gesture.hit.localPoint(for: point) ?? gesture.hit.localPoint
        if gesture.passedThreshold {
            reportDrag(id: id, gesture: gesture, at: local, ended: true)
        }
        lastReleasedFrame = gesture.hit.frame
        // At once — or, behind a tap gesture still counting, once that is
        // decided.
        // A target with nothing to do on release — a drag that never moved,
        // a press-only row — is no tap, and leaves the release to the
        // gestures around it.
        let target = gesture.hit.target
        let takesRelease = target.onRelease != nil || target.onTap != nil
        arena.pressReleased(id, inside: inside && takesRelease) { tapped in
            target.onRelease?(local, tapped)
            if tapped {
                target.onTap?(local)
            }
        }
    }

    /// The system took the pointer away (a system gesture, an incoming call):
    /// let its view go without a tap, and drop any drag preview on the floor.
    public func pointerCancelled(id: Int = 0, at point: Point) {
        arena.cancelPointer(id)
        if id == primaryPointer {
            releasePrimary(at: point)
            if let session = dragSession {
                dragSession = nil
                InputTrace.log("drag cancelled — \(session.payload.itemName)")
                needsRepaint = true
            }
        }
        guard let gesture = gestures.removeValue(forKey: id) else { return }
        InputTrace.log("cancel \(id) \(point)")
        let local = gesture.hit.localPoint(for: point) ?? gesture.hit.localPoint
        if gesture.passedThreshold {
            reportDrag(id: id, gesture: gesture, at: local, ended: true)
        }
        gesture.hit.target.onRelease?(local, false)
    }

    /// The primary pointer is gone: nothing scrolls, holds or drags until the
    /// next one goes down.
    private func releasePrimary(at point: Point) {
        primaryPointer = nil
        clearsFocusOnLift = false
        pointerLocation = point
        pressSerial += 1
        sheetDragCandidate = nil
        if let drag = sheetDrag {
            sheetDrag = nil
            drag.dragCancelled()
        }
        // Let go of while scrolling, it carries on on its own; one only
        // touched is no longer tracked.
        trackedScroller?.endTracking()
        trackedScroller = nil
        let released = activeScroll?.scroller
        let wasDragged = released?.isDragging == true
        released?.endDrag(at: Scroller.now)
        if wasDragged, let released { dismissSoftKeyboard(for: released, onRelease: true) }
        activeScroll = nil
        caughtScroll = false
        scrollChain = []
        scrollTarget = nil
        isScrolling = false
        dragSourceHit = nil
        contextMenuHit = nil
    }

    public func pointerMoved(id: Int = 0, to point: Point) {
        // A hovering mouse has no press in flight but still moves the
        // location that a scroll wheel event lands on — and the node under
        // it. A finger never arrives here without a press, so never hovers.
        if primaryPointer == nil, gestures.isEmpty, !arena.follows(pointer: id) {
            pointerLocation = point
            updateHover(at: point)
            updateTextureHover(at: point)
            return
        }
        if primaryPointer == nil || primaryPointer == id {
            let previous = pointerLocation
            pointerLocation = point

            if let session = dragSession {
                session.move(to: point, in: rootNode)
                needsRepaint = true
                return
            }
            if isScrolling {
                let delta = Point(x: point.x - previous.x, y: point.y - previous.y)
                if let scroller = activeScroll?.scroller {
                    scroller.drag(by: delta, at: Scroller.now)
                } else {
                    activeScroll?.onScroll?(delta)
                }
                return
            }
            if let drag = sheetDrag {
                withTransaction(\.tracksVelocity, true) {
                    drag.dragChanged(to: point.y - touchStart.y, at: Scroller.now)
                }
                return
            }
            let takesDrags = (gestures[id]?.hit.target.takesDrags ?? false) || arena.followsDrags(of: id)
            // A press on a sheet's card moving up or down drags the sheet —
            // unless what it is on takes drags itself, or a scroll view
            // under it scrolls that way still.
            if let candidate = sheetDragCandidate, !takesDrags, dragSourceHit == nil || scrollTarget != nil {
                let dx = point.x - touchStart.x
                let dy = point.y - touchStart.y
                if (dx * dx + dy * dy).squareRoot() >= Self.scrollSlop {
                    sheetDragCandidate = nil
                    let scroller = scrollChain.first { $0.scroller?.moves(along: .vertical) == true }?.scroller
                    if abs(dy) > abs(dx), candidate.takesDrag(dy: dy, startingAt: touchStart, over: scroller) {
                        beginSheetDrag(candidate, at: point)
                        return
                    }
                }
            }
            if scrollTarget != nil, !takesDrags {
                let dx = point.x - touchStart.x
                let dy = point.y - touchStart.y
                if (dx * dx + dy * dy).squareRoot() >= Self.scrollSlop,
                   let target = scrollChain.scrollTarget(along: Point(x: dx, y: dy)) {
                    InputTrace.log("scroll begins at \(point)")
                    isScrolling = true
                    activeScroll = target
                    clearsFocusOnLift = false
                    if trackedScroller !== target.scroller { trackedScroller?.endTracking() }
                    trackedScroller = nil
                    // The press was a scroll all along: let the view go
                    // without a tap.
                    releasePrimaryGesture()
                    if let scroller = target.scroller {
                        let now = Scroller.now
                        scroller.beginDrag(at: now)
                        scroller.drag(by: Point(x: dx, y: dy), at: now)
                        dismissSoftKeyboard(for: scroller, onRelease: false)
                    } else {
                        target.onScroll?(Point(x: dx, y: dy))
                    }
                    return
                }
            }

            // A press on a `.draggable` becomes a drag once it has travelled far
            // enough — unless the gesture in flight takes drags itself (a fader
            // on a draggable card keeps its own), or a finger could be scrolling
            // instead (then only a held press starts one — `holdElapsed`).
            if let source = dragSourceHit, scrollTarget == nil, !takesDrags {
                let dx = point.x - touchStart.x
                let dy = point.y - touchStart.y
                if (dx * dx + dy * dy).squareRoot() >= source.value.minimumDistance {
                    beginDrag(from: source)
                    return
                }
            }
        }

        arena.pointerMoved(id, to: point)

        // Movement only means something to the gesture that is already in
        // flight: a drag must keep reporting to the view it started on, even
        // once the pointer has left that view's bounds.
        guard var gesture = gestures[id],
              let local = gesture.hit.localPoint(for: point)
        else { return }

        if !gesture.passedThreshold {
            let dx = local.x - gesture.start.x
            let dy = local.y - gesture.start.y
            let threshold = gesture.hit.target.minimumDragDistance
            guard (dx * dx + dy * dy).squareRoot() >= threshold else { return }
            gesture.passedThreshold = true
            gestures[id] = gesture
            if gesture.hit.target.takesDrags {
                arena.pressReports(id)
                // The arena may have handed the press to a gesture before it.
                guard gestures[id] != nil else { return }
            }
        }
        reportDrag(id: id, gesture: gesture, at: local, ended: false)
    }

    /// The sheet on top whose card is under `point`, while nothing is over
    /// it — a popover, a menu.
    private func sheet(under point: Point) -> SheetInteraction? {
        guard contextMenu == nil, popoverPresenter.popovers.isEmpty,
              let interaction = presentationPresenter.topmost?.source?.interaction,
              interaction.cardFrame.contains(point)
        else { return nil }
        return interaction
    }

    /// The press was a drag of `interaction`'s sheet all along: what it
    /// went down on lets go without a tap, nothing scrolls, and the sheet
    /// follows the press from here.
    private func beginSheetDrag(_ interaction: SheetInteraction, at point: Point) {
        InputTrace.log("sheet drag begins at \(point)")
        releasePrimaryGesture()
        trackedScroller?.endTracking()
        trackedScroller = nil
        scrollTarget = nil
        scrollChain = []
        dragSourceHit = nil
        contextMenuHit = nil
        sheetDrag = interaction
        withTransaction(\.tracksVelocity, true) {
            interaction.dragChanged(to: point.y - touchStart.y, at: Scroller.now)
        }
    }

    /// The hold timer from `pointerDown` firing: still the same press, and
    /// it has neither scrolled nor let go, so it is a drag.
    private func holdElapsed(_ serial: Int) {
        guard serial == pressSerial, dragSession == nil, !isScrolling else { return }
        if let menu = contextMenuHit {
            releasePrimaryGesture()
            dragSourceHit = nil
            presentContextMenu(menu.value, at: touchStart, location: menu.localPoint)
        } else if let source = dragSourceHit {
            beginDrag(from: source)
        }
    }

    /// Let the view under the primary pointer go without a tap — the press
    /// turned out to be something else.
    private func releasePrimaryGesture() {
        if let id = primaryPointer {
            arena.pressDropped(id)
            arena.cancelPointer(id)
        }
        guard let id = primaryPointer, let gesture = gestures.removeValue(forKey: id) else { return }
        gesture.hit.target.onRelease?(gesture.hit.localPoint(for: pointerLocation) ?? gesture.hit.localPoint, false)
    }

    /// A gesture won the press on `pointer`: its view lets go without a
    /// tap, as when the system takes a pointer away.
    private func cancelPress(_ pointer: Int, at point: Point) {
        guard let gesture = gestures.removeValue(forKey: pointer) else { return }
        InputTrace.log("press \(pointer) taken by a gesture")
        let local = gesture.hit.localPoint(for: point) ?? gesture.hit.localPoint
        if gesture.passedThreshold {
            reportDrag(id: pointer, gesture: gesture, at: local, ended: true)
        }
        gesture.hit.target.onRelease?(local, false)
    }

    /// A gesture that excludes others recognized on `pointers`: when one is
    /// the primary pointer, the press is no longer a scroll, a drag of a
    /// `.draggable` or a held context menu.
    private func gestureClaimed(_ pointers: Set<Int>) {
        guard let id = primaryPointer, pointers.contains(id) else { return }
        // A scroll the finger was dragging is let go of where it is.
        activeScroll?.scroller?.endDrag(at: Scroller.now)
        activeScroll = nil
        isScrolling = false
        caughtScroll = false
        scrollTarget = nil
        dragSourceHit = nil
        contextMenuHit = nil
    }

    private func beginDrag(from source: Hit<DragSource>) {
        // The press was a drag all along.
        releasePrimaryGesture()
        dragSourceHit = nil
        contextMenuHit = nil
        scrollTarget = nil
        // Anchored at the press, not at the point the threshold was crossed,
        // so the preview stays under the pointer where it was picked up.
        let session = DragSession(
            source: source,
            origin: touchStart,
            environment: source.value.owner.standingRecord?.environment ?? environment
        )
        dragSession = session
        session.move(to: pointerLocation, in: rootNode)
        InputTrace.log("drag begins — \(session.payload.itemName) as \(session.payload.contentTypes)")
        needsRepaint = true
    }

    private func reportDrag(id: Int, gesture: PressedGesture, at local: Point, ended: Bool) {
        let target = gesture.hit.target
        let action = ended ? target.onDragEnded : target.onDragChanged
        guard let action else { return }
        // A change is sampled for its speed, as in `GestureArena.report`.
        var transaction = TransactionScope.current ?? Transaction()
        transaction.tracksVelocity = !ended
        withTransaction(transaction) { action(DragGesture.Value(
            id: id,
            startLocation: gesture.start,
            location: local,
            translation: Size(
                width: local.x - gesture.start.x,
                height: local.y - gesture.start.y
            ),
            // The view's own rect, origin-relative — a fader turns a position
            // into a fraction with it.
            bounds: Rect(origin: .zero, size: gesture.hit.frame.size)
        )) }
    }

    /// Tell the `.onHover` node under `point` it is hovered, and the one
    /// that was, that it no longer is. Same owner, same view — the object
    /// is refreshed so the closure called is the current one.
    private func updateHover(at point: Point) {
        let found = rootNode?.hitTest(point, lookingFor: .hoverTarget) { $0.content.hoverTarget }
        guard found?.value.owner !== hovered?.value.owner else {
            hovered = found
            return
        }
        hovered?.value.action(false)
        hovered = found
        found?.value.action(true)
    }

    /// Tell the `TextureView` under `point` where the pointer is, and the
    /// one it was over, if another, that it left.
    private func updateTextureHover(at point: Point) {
        let found = rootNode?.hitTest(point, lookingFor: .textureInput) { $0.content.textureInput }
        if let previous = textureHovered, previous.value.owner !== found?.value.owner {
            previous.value.send(.pointerExited)
        }
        textureHovered = found
        if let found {
            found.value.send(.pointerMoved(found.localPoint))
        }
    }

    /// A press at `point`: the view under it that takes keys, if any, gets
    /// them; the one that had them is told it lost them.
    /// Focus `found`, the frontmost enabled focus target under a pointer
    /// going down, or nothing.
    private func updateFocus(to found: FocusTarget?) {
        guard found?.owner !== focused else { return }
        if let focused {
            focusTarget(of: focused)?.onFocusChange(false)
        }
        focused = found?.owner
        found?.onFocusChange(true)
        syncFocusBindings()
    }

    /// The node holding the focus target of `owner`'s view, if that view
    /// still stands. Its record names its node, read off its position; the
    /// tree is walked only when that node holds no such target — the view
    /// is on its way out.
    private func focusNode(of owner: PositionHandle) -> ViewNode? {
        if let node = owner.standingRecord?.node, node.traits.contains(.focusTarget),
           node.content.focusTarget?.owner === owner {
            return node
        }
        return rootNode?.focusNode(of: owner)
    }

    /// The focus target of `owner`'s view, if that view still stands.
    private func focusTarget(of owner: PositionHandle) -> FocusTarget? {
        focusNode(of: owner)?.content.focusTarget
    }

    /// The focused view's current target — `nil`, and the focus dropped,
    /// once that view has left the tree.
    private func focusedTarget() -> FocusTarget? {
        guard let owner = focused else { return nil }
        guard let target = focusTarget(of: owner) else {
            focused = nil
            return nil
        }
        return target
    }

    // MARK: - What the window's input delegate may have

    /// Whether a view here takes the pointer at `point` (window
    /// coordinates): a pointer target or a gesture, frontmost — a menu's or
    /// a popover's backdrop included. Where none does, the window's input
    /// delegate may have the hover and the wheel.
    func takesPointer(at point: Point) -> Bool {
        guard let chain = rootNode?.pressChain(at: point) else { return false }
        return chain.press != nil || !chain.gestures.isEmpty
    }

    /// Whether a view here takes a press at `point`: one that takes the
    /// pointer, or one a press there gives the keys to.
    func takesPress(at point: Point) -> Bool {
        if takesPointer(at: point) { return true }
        return rootNode?.hitTest(point, lookingFor: .focusTarget) { node in
            node.content.focusTarget.flatMap { $0.isEnabled ? $0 : nil }
        } != nil
    }

    /// Whether a view here has the keys.
    var hasFocusedView: Bool { focusedTarget() != nil }

    /// The text the view that has the keys takes — `.none` when nothing
    /// does, or what does takes none.
    var focusedTextInput: TextInputKind { focusedTarget()?.textInput ?? .none }

    /// Take the keys from the view that has them: the window's input
    /// delegate took a press.
    func clearFocus() {
        setFocus(nil)
    }

    /// A finger scrolling `scroller` began to (or, `onRelease`, let go):
    /// the on-screen keyboard put away if the scroll view says so
    /// (`.scrollDismissesKeyboard`) — by taking the keys from the view that
    /// takes text — where the platform shows one, while it is up.
    private func dismissSoftKeyboard(for scroller: Scroller, onRelease: Bool) {
        guard hasSoftKeyboard, focusedTextInput != .none,
              scroller.dismissesKeyboard(onRelease: onRelease)
        else { return }
        clearFocus()
    }

    // MARK: - Keys

    /// A key pressed, for the view that has the keys — or, for Tab, a move
    /// to the next tab stop when the focused view doesn't keep Tab itself.
    public func keyDown(keyCode: UInt16, characters: String?, modifiers: EventModifiers = []) {
        let isRepeat = heldKeys.contains(keyCode)
        // A key pressed with ⌘ never reports its release on macOS, so it is
        // not counted as held — its next press is a press, not a repeat.
        if modifiers.contains(.command) {
            heldKeys.remove(keyCode)
        } else {
            heldKeys.insert(keyCode)
        }
        let press = KeyPress(phase: isRepeat ? .repeat : .down, keyCode: keyCode, characters: characters, modifiers: modifiers)
        // Escape closes what is open over the window, one thing per press,
        // the top one first. An open menu has the keys, as on macOS, so it
        // goes before any view. A popover goes after the views' own
        // `.onKeyPress`, so a view can keep Escape for itself, and a sheet
        // after the popovers, which are over it.
        let isEscape = keyCode == 0x35 && !isRepeat
        if isEscape, contextMenu != nil {
            dismissContextMenu()
            return
        }
        if offerKeyPress(press) { return }
        if isEscape, let innermost = popoverPresenter.popovers.last {
            innermost.dismiss()
            return
        }
        if isEscape, presentationPresenter.dismissTopmostInteractively() {
            return
        }
        let focused = focusedTarget()
        if keyCode == 0x30, !modifiers.contains(.command), !modifiers.contains(.option) {
            // Nothing focused, a tab stop that passes Tab on, or ⌃Tab out of
            // one that keeps it. A view that is no tab stop (a `TextureView`)
            // gets its Tab.
            let moves = focused.map { $0.isTabStop && (!$0.insertsTab || modifiers.contains(.control)) } ?? true
            if moves, moveFocus(backward: modifiers.contains(.shift)) { return }
        }
        focused?.onKeyDown(KeyEvent(keyCode: keyCode, characters: characters, modifiers: modifiers))
    }

    /// Give the keys to the tab stop after the focused one (before it, going
    /// backward), wrapping around; whether there was one to go to.
    private func moveFocus(backward: Bool) -> Bool {
        var stops: [FocusTarget] = []
        // Under a sheet or a cover the views are out of reach: Tab walks
        // what is over the window.
        if presentationPresenter.isPresenting, let rootNode, rootNode.children.count == 2 {
            rootNode.children[1].tabStops(into: &stops)
        } else {
            rootNode?.tabStops(into: &stops)
        }
        guard !stops.isEmpty else { return false }
        let current = focused.flatMap { owner in stops.firstIndex { $0.owner === owner } }
        let next: Int
        if let current {
            next = (current + (backward ? stops.count - 1 : 1)) % stops.count
        } else {
            next = backward ? stops.count - 1 : 0
        }
        let target = stops[next]
        guard target.owner !== focused else { return true }
        if let focused {
            focusTarget(of: focused)?.onFocusChange(false)
        }
        focused = target.owner
        target.onFocusChange(true)
        syncFocusBindings()
        return true
    }

    public func keyUp(keyCode: UInt16, characters: String?, modifiers: EventModifiers = []) {
        heldKeys.remove(keyCode)
        if offerKeyPress(KeyPress(phase: .up, keyCode: keyCode, characters: characters, modifiers: modifiers)) { return }
        focusedTarget()?.onKeyUp(KeyEvent(keyCode: keyCode, characters: characters, modifiers: modifiers))
    }

    /// Offer `press` to the `.onKeyPress` actions around the view that has
    /// the keys, innermost first; whether one used it.
    private func offerKeyPress(_ press: KeyPress) -> Bool {
        guard focusedTarget() != nil, let focused, let node = focusNode(of: focused) else {
            return false
        }
        for scope in node.focusScope {
            if scope.traits.contains(.keyPressHandler), let handler = scope.content.keyPressHandler, handler.handle(press) {
                return true
            }
        }
        return false
    }

    // MARK: - Focus state

    /// Give the keys to `target` — or take them away, for `nil` — and
    /// bring the focus states up to date.
    private func setFocus(_ target: FocusTarget?) {
        guard target?.owner !== focused else { return }
        if let focused {
            focusTarget(of: focused)?.onFocusChange(false)
        }
        focused = target?.owner
        target?.onFocusChange(true)
        syncFocusBindings()
    }

    /// Write every `@FocusState` marked in the tree to match where the keys
    /// are: the mark around the focused view, for its state; empty, for a
    /// state none of whose marks has them.
    private func syncFocusBindings() {
        guard let root = rootNode else { return }
        var marks: [(record: FocusBindingRecord, node: ViewNode)] = []
        root.focusBindings(into: &marks)
        guard !marks.isEmpty else { return }

        var holding: [ObjectIdentifier: FocusBindingRecord] = [:]
        if let focused, let node = focusNode(of: focused) {
            for scope in node.focusScope {
                if scope.traits.contains(.focusBinding), let record = scope.content.focusBinding, holding[record.group] == nil {
                    holding[record.group] = record
                }
            }
        }
        var done: Set<ObjectIdentifier> = []
        for mark in marks where done.insert(mark.record.group).inserted {
            let group = mark.record.group
            if let record = holding[group] {
                if !record.matches() { record.take() }
            } else if marks.contains(where: { $0.record.group == group && $0.record.matches() }) {
                mark.record.clear()
            }
            focusVersions[group] = mark.record.version()
        }
    }

    /// After a build: a focus state a view set since the host last looked
    /// moves the keys to the view it names — or, set empty, takes them from
    /// the view that had them. A focused view that has left the tree gives
    /// the keys up.
    private func applyFocusRequests() {
        guard let root = rootNode else { return }
        if let owner = focused, focusTarget(of: owner) == nil {
            focused = nil
            syncFocusBindings()
        }
        var marks: [(record: FocusBindingRecord, node: ViewNode)] = []
        root.focusBindings(into: &marks)
        guard !marks.isEmpty else {
            focusVersions.removeAll()
            return
        }

        let focusedNode = focused.flatMap { focusNode(of: $0) }
        let focusedScope = focusedNode?.focusScope ?? []
        var done: Set<ObjectIdentifier> = []
        for mark in marks where done.insert(mark.record.group).inserted {
            let group = mark.record.group
            let version = mark.record.version()
            let seen = focusVersions[group]
            guard seen != version else { continue }
            focusVersions[group] = version
            let ofGroup = marks.filter { $0.record.group == group }
            if let named = ofGroup.first(where: { $0.record.matches() }) {
                // Already there — the keys are inside the named view.
                guard !focusedScope.contains(where: { $0 === named.node }) else { continue }
                if let target = named.node.firstFocusTarget() {
                    setFocus(target)
                }
            } else if seen != nil, ofGroup.contains(where: { mark in focusedScope.contains { $0 === mark.node } }) {
                setFocus(nil)
            }
        }
        let standing = Set(marks.map(\.record.group))
        focusVersions = focusVersions.filter { standing.contains($0.key) }
    }

    // MARK: - Editing commands

    /// Whether the view that has the keys takes `command` — what decides if
    /// the Edit menu's item for it is enabled.
    func canPerform(_ command: EditCommand) -> Bool {
        focusedTarget()?.editCommands.contains(command) ?? false
    }

    /// `command` from the Edit menu, for the view that has the keys.
    func perform(_ command: EditCommand) {
        guard let target = focusedTarget(), target.editCommands.contains(command) else { return }
        target.onEditCommand(command)
    }

    // MARK: - Context menus

    /// The `TextureView` whose source took the secondary button, until the
    /// button goes up.
    private var secondaryTexture: (hit: HitResult, owner: PositionHandle)?

    /// A right click: open the menu of the innermost `.contextMenu` under
    /// `point`, closing any that is open. A `TextureView` a press there
    /// would reach is asked first, and has the press if its source takes it
    /// (`TextureSource.textureSecondaryDown`) — and the keys, as with a
    /// press of the primary button.
    public func secondaryClick(at point: Point) {
        pointerLocation = point
        if contextMenu != nil {
            dismissContextMenu()
        }
        if let press = rootNode?.pressChain(at: point).press,
           let texture = press.node.content.textureInput,
           texture.secondaryDown(press.localPoint) {
            InputTrace.log("right click \(point) — a texture source's")
            secondaryTexture = (press, texture.owner)
            updateFocus(to: press.node.content.focusTarget.flatMap { $0.isEnabled ? $0 : nil })
            return
        }
        guard let hit = rootNode?.hitTest(point, lookingFor: .contextMenuSource, select: { $0.content.contextMenuSource }) else {
            InputTrace.log("right click \(point) — no menu")
            return
        }
        presentContextMenu(hit.value, at: point, location: hit.localPoint)
    }

    /// The secondary button went up: told to the `TextureView` whose source
    /// took it going down, wherever the pointer is by now.
    public func secondaryRelease(at point: Point) {
        guard let (hit, owner) = secondaryTexture else { return }
        secondaryTexture = nil
        pointerLocation = point
        // Not to a view that has left the tree since.
        guard owner.standingRecord != nil, let target = hit.node.content.textureInput else { return }
        target.secondaryUp(hit.localPoint(for: point) ?? hit.localPoint)
    }

    /// `anchor` is where the panel goes (window coordinates); `location` is
    /// the same click in the menu's own node space, which is what
    /// `.contextMenu { location in … }` is handed.
    private func presentContextMenu(_ source: ContextMenuSource, at anchor: Point, location: Point) {
        presentMenu(source.items(at: location), at: anchor)
    }

    /// A `Menu` pressed as a button: its items open under the control that
    /// was just released, or at the pointer if no control was.
    private func presentMenu(_ items: AnyView) {
        let anchor = lastReleasedFrame.map { Point(x: $0.minX, y: $0.maxY + 2) } ?? pointerLocation
        if contextMenu != nil {
            dismissContextMenu()
        }
        presentMenu(items, at: anchor)
    }

    private func presentMenu(_ items: AnyView, at anchor: Point) {
        InputTrace.log("menu at \(anchor)")
        let controller = ContextMenuController(items: items) { [weak self] in
            self?.dismissContextMenu()
        }
        contextMenu = (anchor, controller)
        needsFullRebuild = true
    }

    private func dismissContextMenu() {
        guard contextMenu != nil else { return }
        InputTrace.log("context menu closed")
        contextMenu = nil
        needsFullRebuild = true
    }

    /// A scroll wheel / trackpad delta at the last known pointer position:
    /// for the innermost scroll view under it that scrolls that way.
    public func scroll(dx: Double, dy: Double) {
        guard let hit = rootNode?.hitTest(pointerLocation, matching: { $0.handlesScroll }),
              let target = hit.scrollChain(at: pointerLocation).scrollTarget(along: Point(x: dx, y: dy))
        else {
            InputTrace.log("scroll (\(dx), \(dy)) at \(pointerLocation) — no target")
            return
        }
        InputTrace.log("scroll (\(dx), \(dy)) at \(pointerLocation)")
        target.onScroll?(Point(x: dx, y: dy))
    }

    // MARK: - Trackpad gestures

    /// A trackpad pinch at `point`: `delta` is the change in scale since
    /// the last event, as AppKit reports it. Drives `MagnifyGesture`.
    public func magnify(phase: TrackpadGesturePhase, delta: Double, at point: Point) {
        pointerLocation = point
        arena.trackpad(.magnify, phase: phase, delta: delta, at: point) {
            rootNode?.pressChain(at: point) ?? PressChain()
        }
    }

    /// A trackpad rotation at `point`: `delta` is degrees counterclockwise
    /// since the last event, as AppKit reports it. Drives `RotateGesture`.
    public func rotate(phase: TrackpadGesturePhase, delta: Double, at point: Point) {
        pointerLocation = point
        arena.trackpad(.rotate, phase: phase, delta: delta, at: point) {
            rootNode?.pressChain(at: point) ?? PressChain()
        }
    }
}


// The three traces below exist only in a build made with `NUCLEANT_TRACE=1`
// in the environment (Package.swift defines `NUCLEANT_TRACE`); each is then
// switched on at run time by its own variable. In any other build their
// switches are the constant `false`, and every site guarded by one compiles
// away — nothing is checked or counted on a frame.

/// Opt-in dump of the placed display list, on when
/// `NUCLEANT_SWIFTUI_TRACE_LAYOUT` is set. The fastest way to tell a layout bug
/// from a rendering one: these are the exact rects handed to the renderer.
enum LayoutTrace {
    #if NUCLEANT_TRACE
    nonisolated(unsafe) static let isEnabled = ProcessInfo.processInfo.environment["NUCLEANT_SWIFTUI_TRACE_LAYOUT"] != nil
    #else
    static let isEnabled = false
    #endif

    static func dump(_ list: DisplayList) {
        for (index, command) in list.commands.enumerated() {
            switch command {
            case .shape(let draw):
                // Where it lands: a path in its own space is at its origin.
                let at = draw.bounds.origin + (draw.origin ?? .zero)
                nucleantLogError(String(
                    format: "[layout] %3d shape   x=%7.2f y=%7.2f w=%7.2f h=%7.2f\n",
                    index, at.x, at.y, draw.bounds.width, draw.bounds.height
                ))
            case .text(let draw):
                nucleantLogError(String(
                    format: "[layout] %3d text    x=%7.2f y=%7.2f w=%7.2f h=%7.2f  %@\n",
                    index, draw.frame.minX, draw.frame.minY, draw.frame.width, draw.frame.height,
                    draw.string
                ))
            case .image(let draw):
                nucleantLogError(String(
                    format: "[layout] %3d image   x=%7.2f y=%7.2f w=%7.2f h=%7.2f  %dx%d\n",
                    index, draw.frame.minX, draw.frame.minY, draw.frame.width, draw.frame.height,
                    draw.image.width, draw.image.height
                ))
            case .svg(let draw):
                nucleantLogError(String(
                    format: "[layout] %3d svg     x=%7.2f y=%7.2f w=%7.2f h=%7.2f  %.0fx%.0f\n",
                    index, draw.frame.minX, draw.frame.minY, draw.frame.width, draw.frame.height,
                    draw.image.size.width, draw.image.size.height
                ))
            case .canvas(let draw):
                nucleantLogError(String(
                    format: "[layout] %3d canvas  x=%7.2f y=%7.2f w=%7.2f h=%7.2f\n",
                    index, draw.frame.minX, draw.frame.minY, draw.frame.width, draw.frame.height
                ))
            }
        }
    }
}

/// Opt-in pointer tracing, on when `NUCLEANT_SWIFTUI_TRACE_INPUT` is set.
///
/// Writes to stderr because Swift's `print` is fully buffered off a terminal —
/// the reason a crashed or killed run appears to say nothing at all.
enum InputTrace {
    #if NUCLEANT_TRACE
    static let isEnabled = ProcessInfo.processInfo.environment["NUCLEANT_SWIFTUI_TRACE_INPUT"] != nil
    #else
    static let isEnabled = false
    #endif

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        nucleantLogError("[input] \(message())\n")
    }
}


/// Opt-in layout tracing, on when `NUCLEANT_SWIFTUI_TRACE_PERF` is set.
///
/// The counters are cache *misses*, not calls: `built` is how many nodes were
/// actually constructed, `measured` how many actually had to be sized, `text`
/// how many strings actually had to be measured, `layers` how many `.shader`
/// canvases had to be redrawn, `nodes` how many per-view render nodes, and
/// `window` whether the window canvas itself was. `reused` is the one gain
/// counter: subtrees grafted in from the previous pass. A rebuild whose miss
/// numbers climb with every pass means something is defeating a cache.
@MainActor
enum PerfTrace {
    #if NUCLEANT_TRACE
    static let isEnabled = ProcessInfo.processInfo.environment["NUCLEANT_SWIFTUI_TRACE_PERF"] != nil

    /// `NUCLEANT_SWIFTUI_TRACE_PERF=2` also names every view built or reused,
    /// with its path — the way to find out *why* a subtree is not being kept.
    static let isVerbose = ProcessInfo.processInfo.environment["NUCLEANT_SWIFTUI_TRACE_PERF"] == "2"
    #else
    static let isEnabled = false
    static let isVerbose = false
    #endif

    static func trace(_ message: @autoclosure () -> String) {
        guard isVerbose else { return }
        nucleantLogError("[perf]   \(message())\n")
    }

    static var textMeasures = 0
    static var nodesBuilt = 0
    /// Subtrees kept from the previous pass — counted at their root, so one
    /// reused row is one, however many nodes it spared.
    static var nodesReused = 0
    static var sizeCalls = 0
    /// `.shader` layers whose canvas was drawn again this pass — because the
    /// view under them drew something different, or moved by part of a
    /// pixel.
    static var layersDrawn = 0
    /// Per-view render nodes — automatic ones, `.drawingGroup()`,
    /// `ThorCanvas`, the overlay — painted again this pass, because what
    /// they hold changed.
    static var nodesDrawn = 0
    /// Subtrees not placed this pass: what they drew the pass before was
    /// appended — counted at their root (`PlacementCache.swift`).
    static var placementsKept = 0
    /// Of them, the ones placed at another origin: what they drew, moved.
    static var placementsMoved = 0

    static func reset() {
        textMeasures = 0
        nodesBuilt = 0
        nodesReused = 0
        sizeCalls = 0
        layersDrawn = 0
        nodesDrawn = 0
        placementsKept = 0
        placementsMoved = 0
    }

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        nucleantLogError("[perf] \(message())\n")
    }

    static func millis(since start: UInt64) -> String {
        millis(from: start, to: DispatchTime.now().uptimeNanoseconds)
    }

    static func millis(from start: UInt64, to end: UInt64) -> String {
        String(format: "%.1fms", Double(end - start) / 1_000_000)
    }
}
