import XCTest

/// Lifecycle journeys on a real install (Dec 17, 2026), for the design review: no demo mode, the app's real store on
/// this simulator (iCloud off with `-keepInICloud NO`), and made-up contacts with birthdays added by the walk before it
/// starts. The methods run in name order on one install, so later ones see what earlier ones saved: that is the
/// "closing the app and coming back" check. Nothing here fails on a missing label; every step saves a picture and
/// prints `JOURNEY|step|what happened`, and a label it can't find prints `NOT REACHED`.
///
/// `InterruptedSetupTests` (a separate simulator) quits in the middle of setup and relaunches.
class JourneyBase: XCTestCase {
    var app: XCUIApplication!
    var config: String { ProcessInfo.processInfo.environment["WALK_CONFIG"] ?? "journeys" }
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        // A property-list value, so the app reads a Bool: an unsigned simulator build has no iCloud entitlement,
        // and starting CloudKit there traps. On a phone the entitlement is present, so this is test setup only.
        app.launchArguments = ["-keepInICloud", "<false/>"]
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: app.screenshot())
        s.name = "\(config) · \(name)"
        s.lifetime = .keepAlways
        add(s)
        print("SCREEN|\(config)|\(name)")
    }

    func note(_ step: String, _ what: String) { print("JOURNEY|\(config)|\(step)|\(what)") }

    func find(_ label: String, contains: Bool = false, timeout: Double = 3) -> XCUIElement? {
        let match = contains
            ? NSPredicate(format: "label CONTAINS[c] %@", label)
            : NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, label + ",")
        for attempt in 0..<4 {
            for q in [app.buttons, app.cells, app.staticTexts, app.otherElements] {
                let el = q.matching(match).firstMatch
                if el.waitForExistence(timeout: attempt == 0 ? timeout : 1) && el.isHittable { return el }
            }
            app.swipeUp()
        }
        return nil
    }

    @discardableResult
    func tap(_ label: String, step: String, contains: Bool = false) -> Bool {
        if let el = find(label, contains: contains) { el.tap(); note(step, "tapped \(label)"); return true }
        let seen = app.buttons.allElementsBoundByIndex.prefix(30).map(\.label).filter { !$0.isEmpty }
        print("NOT REACHED|\(config)|\(step)|no element labeled \(label)|buttons: \(seen.joined(separator: " / "))")
        return false
    }

    func type(_ text: String, step: String) {
        let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        guard field.waitForExistence(timeout: 3) else { print("NOT REACHED|\(config)|\(step)|no text field"); return }
        field.tap()
        field.typeText(text)
        note(step, "typed \(text)")
    }

    /// Accepts a system permission alert if one is showing.
    func allowSystemAlert(_ step: String) {
        for label in ["Allow", "Allow Full Access", "OK", "Continue"] {
            let b = springboard.buttons[label]
            if b.waitForExistence(timeout: 2) { b.tap(); note(step, "system alert: \(label)"); return }
        }
    }

    func relaunch(_ step: String) {
        app.terminate()
        note(step, "app quit")
        app.launch()
        note(step, "app reopened")
    }

    func toBackgroundAndBack(_ step: String, seconds: UInt32 = 3) {
        XCUIDevice.shared.press(.home)
        sleep(seconds)
        app.activate()
        note(step, "sent to background for \(seconds)s and brought back")
    }

    func goHome() {
        for _ in 0..<4 {
            let b = app.navigationBars.buttons.element(boundBy: 0)
            if b.exists && b.isHittable { b.tap() } else { break }
        }
    }

    /// Whether a person's name shows anywhere after opening Everyone.
    func everyoneShows(_ name: String, step: String) -> Bool {
        goHome()
        guard tap("Everyone", step: step) else { return false }
        let found = find(name, contains: true, timeout: 2) != nil
        note(step, "\(name) \(found ? "is" : "is NOT") in Everyone")
        shot(step)
        goHome()
        return found
    }
}

