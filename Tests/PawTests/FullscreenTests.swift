import CoreGraphics
import Testing
@testable import paw

struct FullscreenTests {
    @Test func onlyAWindowCoveringAWholeDisplayIsAskedAboutFullScreen() {
        let displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 2560, height: 1440)]
        #expect(WindowManager.coversDisplay(CGRect(x: 0, y: 0, width: 1512, height: 982), displays: displays))
        #expect(WindowManager.coversDisplay(CGRect(x: 1513, y: 1, width: 2559, height: 1440), displays: displays))
        // A tile under the menu bar, with gaps, never matches.
        #expect(!WindowManager.coversDisplay(CGRect(x: 8, y: 33, width: 1496, height: 941), displays: displays))
        #expect(!WindowManager.coversDisplay(CGRect(x: 0, y: 37, width: 1512, height: 945), displays: displays))
    }

    @Test func aBorderlessWindowPushedOffItsDisplayGoesBack() {
        let displays = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 2560, height: 1440)]
        #expect(WindowManager.displacedOrigin(CGRect(x: 1540, y: 30, width: 2560, height: 1440), displays: displays) == CGPoint(x: 1512, y: 0))
        #expect(WindowManager.displacedOrigin(displays[1], displays: displays) == nil)
        #expect(WindowManager.displacedOrigin(CGRect(x: 1540, y: 30, width: 2500, height: 1400), displays: displays) == nil)
    }
}
