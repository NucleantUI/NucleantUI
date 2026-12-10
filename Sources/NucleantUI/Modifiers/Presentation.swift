//
//  Presentation.swift
//  NucleantUI
//
//  What `.sheet` and `.fullScreenCover` stand on: the host's stack of the
//  views it presents over its window, the overlay that draws them, and what
//  a presented view finds in its environment — `dismiss`, `isPresented`,
//  and everything the view that presented it had.
//
//  A presenting modifier keeps the stack in step with its binding. While
//  anything is on the stack the views under it take no input: no press,
//  hover, wheel or Tab reaches them.
//

import Observation

// MARK: - dismiss

/// An action that dismisses a presentation.
///
/// Read it from the environment of a view that a sheet or a full-screen
/// cover presents, and call it to put that view away:
///
/// ```swift
/// @View
/// struct SheetContents {
///     @Environment(\.dismiss) private var dismiss
///
///     var body: some View {
///         Button("Done") { dismiss() }
///     }
/// }
/// ```
///
/// The action belongs to the environment it is read in. Read in the view
/// that *presents* the sheet rather than in the sheet's content, it is that
/// view's own, and does nothing when that view is not presented itself.
@MainActor
public struct DismissAction {
    /// The presentation this dismisses; nil outside one.
    weak var source: PresentationSource?

    nonisolated init(source: PresentationSource? = nil) {
        self.source = source
    }

    /// Dismisses the view if it is currently presented.
    ///
    /// Don't call this method directly: call the action itself, as
    /// `dismiss()`.
    public func callAsFunction() {
        source?.dismiss?()
    }
}

extension DismissAction: ViewInput {
    /// The same action when it dismisses the same presentation.
    public func _isEquivalent(to other: DismissAction) -> Bool {
        source === other.source
    }
}

private struct DismissKey: EnvironmentKey {
    static var defaultValue: DismissAction { DismissAction() }
}

private struct IsPresentedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// An action that dismisses the current presentation.
    ///
    /// ```swift
    /// @Environment(\.dismiss) private var dismiss
    /// ```
    ///
    /// Call it to put away the sheet or the full-screen cover the view is
    /// in. It has no effect on a view that isn't currently presented; read
    /// `isPresented` to ask whether one is.
    public internal(set) var dismiss: DismissAction {
        get { self[DismissKey.self] }
        set { self[DismissKey.self] = newValue }
    }

    /// A Boolean value that indicates whether the view associated with this
    /// environment is currently presented.
    ///
    /// ```swift
    /// @Environment(\.isPresented) private var isPresented
    /// ```
    ///
    /// True inside what a sheet or a full-screen cover presents.
    public internal(set) var isPresented: Bool {
        get { self[IsPresentedKey.self] }
        set { self[IsPresentedKey.self] = newValue }
    }
}

// MARK: - interactiveDismissDisabled

extension View {

    /// Conditionally prevents interactive dismissal of presentations like
    /// popovers, sheets, and inspectors.
    ///
    /// Users can dismiss a sheet by pressing outside it or with Escape.
    /// Apply this modifier inside the sheet's content to take that away,
    /// leaving only what the content does itself — a button that sets the
    /// binding, or one that calls `dismiss`:
    ///
    /// ```swift
    /// .sheet(isPresented: $isShowingTerms) {
    ///     TermsOfService(areAccepted: $areTermsAccepted)
    ///         .interactiveDismissDisabled(!areTermsAccepted)
    /// }
    /// ```
    ///
    /// - Parameter isDisabled: Whether users can dismiss the presentation
    ///   themselves.
    public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View {
        preference(key: InteractiveDismissDisabledKey.self, value: isDisabled)
    }
}

/// `.interactiveDismissDisabled(_:)`, on its way up to the presentation it
/// is in: disabled when any view in the content says so.
struct InteractiveDismissDisabledKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

// MARK: - The source of a presentation

/// What a presenting modifier keeps for as long as its view stands: the
/// identity of its presentation, where in the tree it presents from, and
/// how to put what it presents away. A class, in the modifier's `@State`,
/// so the same one survives the rebuilds its binding causes.
@MainActor
final class PresentationSource {
    weak var presenter: PresentationPresenter?

