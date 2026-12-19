//
//  PresentationContentInteraction.swift
//  NucleantUI
//
//  `.presentationContentInteraction(_:)`: which goes first when a finger
//  pushes up on a scroll view in a sheet that can still grow — the sheet
//  growing, or the content scrolling. Written inside the sheet's content,
//  it travels up to the sheet as a preference; the sheet's placement keeps
//  it for the host to ask when a drag starts (SheetInteraction).
//

/// A behavior that you can use to influence how a presentation responds to
/// swipe gestures.
///
/// Use values of this type with the
/// ``View/presentationContentInteraction(_:)`` modifier.
public struct PresentationContentInteraction: Equatable, Sendable {

    enum Behavior: Equatable, Sendable {
        case automatic
        case resizes
        case scrolls
    }

    let behavior: Behavior

    private init(_ behavior: Behavior) {
        self.behavior = behavior
    }

    /// The default swipe behavior for the presentation.
    public static let automatic = PresentationContentInteraction(.automatic)

    /// A behavior that prioritizes resizing a presentation when swiping, rather
    /// than scrolling the content of the presentation.
    public static let resizes = PresentationContentInteraction(.resizes)

    /// A behavior that prioritizes scrolling the content of a presentation when
    /// swiping, rather than resizing the presentation.
    public static let scrolls = PresentationContentInteraction(.scrolls)
}

extension View {

    /// Configures the behavior of swipe gestures on a presentation.
    ///
    /// By default, when a person swipes up on a scroll view in a resizable
    /// presentation, the presentation grows to the next detent. A scroll view
    /// embedded in the presentation only scrolls after the presentation
    /// reaches its largest size. Use this modifier to control which action
    /// takes precedence.
    ///
    /// For example, you can request that swipe gestures scroll content first,
    /// resizing the sheet only after hitting the end of the scroll view, by
    /// passing the ``PresentationContentInteraction/scrolls`` value to this
    /// modifier:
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
    ///                 .presentationDetents([.medium, .large])
    ///                 .presentationContentInteraction(.scrolls)
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// People can always resize your presentation using the drag indicator.
    /// Pulled down, a scroll view scrolls until it is at its top either
    /// way, and only then does the sheet move.
    ///
    /// - Parameter behavior: The requested behavior.
    public func presentationContentInteraction(_ behavior: PresentationContentInteraction) -> some View {
        _ModifierView(content: self, modifier: PresentationContentInteractionModifier(behavior: behavior))
    }
}

/// The content interaction of the sheet a view is in. The first one set
/// other than `.automatic` wins, as one sheet takes a drag one way.
struct PresentationContentInteractionKey: PreferenceKey {
    static let defaultValue = PresentationContentInteraction.automatic

    static func reduce(value: inout PresentationContentInteraction, nextValue: () -> PresentationContentInteraction) {
        if value == .automatic {
            value = nextValue()
        }
    }
}

/// `.presentationContentInteraction(_:)`: writes the behavior as the
/// subtree's preference.
struct PresentationContentInteractionModifier: PrimitiveModifier {
    let behavior: PresentationContentInteraction

    func makeContent(_ context: inout BuildContext) -> PreferenceWriterContent<PresentationContentInteractionKey> {
        PreferenceWriterContent(value: behavior)
    }

    func _isEquivalent(to other: PresentationContentInteractionModifier) -> Bool {
        behavior == other.behavior
    }
}
