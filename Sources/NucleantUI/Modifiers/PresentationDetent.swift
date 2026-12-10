//
//  PresentationDetent.swift
//  NucleantUI
//
//  `.presentationDetents(_:)` and `.presentationDetents(_:selection:)`: the
//  heights a sheet along the bottom of the window rests at. Written inside
//  the sheet's content, they travel up to the sheet as a preference; the
//  sheet resolves them against the height it can have, rests at the one
//  selected, and moves between them as it is dragged (SheetInteraction).
//

/// A type that represents a height where a sheet naturally rests.
///
/// ```swift
/// .sheet(isPresented: $showSettings) {
///     SettingsView()
///         .presentationDetents([.medium, .large])
/// }
/// ```
///
/// A sheet rests at detents while it runs along the bottom of the window —
/// in a window narrower than 600 points. In the middle of a wider one it is
/// as large as its content asks to be, and its detents are not used.
public struct PresentationDetent: Hashable, Sendable {

    enum Kind: Hashable, Sendable {
        case medium
        case large
        case fraction(Double)
        case height(Double)
        case custom(ObjectIdentifier)
    }

    let kind: Kind
    /// A custom detent's height: its type's `height(in:)`.
    private let resolver: (@MainActor @Sendable (Context) -> Double?)?

    private init(kind: Kind, resolver: (@MainActor @Sendable (Context) -> Double?)? = nil) {
        self.kind = kind
        self.resolver = resolver
    }

    /// The system detent for a sheet that's approximately half the height of
    /// the screen, and is inactive in compact height.
    public static let medium = PresentationDetent(kind: .medium)

    /// The system detent for a sheet at full height.
    public static let large = PresentationDetent(kind: .large)

    /// A custom detent with the specified fractional height.
    public static func fraction(_ fraction: Double) -> PresentationDetent {
        PresentationDetent(kind: .fraction(fraction))
    }

    /// A custom detent with the specified height.
    public static func height(_ height: Double) -> PresentationDetent {
        PresentationDetent(kind: .height(height))
    }

    /// A custom detent with a calculated height.
    ///
    /// ```swift
    /// private struct BarDetent: CustomPresentationDetent {
    ///     static func height(in context: Context) -> Double? {
    ///         max(44, context.maxDetentValue * 0.1)
    ///     }
    /// }
    ///
    /// extension PresentationDetent {
    ///     static let bar = Self.custom(BarDetent.self)
    /// }
    /// ```
    public static func custom<D: CustomPresentationDetent>(_ type: D.Type) -> PresentationDetent {
        PresentationDetent(kind: .custom(ObjectIdentifier(type))) { context in
            D.height(in: context)
        }
    }

    /// Information that you use to calculate the presentation's height.
    @dynamicMemberLookup
    public struct Context {

        /// The height that the presentation appears in.
        public let maxDetentValue: Double

        /// What the sheet's content is built in.
        let environment: EnvironmentValues

        /// Returns the value specified by the keyPath from the environment.
        ///
        /// This uses the environment from where the sheet is shown, not the
        /// environment where the presentation modifier is applied.
        public subscript<T>(dynamicMember keyPath: KeyPath<EnvironmentValues, T>) -> T {
            environment[keyPath: keyPath]
        }
    }

    /// The height of a sheet's content resting here, out of
    /// `context.maxDetentValue`; nil for a detent that is inactive.
    @MainActor
    func height(in context: Context) -> Double? {
        let height: Double?
        switch kind {
        case .medium:
            height = context.maxDetentValue / 2
        case .large:
            height = context.maxDetentValue
        case .fraction(let fraction):
            height = context.maxDetentValue * fraction
        case .height(let points):
            height = points
        case .custom:
            height = resolver?(context)
        }
        return height.map { min(max($0, 0), context.maxDetentValue) }
    }

    public static func == (a: PresentationDetent, b: PresentationDetent) -> Bool {
        a.kind == b.kind
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
    }
}

/// The definition of a custom detent with a calculated height.
///
/// ```swift
/// private struct BarDetent: CustomPresentationDetent {
///     static func height(in context: Context) -> Double? {
///         max(44, context.maxDetentValue * 0.1)
///     }
/// }
/// ```
public protocol CustomPresentationDetent {

    /// Calculates and returns a height based on the context.
    ///
    /// - Parameter context: Information that can help to determine the
    ///   height of the detent.
    ///
    /// - Returns: The height of the detent, or `nil` if the detent should be
    ///   inactive based on the `context` input.
    @MainActor
    static func height(in context: Self.Context) -> Double?
}

