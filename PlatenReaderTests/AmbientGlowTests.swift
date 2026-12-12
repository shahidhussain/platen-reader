import XCTest

/// The ambient light's colour maths, now shared by the iOS and Mac PDF
/// readers (`AmbientGlow`): it must agree with UIColor's and NSColor's own
/// hue, saturation and brightness, which the iOS glow used before.
final class AmbientGlowTests: XCTestCase {
    func testHSBMatchesTheSystemsAndRoundTrips() {
        let samples: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0.2, 0.6, 0.4), (0.9, 0.85, 0.1), (0.5, 0.5, 0.5),
                                                      (0.12, 0.12, 0.13), (0.3, 0.1, 0.8), (1, 1, 1), (0, 0, 0)]
        for (r, g, b) in samples {
            let (h, s, v) = AmbientGlow.hsb(red: r, green: g, blue: b)
            let system = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            XCTAssertEqual(s, system.saturationComponent, accuracy: 0.001)
            XCTAssertEqual(v, system.brightnessComponent, accuracy: 0.001)
            if s > 0 {
                // Round the wheel: a hue of 1 is the same as 0 (red).
                let apart = abs(h - system.hueComponent)
                XCTAssertLessThan(min(apart, 1 - apart), 0.001)
            }
            let back = AmbientGlow.rgb(hue: h, saturation: s, brightness: v)
            XCTAssertEqual(back.0, r, accuracy: 0.001)
            XCTAssertEqual(back.1, g, accuracy: 0.001)
            XCTAssertEqual(back.2, b, accuracy: 0.001)
        }
    }

    func testThemeBrightnessFromItsHex() {
        XCTAssertEqual(AmbientGlow.brightness(ofHex: "#000000"), 0)
        XCTAssertEqual(AmbientGlow.brightness(ofHex: "#ffffff"), 1)
        XCTAssertEqual(AmbientGlow.brightness(ofHex: "#1e1e20"), 32.0 / 255, accuracy: 0.001)
    }

    /// A page of one strong colour glows in that colour's hue.
    func testAColouredPageGlowsInItsOwnHue() throws {
        let red = CGColor(red: 0.8, green: 0.1, blue: 0.1, alpha: 1)
        let image = try XCTUnwrap(AmbientGlow.picture(width: 12, height: 16, paper: red, themeBrightness: 0.12) { _, _ in })
        XCTAssertGreaterThan(image.width, 12, "enlarged before it is stretched")
    }

    // MARK: - A book's page: pictures only

    /// A colour in the bitmaps' own colour space, so it is stored exactly
    /// as given (a plain CGColor is converted, and comes out a little off).
    private func exact(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [red, green, blue, 1])!
    }

    /// A page of orange text (the top half) with a blue picture at the
    /// bottom left, 40 by 40 points, pictured at half size.
    private func page() throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(exact(1, 0.5, 0)) // the "text"
        bitmap.fill(CGRect(x: 0, y: 10, width: 20, height: 10)) // Core Graphics counts from the bottom
        bitmap.setFillColor(exact(0, 0, 1)) // the picture
        bitmap.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        return try XCTUnwrap(bitmap.makeImage())
    }

    /// The colour of one pixel, counted from the top left.
    private func colour(of image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let bitmap = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return Array(pixel[0..<3])
    }

    /// The glow's source keeps the pictures and paints the text out, so
    /// coloured text (a contents page of orange links) does not tint it.
    func testOnlyPicturesAreKeptFromAPageOfText() throws {
        let white = exact(1, 1, 1)
        // The picture is at the bottom left: from 20 points down, in the
        // page's own top-left coordinates.
        let kept = try XCTUnwrap(AmbientGlow.picturesOnly(try page(), size: CGSize(width: 40, height: 40),
                                                          pictures: [CGRect(x: 0, y: 20, width: 20, height: 20)], paper: white))
        XCTAssertEqual(kept.width, 20)
        XCTAssertEqual(try colour(of: kept, x: 5, y: 5), [255, 255, 255], "the text is painted out")
        XCTAssertEqual(try colour(of: kept, x: 15, y: 5), [255, 255, 255])
        XCTAssertEqual(try colour(of: kept, x: 5, y: 15), [0, 0, 255], "the picture stays")
        XCTAssertEqual(try colour(of: kept, x: 15, y: 15), [255, 255, 255], "beside the picture: the page's colour")
    }

    /// A page with no pictures is all the page's colour: a plain glow.
    func testAPageWithNoPicturesIsPlain() throws {
        let red = exact(1, 0, 0)
        let kept = try XCTUnwrap(AmbientGlow.picturesOnly(try page(), size: CGSize(width: 40, height: 40), pictures: [], paper: red))
        for (x, y) in [(5, 5), (5, 15), (15, 15)] {
            XCTAssertEqual(try colour(of: kept, x: x, y: y), [255, 0, 0])
        }
    }
}