    /// Where the presenting modifier stands, for the environment the
    /// presented view inherits.
    var owner: PositionHandle?

    /// Sets the modifier's binding to say nothing is presented. The latest
    /// build's, so it writes through the binding that build had.
    var dismiss: (@MainActor () -> Void)?

    /// What is presented now, when something is — for `onDismiss` to run
    /// once it no longer is.
    var presented: PresentationID?

    /// The node of what is presented, over the window, while it is.
    weak var layer: ViewNode?

    /// A sheet's drag and where it rests, for the host to report a drag on
    /// its card to. Nil for a full-screen cover.
    weak var interaction: SheetInteraction?

    /// `.interactiveDismissDisabled()` in what is presented: asked of the
    /// layer as it stands, when the user tries to dismiss it.
    var isInteractiveDismissDisabled: Bool {
        layer?.preference(InteractiveDismissDisabledKey.self) ?? false
    }

    init() {}

    /// The stack holds the source weakly, so a view that leaves the tree
    /// while presenting takes what it presents with it — the `@State` slot
    /// was the last thing holding this.
    ///
    /// On the main actor's next turn, not here: this runs while the tree
    /// lets go of the view, and when that is the host itself going, its
    /// overlay must not be told to rebuild — by then the presenter is gone
    /// too, and nothing is.
    deinit {
        guard let presenter else { return }
        let source = ObjectIdentifier(self)
        Task { @MainActor [weak presenter] in
            presenter?.dismiss(source: source)
        }
    }
}

/// One presentation: the modifier it comes from, and — for one presented
/// from an item — which item. A different item is a different
/// presentation: the one standing leaves and another arrives.
struct PresentationID: Hashable {
    let source: ObjectIdentifier
    let item: AnyHashable?
}

// MARK: - The host's stack

/// The sheets and full-screen covers open in a host, for its overlay to
/// draw. One per host, in the environment of every tree it builds.
///
/// `@Observable`, so the overlay — which reads `presentations` — is rebuilt
/// when one opens or closes, and only it.
@MainActor @Observable
public final class PresentationPresenter {

    /// One open presentation.
    struct Presentation: Identifiable {
        let id: PresentationID
        weak var source: PresentationSource?
        /// Everything it draws over the window — a sheet's card, a cover's
        /// page — with the presented view on it.
        let layer: AnyView
        /// Whether a press outside it, or Escape, dismisses it.
        let dismissesInteractively: Bool
    }

    /// What the overlay reads. The one on top last.
    private(set) var presentations: [Presentation] = []

    /// The same list, read without being tracked — `present` runs inside
    /// the presenting modifier's own build, and a tracked read there would
    /// make the modifier a reader of what it writes.
    @ObservationIgnored private var entries: [Presentation] = []

    /// Told when a presentation that was not open opens: the host takes
    /// the keys from the view under it.
    @ObservationIgnored var onPresent: (@MainActor () -> Void)?

    init() {}

    /// Whether anything is presented — the views under it then take no
    /// input.
    var isPresenting: Bool { !entries.isEmpty }

    /// The presentation on top, if any.
    var topmost: Presentation? { entries.last }

    /// Open `presentation`, in place of what its source has open already.
    /// Whether it is one that was not open before.
    @discardableResult
    func present(_ presentation: Presentation) -> Bool {
        let isNew: Bool
        if let index = entries.firstIndex(where: { $0.id.source == presentation.id.source }) {
            isNew = entries[index].id != presentation.id
            entries[index] = presentation
        } else {
            isNew = true
            entries.append(presentation)
        }
        presentations = entries
        return isNew
    }

    /// Close what `source` has open, if anything.
    func dismiss(source: ObjectIdentifier) {
        guard entries.contains(where: { $0.id.source == source }) else { return }
        entries.removeAll { $0.id.source == source }
        presentations = entries
    }

