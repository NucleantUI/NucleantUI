//
//  PresentationDragIndicator.swift
//  NucleantUI
//
//  `.presentationDragIndicator(_:)`: whether a sheet's card has the bar
//  along its top that shows it can be dragged. Written inside the sheet's
//  content, it travels up to the sheet as a preference; the sheet's
//  placement reads it (SheetInteraction).
//

extension View {

    /// Sets the visibility of the drag indicator on top of a sheet.
    ///
    /// You can show a drag indicator when it isn't apparent that a
    /// sheet can resize or when the sheet can't dismiss interactively.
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
    ///                 .presentationDragIndicator(.visible)
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// With `.automatic` a sheet along the bottom of the window has the
    /// indicator when it rests at more than one detent, and a sheet in the
    /// middle of a wide window has none. `.visible` shows it on either, and
    /// `.hidden` on neither. A drag that starts on the indicator always
    /// moves the sheet — see ``View/presentationContentInteraction(_:)``.
    ///
    /// - Parameter visibility: The preferred visibility of the drag indicator.
    public func presentationDragIndicator(_ visibility: Visibility) -> some View {
        _ModifierView(content: self, modifier: PresentationDragIndicatorModifier(visibility: visibility))
    }
}

/// The drag indicator of the sheet a view is in. The first one set other
/// than `.automatic` wins, as one sheet has one indicator.
struct PresentationDragIndicatorKey: PreferenceKey {
    static let defaultValue = Visibility.automatic

    static func reduce(value: inout Visibility, nextValue: () -> Visibility) {
        if value == .automatic {
            value = nextValue()
        }
    }
}

/// `.presentationDragIndicator(_:)`: writes the visibility as the subtree's
/// preference.
struct PresentationDragIndicatorModifier: PrimitiveModifier {
    let visibility: Visibility

    func makeContent(_ context: inout BuildContext) -> PreferenceWriterContent<PresentationDragIndicatorKey> {
        PreferenceWriterContent(value: visibility)
    }

    func _isEquivalent(to other: PresentationDragIndicatorModifier) -> Bool {
        visibility == other.visibility
    }
}
