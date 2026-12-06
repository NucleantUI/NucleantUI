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
        #expect(ShaderPipeline.argumentRange(of: 25 * 32) == 800)
        #expect(ShaderPipeline.argumentRange(of: 4 * 32) / 32 == 4)
        #expect(ShaderPipeline.argumentRange(of: 4) == 4)
        // An empty list: one byte, which no stride divides into an element.
        #expect(ShaderPipeline.argumentRange(of: 0) == 1)
        #expect(ShaderPipeline.argumentRange(of: 0) / 4 == 0)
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
