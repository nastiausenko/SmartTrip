import XCTest

final class FoundationFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateUndatedTripReopenAndDeleteFromDetails() {
        let app = XCUIApplication()
        let name = "Foundation \(UUID().uuidString.prefix(8))"
        app.launch()
        XCTAssertTrue(app.buttons["Create a new trip"].waitForExistence(timeout: 10))
        app.buttons["Create a new trip"].tap()
        let nameField = app.textFields["Trip name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["Next"].tap()
        app.buttons["Add your first stop"].tap()
        let destinationField = app.textFields["Destination"]
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5))
        destinationField.tap()
        destinationField.typeText("Foundation Stop")
        app.buttons["Add Destination"].tap()
        app.buttons["Next"].tap()
        app.buttons["Create Trip"].tap()
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        let savedName = app.staticTexts[name].firstMatch
        XCTAssertTrue(savedName.waitForExistence(timeout: 10))
        savedName.tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Foundation Stop"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Dates not set"].firstMatch.exists)
        app.buttons["Trip options"].tap()
        app.buttons["Delete Trip"].tap()
        let confirmation = app.alerts["Are you sure?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Create a new trip"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[name].firstMatch.exists)
    }

    @MainActor
    func testCancelCreationDoesNotSaveTrip() {
        let app = XCUIApplication()
        let name = "Canceled \(UUID().uuidString.prefix(8))"
        app.launch()
        XCTAssertTrue(app.buttons["Create a new trip"].waitForExistence(timeout: 10))
        app.buttons["Create a new trip"].tap()
        let nameField = app.textFields["Trip name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Create a new trip"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts[name].exists)
    }
}
