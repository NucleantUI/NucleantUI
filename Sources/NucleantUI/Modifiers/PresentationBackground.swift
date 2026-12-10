//
//  PresentationBackground.swift
//  NucleantUI
//
//  `.presentationBackground(_:)` and
//  `.presentationBackground(alignment:content:)`: what a sheet's card or a
//  full-screen cover's page is filled with, in place of the system's
//  background.
//
//  A style travels up to the presentation as a preference, resolved where
//  it is written, and the card or page fills with it. A view can't travel
//  that way — it has to be built — so the modifier files it with the
//  presentation it is in (`PresentationBackgroundSlot`, in the content's
//  environment), and the card or page builds it beside the content and
//  draws it under it, filling the whole presentation.
//

import Observation

extension View {

    /// Sets the presentation background of the enclosing sheet using a shape
    /// style.
    ///
    /// The following example uses a pale yellow as the sheet background:
    ///
    /// ```swift
    /// @View
    /// struct ContentView {
    ///     @State private var showSettings = false
    ///
    ///     var body: some View {
    ///         Button("View Settings") {
    ///             showSettings = true
    ///         }
    ///         .sheet(isPresented: $showSettings) {
    ///             SettingsView()
    ///                 .presentationBackground(Color.yellow.opacity(0.3))
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// The `presentationBackground(_:)` modifier differs from the
    /// ``View/background(_:ignoresSafeAreaEdges:)`` modifier in several key
    /// ways. A presentation background:
    ///
    /// * Automatically fills the entire presentation.
    /// * Allows views behind the presentation to show through translucent
    ///   styles.
    ///
    /// It works on a full-screen cover too: `.presentationBackground(.clear)`
    /// leaves the window showing under the cover's content.
    ///
    /// - Parameter style: The shape style to use as the presentation
    ///   background.
    public func presentationBackground<S: ShapeStyle>(_ style: S) -> some View {
        _ModifierView(content: self, modifier: PresentationBackgroundStyleModifier(style: style))
    }

    /// Sets the presentation background of the enclosing sheet to a custom
    /// view.
    ///
    /// The following example uses a yellow view as the sheet background:
    ///
    /// ```swift
    /// @View
    /// struct ContentView {
    ///     @State private var showSettings = false
    ///
    ///     var body: some View {
    ///         Button("View Settings") {
    ///             showSettings = true
    ///         }
    ///         .sheet(isPresented: $showSettings) {
    ///             SettingsView()
    ///                 .presentationBackground {
    ///                     Color.yellow
    ///                 }
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// The `presentationBackground(alignment:content:)` modifier differs from
    /// the ``View/background(alignment:content:)`` modifier in several key
    /// ways. A presentation background:
    ///
    /// * Automatically fills the entire presentation.
    /// * Allows views behind the presentation to show through translucent
    ///   areas of the `content`.
    ///
    /// - Parameters:
    ///   - alignment: The alignment that the modifier uses to position the
    ///     implicit ``ZStack`` that groups the background views. The default is
    ///     ``Alignment/center``.
    ///   - content: The view to use as the background of the presentation.
    public func presentationBackground<V: View>(
        alignment: Alignment = .center,
        @ViewBuilder content: () -> V
    ) -> some View {
        _ModifierView(content: self, modifier: PresentationBackgroundViewModifier(
            background: AnyView(content()),
            alignment: alignment
        ))
    }
}

// MARK: - A style

/// The style background of the presentation a view is in, resolved where
/// it was written. The first one set wins, as one presentation has one
/// background.
struct PresentationBackgroundStyleKey: PreferenceKey {
    static let defaultValue: _ResolvedPaint? = nil

    static func reduce(value: inout _ResolvedPaint?, nextValue: () -> _ResolvedPaint?) {
        if value == nil {
            value = nextValue()
        }
    }
}

/// `.presentationBackground(_:)`: writes the style, resolved in the
/// environment it is written in, as the subtree's preference.
struct PresentationBackgroundStyleModifier<S: ShapeStyle>: PrimitiveModifier {
    let style: S

