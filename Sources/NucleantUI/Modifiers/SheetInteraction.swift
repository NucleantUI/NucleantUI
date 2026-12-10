//
//  SheetInteraction.swift
//  NucleantUI
//
//  Dragging a sheet. A press on a sheet's card that moves up or down is
//  the sheet's, unless something under it takes drags itself — a slider, a
//  text editor, a drag gesture — or, on a touch host, a scroll view under it
//  can still scroll that way: pulled down it scrolls until it is at its
//  top; pushed up it scrolls once the sheet is at its largest detent, or —
//  with `.presentationContentInteraction(.scrolls)` — until it is at its
//  end. A press on the drag indicator is always the sheet's. The host
//  decides, as it decides between a tap and a scroll (`ViewHost`), and
//  reports the drag here.
//
//  The card follows the drag: between the sheet's detents it grows and
//  shrinks, past the largest it stretches a little, and below the smallest
//  it moves down. Let go at rest, it goes to the nearest detent; flicked,
//  to the next detent the way it was going. Down past the smallest, when
//  the content lets it be dismissed, the sheet is dismissed. A sheet in
//  the middle of a wide window has no detents: dragged down it moves down,
//  and far enough or fast enough it is dismissed.
//

import Observation

/// One sheet's drag, and where it rests. In the sheet's `@State`: what it
/// observes is what the sheet is placed by, so a drag lays it out again.
@MainActor @Observable
final class SheetInteraction {

    /// The detent the sheet rests at, when its content gives no selection
    /// binding — nil for the smallest.
    var ownSelection: PresentationDetent?

    /// How far the press dragging the card has moved since it went down,
    /// down positive. The placement turns it into where the card is.
    var dragOffset = 0.0

    // MARK: What the last placement worked out

    /// The presentation this sheet is.
    @ObservationIgnored weak var source: PresentationSource?

    /// Where the card was placed, in the window.
    @ObservationIgnored var cardFrame = Rect.zero

    /// How far the card's shape goes on past its bottom edge — see
    /// `SheetCardContent`.
    @ObservationIgnored var overhang = 0.0

    /// How round the card is: the content's `.presentationCornerRadius`,
    /// or the system's.
    @ObservationIgnored var cornerRadius = SheetCardContent.cornerRadius

    /// Whether the card has its drag indicator along its top.
    @ObservationIgnored var showsDragIndicator = false

    /// Which goes first when a press pushes up on a scroll view in the
    /// sheet: the sheet growing, or the content scrolling.
    @ObservationIgnored var contentInteraction = PresentationContentInteraction.automatic

    /// Whether the card runs along the window's bottom and rests at
    /// detents, rather than floating in the middle.
    @ObservationIgnored var isAlongBottom = false

    /// The card heights it can rest at, smallest first, with their
    /// detents. In the middle of a wide window, the card's one height.
    @ObservationIgnored var stops: [(detent: PresentationDetent?, height: Double)] = []

    /// The card's height at rest, at the selected detent.
    @ObservationIgnored var restingHeight = 0.0

    /// The detent it rests at.
    @ObservationIgnored var selected: PresentationDetent?

    /// Moves the sheet to another detent: writes the content's selection
    /// binding, or `ownSelection`.
    @ObservationIgnored var select: (@MainActor (PresentationDetent) -> Void)?

    /// The drag's recent offsets, for how fast it was going when let go.
    @ObservationIgnored private var samples: [(time: Double, offset: Double)] = []

    init() {}

    /// How a sheet settles once let go.
    static let settling = Animation.spring(duration: 0.35, bounce: 0)

    /// How far ahead of where it was let go a sheet in the middle is taken
    /// to be heading, in seconds of the speed it had.
    static let projection = 0.18

    /// Faster than this, in points a second, a sheet along the bottom let
    /// go of is flicked: it goes on to the next detent that way, however
    /// near the one it left.
    static let flickSpeed = 500.0

