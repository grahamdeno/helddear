import XCTest
@testable import HeldDear

/// A person added by hand is saved when Save is tapped, with the typed date as a birthday, and only the kind of day
/// changes afterwards (lifecycle walk, Dec 17, 2026: closing the app on "What is March 3 for Quinn?" lost the person).
/// These call the same model functions the Add someone screen calls (Fable, PR #168).
@MainActor
final class FirstDateTests: XCTestCase {
    private func saveQuinn(_ model: AppModel, month: Int = 3, day: Int = 3, year: Int? = nil, contactID: String? = nil) -> Person? {
        model.saveTypedPerson(name: "Quinn", fullName: nil, contactID: contactID, month: month, day: day, year: year)
    }

    func testPersonExistsBeforeTheKindOfDayIsChosen() throws {
        let model = AppModel(inMemory: true)
        XCTAssertNil(model.allPeople().first { $0.name == "Quinn" }, "Nobody before Save")
        _ = try XCTUnwrap(saveQuinn(model))
        // The app closes here, on the question. Quinn is already in the store with March 3.
        let quinn = model.allPeople().first { $0.name == "Quinn" }
        XCTAssertNotNil(quinn, "Quinn is saved on Save, before the kind of day is chosen")
        XCTAssertEqual(quinn?.birthday?.month, 3)
        XCTAssertEqual(quinn?.birthday?.day, 3)
    }