extension CustomPresentationDetent {

    /// Information that you can use to calculate the height of a custom detent.
    public typealias Context = PresentationDetent.Context
}

// MARK: - The modifiers

extension View {

    /// Sets the available detents for the enclosing sheet.
    ///
    /// By default, sheets support the ``PresentationDetent/large`` detent.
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
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// The sheet opens at the smallest of them. People drag it from one to
    /// another, and down past the smallest to dismiss it, unless the content
    /// has `.interactiveDismissDisabled()`.
    ///
    /// - Parameter detents: A set of supported detents for the sheet.
    ///   If you provide more that one detent, people can drag the sheet
    ///   to resize it.
    public func presentationDetents(_ detents: Set<PresentationDetent>) -> some View {
        _ModifierView(content: self, modifier: PresentationDetentsModifier(
            detents: detents,
            selection: nil,
            select: nil
        ))
    }

    /// Sets the available detents for the enclosing sheet, giving you
    /// programmatic control of the currently selected detent.
    ///
    /// By default, sheets support the ``PresentationDetent/large`` detent.
    ///
    /// ```swift
    /// @View
    /// struct ContentView {
    ///     @State private var showSettings = false
    ///     @State private var settingsDetent = PresentationDetent.medium
    ///
    ///     var body: some View {
    ///         Button("View Settings") {
    ///             showSettings = true
    ///         }
    ///         .sheet(isPresented: $showSettings) {
    ///             SettingsView()
    ///                 .presentationDetents(
    ///                     [.medium, .large],
    ///                     selection: $settingsDetent
    ///                  )
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// Setting the binding moves the sheet to that detent — animated when
    /// the write is in `withAnimation`. Dragging the sheet to another detent
    /// sets the binding.
    ///
    /// - Parameters:
    ///   - detents: A set of supported detents for the sheet.
    ///     If you provide more that one detent, people can drag the sheet
    ///     to resize it.
    ///   - selection: A ``Binding`` to the currently selected detent.
    ///     Ensure that the value matches one of the detents that you
    ///     provide for the `detents` parameter.
    public func presentationDetents(
        _ detents: Set<PresentationDetent>,
        selection: Binding<PresentationDetent>
    ) -> some View {
        SelectedPresentationDetents(content: self, detents: detents, selection: selection)
    }
}

/// `.presentationDetents(_:selection:)`: reads the selection in a body of
/// its own, so a write to it — from the app or from a drag — builds this
/// again and the sheet hears of the new value.
@View
struct SelectedPresentationDetents<Content: View> {
    let content: Content
    let detents: Set<PresentationDetent>
    let selection: Binding<PresentationDetent>

    var body: some View {
        let selection = self.selection
        _ModifierView(content: content, modifier: PresentationDetentsModifier(
            detents: detents,
            selection: selection.wrappedValue,
            select: { selection.wrappedValue = $0 }
        ))
    }
}

/// What a sheet's content says about its detents, on its way up to the
/// sheet.
struct SheetDetents {
    let detents: Set<PresentationDetent>
    /// The selection binding's value, when there is a binding.
    let selection: PresentationDetent?
    /// Writes the selection binding.
    let select: (@MainActor (PresentationDetent) -> Void)?
    /// Where the content is built — a custom detent's context reads it.
    let environment: EnvironmentValues
}

/// The detents of the sheet a view is in. The first one set wins, as one
/// sheet rests at one set of heights.
struct PresentationDetentsKey: PreferenceKey {
    static let defaultValue: SheetDetents? = nil

    static func reduce(value: inout SheetDetents?, nextValue: () -> SheetDetents?) {
        if value == nil {
            value = nextValue()
        }
    }
}

/// Both `.presentationDetents` forms: writes the detents, and the
/// environment they are resolved in, as the subtree's preference.
struct PresentationDetentsModifier: PrimitiveModifier {
    let detents: Set<PresentationDetent>
    let selection: PresentationDetent?
    let select: (@MainActor (PresentationDetent) -> Void)?

    func makeContent(_ context: inout BuildContext) -> PreferenceWriterContent<PresentationDetentsKey> {
        PreferenceWriterContent(value: SheetDetents(
            detents: detents,
            selection: selection,
            select: select,
            environment: context.environment
        ))
    }

    func _isEquivalent(to other: PresentationDetentsModifier) -> Bool { false }
}