    /// Whether the content lets the sheet be dismissed by the user.
    var dismissesInteractively: Bool {
        guard let source else { return false }
        return !source.isInteractiveDismissDisabled
    }

    /// Whether it can grow: along the bottom, below its largest detent.
    var canGrow: Bool {
        guard isAlongBottom, let largest = stops.last else { return false }
        return restingHeight < largest.height - 0.5
    }

    // MARK: The drag

    /// Around the drag indicator, along the card's top: a press here drags
    /// the sheet whatever is under it.
    var indicatorArea: Rect {
        let size = SheetCardContent.indicatorReach
        return Rect(x: cardFrame.midX - size.width / 2, y: cardFrame.minY, width: size.width, height: size.height)
    }

    /// Whether a press on the card that went down at `start` and has moved
    /// `dy` points, mostly up or down, is the sheet's — with `scroller` the
    /// scroll view under the press that scrolls up and down, if any.
    func takesDrag(dy: Double, startingAt start: Point, over scroller: Scroller?) -> Bool {
        if showsDragIndicator, indicatorArea.contains(start) {
            return true
        }
        guard let scroller else { return true }
        if dy > 0 {
            // Pulled down: once the content is at its top.
            return scroller.offset.y <= scroller.verticalBounds.lowerBound + 0.5
        }
        switch contentInteraction.behavior {
        case .scrolls:
            // Pushed up: the content scrolls to its end first.
            return canGrow && scroller.offset.y >= scroller.verticalBounds.upperBound - 0.5
        case .automatic, .resizes:
            // Pushed up: the sheet grows first.
            return canGrow
        }
    }

    /// The press has moved `offset` points down since it went down.
    func dragChanged(to offset: Double, at time: Double) {
        samples.append((time, offset))
        if samples.count > 8 {
            samples.removeFirst(samples.count - 8)
        }
        dragOffset = offset
    }

    /// Let go at `time`: rest at the detent it was heading for, or dismiss.
    func dragEnded(at time: Double) {
        let velocity = velocity(at: time)
        let offset = dragOffset
        samples = []

        if isAlongBottom {
            let visible = restingHeight - offset
            let target: (detent: PresentationDetent?, height: Double)?
            if velocity > Self.flickSpeed {
                // Flicked down: the next detent below — none, past the
                // smallest, is dismissing it.
                target = stops.last { $0.height < visible - 0.5 }
            } else if velocity < -Self.flickSpeed {
                // Flicked up: the next detent above, or the largest.
                target = stops.first { $0.height > visible + 0.5 } ?? stops.last
            } else {
                // Let go at rest: the nearest detent — or nothing, nearer
                // still, which is dismissing it.
                var nearest: (detent: PresentationDetent?, height: Double)?
                for stop in stops where nearest == nil || abs(stop.height - visible) < abs(nearest!.height - visible) {
                    nearest = stop
                }
                if let found = nearest, visible < abs(found.height - visible) {
                    target = nil
                } else {
                    target = nearest
                }
            }
            guard let target else {
                if dismissesInteractively {
                    dismiss()
                } else {
                    withAnimation(Self.settling) { dragOffset = 0 }
                }
                return
            }
            withAnimation(Self.settling) {
                dragOffset = 0
                if let detent = target.detent, detent != selected {
                    select?(detent)
                }
            }
        } else {
            let heading = offset + velocity * Self.projection
            if dismissesInteractively, heading > restingHeight / 3 {
                dismiss()
                return
            }
            withAnimation(Self.settling) { dragOffset = 0 }
        }
    }

    /// The drag stopped without being let go — the system took the
    /// pointer: back to where it rests.
    func dragCancelled() {
        samples = []
        withAnimation(Self.settling) { dragOffset = 0 }
    }

    /// Down positive, in points a second: over the last tenth of a second
    /// of the drag, and none when it had stopped before it was let go.
    private func velocity(at time: Double) -> Double {
        guard let last = samples.last, time - last.time < 0.08 else { return 0 }
        guard let first = samples.first(where: { last.time - $0.time <= 0.1 }) else { return 0 }
        let elapsed = last.time - first.time
        guard elapsed > 0.004 else { return 0 }
        return (last.offset - first.offset) / elapsed
    }

