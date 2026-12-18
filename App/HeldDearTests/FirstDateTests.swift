import XCTest
@testable import HeldDear

/// A person added by hand is saved when Save is tapped, with the typed date as a birthday, and only the kind of day
/// changes afterwards (lifecycle walk, Dec 17, 2026: closing the app on "What is March 3 for Quinn?" lost the person).
@MainActor
final class FirstDateTests: XCTestCase {
    func testPersonExistsBeforeTheKindOfDayIsChosen() {
        let model = AppModel(inMemory: true)
        _ = model.addPerson(name: "Quinn", fullName: nil, contactID: nil, firstDate: .birthday, month: 3, day: 3, year: nil)
        // The app closes here, on the question. Quinn is already in the store with March 3.
        let quinn = model.allPeople().first { $0.name == "Quinn" }
        XCTAssertNotNil(quinn, "Quinn is saved on Save, before the kind of day is chosen")
        XCTAssertEqual(quinn?.birthday?.month, 3)
        XCTAssertEqual(quinn?.birthday?.day, 3)
    }

    func testChangingToAnniversaryKeepsTheDateAndDropsTheBirthday() {
        let model = AppModel(inMemory: true)
        let quinn = model.addPerson(name: "Quinn", fullName: nil, contactID: nil, firstDate: .birthday, month: 3, day: 3, year: nil)
        model.changeFirstDate(quinn, to: .anniversary, year: 2010)
        XCTAssertNil(quinn.birthday, "The provisional birthday is gone")
        XCTAssertEqual(quinn.occasions.count, 1, "One day, not two")
        let day = quinn.occasions.first
        XCTAssertEqual(day?.type, .anniversary)
        XCTAssertEqual(day?.month, 3)
        XCTAssertEqual(day?.day, 3)
        XCTAssertEqual(model.allPeople().filter { $0.name == "Quinn" }.count, 1, "Still one Quinn")
    }

    func testChangingToSomethingElseKeepsItsName() {
        let model = AppModel(inMemory: true)
        let quinn = model.addPerson(name: "Quinn", fullName: nil, contactID: nil, firstDate: .birthday, month: 6, day: 14, year: nil)
        model.changeFirstDate(quinn, to: .event, year: nil, eventName: "Ballet recital")
        XCTAssertNil(quinn.birthday)
        XCTAssertEqual(quinn.occasions.count, 1)
        XCTAssertEqual(quinn.occasions.first?.type, .event)
        XCTAssertEqual(quinn.occasions.first?.partnerName, "Ballet recital")
    }

    func testBirthdayChoiceChangesNothing() {
        let model = AppModel(inMemory: true)
        let quinn = model.addPerson(name: "Quinn", fullName: nil, contactID: nil, firstDate: .birthday, month: 3, day: 3, year: 1990)
        model.changeFirstDate(quinn, to: .birthday, year: 1990)
        XCTAssertEqual(quinn.occasions.count, 1)
        XCTAssertEqual(quinn.birthday?.birthYear, 1990)
    }
}
