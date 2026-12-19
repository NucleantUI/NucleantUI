//
//  PresentationCornerRadius.swift
//  NucleantUI
//
//  `.presentationCornerRadius(_:)`: how round a sheet's card is. Written
//  inside the sheet's content, it travels up to the sheet as a preference;
//  the sheet's placement reads it (SheetInteraction).
//

extension View {

    /// Requests that the presentation have a specific corner radius.
    ///
    /// Use this modifier to change the corner radius of a presentation.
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
    ///                 .presentationCornerRadius(21)
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// It rounds a sheet's card along the bottom of the window and in the
    /// middle of a wide one, and the content is cut to it. A full-screen
    /// cover has no corners to round.
    ///
    /// - Parameter cornerRadius: The corner radius, or `nil` to use the system
    ///   default.
    public func presentationCornerRadius(_ cornerRadius: Double?) -> some View {
        _ModifierView(content: self, modifier: PresentationCornerRadiusModifier(cornerRadius: cornerRadius))
    }
}

/// The corner radius of the sheet a view is in. The first one set other
/// than `nil` wins, as one card has one radius.
struct PresentationCornerRadiusKey: PreferenceKey {
    static let defaultValue: Double? = nil

    static func reduce(value: inout Double?, nextValue: () -> Double?) {
        if value == nil {
            value = nextValue()
        }
    }
}

/// `.presentationCornerRadius(_:)`: writes the radius as the subtree's
/// preference.
struct PresentationCornerRadiusModifier: PrimitiveModifier {
    let cornerRadius: Double?

    func makeContent(_ context: inout BuildContext) -> PreferenceWriterContent<PresentationCornerRadiusKey> {
        PreferenceWriterContent(value: cornerRadius)
    }

    func _isEquivalent(to other: PresentationCornerRadiusModifier) -> Bool {
        cornerRadius == other.cornerRadius
    }
}
