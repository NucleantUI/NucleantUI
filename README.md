# NucleantUI

SwiftUI-shaped declarative views, drawn by [Skia](https://github.com/NucleantUI/NucleantSkia)
on [Vulkan](https://github.com/NucleantUI/NucleantVulkan) and hosted by
[NucleantApplication](https://github.com/NucleantUI/NucleantApplication).
[ThorVG](https://github.com/NucleantUI/NucleantThorVG) is there for
`ThorCanvas`, a view you draw into with ThorVG paints of your own.
Pure Swift, no AppKit/UIKit view hierarchy, runs the same code on macOS and
iOS. If you know SwiftUI, you already know most of the surface.

```swift
import NucleantUI

@View
struct Counter {
    @State private var count = 0

    var body: some View {
        HStack(spacing: 16) {
            Button("−") { count -= 1 }
            Text("\(count)").font(.title)
            Button("+") { count += 1 }
        }
    }
}

@main
struct DemoApp: NucleantApp {
    var body: some Scene {
        WindowGroup("Counter") {
            Counter()
        }
        .defaultSize(width: 400, height: 200)
    }
}
```

## Adding it

```swift
.package(url: "https://github.com/NucleantUI/NucleantUI.git", .upToNextMinor(from: "0.3.13"))
```

and `import NucleantUI`. `swift build` at this package's root builds the
library and the demo (`.build/debug/NucleantUIDemo`), which is a
runnable tour of everything below. The Nucleant packages this depends on are
resolved from GitHub.

[Examples/](Examples) has twenty-three standalone apps built on the library — a
calculator, a task list, a drawing pad, a dashboard, 2048, a pomodoro
timer and a drum sampler — each its own package to copy from.

The library also runs on iOS 17+ — verified on an M1 iPad Pro.
[XcodeExamples/](XcodeExamples) has the demo as an Xcode project with iOS
(device and simulator) and macOS destinations over the same sources;
`@main struct DemoApp: NucleantApp` is the entry point on both platforms,
and a finger scrolls `ScrollView`s and drives the same gestures a mouse
does.

## Documentation

The DocC documentation — articles, shader showcases, the tutorials and the
API reference — is published to <https://nucleantui.github.io/NucleantUI/>
by `.github/workflows/docs.yml`, together with a Kivy → NucleantUI
playground (`Tools/KivyToNucleantUI`, compiled to WebAssembly).
`Scripts/build-docs.sh` builds the same site locally; the catalog is
`Sources/NucleantUI/NucleantUI.docc`.

## Declaring a view: `@View`

Write a struct with a `body` and put `@View` on it. The macro adds the
`View` conformance and — this is the part that matters — generates what the
framework needs to *not* rebuild it: an identity for the place it was
written, a static list of its `@State`/`@Binding`/`@Environment`
properties, and a comparison over its inputs.

```swift
@View
struct TrackRow {
    let name: String
    let color: Color
    @Binding var level: Double

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name).frame(width: 70, alignment: .leading)
            fader
            Text("\(Int(level * 100))%").foregroundColor(.secondary)
        }
        .padding(horizontal: 16, vertical: 10)
        .background(Color(hex: 0x272B34))
        .cornerRadius(10)
    }

    var fader: some View { … }
}
```

When you write no `init`, one is generated (`TrackRow(name:color:level:)`).
`struct TrackRow: View` without the macro works too — the framework then
falls back to reflection for the same information, which is slower.

If a `@View` struct stores a closure, the macro warns: two values holding a
closure can never be told apart, so that view is rebuilt whenever its parent
is. Prefer a `Binding` or a value.

## State

The wrappers are SwiftUI's:

```swift
@View
struct Mixer {
    @State private var tracks = defaultTracks
    @State private var showDetails = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button(showDetails ? "Hide" : "Show") { showDetails.toggle() }
            Button("Reset") { tracks = defaultTracks }

            if showDetails {
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(tracks.indices, id: \.self) { index in
                            TrackRow(
                                name: tracks[index].name,
                                color: tracks[index].color,
                                level: $tracks[index].level
                            )
                        }
                    }
                }
            } else {
                Text("Mixer hidden")
            }
        }
    }
}
```

* `@State` lives across rebuilds, keyed by the view's position in the tree.
  It is a macro, as in SwiftUI from Xcode 27: its initial value is made once,
  when the state is created, not each time the view's struct is — so
  `@State private var model = Model()` in a view whose parent rebuilds
  every frame still runs `Model()` once.
* `$tracks[index].level` is a `Binding`; `Binding` supports key-path
  projection (`$model.name`) and `.constant(_:)`.
* A write invalidates the view that owns the state **and every view that
  read it**, at key-path granularity: dragging one row's fader rebuilds that
  row, not the other six.
* `@Environment(\.font)`, `@Environment(\.foregroundColor)`, `\.tint`,
  `\.isEnabled`, `\.lineLimit`, `\.multilineTextAlignment`,
  `\.displayScale`, `\.colorScheme`; set with `.environment(\.key, value)`
  or the sugar (`.font`, `.foregroundColor`, `.tint`, `.disabled`,
  `.lineLimit`, `.colorScheme`).

### Light and dark

The window seeds `\.colorScheme` from the system appearance and follows
it as it changes. Colors can carry both appearances:

```swift
Color.primary, .secondary, .tertiary            // text
Color.background, .secondaryBackground,          // window, panels,
      .tertiaryBackground, .separator, .fill     // rows, hairlines, tracks
Color.dynamic(light: Color(hex: 0xEEE4DA), dark: Color(hex: 0x4A5568))

card.colorScheme(.dark)                          // fix a subtree
AppRuntimeSettings.colorScheme = .dark           // fix every window, before main()
```

A dynamic color is resolved where it is drawn, against the scheme in
effect there — so `.colorScheme(_:)` on a subtree flips everything inside
it, navigation bar and `.shader` layers included, and a `.color` shader
argument arrives resolved. A plain `Color(hex:)` is the same in both.
The demo and every example have a System / Light / Dark switch
(`Examples/*/Appearance.swift` is the whole control).

### `@Observable` models

A class marked `@Observable` (the standard library's) is read directly:

```swift
@MainActor @Observable
final class Sample {
    var gain: Double = 1
    private(set) var envelope: [Float] = []
    func analyse() {
        Task.detached {
            let result = reduce(…)
            await MainActor.run { self.envelope = result }   // redraws the readers
        }
    }
}

@View
struct GainControl {
    @Bindable var sample: Sample          // or `let sample: Sample` when read-only

    var body: some View {
        Fader(level: $sample.gain)        // Binding<Double> straight into the object
        Text("\(sample.envelope.count) points")
    }
}
```

Every property a view's `body` reads is tracked; a write to it — from a
binding, a button, a timer, or a task coming back to the main actor —
rebuilds that view on the next frame, and only that view. A view holding a
reference to the same object is an unchanged input, so the object can be
passed down freely; what changes inside it is caught by the tracking.
`@Bindable` gives `$model.property` bindings by key path.

## Layout and views

`VStack`, `HStack`, `ZStack` (with `alignment`/`spacing`), `Spacer`,
`Divider`, `Group`, `ForEach` (with `id:` or `Identifiable` data), `if` /
`if let` / `switch` in builders, `AnyView`, `EmptyView`.

`Text` with `.font`, `.bold`, `.italic`, `.fontWeight`,
`.foregroundColor`, `.lineLimit`, `.multilineTextAlignment`, `.kerning`,
`.tracking`, `.baselineOffset`, `.underline`, `.strikethrough`,
`.lineSpacing`, `.truncationMode`, `.minimumScaleFactor`,
`.allowsTightening` and `.textCase` — set on the `Text` or inherited from
the environment, the modifier nearest the text winning. Fonts: `.system(size:weight:design:)`,
`.custom(_:size:)`, the standard styles (`.title`, `.body`, `.footnote`, …).
The default and monospaced designs are Roboto and Roboto Mono, bundled with
the library so text is the same on every platform; `.serif` and
`.custom` families are looked up on the system (through CoreText on Apple
platforms), or registered from a file with `FontRegistry.register(path:as:)`.

Shapes: `Rectangle`, `RoundedRectangle`, `Circle`, `Ellipse`, `Capsule`,
`ArrowBack` (the back button's chevron), `PathShape { size in … }`, with `.fill(_:)` / `.stroke(_:lineWidth:)` taking a
`Color` or a `ShapeStyle` (`.color`, `.linearGradient(colors:startPoint:endPoint:)`).
`Color` is itself a view.

```swift
ZStack(alignment: .leading) {
    Capsule().fill(Color(white: 1, opacity: 0.08)).frame(height: 8)
    Capsule()
        .fill(.linearGradient(colors: [color.opacity(0.6), color],
                              startPoint: .leading, endPoint: .trailing))
        .relativeSize(width: level)      // a fraction of what the parent offers
        .frame(height: 8)
}
.frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
```

`Image(_:)` draws a `RasterImage` — a decoded bitmap, made from a file with
`RasterImage(contentsOf:)` (ImageIO, on Apple platforms), from a `CGImage`,
or from ARGB pixels; `cropped(to:)` cuts one cell out of a sprite sheet.
An image is drawn at its pixel size unless it is `.resizable()`, which
stretches it to what it is offered:

```swift
let sheet = RasterImage(contentsOf: url)!
let frame = sheet.cropped(to: Rect(x: 2, y: 2, width: 128, height: 128))
Image(frame).resizable().scaledToFit()
```

Modifiers: `.frame(width:height:alignment:)`,
`.frame(minWidth:maxWidth:minHeight:maxHeight:)`, `.padding(...)`,
`.relativeSize(width:height:)`, `.aspectRatio(_:contentMode:)` /
`.scaledToFit()` / `.scaledToFill()`, `.background(_:)`, `.overlay(_:)`,
`.border(_:width:)`, `.opacity`, `.offset`, `.rotationEffect`, `.scaleEffect`,
`.clipped`, `.cornerRadius`, `.clipShape`, `.hidden`, `.onAppear`. Custom
modifiers via `ViewModifier` + `.modifier(_:)`.

## Input

```swift
Button("Reset") { reset() }                     // fires on release inside
Button(action: reset) { Label() }

Text("tap me").onTapGesture { … }
Text("tap me").onTapGesture { point in … }      // point in the view's space

someView.gesture(
    DragGesture()
        .onChanged { value in
            // value.location, .startLocation, .translation,
            // and .bounds — the view's own rect, so a position
            // can become a fraction without a GeometryReader
            level = min(1, max(0, value.location.x / value.bounds.width))
        }
        .onEnded { value in … }
)
```

`ScrollView(.vertical) { … }` / `.horizontal` / `[.horizontal, .vertical]`
takes the wheel and trackpad, clips its content, and keeps its offset across
rebuilds and navigation.

### Context menus

```swift
TrackRow(track)
    .contextMenu {
        Button("Duplicate") { duplicate(track) }
        Menu("Set level") {                       // a submenu
            Button("Mute") { track.level = 0 }
            Button("Full") { track.level = 1 }
        }
        Divider()
        Button("Delete") { delete(track) }
    }

Menu("Tracks") {                                  // a dropdown button
    Button("Mute all") { muteAll() }
}
```

Opens on a right click, or on a press held still on a touch host, at the
pointer and kept inside the window. `Button`s are the rows — lit in the
tint under the pointer or while pressed, run their action and close the
menu — `Divider` is a rule, and `if` works as in any builder. A `Menu`
inside is a row that opens its items beside it as the pointer moves over
it (a tap, on touch), to the left when the right edge has no room, nested
as deep as you like; moving onto another row of the panel it hangs off
closes it. A `Menu` on its own is a button that opens its items under
itself. A press anywhere outside closes everything and goes no further,
and so does Escape. No keyboard navigation through the rows yet.

`.onHover { hovering in … }` is what the rows use, and is yours too — a
mouse only; a finger never hovers.

### Popovers

```swift
Button("Options") { showOptions = true }
    .popover(isPresented: $showOptions) {
        VStack {
            Text("Gain")
            Fader(level: $gain)
            Button("Done") { showOptions = false }
        }
    }
```

A panel holding whatever you build, drawn over the whole window with an
arrow pointing at the view it is on: above the view when there is room,
else below, else to its trailing then leading side, and always inside the
window. The content is ordinary views — buttons in it are buttons, not
menu rows. A press anywhere outside sets the binding false and goes no
further, and Escape sets it false too, for the innermost popover; the
content can set it false itself. A view that leaves the tree
while presenting takes its popover with it. Popovers and context menus
share the host's overlay slot, the menu on top.

### Sheets and full-screen covers

```swift
Button("New Entry") { isComposing = true }
    .sheet(isPresented: $isComposing, onDismiss: discardDraft) {
        ComposeForm()                              // reads \.dismiss
            .interactiveDismissDisabled(hasText)
    }
    .sheet(item: $opened) { entry in               // one sheet per item
        EntryDetail(entry: entry)
            .presentationDetents([.medium, .large], selection: $detent)
    }
    .fullScreenCover(isPresented: $isReading) {
        Reader()
    }

@View
struct ComposeForm {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Done") { dismiss() }
    }
}
```

`.sheet(isPresented:)` and `.sheet(item:)` present their content on a card
over the window, on a scrim that dims what is under it: across the bottom
of a window narrower than 600 points, up to near its top, and in the
middle of a wider one — as large as the content asks to be when offered a
form's 540 × 620, so content that takes what it is offered gets the form
and content with a size of its own gets a card that fits it. A press
outside the card dismisses the sheet and goes no further, and so does
Escape, and so does dragging the card down; `.interactiveDismissDisabled()`
in the content takes all three away.

Along the bottom, a sheet rests at its `.presentationDetents` — `.medium`,
`.large`, `.fraction(_:)`, `.height(_:)` or `.custom(_:)` with a
`CustomPresentationDetent` — the heights of its content above the bottom
safe area, out of what there is up to near the window's top. It opens at
the smallest, or at the one `selection:` holds; writing the selection
moves it, animated inside `withAnimation`. With more than one detent the
card has a drag indicator along its top; `.presentationDragIndicator(_:)`
with `.visible` or `.hidden` decides instead, for a sheet in the middle
too. Dragged, the card grows and shrinks between
its detents, stretches a little past the largest, and moves down below
the smallest; let go at rest it goes to the nearest, flicked to the next
one the way it was going — setting the selection — and down past the
smallest it is dismissed. A sheet in the middle has no detents, and is
dismissed by dragging it down far enough or fast enough. A drag that
starts on a button inside drags the sheet without pressing the button;
one on something that takes drags itself (a slider, a text editor, a
`DragGesture`) is that view's. On a touch host a scroll view inside keeps
the drags it can scroll by: pulled down it scrolls until it is at its top,
and pushed up it scrolls once the sheet is at its largest detent — or,
with `.presentationContentInteraction(.scrolls)`, until it is at its end,
and the sheet grows after. A drag that starts on the drag indicator
always moves the sheet.

`.fullScreenCover(isPresented:)` and `.fullScreenCover(item:)` present over
the whole window, laid out inside the safe area as the root view is; only
the content puts a cover away. Both come up from the bottom edge and leave
the same way.

`.presentationBackground(_:)` fills a sheet's card or a cover's page with a
style in place of the system's background — a translucent one lets what
is under it show through, and `.clear` on a cover leaves only its content
over the window. `.presentationBackground(alignment:content:)` puts a view
there instead, filling the whole card or page, safe area and all, under
the content and pressed after it. `.presentationCornerRadius(_:)` rounds
a sheet's card, along the bottom and in the middle alike; `nil` is the
system's radius.

The content is built in the environment of the view that presents it —
its `.environment` objects, tint, font and color scheme — with `dismiss`
and `isPresented` set for the presentation: `dismiss()` sets the binding
false, or the item nil. `onDismiss` runs once what was presented no longer
is; another item is another presentation, which replaces the one standing.
A presentation can present another, which goes on top. While anything is
presented the views under it take no input — no press, hover, wheel, drop
or Tab — and the view that had the keys loses them. A view that leaves
the tree while presenting takes its presentation with it. Sheets and
covers are under the popovers and menus in the host's overlay slot, so a
popover opened from a sheet is over it.

### Drag and drop

A value moves between views the way it does in SwiftUI: it is
`Transferable`, a `.draggable` view carries it, a `.dropDestination` takes
it.

```swift
struct Track: Codable, Transferable {
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)     // its native form
        ProxyRepresentation(exporting: \.name)        // …and as plain text
    }
}

TrackChip(track).draggable(track)                     // the chip is the preview
label.draggable("a note") { Text("note").padding(6) } // or bring your own

bus.dropDestination(for: Track.self) { tracks, location in
    added.append(contentsOf: tracks)                  // location in `bus`'s space
    return true
} isTargeted: { over in isHighlighted = over }

notes.dropDestination(for: String.self) { … }         // takes the track too, via the proxy
```

`CodableRepresentation` (JSON by default, or any `TransferEncoder` /
`TransferDecoder` pair — Foundation's property-list coders are one),
`DataRepresentation(contentType:exporting:importing:)` and
`ProxyRepresentation(exporting:importing:)` are the representations;
`String`, `Data` and `URL` conform already. Content types are `UTType`s
(`.json`, `.utf8PlainText`, `.data`, `.url`, `.png`, …, or
`UTType(exportedAs: "com.example.track")`), and a destination for `T` takes
a drag whose payload exports something `T` imports — by conformance, so
`.text` takes `.json`. The transfer stays inside the process but still goes
through the bytes, so a representation that would not survive a pasteboard
does not survive this either.

A drag starts after the pointer has moved a few points with the button
held; a click still reaches whatever is inside, and a fader inside a
draggable card keeps its own drag. On a touch host a draggable inside a
scroll view starts from a press held still, so a finger can still scroll.
The preview is a snapshot of the view as it was drawn (a `Shader` inside
it is not in the snapshot), at 80% opacity, following the pointer.

## Navigation

```swift
NavigationStack("Library") {           // the root's title
    VStack {
        NavigationLink("Shaders") { ShaderGalleryScreen() }   // titled by its link
        NavigationLink {
            AboutScreen().navigationTitle("About")            // or titled by the screen
        } label: {
            HStack { Circle().frame(width: 8, height: 8); Text("About") }
        }
    }
}
```

The stack draws a bar over its current screen: a back button on a pushed
screen, the screen's title and its toolbar items. Screens beneath the top
one stay alive — their state and scroll positions are there when you come
back. `NavigationStack(path:)` with `NavigationLink(value:)` and
`.navigationDestination(for:)` navigates by data; a push slides the new
screen in, and `.navigationTransition(.zoom(sourceID:in:))` grows it out of
the view it was opened from.

A screen puts controls in the bar with `.toolbar { }`:

```swift
TaskListScreen()
    .toolbar {
        ToolbarItem(placement: .primaryAction) {
            Button("+ Add") { add() }
        }
        ToolbarItem(placement: .secondaryAction) {   // in a "…" menu
            Button("Clear done") { clearDone() }
        }
    }
```

Items go where an iOS navigation bar puts them, in the stack's own bar on
every platform, macOS included (never the window's title bar):
`.cancellationAction` leading, `.primaryAction`, `.confirmationAction` and
`.destructiveAction` trailing, `.principal` in the title's place,
`.secondaryAction` behind a "…", and `.bottomBar` and `.status` in a bar
along the bottom. `ToolbarItemGroup` and `ToolbarSpacer` group and space
them. A root screen with no title, items or back button has no bar;
`.toolbarVisibility(.hidden, for: .navigationBar)` hides it on any screen.

The back button is a chevron in the primary label color: Material's
`arrow_back_ios_new`, bundled with the library like the "…" icon, under
their Apache 2.0 licence. For another color or icon, a screen hides it and puts its own in the `.navigation`
placement. `ArrowBack` is the same chevron as a shape; the Atlas example
fills it with each destination's colour:

```swift
@View
struct DestinationScreen {
    let destination: Destination
    @Environment(\.navigationRouter) private var router

    var body: some View {
        DestinationPage(destination: destination)
            .navigationTitle(destination.name)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    ArrowBack()
                        .fill(destination.palette.sun)
                        .frame(width: 20, height: 20)   // the stack's chevron…
                        .frame(width: 36, height: 36)   // …in its 36-point square
                        .contentShape(Rectangle())
                        .onTapGesture { router?.pop() }
                }
            }
    }
}
```

## Shaders

A `Shader` view runs a GLSL compute shader on its own GPU node, composited
into the view's frame. It takes whatever space it is given, so frame it.

```swift
let plasma = ShaderFunction("""
    float v = sin(uv.x * 10.0 + time) + sin((uv.y * 10.0 + time) * 0.5);
    fragColor = vec4(vec3(0.5 + 0.5 * sin(3.14159 * v)), 1.0);
""")

Shader(plasma).frame(maxWidth: .infinity, maxHeight: .infinity)
Shader(ShaderLibrary.tunnel).frame(width: 120, height: 68)   // thumbnails work too
```

In the body: `uv`, `fragCoord`, `time`, `resolution`, `mouse` are in scope
and you assign `fragColor`. Helper functions go in
`ShaderFunction(functions: "...", body)`. An unmodified ShaderToy shader
drops straight in:

```swift
ShaderFunction(shaderToy: """
    void mainImage(out vec4 fragColor, in vec2 fragCoord) {
        vec2 uv = fragCoord / iResolution.xy;
        fragColor = vec4(uv, 0.5 + 0.5 * sin(iTime), 1.0);
    }
""")
```

with `iTime`, `iTimeDelta`, `iFrame`, `iResolution`, `iMouse` in ShaderToy's
types and y-up coordinates.

### Arguments

Values from Swift reach the body as named inputs — SwiftUI's
`Shader.Argument`:

```swift
Shader(envelope, arguments: [
    .floatArray("mins", negatives),       // float mins(int i); int minsCount;
    .floatArray("maxs", positives),
    .float("gain", Float(sample.gain)),   // float gain;
    .float2("size", Float2(w, h)),        // vec2  size;
    .color("tint", sample.color),         // vec4  tint;
    .float2Array("points", points),       // vec2  points(int i); int pointsCount;
])
```

Scalars and vectors (`.float`, `.float2/3/4`, `.color`) are plain variables
in the body; an array (`.floatArray`, `.float2/3/4Array`) is read through
`name(i)` with `nameCount` beside it (reads are clamped to the array, an
empty one reads as zero). Vectors are `Float2`/`Float3`/`Float4` — plain
`Float` fields, so an array of them is copied into the buffer as the bytes
it already is. They live in a storage buffer, so an array can be long.
PyShader takes everything but the vector arrays. A change to a value
re-dispatches the shader — a shader that reads no clock is otherwise drawn
once — while the *set* of names and kinds is part of the compiled
pipeline, so keep that stable and vary the values. `.shader(_:arguments:)`
takes the same list. The Sampler example draws a waveform this way. `iChannel` textures and screen-space derivatives
(`fwidth`, `dFdx`) are not available — it is a compute shader, not a fragment
one. A shader that does not compile fails with shaderc's message.
`ShaderLibrary` ships eight ready-made ones.

### Vertex shaders

A SPIR-V module with a vertex + fragment pair draws `vertices × instances`
through a vertex + fragment pipeline into the same kind of slot, with no
vertex buffers: the vertex stage places geometry from its vertex and instance
indices and its input, so an array of N touches becomes N quads in one draw
call, and only the pixels each quad covers are shaded. PyShader writes one as
`def vertex` and `def fragment` in one source; any `Shader` or `.shader(_:)`
draws it:

```swift
Shader(glow, vertices: 6, instances: touches.count)
```

`vertices` and `instances` are per-frame values — changing them redraws
without a rebuild. The Baby Lights app draws every glow this way.

Shader views are clipped by their containers (a shader in a `ScrollView`
is cut off at its edge) but always composite as a rectangle —
`.cornerRadius` does not round them.

### A view as the shader's input

`.shader(_:)` goes the other way: the view it is applied to is drawn into a
texture, and the shader reads that texture and writes what appears in its
place — SwiftUI's `layerEffect`. The view still lays out, still takes
input, still keeps its state; only its pixels change.

```swift
mixerPanel
    .cornerRadius(14)                       // clip inside the effect, so the
    .shader(ShaderLibrary.crt)              // rounding is in the texture

card.shader(ShaderLibrary.wave, isEnabled: effectsOn)   // toggled without rebuilding `card`

Text("Hello").shader(source: """
    fragColor = layer(uv + vec2(sin(uv.y * 30.0 + time * 3.0) * 0.01, 0.0));
""")
```

In the body, `layer(uv)` is the view's pixel under the current one — so
`fragColor = layer(uv);` is the identity — and `uContent` is the `sampler2D`
behind it, stored top-down as every image a shader samples is, and read
upright by `layer(uv)`. It is also `iChannel0`, read upright the same way, so
a ShaderToy post-processing shader that reads
`texture(iChannel0, uv)` drops in through `ShaderFunction(shaderToy:)`
unchanged. `ShaderLibrary.effects` has eight to start from: identity, CRT,
wave, pixelate, chromatic aberration, blur, ripple, and a ShaderToy-form
one.

`backdrop: true` puts what was already painted under the view's rect into
the texture first — everything earlier in paint order — so `layer(uv)` is
the view *and* its background: what a glass or a frosted panel refracts.
The shader's output is composited over the canvas, so a label meant to sit
on such a pad goes inside the effect, not on top of it:

```swift
Text("Play").padding()
    .shader(ShaderLibrary.frostedGlass, backdrop: true)
```

A shader whose source never reads the clock or the pointer is dispatched
once, and again only when the view under it repaints; one that does runs
every frame. Effects do not nest — a `Shader` view or a second `.shader`
inside one is composited over the effect's output, not through it.

## Render nodes

A view that changes gets a render node of its own, automatically: once a
change has originated at a view — it read `@State` in its body, or an
`@Observable` property it read was written — what that view draws goes
into an image of its own, composited into place and repainted only when
*its* content changes. Turning a knob repaints the knob (and the label
reading the same value), not the window; moving a node (a scroll) repaints
nothing; a change elsewhere leaves it alone. Views that only pass values
down never become nodes — their drawing lands in the nearest node above,
or the window canvas — so a screen has as many nodes as it has things that
change. The first change to a view still repaints the window once, since
it was drawn there.

A node's image is what the view painted, not its frame (a glow past the
frame is kept; a wide frame with a small drawing costs a small image), cut
by the container's clip at the composite. A node whose drawing changed in
one place — a panel whose body reads a value for one label — repaints
that place, not the panel. Whatever a view draws *after* a
nested node and over it — a `ZStack` stroke over a hot meter — is put in
an image ordered after that node, so paint order holds. Popovers, context
menus and the drag preview are a node over everything. Nodes are painted
through one shared Skia canvas: an image costs microseconds, and one change
is one small Skia pass however big the window.

`.drawingGroup()` still exists for the explicit case — a subtree that
should be one image whether or not anything in it reads state:

```swift
VStack { ForEach(tracks) { TrackRow($0) } }
    .cornerRadius(10)     // clip inside the group, as for .shader
    .drawingGroup()       // one image for the list, repainted only when its list changes
```

A group owns a Skia canvas of its own (pooled once released), so it is
for a few large subtrees, not for every row.

`ThorCanvas` is the one view drawn by ThorVG rather than Skia: a node the
author draws into directly, with ThorVG paints that persist between frames:

```swift
ThorCanvas(
    onInit: { context, size in          // once per node — the canvas is fresh
        let bar = TCShape()
        bar.set_fill_color(r: 255, g: 176, b: 64)
        context.add(shape: bar)
        shapes.bar = bar
    },
    renderer: { context, size in        // whenever something it read changed, or the size did
        shapes.bar.reset()
        shapes.bar.append_rect(pos: .zero, size: SIMD2(size.x * Float(level), 24))
    }
)
.frame(height: 120)
```

`renderer` runs with its reads tracked like a `body`: `level` above is a
`@State` read through the closure, so a change to it rebuilds this view
alone and runs `renderer` again, then the node is rasterized. Sizes are
canvas pixels (`context.scale` is pixels per point); `TCShape` / `TCScene`
own their paint, so they survive the canvas dropping them and can be added
again when `onInit` runs on a fresh node. `ThorCanvas(id:…)` starts over
with a new node when `id` changes. `ThorCanvasRender(context:)` is the same
with `onAppear` / `update` on an object of yours (`ThorRenderContext`) —
make it `@Observable` and `update` re-runs when what it read changes.

`SkiaCanvasView(context:)` is the same with the Skia API itself: an object
of yours (`SkiaRenderContext`) whose `onAppear` / `update` are handed the
`SkCanvas` the views around it are drawn on — at the view's origin, cut to
its frame, in points — so what it draws sits in paint order with them and
needs no node of its own:

```swift
@MainActor
final class Meter: @MainActor SkiaRenderContext {
    let level: Level                    // an @Observable model
    let paint = SkPaint()

    init(level: Level) { self.level = level }

    func onAppear(context: borrowing SkCanvas, size: SIMD2<Float>) {   // once per view
        paint.setAntiAlias(true)
        paint.setColor4f(r: 1, g: 0.69, b: 0.25)
    }

    func update(context: borrowing SkCanvas, size: SIMD2<Float>) {     // whenever it is drawn
        context.drawRRect(pos: .zero, size: SIMD2(size.x * Float(level.value), size.y),
                          radius: SIMD2(4, 4), paint: paint)
    }
}

SkiaCanvasView(context: meter)
    .frame(height: 24)
```

`update` runs with its reads tracked like a `body`: `level.value` above
makes this view depend on it, so a change rebuilds the view alone and the
canvas it is on is drawn again. `SkiaCanvasView(id:context:)` runs
`onAppear` again when `id` changes.

## Seeing what the framework does

Set these in the environment when running:

| Variable | Prints |
| --- | --- |
| `NUCLEANT_SWIFTUI_TRACE_PERF=1` | per rebuild: kind, time, nodes built / reused, cache misses, `.shader` canvases (`layers=`) and render nodes (`nodes=`) repainted, and `window` when the window canvas was — a knob turn should read `nodes=1` or `2` and no `window` |
| `NUCLEANT_SWIFTUI_TRACE_PERF=2` | …plus every view built or reused, with the reason it was not reused, and each shader slot or canvas node built with its cost |
| `NUCLEANT_SWIFTUI_TRACE_INPUT=1` | hit testing — what each press landed on |
| `NUCLEANT_SWIFTUI_TRACE_LAYOUT=1` | the placed display list, rect by rect, each render node's frame and image size, and the overlay's list |

A rebuild happens only when state changed, and only from the views that
own or read that state downward; children whose inputs are unchanged keep
their subtree. `=2` is how to find out why one did not.

## Where to read more

* [plan.md](plans/plan.md) — the surface, what is done, known limits, what is next.
* [PROCESS.md](PROCESS.md) — the decisions, the measurements behind them,
  and the bugs found along the way.