    private func dismiss() {
        guard let source else { return }
        // Off the stack at once, so the overlay is dirty this frame; the
        // binding follows on the next. The card leaves from where the drag
        // left it.
        source.presenter?.dismiss(source: ObjectIdentifier(source))
        source.dismiss?()
    }

    // MARK: Placing the card

    /// The card in `area` — its frame, the drag applied — and what the
    /// drag will need, worked out along the bottom from `detents` and the
    /// content's `.presentationDragIndicator` and
    /// `.presentationContentInteraction`.
    func placeAlongBottom(
        in rect: Rect,
        top: Double,
        bottomInset: Double,
        detents: SheetDetents?,
        dragIndicator: Visibility,
        contentInteraction: PresentationContentInteraction,
        dragOffset: Double,
        ownSelection: PresentationDetent?
    ) -> Rect {
        let full = max(0, rect.maxY - top)
        let context = PresentationDetent.Context(
            maxDetentValue: max(0, full - bottomInset),
            environment: detents?.environment ?? EnvironmentValues()
        )
        let given = detents?.detents ?? []
        var resolved: [(detent: PresentationDetent?, height: Double)] = (given.isEmpty ? [.large] : Array(given))
            .compactMap { detent in detent.height(in: context).map { (detent, $0 + bottomInset) } }
            .sorted { $0.height < $1.height }
        if resolved.isEmpty {
            resolved = [(PresentationDetent.large, full)]
        }
        let wanted = detents?.selection ?? ownSelection
        let resting = resolved.first { $0.detent == wanted } ?? resolved[0]

        isAlongBottom = true
        stops = resolved
        selected = resting.detent
        restingHeight = resting.height
        switch dragIndicator {
        case .automatic: showsDragIndicator = resolved.count > 1
        case .visible: showsDragIndicator = true
        case .hidden: showsDragIndicator = false
        }
        self.contentInteraction = contentInteraction
        if let write = detents?.select {
            select = write
        } else {
            select = { [weak self] detent in self?.ownSelection = detent }
        }

        let smallest = resolved[0].height
        let largest = resolved[resolved.count - 1].height
        let visible = resting.height - dragOffset
        var height = visible
        var shift = 0.0
        if visible > largest {
            height = largest + Self.rubberBand(visible - largest, over: full)
        } else if visible < smallest {
            height = smallest
            let under = smallest - visible
            shift = dismissesInteractively ? under : Self.rubberBand(under, over: smallest)
        }
        return Rect(x: rect.minX, y: rect.maxY - height + shift, width: rect.width, height: height)
    }

    /// The card at `frame`, in the middle of a wide window, with the drag
    /// applied: it has the drag indicator only when the content asks for
    /// it with `.visible`.
    func placeFloating(_ frame: Rect, dragIndicator: Visibility, dragOffset: Double) -> Rect {
        isAlongBottom = false
        stops = [(nil, frame.height)]
        selected = nil
        restingHeight = frame.height
        showsDragIndicator = dragIndicator == .visible
        contentInteraction = .automatic
        select = nil

        let shift: Double
        if dragOffset >= 0 {
            shift = dismissesInteractively ? dragOffset : Self.rubberBand(dragOffset, over: frame.height)
        } else {
            shift = -Self.rubberBand(-dragOffset, over: frame.height)
        }
        return frame.offsetBy(dx: 0, dy: shift)
    }

    /// How far a card dragged `distance` past where it can go moves: less
    /// and less the further it is dragged, never as far as `dimension`.
    static func rubberBand(_ distance: Double, over dimension: Double) -> Double {
        guard dimension > 0 else { return 0 }
        return (1 - 1 / (distance * 0.55 / dimension + 1)) * dimension
    }
}
