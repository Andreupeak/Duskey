import XCTest
import CoreLocation
@testable import DuskeyCore

final class LocationPrivacyTests: XCTestCase {
    func testMacGrantedAuthorizationStateIsAccepted() {
        XCTAssertTrue(LocationAuthorization.isAuthorized(.authorizedAlways))
        XCTAssertTrue(LocationAuthorization.isAuthorized(.authorized))
    }

    func testUngrantedAuthorizationStatesAreRejected() {
        for status in [CLAuthorizationStatus.notDetermined, .denied, .restricted] {
            XCTAssertFalse(LocationAuthorization.isAuthorized(status))
        }
    }
    func testRejectsInvalidCoordinates() {
        for (lat, lon) in [(91.0, 0.0), (0, -181), (.nan, 0), (0, .infinity)] {
            XCTAssertNil(LocationCoordinate(latitude: lat, longitude: lon))
        }
        XCTAssertNotNil(LocationCoordinate(latitude: 90, longitude: 180))
        XCTAssertNotNil(LocationCoordinate(latitude: 0, longitude: 0))
    }

    func testStoredCoordinateIsRoundedToRegion() throws {
        let coordinate = try XCTUnwrap(LocationCoordinate(latitude: 52.520008, longitude: 13.404954))
        XCTAssertEqual(coordinate.roundedForStorage.latitude, 52.5)
        XCTAssertEqual(coordinate.roundedForStorage.longitude, 13.4)
    }

    func testStartupNeverRequestsIPLocationOrPromptsForPermission() {
        for source in [SolarLocationSource.manual, .approximate] {
            for authorized in [false, true] {
                XCTAssertEqual(LocationStartupAction.resolve(source: source, isAuthorized: authorized), .cachedCoordinates)
            }
        }
        XCTAssertEqual(LocationStartupAction.resolve(source: .precise, isAuthorized: false), .cachedCoordinates)
        XCTAssertEqual(LocationStartupAction.resolve(source: .precise, isAuthorized: true), .refreshAuthorizedMacLocation)
    }

    func testValidLookupResponseDiscardsUnneededFieldsAndRounds() throws {
        let data = Data(#"{"latitude":52.520008,"longitude":13.404954,"city":"Berlin","ip":"192.0.2.1"}"#.utf8)
        let coordinate = try LocationResponseParser.parse(data, statusCode: 200)
        XCTAssertEqual(coordinate.latitude, 52.5)
        XCTAssertEqual(coordinate.longitude, 13.4)
    }

    func testLookupRejectsBadStatusEvenWithValidCoordinates() {
        let data = Data(#"{"latitude":52.5,"longitude":13.4}"#.utf8)
        for status in [301, 403, 429, 500] {
            XCTAssertThrowsError(try LocationResponseParser.parse(data, statusCode: status)) {
                XCTAssertEqual($0 as? LocationLookupError, .serviceUnavailable)
            }
        }
    }

    func testLookupRejectsMalformedMissingAndOutOfRangeCoordinates() {
        for json in ["not json", "{}", #"{"latitude":52.5}"#,
                     #"{"latitude":91,"longitude":13}"#, #"{"latitude":"52.5","longitude":13}"#,
                     #"{"error":true,"latitude":52.5,"longitude":13}"#] {
            XCTAssertThrowsError(try LocationResponseParser.parse(Data(json.utf8), statusCode: 200))
        }
    }

    func testLookupRejectsOversizedResponses() {
        XCTAssertThrowsError(try LocationResponseParser.parse(Data(repeating: 32, count: 16_385), statusCode: 200)) {
            XCTAssertEqual($0 as? LocationLookupError, .responseTooLarge)
        }
    }

    func testOfflineCountryLabelsUseSavedCoordinates() {
        XCTAssertEqual(LocationCoordinate(latitude: 52.5, longitude: 13.4)?.countryCode, "DE")
        XCTAssertEqual(LocationCoordinate(latitude: 12.97, longitude: 77.59)?.roundedForStorage.countryCode, "IN")
        XCTAssertEqual(LocationCoordinate(latitude: -33.9, longitude: 151.2)?.countryCode, "AU")
        XCTAssertEqual(LocationCoordinate(latitude: -29.3, longitude: 27.6)?.countryCode, "LS")
        XCTAssertNil(LocationCoordinate(latitude: 0, longitude: 0)?.countryCode)
        XCTAssertEqual(LocationCoordinate(latitude: -2.5, longitude: -74.1)?.displayCoordinates, "2.5° S, 74.1° W")
    }

    func testClockWarningHandlesTravelDSTAndDateLine() throws {
        let india = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let date = Date(timeIntervalSince1970: 1_751_328_000)
        let germany = try XCTUnwrap(LocationCoordinate(latitude: 52.5, longitude: 13.4))
        let bengaluru = try XCTUnwrap(LocationCoordinate(latitude: 13, longitude: 77.6))
        let kiritimati = try XCTUnwrap(LocationCoordinate(latitude: 1.9, longitude: -157.4))
        XCTAssertTrue(germany.differsFromClock(in: india, at: date))
        XCTAssertFalse(germany.differsFromClock(in: berlin, at: date))
        XCTAssertFalse(bengaluru.differsFromClock(in: india, at: date))
        XCTAssertFalse(kiritimati.differsFromClock(in: try XCTUnwrap(TimeZone(secondsFromGMT: 50400)), at: date))
    }

    func testMacRefreshSkipsOldAndFutureFixes() {
        let start = Date(timeIntervalSince1970: 1000)
        let now = start.addingTimeInterval(10)
        func accepts(_ offset: TimeInterval) -> Bool {
            LocationAuthorization.acceptsFix(at: start.addingTimeInterval(offset), requestedAt: start, now: now)
        }
        XCTAssertFalse(accepts(-180))
        XCTAssertFalse(accepts(-6))
        XCTAssertFalse(accepts(120))
        XCTAssertTrue(accepts(-1))
        XCTAssertTrue(accepts(10))
    }
}
