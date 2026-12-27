import XCTest

/// Das Hilfsfenster neben den Systemeinstellungen: wo es steht, wann es zu sehen ist und
/// was es sagt.
final class ForkPermissionHelperTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
    private let size = CGSize(width: 440, height: 130)

    // MARK: Platz

    func testSitsBelowTheSettingsWindowWhenThereIsRoom() {
        let settings = CGRect(x: 300, y: 300, width: 720, height: 600)
        let frame = PermissionHelper.frame(size: size, settings: settings, screen: screen)
        XCTAssertLessThanOrEqual(frame.maxY, settings.minY)
        XCTAssertTrue(screen.contains(frame))
    }

    func testMovesInsideTheWindowWhenThereIsNoRoomBelow() {
        let settings = CGRect(x: 300, y: 40, width: 720, height: 880)
        let frame = PermissionHelper.frame(size: size, settings: settings, screen: screen)
        XCTAssertTrue(screen.contains(frame))
        XCTAssertTrue(settings.contains(frame))
        // Unten, damit die Liste oben frei bleibt.
        XCTAssertLessThan(frame.maxY, settings.midY)
    }

    func testStaysOnScreenWhenTheWindowHangsOverTheEdge() {
        for x in [-500, 1300] as [CGFloat] {
            let settings = CGRect(x: x, y: 300, width: 720, height: 600)
            XCTAssertTrue(screen.contains(PermissionHelper.frame(size: size, settings: settings, screen: screen)), "x=\(x)")
        }
    }

    func testSecondScreenLeftOfTheMainOne() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let settings = CGRect(x: -1500, y: 300, width: 720, height: 600)
        XCTAssertTrue(left.contains(PermissionHelper.frame(size: size, settings: settings, screen: left)))
    }

    func testWindowServerCoordinatesAreFlipped() {
        // Der Fensterserver zählt von oben, AppKit von unten.
        XCTAssertEqual(
            PermissionHelper.appKitRect(CGRect(x: 10, y: 100, width: 700, height: 600), mainScreenHeight: 1000),
            CGRect(x: 10, y: 300, width: 700, height: 600)
        )
    }

    // MARK: Fenster der Systemeinstellungen

    func testPicksTheLargestNormalWindowOfSystemSettings() {
        let windows = [
            PermissionHelper.Window(pid: 7, layer: 0, bounds: CGRect(x: 0, y: 0, width: 300, height: 200)),
            PermissionHelper.Window(pid: 7, layer: 0, bounds: CGRect(x: 0, y: 0, width: 720, height: 600)),
            PermissionHelper.Window(pid: 7, layer: 25, bounds: CGRect(x: 0, y: 0, width: 2000, height: 2000)),
            PermissionHelper.Window(pid: 8, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1500, height: 900)),
        ]
        XCTAssertEqual(PermissionHelper.settingsWindow(in: windows, pid: 7)?.width, 720)
        XCTAssertNil(PermissionHelper.settingsWindow(in: windows, pid: 9))
        XCTAssertNil(PermissionHelper.settingsWindow(in: windows, pid: nil))
    }

    // MARK: Sichtbar oder nicht

    private func step(
        ready: Bool = false, window: Bool = true, front: Bool = true, dragging: Bool = false,
        seen: Bool = true, waited: TimeInterval = 0
    ) -> PermissionHelper.Step {
        PermissionHelper.step(
            isReady: ready, hasSettingsWindow: window, isSettingsInFront: front, isDragging: dragging,
            hasSeenSettings: seen, waited: waited, patience: 20
        )
    }

    func testShowsOnlyWhileSystemSettingsAreInFront() {
        XCTAssertEqual(step(), .show)
        // Etwa während der Abfrage von Passwort oder Touch ID, sie darf nicht verdeckt sein.
        XCTAssertEqual(step(front: false), .hide)
    }

    func testClosesAsSoonAsTheGrantIsThere() {
        XCTAssertEqual(step(ready: true), .finish)
        XCTAssertEqual(step(ready: true, front: false), .finish)
    }

    func testClosesWithSystemSettings() {
        XCTAssertEqual(step(window: false, front: false, seen: true), .close)
    }

    func testWaitsForSystemSettingsToOpenButNotForever() {
        XCTAssertEqual(step(window: false, front: false, seen: false, waited: 5), .hide)
        XCTAssertEqual(step(window: false, front: false, seen: false, waited: 21), .close)
    }

    func testNeverDisappearsDuringADrag() {
        // Ein verschwindendes Fenster bricht das Ziehen ab.
        XCTAssertEqual(step(front: false, dragging: true), .show)
        XCTAssertEqual(step(window: false, front: false, dragging: true), .show)
        XCTAssertEqual(step(ready: true, dragging: true), .show)
    }

    // MARK: Ziehen

    func testDragOnlyCopies() {
        // Nie bewegen oder löschen: auf dem Papierkorb fallen gelassen, darf der App nichts passieren.
        XCTAssertEqual(PermissionHelper.dragOperation, .copy)
    }

    // MARK: Texte

    func testUpTo27_2TheAppIsDraggedIntoTheList() {
        let help = PermissionHelper.instructions(hasProtectionOverride: false)
        XCTAssertTrue(help.title.contains("Bedienungshilfen"))
        XCTAssertTrue(help.title.hasPrefix("Zieh"))
        // Steht die App schon in der Liste, braucht es kein Ziehen.
        XCTAssertTrue(help.detail.contains("Schalter"))
        XCTAssertFalse(help.offersPath)
    }

    func testFrom27_3TheAppIsAddedWithPlusAndItsPath() {
        // Dass die neue Liste gezogene Apps annimmt, ist nirgends belegt: also nicht versprechen.
        let help = PermissionHelper.instructions(hasProtectionOverride: true)
        XCTAssertTrue(help.title.contains(ProtectionOverrideLabels.setting))
        XCTAssertFalse((help.title + help.detail).localizedCaseInsensitiveContains("zieh"))
        XCTAssertFalse(help.title.contains("Bedienungshilfen"))
        XCTAssertTrue(help.detail.contains("+"))
        XCTAssertTrue(help.detail.contains("\u{21E7}\u{2318}G"))
        // Der blaue Standardknopf ist der falsche.
        XCTAssertTrue(help.detail.contains(ProtectionOverrideLabels.allApps))
        XCTAssertTrue(help.offersPath)
    }

    func testPathShowsWhichCopyIsMeant() {
        XCTAssertEqual(PermissionHelper.displayPath("/Applications/Blitztext.app", home: "/Users/x"), "/Applications/Blitztext.app")
        XCTAssertEqual(PermissionHelper.displayPath("/Users/x/Applications/Blitztext.app", home: "/Users/x"), "~/Applications/Blitztext.app")
        XCTAssertEqual(PermissionHelper.displayPath("/Users/xaver/Blitztext.app", home: "/Users/x"), "/Users/xaver/Blitztext.app")
    }
}