    func testChangingToAnniversaryKeepsTheDateAndDropsTheBirthday() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model))
        model.finishTypedPerson(quinn, as: .anniversary, year: 2010)
        XCTAssertNil(quinn.birthday, "The provisional birthday is gone")
        XCTAssertEqual(quinn.occasions.count, 1, "One day, not two")
        let day = quinn.occasions.first
        XCTAssertEqual(day?.type, .anniversary)
        XCTAssertEqual(day?.month, 3)
        XCTAssertEqual(day?.day, 3)
        XCTAssertEqual(model.allPeople().filter { $0.name == "Quinn" }.count, 1, "Still one Quinn")
    }

    func testChangingToSomethingElseKeepsItsName() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model, month: 6, day: 14))
        model.finishTypedPerson(quinn, as: .event, year: nil, eventName: "Ballet recital")
        XCTAssertNil(quinn.birthday)
        XCTAssertEqual(quinn.occasions.count, 1)
        XCTAssertEqual(quinn.occasions.first?.type, .event)
        XCTAssertEqual(quinn.occasions.first?.partnerName, "Ballet recital")
    }

    func testBirthdayChoiceChangesNothing() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model, year: 1990))
        model.finishTypedPerson(quinn, as: .birthday, year: 1990)
        XCTAssertEqual(quinn.occasions.count, 1)
        XCTAssertEqual(quinn.birthday?.birthYear, 1990)
    }

    /// X on the question goes back to the name field to fix a typo: the person saved a moment ago goes too.
    func testClosingTheQuestionRemovesTheJustSavedPerson() throws {
        let model = AppModel(inMemory: true)
        let typo = try XCTUnwrap(model.saveTypedPerson(name: "Qiunn", fullName: nil, contactID: "c-1", month: 3, day: 3, year: nil))
        model.discardTypedPerson(typo)
        XCTAssertTrue(model.allPeople().isEmpty, "The misspelled person is gone")
        // Not remembered as removed: the same contact can be saved again right away.
        XCTAssertNotNil(model.saveTypedPerson(name: "Quinn", fullName: nil, contactID: "c-1", month: 3, day: 3, year: nil))
        XCTAssertEqual(model.allPeople().count, 1)
    }

    /// Someone already here from the same contact is left as they are, and nothing new is saved.
    func testSomeoneAlreadyHereIsNotSavedAgain() throws {
        let model = AppModel(inMemory: true)
        _ = try XCTUnwrap(saveQuinn(model, contactID: "c-2"))
        XCTAssertNil(saveQuinn(model, month: 5, day: 1, contactID: "c-2"))
        XCTAssertEqual(model.allPeople().count, 1)
        XCTAssertEqual(model.allPeople().first?.birthday?.month, 3, "The person already here keeps their date")
    }

    /// Ask again (Dec 17, 2026): saved on Save, the question is marked unanswered; any answer, X, or removing the
    /// person clears it.
    func testTheUnansweredQuestionIsSetAndCleared() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model))
        XCTAssertTrue(model.firstDateUnanswered(quinn), "Unanswered until the kind of day is chosen")
        model.finishTypedPerson(quinn, as: .birthday, year: nil)
        XCTAssertFalse(model.firstDateUnanswered(quinn), "Answering Birthday clears it")

        let ana = try XCTUnwrap(model.saveTypedPerson(name: "Ana", fullName: nil, contactID: nil, month: 5, day: 2, year: nil))
        XCTAssertTrue(model.firstDateUnanswered(ana))
        model.finishTypedPerson(ana, as: .wedding, year: 2027)
        XCTAssertFalse(model.firstDateUnanswered(ana), "Any other kind clears it too")

        let typo = try XCTUnwrap(model.saveTypedPerson(name: "Qiunn", fullName: nil, contactID: nil, month: 3, day: 3, year: nil))
        model.discardTypedPerson(typo)
        XCTAssertFalse(model.firstDateUnanswered(typo), "X clears it")

        let ben = try XCTUnwrap(model.saveTypedPerson(name: "Ben", fullName: nil, contactID: nil, month: 1, day: 9, year: nil))
        model.delete(ben)
        XCTAssertFalse(model.firstDateUnanswered(ben), "Removing the person clears it")
    }

    /// Fable, PR #168 pass: answering "Is March 3 Quinn's birthday?" never deletes a plan started on that day.
    func testChangingTheKindKeepsAPlanAlreadyStarted() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model))
        let moment = try XCTUnwrap(model.nextMoment(for: quinn))
        let gift = model.addPart(to: moment, kind: .gift, label: "Blue skates")
        model.finishTypedPerson(quinn, as: .anniversary, year: 2010)
        XCTAssertNil(quinn.birthday, "The day is now an anniversary")
        XCTAssertEqual(quinn.occasions.count, 1)
        XCTAssertEqual(quinn.occasions.first?.type, .anniversary)
        XCTAssertEqual(quinn.occasions.first?.month, 3)
        let after = try XCTUnwrap(model.nextMoment(for: quinn))
        XCTAssertEqual(after.id, moment.id, "The same moment, not a new one")
        XCTAssertTrue(after.planParts.contains { $0.id == gift.id }, "The plan's part is still there")
    }

    /// Fable, PR #168 pass: a double tap on the typed "birthday" path lets one save through.
    func testOnceGateLetsOneSaveThrough() {
        var gate = OnceGate()
        XCTAssertTrue(gate.pass(), "The first tap saves")
        XCTAssertFalse(gate.pass(), "A second tap while it runs saves nothing")
        XCTAssertFalse(gate.pass())
    }

    /// Fable, PR #170: a greeting already sent survives a change to anniversary, on the same moment.
    func testAGreetingAlreadySentSurvivesTheChange() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model))
        let moment = try XCTUnwrap(model.nextMoment(for: quinn))
        model.completeGreeting(moment, kind: .message, how: .user)
        XCTAssertTrue(moment.greetingSent)
        model.finishTypedPerson(quinn, as: .anniversary, year: 2010)
        let day = try XCTUnwrap(quinn.occasions.first)
        XCTAssertEqual(day.type, .anniversary)
        let same = try XCTUnwrap(day.moments.first { $0.id == moment.id }, "The same moment is kept")
        XCTAssertTrue(same.greetingSent, "The greeting already sent is still recorded")
    }

    /// Fable, PR #170: a year already recorded for that day takes the new kind.
    func testARecordedYearTakesTheNewKind() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model))
        let moment = try XCTUnwrap(model.nextMoment(for: quinn))
        model.record(moment, line: "Dinner out")
        XCTAssertEqual(quinn.ledger.first?.occasionTypeRaw, OccasionType.birthday.rawValue)
        model.finishTypedPerson(quinn, as: .anniversary, year: 2010)
        XCTAssertEqual(quinn.ledger.count, 1)
        XCTAssertEqual(quinn.ledger.first?.occasionTypeRaw, OccasionType.anniversary.rawValue)
    }

    /// Fable, PR #170: an in-place change to "something else" keeps its name.
    func testAnInPlaceChangeToSomethingElseKeepsItsName() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model))
        let moment = try XCTUnwrap(model.nextMoment(for: quinn))
        _ = model.addPart(to: moment, kind: .gift, label: nil)
        model.finishTypedPerson(quinn, as: .event, year: nil, eventName: "Ballet recital")
        XCTAssertEqual(quinn.occasions.count, 1)
        XCTAssertEqual(quinn.occasions.first?.type, .event)
        XCTAssertEqual(quinn.occasions.first?.partnerName, "Ballet recital")
    }

    /// Fable, PR #170: a one-time day given a past year (a birth year) uses its coming year, so it's still ahead.
    func testAOneTimeDayWithAPastYearIsStillAhead() throws {
        let model = AppModel(inMemory: true)
        let quinn = try XCTUnwrap(saveQuinn(model, year: 1990))
        model.finishTypedPerson(quinn, as: .graduation, year: 1990)
        let day = try XCTUnwrap(quinn.occasions.first)
        XCTAssertEqual(day.type, .graduation)
        XCTAssertGreaterThanOrEqual(day.birthYear ?? 0, Calendar.current.component(.year, from: Date()))
        let today = Calendar.current.startOfDay(for: Date())
        let upcoming = day.moments.filter { $0.dueDate >= today }
        XCTAssertEqual(upcoming.count, 1, "One moment ahead, not one in 1990")
    }
}
