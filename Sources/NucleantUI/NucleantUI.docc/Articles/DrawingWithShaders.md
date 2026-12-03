# Drawing with shaders

Put a GPU shader in a layout like any other view.

## A shader is a view

A ``Shader`` runs a GLSL compute shader on a GPU node of its own and
composites the result into its frame. It takes whatever space it is given, so
frame it:

```swift
let plasma = ShaderFunction("""
    float v = sin(uv.x * 10.0 + time) + sin((uv.y * 10.0 + time) * 0.5);
    fragColor = vec4(vec3(0.5 + 0.5 * sin(3.14159 * v)), 1.0);
""")

@View
struct Backdrop {
    var body: some View {
        VStack(spacing: 12) {
            Shader(plasma).frame(maxWidth: .infinity, maxHeight: .infinity)
            Shader(ShaderLibrary.tunnel).frame(width: 120, height: 68)
        }
    }
}
```

The body of a ``ShaderFunction`` is the inside of a per-pixel function.
`uv`, `fragCoord`, `time`, `resolution` and `mouse` are in scope, and you
assign `fragColor`. Shader space is y-up, as in OpenGL. Helper functions go
in `ShaderFunction(functions:_:)`.

## ShaderToy

An unmodified ShaderToy image shader drops in with
`ShaderFunction(shaderToy:)`, with `iTime`, `iTimeDelta`, `iFrame`,
`iResolution` and `iMouse` in ShaderToy's own types:

```swift
let gradient = ShaderFunction(shaderToy: """
    void mainImage(out vec4 fragColor, in vec2 fragCoord) {
        vec2 uv = fragCoord / iResolution.xy;
        fragColor = vec4(uv, 0.5 + 0.5 * sin(iTime), 1.0);
    }
""")
```

## SPIR-V modules and PyShader

``Shader``, `.shader(_:)` and `tex.shader(_:)` are generic over a
``ShaderProtocol`` type: a SPIR-V module and the input it reads. NucleantUI
knows nothing about what the module was written in. A module with a compute
entry point is dispatched over every pixel; one with a vertex and a fragment
entry point is drawn as geometry.

``SpirvFunction`` runs a module as it is. Its input is the module's `class`
parameter, read whole from one buffer, and is listed value by value in a
builder block — or is a ``ShaderInput`` model that packs itself:

```swift
Shader(SpirvFunction(spirv: glow) {
    model.intensity
    model.tint
})
```

The input is observed: a change to anything it packs is uploaded and redrawn
with no view rebuilt.

Shaders in Python syntax are [PyShader](https://github.com/NucleantUI/PyShader)'s.
Compile them when the app is built with its build plugin, listing each `.py`
in a `pyshader.toml` — the Backdrops and AnimatableShader examples do — or
while the app runs with `PyShaderFunction` from NucleantUI_PyShader, as the
Compositor example does with the shader it generates.

`shader.render(into: texture)` runs a compute module over a ``RenderTexture``
with no view at all, and `shader.observe { … }` calls back on each change to
its input — together, a texture a model keeps up to date.

A ``Shader`` and a `.shader(_:)` effect work inside a ``RenderTexture``'s view
tree as they do in a window: each draws into the texture at its frame, in
paint order with the views around it, and one that reads the clock keeps
running in the texture without the tree being rendered again. The Backdrops
example's lock screen is a `Shader` under a clock, in one texture.

`renderImage(size:scale:content:)` draws them too while a window is up: the
image is the tree as the window would draw it, a shader at its first frame.
Before the first window, and in a test, there is no engine to run a shader
and the image holds only what the views draw themselves.

## Arguments

Values from Swift reach the shader as named inputs, SwiftUI's
`Shader.Argument`:

```swift
Shader(meter, arguments: [
    .float("level", Float(level)),          // float level;
    .float2("size", Float2(width, height)), // vec2  size;
    .color("tint", .orange),                // vec4  tint;
    .floatArray("peaks", peaks),            // float peaks(int i); int peaksCount;
])
```

Scalars and vectors are plain variables in the body; an array is read
through `name(i)` with `nameCount` beside it. A change to a value dispatches
the shader again. The *set* of names and kinds is part of the compiled
pipeline, so keep it stable and vary the values.

A shader that reads neither the clock nor the pointer is dispatched once,
and again only when an argument changes. One that does runs every frame.

## Vertex shaders

A SPIR-V module with a vertex + fragment pair is drawn without vertex
buffers: the vertex stage places geometry from its vertex and instance
indices and its input, so an array of N points becomes N quads in one draw
call. PyShader writes one as `def vertex` and `def fragment` in one source.
Any `Shader` draws it, given how many vertices and instances to draw:

```swift
Shader(glow, vertices: 6, instances: touches.count)
```

<doc:TouchSparks> draws one over a view with `.shader`.

## Limits

Shaders here are compute shaders, not fragment shaders: `iChannel` textures
other than a view's own layer and screen-space derivatives (`fwidth`,
`dFdx`) are not available. A shader view composites as a rectangle —
`.cornerRadius` does not round it — and is clipped by its containers.

## Topics

### Going further

- <doc:ViewsAsShaderInput>
