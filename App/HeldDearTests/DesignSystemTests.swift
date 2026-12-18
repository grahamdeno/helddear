import XCTest
import SwiftUI
import UIKit
@testable import HeldDear

/// Design system v4 (approved Dec 17, 2026): the serif in five sizes, two surfaces and a hairline, three corners,
/// oxblood in light mode and salmon in dark mode.
final class DesignSystemTests: XCTestCase {
    func testTheSerifHasFiveSizes() {
        XCTAssertEqual(Brand.SerifSize.allCases.map(\.rawValue), [112, 72, 40, 24, 20])
    }

    func testOldSizesMoveToTheNearestOfTheFive() {
        XCTAssertEqual(Brand.nearest(17), .inline)
        XCTAssertEqual(Brand.nearest(22), .section)
        XCTAssertEqual(Brand.nearest(34), .title)
        XCTAssertEqual(Brand.nearest(52), .title)
        XCTAssertEqual(Brand.nearest(60), .page)
        XCTAssertEqual(Brand.nearest(128), .hero)
    }

    func testTheHeadingStylesSitOnTheScale() {
        let scale = Set(Brand.SerifSize.allCases.map(\.rawValue))
        for style in [TypeStyle.display, .title, .headline] {
            XCTAssertTrue(scale.contains(style.size), "\(style) is \(style.size), not on the scale")
        }
    }

    func testTheFeaturedNameNeverPassesTheHeroSize() {
        for n in 1...30 {
            XCTAssertLessThanOrEqual(NameSize.featured(String(repeating: "a", count: n)), Brand.SerifSize.hero.rawValue)
        }
    }

    func testThreeCorners() {
        XCTAssertEqual(Brand.radius, 12)
        XCTAssertEqual(Brand.radiusArt, 6)
        XCTAssertEqual(Brand.radiusRound, 22)
    }

    func testTheRaisedSurfaceAndTheActionColorInBothModes() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(hex(Brand.raised, light), 0xFAF7F2)
        XCTAssertEqual(hex(Brand.raised, dark), 0x26221E)
        XCTAssertEqual(hex(Brand.action, light), 0x7A2E2A)
        XCTAssertEqual(hex(Brand.action, dark), 0xD98A7E)
    }

    private func hex(_ color: Color, _ traits: UITraitCollection) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (UInt32((r * 255).rounded()) << 16) | (UInt32((g * 255).rounded()) << 8) | UInt32((b * 255).rounded())
    }
}