    /// Dismiss the presentation on top as the user does — a press outside
    /// it, Escape — where it lets them. Whether it did.
    @discardableResult
    func dismissTopmostInteractively() -> Bool {
        guard let top = entries.last, top.dismissesInteractively,
              let source = top.source, !source.isInteractiveDismissDisabled
        else { return false }
        // Off the stack at once, so the overlay is dirty this frame; the
        // binding follows on the next.
        dismiss(source: top.id.source)
        source.dismiss?()
        return true
    }
}

extension PresentationPresenter: ViewInput {
    /// One per host, for its lifetime.
    public func _isEquivalent(to other: PresentationPresenter) -> Bool {
        self === other
    }
}

private struct PresentationPresenterKey: EnvironmentKey {
    static let defaultValue: PresentationPresenter? = nil
}

extension EnvironmentValues {
    /// The host's stack of open sheets and covers, set for every tree it
    /// builds.
    public var presentationPresenter: PresentationPresenter? {
        get { self[PresentationPresenterKey.self] }
        set { self[PresentationPresenterKey.self] = newValue }
    }
}

// MARK: - Presenting

extension View {
    /// Keeps the host's stack in step with a presenting modifier: `layer`
    /// is on it while there is one, under `id`, and off it otherwise.
    func _presents(
        _ layer: AnyView?,
        id: PresentationID?,
        from source: PresentationSource,
        dismissesInteractively: Bool,
        dismiss: @escaping @MainActor () -> Void,
        onDismiss: (() -> Void)?
    ) -> some View {
        _ModifierView(content: self, modifier: PresentingModifier(
            layer: layer,
            id: id,
            source: source,
            dismissesInteractively: dismissesInteractively,
            dismiss: dismiss,
            onDismiss: onDismiss
        ))
    }
}

/// `_presents(_:id:from:…)`. Built again whenever its parent is: what it
/// presents is a view, which is not compared.
struct PresentingModifier: PrimitiveModifier {
    let layer: AnyView?
    let id: PresentationID?
    let source: PresentationSource
    let dismissesInteractively: Bool
    let dismiss: @MainActor () -> Void
    let onDismiss: (() -> Void)?

    func makeContent(_ context: inout BuildContext) -> EnvironmentContent {
        let presenter = context.environment.presentationPresenter
        source.presenter = presenter
        source.owner = context.position.handle
        source.dismiss = dismiss

        let previous = source.presented
        if let layer, let id, let presenter {
            let isNew = presenter.present(PresentationPresenter.Presentation(
                id: id,
                source: source,
                layer: layer,
                dismissesInteractively: dismissesInteractively
            ))
            source.presented = id
            if isNew {
                context.effects.afterPass { [weak presenter] in presenter?.onPresent?() }
            }
        } else {
            presenter?.dismiss(source: ObjectIdentifier(source))
            source.presented = nil
        }
        // What was presented no longer is: put away, or another item's
        // presentation in its place. After the pass, so a state write in
        // the action lands in the next frame.
        if let previous, previous != source.presented, let onDismiss {
            context.effects.afterPass(onDismiss)
        }
        return environmentContent(context)
    }

    func _isEquivalent(to other: PresentingModifier) -> Bool { false }
}

// MARK: - The presented view's environment

extension View {
    /// Builds this view — what a presentation shows — in the environment
    /// of the view that presented it, with `dismiss` and `isPresented` set
    /// for the presentation.
    func _presented(from source: PresentationSource?) -> some View {
        _ModifierView(content: self, modifier: PresentedEnvironmentModifier(source: source))
    }
}

/// `_presented(from:)`. The presented view is built in the overlay, beside
/// the app's root rather than under the view that presented it, so what
/// that view had in its environment — an object set with `.environment`, a
/// tint, a font — is put there for it: the environment the presenting
/// modifier stands under, as it is now.
struct PresentedEnvironmentModifier: PrimitiveModifier {
    weak var source: PresentationSource?

