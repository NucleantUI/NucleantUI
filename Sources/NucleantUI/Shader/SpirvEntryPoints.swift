//
//  SpirvEntryPoints.swift
//  NucleantUI
//

/// The entry points a SPIR-V module declares, by stage — what decides
/// whether a shader is dispatched over every pixel or drawn as geometry.
///
/// Read from the module's `OpEntryPoint`s rather than from any source: the
/// module already says what it is, whatever it was written in.
struct SpirvEntryPoints: Equatable {
    var compute: String?
    var vertex: String?
    var fragment: String?
    /// Whether the module declares a buffer at binding 3, where a shader's
    /// input is bound: its arguments, a class it reads whole, or a list it
    /// reads an element at a time. Such a module is given the binding even
    /// while its input packs nothing, which is what an empty list packs.
    var takesInput = false
    /// The alignment the input's block has in WGSL, in bytes: its widest
    /// member's, an element's for a list. Binding 3's range is rounded up to
    /// it (`ShaderPipeline.argumentRange`), as WebGPU binds a struct no
    /// shorter than WGSL makes it — padded at the end to this — and a browser
    /// rejects a draw whose input is bound over less. 4, a float's, when the
    /// module takes no input.
    var inputAlignment = 4

    /// A vertex stage beside a fragment one: drawn with a graphics pipeline.
    var isGraphics: Bool { vertex != nil && fragment != nil }

    init(_ words: [UInt32]) {
        // Header: magic, version, generator, bound, schema.
        guard words.count > 5, words[0] == 0x0723_0203 else { return }
        var types: [UInt32: SpirvType] = [:]
        var variables: [UInt32: UInt32] = [:]  // id -> its pointer type
        var inputs: [UInt32] = []              // ids decorated `Binding` 3
        var index = 5
        scan: while index < words.count {
            let count = Int(words[index] >> 16)
            let opcode = words[index] & 0xFFFF
            guard count > 0, index + count <= words.count else { return }
            // OpEntryPoint: execution model, function id, name, interface ids.
            if opcode == 15, count >= 4 {
                let name = Self.string(words[(index + 3)..<(index + count)])
                switch words[index + 1] {
                case 0: vertex = vertex ?? name
                case 4: fragment = fragment ?? name
                case 5: compute = compute ?? name
                default: break
                }
            }
            // OpDecorate: target id, decoration, its literals. `Binding` 3.
            if opcode == 71, count >= 4, words[index + 2] == 33, words[index + 3] == 3 {
                takesInput = true
                inputs.append(words[index + 1])
            }
            if let type = SpirvType(opcode: opcode, operands: words[(index + 1)..<(index + count)]) {
                types[words[index + 1]] = type
            }
            // OpVariable: its pointer type, its id, its storage class.
            if opcode == 59, count >= 4 { variables[words[index + 2]] = words[index + 1] }
            // OpFunction: the entry points, the decorations, the types and
            // the module's variables are all declared before the first.
            if opcode == 54 { break scan }
            index += count
        }
        for id in inputs {
            guard let pointer = variables[id], case .pointer(let block)? = types[pointer] else { continue }
            inputAlignment = max(4, Self.alignment(of: block, in: types))
            break
        }
    }

    /// The alignment WGSL gives a type in a storage buffer, in bytes. A type
    /// the module doesn't declare, or that nests too deep, is a float's.
    private static func alignment(of id: UInt32, in types: [UInt32: SpirvType], depth: Int = 0) -> Int {
        guard depth < 16, let type = types[id] else { return 4 }
        switch type {
        case .scalar(let bytes): return bytes
        case .vector(let component, let count):
            return alignment(of: component, in: types, depth: depth + 1) * (count == 2 ? 2 : 4)
        case .matrix(let column), .array(let column):
            return alignment(of: column, in: types, depth: depth + 1)
        case .structure(let members):
            return members.map { alignment(of: $0, in: types, depth: depth + 1) }.max() ?? 4
        case .pointer:
            return 4
        }
    }

    /// A SPIR-V type, as far as its alignment needs.
    private enum SpirvType {
        case scalar(bytes: Int)
        case vector(component: UInt32, count: Int)
        case matrix(column: UInt32)
        case array(element: UInt32)
        case structure(members: [UInt32])
        case pointer(to: UInt32)

        /// `operands` are the words after the instruction's first, its
        /// result id leading.
        init?(opcode: UInt32, operands: ArraySlice<UInt32>) {
            let o = Array(operands)
            switch opcode {
            case 21 where o.count >= 2, 22 where o.count >= 2:  // OpTypeInt, OpTypeFloat: width in bits
                self = .scalar(bytes: max(1, Int(o[1]) / 8))
            case 23 where o.count >= 3: self = .vector(component: o[1], count: Int(o[2]))
            case 24 where o.count >= 2: self = .matrix(column: o[1])
            case 28 where o.count >= 2, 29 where o.count >= 2: self = .array(element: o[1])  // fixed, runtime
            case 30: self = .structure(members: Array(o.dropFirst()))
            case 32 where o.count >= 3: self = .pointer(to: o[2])
            default: return nil
            }
        }
    }

    /// A SPIR-V literal string: UTF-8, little-endian in each word, ended by
    /// a zero byte.
    private static func string(_ words: ArraySlice<UInt32>) -> String {
        var bytes: [UInt8] = []
        for word in words {
            for shift in stride(from: 0, to: 32, by: 8) {
                let byte = UInt8((word >> UInt32(shift)) & 0xFF)
                if byte == 0 { return String(decoding: bytes, as: UTF8.self) }
                bytes.append(byte)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
