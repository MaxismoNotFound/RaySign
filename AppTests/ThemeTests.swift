@testable import RaySign
import SwiftUI
import XCTest

final class ThemeTests: XCTestCase {
    func testColorsSurviveBeingSavedAsText() {
        for preset in Theme.presets {
            XCTAssertEqual(Color(hex: preset.light)?.hex, preset.light)
            XCTAssertEqual(Color(hex: preset.dark)?.hex, preset.dark)
        }
        XCTAssertEqual(Color(.displayP3, red: 1, green: 0, blue: 0).hex, "#FF0000", "Colors outside sRGB are cut off")
    }

    func testDamagedSettingFallsBackToTheFirstPreset() {
        XCTAssertEqual(Theme.color("nonsense").hex, Theme.color(Theme.presets[0].light).hex)
    }
}
