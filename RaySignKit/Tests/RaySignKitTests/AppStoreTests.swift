import XCTest
@testable import RaySignKit

final class AppStoreTests: XCTestCase {
    private static let picture = "https://is1-ssl.mzstatic.com/image/thumb/Purple/v4/shot.png"

    private func answer(_ fields: String = "") -> Data {
        Data("""
        {"resultCount": 1, "results": [{"bundleId": "a.b", "trackName": "Sample", "artistName": "Ray", "trackViewUrl": "https://apps.apple.com/us/app/sample/id1?uo=4",
         "screenshotUrls": ["\(Self.picture)/392x696bb.jpg", "http://insecure.example.com/1.jpg"], "ipadScreenshotUrls": ["\(Self.picture)/552x414bb.jpg"],
         "description": "First\\nSecond", "averageUserRating": 4.69, "userRatingCount": 1200, "trackContentRating": "12+", "formattedPrice": "Free",
         "primaryGenreName": "Utilities", "version": "2.1", "currentVersionReleaseDate": "2026-12-22T16:22:46Z" \(fields)}]}
        """.utf8)
    }

    func testReadsTheDetails() throws {
        let listing = try XCTUnwrap(AppStoreLookup.listing(in: answer()))
        XCTAssertEqual(listing.name, "Sample")
        XCTAssertEqual(listing.developer, "Ray")
        XCTAssertEqual(listing.summary, "First\nSecond")
        XCTAssertEqual(listing.ratingCount, 1200)
        XCTAssertEqual(listing.updatedAt, ISO8601DateFormatter().date(from: "2026-12-22T16:22:46Z"))
        XCTAssertEqual(listing.screenshots.map(\.absoluteString), ["\(Self.picture)/1400x1400bb.jpg"], "Large enough for the page, and only secure addresses")
        XCTAssertNil(listing.banner)
    }

    func testAppsThatOnlyRunOnIPadShowThosePictures() throws {
        let data = Data(String(decoding: answer(), as: UTF8.self).replacingOccurrences(of: #""screenshotUrls": \[[^\]]*\]"#, with: #""screenshotUrls": []"#, options: .regularExpression).utf8)
        XCTAssertEqual(try AppStoreLookup.listing(in: data)?.screenshots.count, 1)
    }

    func testUnknownAppsAndOtherAnswers() throws {
        XCTAssertNil(try AppStoreLookup.listing(in: Data(#"{"resultCount": 0, "results": []}"#.utf8)))
        XCTAssertThrowsError(try AppStoreLookup.listing(in: Data("<html>Sign in to this Wi-Fi</html>".utf8)), "Not the same as an app that isn't there")
    }

    func testFindsTheBannerOnThePage() {
        func page(_ address: String) -> Data {
            Data(#"<script>{"data":[{"data":{"icon":{"template":"https://x.mzstatic.com/icon/{w}x{h}{c}.{f}"},"uber":{"$kind":"Uber","style":"above","artwork":{"$kind":"Artwork","crop":"sr","template":"\#(address)","width":4320}}}}]}</script>"#.utf8)
        }
        XCTAssertEqual(AppStoreLookup.banner(in: page("https://is1-ssl.mzstatic.com/image/thumb/Features/a.png/{w}x{h}sr.{f}"))?.absoluteString,
                       "https://is1-ssl.mzstatic.com/image/thumb/Features/a.png/1320x660sr.jpg")
        XCTAssertNil(AppStoreLookup.banner(in: page("https://mzstatic.com.example.com/a.png/{w}x{h}sr.{f}")), "Only Apple's own pictures")
        XCTAssertNil(AppStoreLookup.banner(in: page("http://is1-ssl.mzstatic.com/a.png/{w}x{h}sr.{f}")))
        XCTAssertNil(AppStoreLookup.banner(in: Data("<html></html>".utf8)), "Many apps have none")
    }
}