/// One install, run in name order: setup, then use, quit and come back.
final class JourneyTests: JourneyBase {
    func test01_FirstRunSetup() {
        app.launch()
        shot("01 First open")
        tap("Allow contacts", step: "01 Setup")
        allowSystemAlert("01 Setup")
        shot("01 After contacts")
        tap("Wren", step: "01 Pick people", contains: true)
        tap("Otto", step: "01 Pick people", contains: true)
        shot("01 Two people picked")
        tap("Done", step: "01 Pick people")
        shot("01 After picking")
        tap("Later", step: "01 Get ahead")
        shot("01 Alerts question")
        tap("Allow notifications", step: "01 Alerts")
        allowSystemAlert("01 Alerts")
        shot("01 First look at Home")
        if let gotIt = find("Got it", timeout: 2) { shot("01 Home tip"); gotIt.tap() }
        shot("01 Home after tip")
    }

    func test02_ReopenAfterSetup() {
        app.launch()
        shot("02 Reopened after setup")
        note("02", find("Allow contacts", timeout: 2) == nil ? "setup did not come back" : "SETUP CAME BACK")
    }

    func test03_AddSomeoneByHandThenQuit() {
        app.launch()
        tap("Add", step: "03 Add")
        shot("03 Add menu")
        tap("Someone", step: "03 Add")
        shot("03 Add someone")
        type("Quinn, March 3", step: "03 Add someone")
        shot("03 Name and date typed")
        tap("Save", step: "03 Add someone")
        // PR #168: quit on the question, before the kind of day is chosen. Quinn must survive.
        XCTAssertNotNil(find("What is March 3 for Quinn", contains: true, timeout: 4), "The kind-of-day question shows")
        shot("03 On the question, about to quit")
        relaunch("03")
        shot("03 Reopened")
        XCTAssertTrue(everyoneShows("Quinn", step: "03 Quinn after quitting on the question"),
                      "Quinn is saved when Save is tapped, so quitting on the question keeps Quinn")
        // Ask again, once, on Quinn's page (approved wording, Dec 17, 2026).
        tap("Everyone", step: "03 Ask again")
        tap("Quinn", step: "03 Ask again", contains: true)
        XCTAssertNotNil(find("Is March 3 Quinn's birthday?", contains: true, timeout: 4), "The question is asked again once")
        shot("03 Asked again on Quinn's page")
        tap("Birthday", step: "03 Ask again")
        XCTAssertNil(find("Is March 3 Quinn's birthday?", contains: true, timeout: 2), "Answered: the question is gone")
        goHome()
        tap("Everyone", step: "03 Ask again, second visit")
        tap("Quinn", step: "03 Ask again, second visit", contains: true)
        XCTAssertNil(find("Is March 3 Quinn's birthday?", contains: true, timeout: 2), "Not asked a second time")
        goHome()
    }

    func test04_HalfTypedIdeaThenQuit() {
        app.launch()
        tap("Add", step: "04 Idea")
        tap("An idea", step: "04 Idea")
        shot("04 Save an idea")
        type("Wren: blue gardening gl", step: "04 Idea")
        shot("04 Half typed")
        relaunch("04")
        shot("04 Reopened after quitting mid-idea")
        tap("Add", step: "04 Idea again")
        tap("An idea", step: "04 Idea again")
        shot("04 Idea screen after reopening")
        let field = app.textFields.firstMatch
        let kept = (field.value as? String ?? "").contains("blue gardening gl")
        note("04", kept ? "draft kept" : "draft not kept")
        XCTAssertTrue(kept, "The half-typed idea is kept across a quit")
        type("oves", step: "04 Idea again")
        tap("Save", step: "04 Idea again")
        shot("04 After saving the idea")
        for label in ["Done", "OK", "Not now"] where find(label, timeout: 1) != nil { tap(label, step: "04 Follow-up") }
        shot("04 Back after saving")
        tap("Add", step: "04 Idea cleared")
        tap("An idea", step: "04 Idea cleared")
        XCTAssertEqual((app.textFields.firstMatch.value as? String ?? "").contains("gardening"), false,
                       "After Save the draft is cleared")
        shot("04 Idea screen after saving")
    }