    func modifyEnvironment(_ environment: inout EnvironmentValues) {
        if let inherited = source?.owner?.standingRecord?.environment {
            environment = inherited
        }
        // Where the presenting view was is not where the presented one is:
        // not on that view's navigation stack, nor in its menu.
        environment.navigationRouter = nil
        environment.navigationScreen = nil
        environment.dismiss = DismissAction(source: source)
        environment.isPresented = true
    }

    func makeContent(_ context: inout BuildContext) -> EnvironmentContent {
        environmentContent(context)
    }

    func _isEquivalent(to other: PresentedEnvironmentModifier) -> Bool { false }
}

// MARK: - The overlay

/// What `ViewHost` puts over the tree while sheets or covers are open: for
/// each, the bottom one first, a scrim over what is under it and then its
/// layer. A scrim fades in and out; a layer comes up from the bottom edge
/// and leaves the same way.
@View
struct PresentationOverlay {
    let presenter: PresentationPresenter
    /// What the window keeps clear at its edges, for the layers to lay
    /// their content out inside.
    let safeArea: SafeArea

    static let animation = Animation.spring(duration: 0.4, bounce: 0)

    var body: some View {
        let presentations = presenter.presentations
        let parts = presentations.flatMap { presentation in
            [
                PresentationPart(presentation: presentation, isScrim: true),
                PresentationPart(presentation: presentation, isScrim: false),
            ]
        }
        ZStack(alignment: .topLeading) {
            ForEach(parts) { part in
                PresentationPartView(part: part, presenter: presenter, safeArea: safeArea)
                    .transition(part.isScrim ? AnyTransition.opacity : AnyTransition.move(edge: .bottom))
            }
        }
        .animation(Self.animation, value: presentations.map(\.id))
    }
}

/// A presentation's scrim, or its layer: the two come and go together but
/// each in its own way, so each is a child of the overlay.
struct PresentationPart: Identifiable {
    struct ID: Hashable {
        let presentation: PresentationID
        let isScrim: Bool
    }

    let presentation: PresentationPresenter.Presentation
    let isScrim: Bool

    var id: ID { ID(presentation: presentation.id, isScrim: isScrim) }
}

/// One part of a presentation, over the whole window.
@View
struct PresentationPartView {
    let part: PresentationPart
    let presenter: PresentationPresenter
    let safeArea: SafeArea

    var body: some View {
        if part.isScrim {
            // A press outside a sheet dismisses it, where the sheet lets
            // it, and goes no further — nothing under the scrim gets it.
            Color.black.opacity(0.32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                ._hitTarget(HitTarget(onPress: { [presenter, id = part.presentation.id] _ in
                    guard presenter.topmost?.id == id else { return }
                    presenter.dismissTopmostInteractively()
                }))
        } else {
            let source = part.presentation.source
            part.presentation.layer
                ._presented(from: source)
                ._presentationLayer(of: source, safeArea: safeArea)
        }
    }
}

extension View {
    /// Places this view — the layer of `source`'s presentation — over the
    /// whole of what it is offered, with `safeArea` for it to lay its
    /// content out inside.
    func _presentationLayer(of source: PresentationSource?, safeArea: SafeArea) -> some View {
        _ModifierView(content: self, modifier: PresentationLayerModifier(source: source, safeArea: safeArea))
    }
}

/// `_presentationLayer(of:safeArea:)`.
struct PresentationLayerModifier: PrimitiveModifier {
    weak var source: PresentationSource?
    let safeArea: SafeArea

    func makeContent(_ context: inout BuildContext) -> PresentationLayerContent {
        PresentationLayerContent(source: source, safeArea: safeArea)
    }

    func _isEquivalent(to other: PresentationLayerModifier) -> Bool {
        source === other.source && safeArea == other.safeArea
    }
}

/// The overlay is placed over the whole window with no safe area; a
/// presentation's layer gets the window's back. Its node is the source's
/// to ask what the content says about being dismissed.
struct PresentationLayerContent: NodeContent {
    weak var source: PresentationSource?
    let safeArea: SafeArea

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        source?.layer = node
        var inside = context
        inside.safeArea = safeArea
        node.singleChild?.place(in: rect, proposal: proposal, context: inside, into: &list)
    }
}
