import Testing

@testable import OpenCineDJI

/// Whether a camera moves its ISO by itself: a ceiling means something only then.
@Suite struct CameraStatusAutomaticISOTests {
    private func moves(_ color: ColorMode?, _ exposure: ExpoMode?, _ iso: IsoIndex?) -> Bool? {
        var status = CameraStatus()
        status.colorMode = color
        status.expoMode = exposure
        status.isoIndex = iso
        return status.movesISO
    }

    @Test func automaticExposureMovesItAndAFixedOneInManualDoesNot() {
        #expect(moves(.dLog, .auto, .iso400) == true)
        #expect(moves(.dLog, .manual, .iso400) == false)
        #expect(moves(.dLog, .manual, .auto) == true)
    }

    @Test func dLog2MovesItOnlyWhereTheCameraSaysSo() {
        #expect(moves(.dLog2, .auto, .iso1600) == false)
        #expect(moves(.dLog2, .auto, .auto) == true)
        #expect(moves(.dLog2, .auto, nil) == nil)
    }

    @Test func nothingIsKnownUntilTheCameraSaysIt() {
        #expect(moves(nil, .auto, .auto) == nil)
        #expect(moves(.dLog, nil, .auto) == nil)
        #expect(moves(.dLog, .manual, nil) == nil)
    }
}
