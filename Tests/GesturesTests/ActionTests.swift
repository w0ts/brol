import CoreGraphics
import Foundation
import Testing
@testable import Gestures

struct ActionTests {
    @Test func gesturesSavedBeforeActionsStillLoad() throws {
        let old = """
        {"gestures":[{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","name":"C","templates":[[{"x":0,"y":0},{"x":90,"y":0}]],
          "shortcut":{"keyCode":13,"modifiers":8},"isEnabled":true},
          {"id":"6B29FC40-CA47-1067-B31D-00DD010662DB","name":"none","templates":[],"isEnabled":false}],"exclusions":[]}
        """
        let settings = try JSONDecoder().decode(GestureSettings.self, from: Data(old.utf8))
        #expect(settings.gestures.map(\.action) == [.keys(KeyShortcut(keyCode: 13, modifiers: .command)), nil])
    }

    @Test func everyKindOfActionSurvivesARoundTrip() throws {
        let actions: [GestureAction] = [
            .keys(KeyShortcut(keyCode: 4, modifiers: .command)), .media(.playPause), .media(.nextTrack),
            .media(.previousTrack), .window(.maximize),
        ]
        let gestures = actions.map { Gesture(name: $0.label, templates: [], action: $0) }
        let data = try JSONEncoder().encode(gestures)
        #expect(try JSONDecoder().decode([Gesture].self, from: data) == gestures)
    }

    @Test func mediaKeysCarryTheSystemsKeyCodesAndPressState() {
        #expect(MediaKey.playPause.eventData(down: true) == (16 << 16) | (0xA << 8))
        #expect(MediaKey.nextTrack.eventData(down: false) == (17 << 16) | (0xB << 8))
        #expect(MediaKey.previousTrack.eventData(down: true) == (18 << 16) | (0xA << 8))
    }

    @Test func maximizeFillsTheScreenThatHoldsMostOfTheWindow() {
        // AppKit coordinates, y upwards: a main screen with a menu bar, and one to its right, higher up.
        let main = ScreenArea(
            frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 50, width: 1000, height: 725)
        )
        let side = ScreenArea(
            frame: CGRect(x: 1000, y: 200, width: 600, height: 900), visible: CGRect(x: 1000, y: 200, width: 600, height: 875)
        )
        // Window frames are measured from the top of the main screen, y downwards.
        let onMain = CGRect(x: 100, y: 100, width: 300, height: 300)
        #expect(ScreenArea.maximized(onMain, on: [main, side]) == CGRect(x: 0, y: 25, width: 1000, height: 725))
        let mostlyOnSide = CGRect(x: 900, y: 100, width: 500, height: 300)
        #expect(ScreenArea.maximized(mostlyOnSide, on: [main, side]) == CGRect(x: 1000, y: -275, width: 600, height: 875))
        #expect(ScreenArea.maximized(onMain, on: []) == nil)
    }
}