    func test05_PlanThenBackgroundThenQuit() {
        app.launch()
        tap("Wren's page", step: "05 Open Wren")
        shot("05 Wren's page")
        if !tap("Plan Wren's birthday", step: "05 Start plan") { tap("Plan Wren", step: "05 Start plan", contains: true) }
        shot("05 Plan started")
        tap("Gift", step: "05 Open a part", contains: true)
        shot("05 A part open")
        tap("Idea", step: "05 Move the part", contains: true)
        shot("05 Part moved")
        toBackgroundAndBack("05")
        shot("05 Back from the background")
        relaunch("05")
        shot("05 Reopened after planning")
        tap("Wren's page", step: "05 Open Wren again")
        shot("05 Wren's plan after reopening")
        swipeAndShoot("05 Wren's page, lower")
    }

    func test06_EditThenRemove() {
        app.launch()
        _ = tap("Everyone", step: "06 Everyone")
        shot("06 Everyone")
        tap("Quinn", step: "06 Open Quinn", contains: true)
        shot("06 Quinn's page")
        tap("Details", step: "06 Details")
        shot("06 Quinn's details")
        goHome()
        tap("Everyone", step: "06 Everyone again")
        tap("Quinn", step: "06 Open Quinn again", contains: true)
        tap("Remove Quinn from Held Dear", step: "06 Remove")
        shot("06 Remove confirmation")
        let remove = app.sheets.buttons["Remove"].exists ? app.sheets.buttons["Remove"] : app.buttons["Remove"]
        if remove.waitForExistence(timeout: 2) { remove.tap(); note("06", "confirmed remove") }
        shot("06 After removing")
        relaunch("06")
        _ = everyoneShows("Quinn", step: "06 Quinn after removing and reopening")
    }

    func test07_SettingsExportAndBackToHome() {
        app.launch()
        tap("Settings", step: "07 Settings")
        shot("07 You and Settings")
        tap("Export and import", step: "07 Export")
        shot("07 Export and import")
        toBackgroundAndBack("07")
        shot("07 Export after the background")
        goHome()
        relaunch("07")
        shot("07 Final reopen")
    }

    private func swipeAndShoot(_ name: String) {
        app.swipeUp()
        shot(name)
        app.swipeDown()
    }
}

/// A separate install: quit in the middle of setup, then reopen.
final class InterruptedSetupTests: JourneyBase {
    func testQuitInTheMiddleOfSetup() {
        app.launch()
        shot("Setup, first screen")
        tap("Allow contacts", step: "Setup")
        allowSystemAlert("Setup")
        shot("Setup, choosing people")
        tap("Wren", step: "Setup", contains: true)
        shot("Setup, one picked, about to quit")
        relaunch("Quit while choosing")
        shot("Reopened after quitting mid-setup")
        // Dec 17, 2026: setup resumes on choosing people, with the earlier pick still checked.
        XCTAssertNil(find("Allow contacts", timeout: 2), "Setup does not start over")
        XCTAssertNotNil(find("1 picked", contains: true, timeout: 3), "Wren is still picked")
        note("Quit while choosing", find("1 picked", contains: true, timeout: 1) != nil ? "setup resumed with the pick" : "setup did not resume")
        tap("Done", step: "Setup again")
        tap("Later", step: "Get ahead")
        tap("Not now", step: "Alerts")
        shot("Alerts declined note")
        tap("OK", step: "Alerts")
        shot("Home after skipping")
        relaunch("After setup")
        shot("Reopened after finishing setup")
        _ = everyoneShows("Wren", step: "Everyone after interrupted setup")
    }
}
