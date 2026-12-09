//
//  RasterImagePNGTests.swift
//  NucleantUITests
//
//  `RasterImage` written as a PNG: the bytes are a PNG of the image's size,
//  and reading the file back gives the pixels that were written.
//

import Foundation
import Testing
@testable import NucleantUI

@Suite
struct RasterImagePNG {

    /// Opaque red, green, blue and white, then the same row at half and at
    /// no alpha — premultiplied, as every `RasterImage` is.
    private func swatches() -> RasterImage {
        let opaque: [UInt32] = [0xFFFF_0000, 0xFF00_FF00, 0xFF00_00FF, 0xFFFF_FFFF]
        let half: [UInt32] = [0x8080_0000, 0x8000_8000, 0x8000_0080, 0x8080_8080]
        let clear: [UInt32] = [0, 0, 0, 0]
        return RasterImage(width: 4, height: 3, pixels: opaque + half + clear)
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("nucleant-png-\(UUID().uuidString).png")
    }

    /// The bytes start as every PNG does, and their header names the size.
    @Test
    func theDataIsAPNGOfTheImagesSize() throws {
        let data = try #require(swatches().pngData())
        let bytes = [UInt8](data)
        #expect(Array(bytes.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        // IHDR follows the signature: length, "IHDR", then width and height,
        // big-endian.
        #expect(Array(bytes[12..<16]) == Array("IHDR".utf8))
        #expect(Array(bytes[16..<20]) == [0, 0, 0, 4])
        #expect(Array(bytes[20..<24]) == [0, 0, 0, 3])
    }

    /// What is written is what is read: opaque pixels to the bit, clear ones
    /// clear, and translucent ones within the step a round trip through
    /// unmultiplied colour can cost.
    @Test
    func aWrittenFileReadsBackAsTheImage() throws {
        let image = swatches()
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(image.writePNG(to: url))

        let read = try #require(RasterImage(contentsOf: url))
        #expect(read.width == 4)
        #expect(read.height == 3)
        #expect(Array(read.pixels[0..<4]) == Array(image.pixels[0..<4]))
        #expect(Array(read.pixels[8..<12]) == [0, 0, 0, 0])
        for index in 4..<8 {
            let written = image.pixels[index], back = read.pixels[index]
            for shift in stride(from: 0, through: 24, by: 8) {
                let delta = abs(Int((written >> UInt32(shift)) & 0xFF) - Int((back >> UInt32(shift)) & 0xFF))
                #expect(delta <= 1, "pixel \(index), shift \(shift): \(written) written, \(back) read")
            }
        }
    }

    /// A file that is already there, longer than the PNG, is replaced
    /// whole: what is left is the PNG's bytes and nothing after them.
    @Test
    func aWrittenFileReplacesWhatWasThere() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try #require(swatches().pngData())
        try Data(repeating: 0xAB, count: png.count * 4).write(to: url)

        #expect(swatches().writePNG(to: url))
        #expect(try Data(contentsOf: url) == png)
    }

    /// A rendered image goes out the same way: `renderImage`, then a file.
    @MainActor
    @Test
    func aRenderedImageIsWritten() throws {
        let image = renderImage(size: Size(width: 6, height: 4), scale: 2) {
            Color(red: 0, green: 0, blue: 1)
        }
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(image.writePNG(to: url))
        let read = try #require(RasterImage(contentsOf: url))
        #expect(read.width == 12)
        #expect(read.height == 8)
        #expect(read.pixels == image.pixels)
    }

    /// An image with no pixels has no PNG, and writes no file.
    @Test
    func anEmptyImageHasNoPNG() {
        let empty = RasterImage(width: 0, height: 0, pixels: [])
        #expect(empty.pngData() == nil)
        let url = temporaryFile()
        #expect(empty.writePNG(to: url) == false)
        #expect(FileManager.default.fileExists(atPath: url.path) == false)
    }

    /// Nowhere to write is a false, not a crash.
    @Test
    func aPathThatCannotBeWrittenIsReported() {
        let url = URL(fileURLWithPath: "/nonexistent-nucleant-directory/picture.png")
        #expect(swatches().writePNG(to: url) == false)
    }
}
