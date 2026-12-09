//
//  ShaderProtocolTests.swift
//  NucleantUITests
//
//  A module as `ShaderProtocol` hands it over: the stage read from its own
//  entry points, `SpirvFunction`'s identity, and `ShaderFunction` as one.
//

import Observation
import Testing
@testable import NucleantUI

@Observable
private final class Tint {
    var red: Float = 1
}

@MainActor
struct ShaderProtocolModules {

    @Test
    func aComputeModuleIsDispatched() {
        let stages = SpirvEntryPoints(Fixture.compute)
        #expect(stages.compute == "main")
        #expect(stages.vertex == nil && stages.fragment == nil)
        #expect(!stages.isGraphics)
    }

    /// Both stages in one module, each under its own name — nothing has to
    /// grep the source for a `def vertex`.
    @Test
    func aVertexAndFragmentModuleIsDrawn() {
        let stages = SpirvEntryPoints(Fixture.graphics)
        #expect(stages.isGraphics)
        #expect(stages.vertex == "vertex_main")
        #expect(stages.fragment == "fragment_main")
        #expect(stages.compute == nil)
    }

    /// A module that reads an input declares its buffer, at binding 3; one
    /// that reads none declares nothing there. The slot goes by that, not by
    /// whether the input packs anything now: an empty list packs nothing.
    @Test
    func aModuleSaysWhetherItTakesAnInput() {
        #expect(SpirvEntryPoints(Fixture.list).takesInput)
        #expect(SpirvEntryPoints(Fixture.list).compute == "main")
        #expect(!SpirvEntryPoints(Fixture.compute).takesInput)
        #expect(!SpirvEntryPoints(Fixture.graphics).takesInput)
        #expect(!SpirvEntryPoints([]).takesInput)
    }

    /// Binding 3 covers the bytes the input packs, so `len(list)` in the
    /// shader is the elements packed and never the room the buffer has past
    /// them. No bytes is still a range, of less than any element.
    @Test
    func theInputIsBoundOverTheBytesItPacks() {
        // 25 elements at a stride of 32, in a buffer with room for 37.
        #expect(ShaderPipeline.argumentRange(of: 25 * 32, alignment: 16, capacity: 37 * 32) == 800)
        #expect(ShaderPipeline.argumentRange(of: 4 * 32, alignment: 16, capacity: 1024) / 32 == 4)
        #expect(ShaderPipeline.argumentRange(of: 4, alignment: 4, capacity: 1024) == 4)
        // An empty list: one byte, which no stride divides into an element.
        #expect(ShaderPipeline.argumentRange(of: 0, alignment: 16, capacity: 1024) == 1)
        #expect(ShaderPipeline.argumentRange(of: 0, alignment: 16, capacity: 1024) / 4 == 0)
    }

    /// A struct is bound as long as WGSL makes it, padded at its end to its
    /// widest member, which is what WebGPU checks a binding against: two
    /// `float2` and five floats pack 36 bytes and are bound over 40. Never
    /// past the buffer.
    @Test
    func theInputIsBoundAsLongAsWGSLMakesIt() {
        #expect(ShaderPipeline.argumentRange(of: 36, alignment: 8, capacity: 1024) == 40)
        #expect(ShaderPipeline.argumentRange(of: 52, alignment: 16, capacity: 1024) == 64)
        #expect(ShaderPipeline.argumentRange(of: 20, alignment: 8, capacity: 1024) == 24)
        #expect(ShaderPipeline.argumentRange(of: 40, alignment: 8, capacity: 1024) == 40)
        #expect(ShaderPipeline.argumentRange(of: 1020, alignment: 16, capacity: 1024) == 1024)
        #expect(ShaderPipeline.argumentRange(of: 1022, alignment: 16, capacity: 1022) == 1022)
    }

    /// The alignment comes from the module: `list[Bar]`, `Bar` holding a
    /// `float4`, is aligned to 16; a module with no input, to a float's 4.
    @Test
    func aModuleSaysHowItsInputIsAligned() {
        #expect(SpirvEntryPoints(Fixture.list).inputAlignment == 16)
        #expect(SpirvEntryPoints(Fixture.compute).inputAlignment == 4)
        #expect(SpirvEntryPoints([]).inputAlignment == 4)
    }

    @Test
    func wordsThatAreNotAModuleHaveNoStage() {
        #expect(SpirvEntryPoints([]) == SpirvEntryPoints([1, 2, 3, 4, 5, 6]))
        #expect(SpirvEntryPoints([]).compute == nil)
    }

    /// Same words and the same input object; the values the input holds
    /// are not part of it.
    @Test
    func aSpirvFunctionIsItsWordsAndItsInputObject() {
        let words = Fixture.compute
        let input = ShaderNoArguments()
        #expect(SpirvFunction(spirv: words, input: input) == SpirvFunction(spirv: words, input: input))
        #expect(SpirvFunction(spirv: words, input: input) != SpirvFunction(spirv: words, input: ShaderNoArguments()))
        #expect(SpirvFunction(spirv: words, input: input) != SpirvFunction(spirv: words, input: input, isAnimated: false))
        #expect(SpirvFunction(spirv: words, input: input) != SpirvFunction(spirv: words.dropLast() + [0], input: input))
    }

    @Test
    func aSpirvFunctionTakesItsArgumentsFromABuilder() {
        let tint = Tint()
        let function = SpirvFunction(spirv: []) {
            tint.red
            Float4(0, 1, 0, 1)
        }
        var bytes: [UInt8] = []
        function.input.pack(into: &bytes)
        #expect(bytes.count == 32)
        tint.red = 0.5
        bytes = []
        function.input.pack(into: &bytes)
        #expect(bytes.withUnsafeBytes { $0.load(as: Float.self) } == 0.5)
    }

    @Test
    func aGLSLFunctionIsCompiledToOneComputeModule() {
        let words = ShaderFunction("fragColor = vec4(uv, 0.0, 1.0);").spirv
        #expect(!words.isEmpty)
        #expect(SpirvEntryPoints(words).compute == "main")
    }

    @Test
    func aStaticFunctionSaysSo() {
        #expect(ShaderFunction("fragColor = vec4(1.0);").isAnimated == false)
        #expect(ShaderFunction("fragColor = vec4(sin(time));").isAnimated)
        #expect(SpirvFunction(spirv: []).isAnimated)
    }
}