    func makeContent(_ context: inout BuildContext) -> PreferenceWriterContent<PresentationBackgroundStyleKey> {
        PreferenceWriterContent(value: style.paint(in: context.environment))
    }

    func _isEquivalent(to other: Self) -> Bool { false }
}

// MARK: - A view

/// Where the content of one presentation files its background view, for the
/// card or page to build. Owned by the presentation's layer, in the
/// content's environment.
///
/// `@Observable`, so filing rebuilds only the view that builds the
/// background (`PresentationBackdrop`), not the content that filed it.
@MainActor @Observable
final class PresentationBackgroundSlot {

    /// Each `.presentationBackground(alignment:content:)` in the content,
    /// by where it is in the tree.
    @ObservationIgnored
    private var filed: [[Int]: (view: AnyView, alignment: Alignment)] = [:]

    /// Bumped on every filing: the views can't be compared, so each one
    /// counts as a change, and the background shows what the content does.
    private var version = 0

    init() {}

    /// The background to draw: the first filed in tree order — an outer
    /// one's before an inner one's, siblings first to last.
    var current: (view: AnyView, alignment: Alignment)? {
        _ = version
        return filed.min { $0.key.lexicographicallyPrecedes($1.key) }?.value
    }

    func file(_ view: AnyView, alignment: Alignment, at path: [Int]) {
        filed[path] = (view, alignment)
        version &+= 1
    }

    func remove(at path: [Int]) {
        guard filed.removeValue(forKey: path) != nil else { return }
        version &+= 1
    }
}

private struct PresentationBackgroundSlotKey: EnvironmentKey {
    static let defaultValue: PresentationBackgroundSlot? = nil
}

extension EnvironmentValues {
    /// The background slot of the presentation being built — nil outside
    /// one.
    var presentationBackgroundSlot: PresentationBackgroundSlot? {
        get { self[PresentationBackgroundSlotKey.self] }
        set { self[PresentationBackgroundSlotKey.self] = newValue }
    }
}

/// `.presentationBackground(alignment:content:)`: files the view with the
/// presentation it is in, and takes it back when it leaves the tree.
/// Built again whenever its parent is: the view can't be compared, so it is
/// filed again, and the background shows the latest.
struct PresentationBackgroundViewModifier: PrimitiveModifier {
    let background: AnyView
    let alignment: Alignment

    func makeContent(_ context: inout BuildContext) -> EnvironmentContent {
        if let slot = context.environment.presentationBackgroundSlot {
            let path = context.path
            slot.file(background, alignment: alignment, at: path)
            context.effects.onDisappear(at: context.position) { [weak slot] in
                slot?.remove(at: path)
            }
        }
        return environmentContent(context)
    }

    func _isEquivalent(to other: PresentationBackgroundViewModifier) -> Bool { false }
}

extension View {
    /// Builds this view — a presentation's content — with `slot` as where
    /// its `.presentationBackground` views are filed.
    func _presentationBackgroundSlot(_ slot: PresentationBackgroundSlot) -> some View {
        _ModifierView(content: self, modifier: PresentationBackgroundSlotModifier(slot: slot))
    }
}

/// `_presentationBackgroundSlot(_:)`.
struct PresentationBackgroundSlotModifier: PrimitiveModifier {
    let slot: PresentationBackgroundSlot

    func modifyEnvironment(_ environment: inout EnvironmentValues) {
        environment.presentationBackgroundSlot = slot
    }

    func makeContent(_ context: inout BuildContext) -> EnvironmentContent {
        environmentContent(context)
    }

    func _isEquivalent(to other: PresentationBackgroundSlotModifier) -> Bool {
        slot === other.slot
    }
}

/// What a presentation's content filed as its background, in its alignment,
/// or nothing. Built after the content, so it finds what the content filed
/// in the same pass.
@View
struct PresentationBackdrop {
    let slot: PresentationBackgroundSlot

    var body: some View {
        if let background = slot.current {
            ZStack(alignment: background.alignment) {
                background.view
            }
        }
    }
}
