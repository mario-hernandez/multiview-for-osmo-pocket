import Testing

@testable import OpenCineDJI

/// What can be copied from one Pocket 4 Pro to another, and why the rest cannot.
@Suite struct CameraMatchTests {
    let pro = CameraModel.resolve(modelId: 0x22, name: nil)

    /// Plain video, 4K 25p, D-Log2 at 1×, manual at ISO 400 and 1/50, 5600K and AF-C.
    private func camera(_ change: (inout CameraStatus) -> Void = { _ in }) -> CameraStatus {
        var status = CameraStatus()
        status.shootingMode = Int(ShootingMode.video.rawValue)
        status.videoFormat = VideoFormat(resolution: .p4K, frameRate: .fps25)
        status.availableVideoFormats = [
            VideoFormat(resolution: .p4K, frameRate: .fps25),
            VideoFormat(resolution: .p4K, frameRate: .fps30),
            VideoFormat(resolution: .p1080, frameRate: .fps25),
            VideoFormat(resolution: .p1080, frameRate: .fps50),
        ]
        status.colorMode = .dLog2
        status.zoomFactorOverride = 1
        status.expoMode = .manual
        status.isoIndex = .iso400
        status.iso = 400
        status.availableIsoIndices = ColorMode.dLog2.isoIndices
        status.shutterDenom = 50
        status.availableShutterDenoms = [25, 50, 100, 200]
        status.whiteBalance = .custom(kelvin: 5600, tint: 0)
        status.focusMode = .continuous
        change(&status)
        return status
    }

    private func plan(
        _ values: [CameraMatchValue], on status: CameraStatus
    ) -> [CameraMatchVerdict] {
        CameraMatch.plan(values, on: status, model: pro).map { $0.verdict }
    }

    private var wanted: [CameraMatchValue] {
        CameraMatch.values(from: camera(), fixingAutomatic: true)
    }

    @Test func equalCamerasNeedNothing() {
        #expect(plan(wanted, on: camera()) == [CameraMatchVerdict](repeating: .same, count: 7))
    }

    @Test func valuesGoInTheOrderThatDoesNotUndoThem() {
        #expect(
            wanted.map { $0.setting }
                == [.format, .color, .exposure, .iso, .shutter, .whiteBalance, .focus])
        let other = camera {
            $0.videoFormat = VideoFormat(resolution: .p1080, frameRate: .fps50)
            $0.colorMode = .dLog
            $0.expoMode = .auto
            $0.whiteBalance = .auto
            $0.focusMode = .single
        }
        #expect(plan(wanted, on: other) == [CameraMatchVerdict](repeating: .change, count: 7))
    }

    @Test func eachValueNamesTheCommandThatSetsIt() {
        let format = VideoFormat(resolution: .p4K, frameRate: .fps25)
        let balance = WhiteBalance.custom(kelvin: 5600, tint: 0)
        #expect(CameraMatchValue.format(format).command == Commands.setVideoFormat(format).cmdId)
        #expect(CameraMatchValue.color(.dLog2).command == Commands.setColorMode(.dLog2).cmdId)
        #expect(CameraMatchValue.exposure(.manual).command == Commands.setExpoMode(.manual).cmdId)
        #expect(CameraMatchValue.iso(.iso400).command == Commands.setIsoIndex(.iso400).cmdId)
        #expect(CameraMatchValue.shutter(50).command == Commands.setShutter(denom: Int(50)).cmdId)
        #expect(
            CameraMatchValue.whiteBalance(balance).command
                == Commands.setWhiteBalance(balance).cmdId)
        #expect(CameraMatchValue.focus(.single).command == Commands.setFocusMode(.single).cmdId)
    }

    @Test func dLog2OnlyGoesToACameraAtOneTimes() {
        let color = CameraMatchValue.color(.dLog2)
        func verdict(_ zoom: Double?, _ mode: ColorMode = .dLog) -> CameraMatchVerdict {
            CameraMatch.verdict(
                color,
                on: camera {
                    $0.colorMode = mode
                    $0.zoomFactorOverride = zoom
                }, model: pro)
        }
        #expect(verdict(1) == .change)
        #expect(verdict(3) == .blocked(.dLog2NeedsWide))
        #expect(verdict(nil) == .blocked(.notReported), "a lens it has not said is not 1×")
        #expect(verdict(3, .dLog2) == .same)
        // Any other color does not mind the lens.
        #expect(
            CameraMatch.verdict(
                .color(.dLog), on: camera { $0.zoomFactorOverride = 3 }, model: pro) == .change)
    }

    @Test func theLensIsTheReasonEvenWhenTheCameraHidesDLog2OnIt() {
        let tele = camera {
            $0.colorMode = .dLog
            $0.zoomFactorOverride = 3
            $0.availableColorModes = [.normal, .hdr, .dLog]
        }
        #expect(
            CameraMatch.verdict(.color(.dLog2), on: tele, model: pro) == .blocked(.dLog2NeedsWide))
        let plain = CameraModel.resolve(modelId: 0x21, name: nil)
        #expect(
            CameraMatch.verdict(.color(.dLog2), on: tele, model: plain) == .blocked(.notOffered),
            "a Pocket 4 has no D-Log2 on any lens")
    }

    @Test func aFormatThatTheCameraDoesNotOfferIsNotSent() {
        let slow = CameraMatchValue.format(VideoFormat(resolution: .p4K, frameRate: .fps120))
        #expect(CameraMatch.verdict(slow, on: camera(), model: pro) == .blocked(.formatNotOffered))
        let mute = camera { $0.availableVideoFormats = [] }
        #expect(CameraMatch.verdict(slow, on: mute, model: pro) == .blocked(.notReported))
    }

    @Test func aColorOfAnotherBodyIsNotSent() {
        #expect(
            CameraMatch.verdict(.color(.dLogM), on: camera(), model: pro) == .blocked(.notOffered))
    }

    @Test func onlyPlainVideoIsTouched() {
        let modes: [ShootingMode] = [.slowMo, .timeLapse, .hyperLapse, .photo]
        for mode in modes {
            let status = camera { $0.shootingMode = Int(mode.rawValue) }
            #expect(plan(wanted, on: status).allSatisfy { $0 == .blocked(.notInVideo) })
        }
        let clips = camera { $0.inPlayback = true }
        #expect(plan(wanted, on: clips).allSatisfy { $0 == .blocked(.notInVideo) })
        let silent = camera { $0.shootingMode = -1 }
        #expect(plan(wanted, on: silent).allSatisfy { $0 == .blocked(.notReported) })
        #expect(CameraMatch.filmsVideo(camera()) == true)
        #expect(CameraMatch.filmsVideo(CameraStatus()) == nil)
    }

    @Test func aCameraThatHasSaidNothingIsNeverEqual() {
        var status = CameraStatus()
        status.shootingMode = Int(ShootingMode.video.rawValue)
        #expect(plan(wanted, on: status).allSatisfy { $0 == .blocked(.notReported) })
        #expect(CameraMatch.values(from: status, fixingAutomatic: true).isEmpty)
    }

    @Test func aNewFormatBringsItsOwnShuttersAndANewColorItsOwnISOs() {
        let fast = camera {
            $0.videoFormat = VideoFormat(resolution: .p1080, frameRate: .fps50)
            $0.shutterDenom = 100
            $0.availableShutterDenoms = [100, 200]
        }
        #expect(plan(wanted, on: fast)[4] == .change)
        #expect(
            CameraMatch.verdict(.shutter(50), on: fast, model: pro) == .blocked(.notOffered),
            "at 50p there is no 1/50 to ask for")
        let log = camera {
            $0.colorMode = .dLog
            $0.isoIndex = .iso800
            $0.iso = 800
            $0.availableIsoIndices = ColorMode.dLog.isoIndices
        }
        let low = CameraMatchValue.iso(.iso100)
        #expect(plan([.color(.dLog2), low], on: log) == [.change, .change])
        #expect(CameraMatch.verdict(low, on: log, model: pro) == .blocked(.notOffered))
    }

    @Test func automaticExposureHasNoISOAndNoShutterOfItsOwn() {
        let auto = camera { $0.expoMode = .auto }
        #expect(!CameraMatchValue.iso(.iso400).isReported(by: auto), "it is the meter's")
        #expect(!CameraMatchValue.shutter(50).isReported(by: auto))
        #expect(
            CameraMatch.verdict(.iso(.iso400), on: auto, model: pro) == .blocked(.staysAutomatic))
        #expect(plan([.exposure(.manual), .iso(.iso400)], on: auto) == [.change, .change])
        // Left on automatic, the others only copy the mode.
        let values = CameraMatch.values(from: auto, fixingAutomatic: false)
        #expect(values.map { $0.setting } == [.format, .color, .exposure, .whiteBalance, .focus])
    }

    @Test func whatIsOnAutomaticIsFixedAtItsPresentValue() {
        let auto = camera {
            $0.colorMode = .dLog
            $0.expoMode = .auto
            $0.isoIndex = .auto
            $0.iso = 640
            $0.availableIsoIndices = ColorMode.dLog.isoIndices
            $0.shutterDenom = 110
            $0.whiteBalance = .auto(tint: 4)
            $0.whiteBalanceTint = 4
            $0.autoWhiteBalanceKelvin = 5340
        }
        let values = CameraMatch.values(from: auto, fixingAutomatic: true)
        let fixed: [CameraMatchValue] = [
            .exposure(.manual), .iso(.iso800), .shutter(100),
            .whiteBalance(.custom(kelvin: 5300, tint: 4)),
        ]
        #expect(Array(values[2...5]) == fixed)
        // Only those are missing on the camera itself.
        #expect(
            values.filter { !$0.isReported(by: auto) }.map { $0.setting }
                == [.exposure, .iso, .shutter, .whiteBalance])
    }

    @Test func aManualShutterWithAutomaticISOFixesTheISOAlone() {
        let status = camera {
            $0.isoIndex = .auto
            $0.iso = 390
        }
        #expect(CameraMatch.values(from: status, fixingAutomatic: true)[3] == .iso(.iso400))
        #expect(CameraMatch.values(from: status, fixingAutomatic: false)[3] == .iso(.auto))
    }

    @Test func anISOThatContradictsItsOwnNumberIsNotKnown() {
        // ISO 50 has no index here: the last one stays, and the number tells.
        let status = camera { $0.iso = 50 }
        #expect(!CameraMatchValue.iso(.iso400).isReported(by: status))
    }

    @Test func aTintApartIsAnotherBalance() {
        let status = camera { $0.whiteBalance = .custom(kelvin: 5600, tint: 13) }
        #expect(
            CameraMatch.verdict(
                .whiteBalance(.custom(kelvin: 5600, tint: 0)), on: status, model: pro) == .change)
    }

    // MARK: The light for every camera

    /// D-Log on automatic exposure, and its ISO may climb to 6400.
    private func automatic(_ change: (inout CameraStatus) -> Void = { _ in }) -> CameraStatus {
        camera {
            $0.colorMode = .dLog
            $0.expoMode = .auto
            $0.isoIndex = .auto
            $0.iso = 1250
            $0.isoLimit = .max6400
            $0.availableIsoIndices = ColorMode.dLog.isoIndices
            change(&$0)
        }
    }

    private func verdict(_ value: CameraMatchValue, _ status: CameraStatus) -> CameraMatchVerdict {
        CameraMatch.verdict(value, on: status, model: pro)
    }

    @Test func aCeilingAndANativeISONameTheirCommands() {
        #expect(CameraMatchValue.isoLimit(.max1600).command == Commands.setIsoLimit(.max1600).cmdId)
        #expect(CameraMatchValue.nativeISO.command == Commands.setIsoIndex(.iso1600).cmdId)
        #expect(CameraMatchGroup(.isoLimit) == .exposure)
    }

    @Test func aCeilingIsJudgedByWhatTheCameraSaidOfIt() {
        #expect(verdict(.isoLimit(.max1600), automatic()) == .change)
        #expect(verdict(.isoLimit(.max1600), automatic { $0.isoLimit = .max1600 }) == .same)
        #expect(
            verdict(.isoLimit(.max1600), automatic { $0.isoLimit = nil }) == .blocked(.notReported))
    }

    @Test func aCeilingThatItsColorDoesNotHaveIsNotSent() {
        #expect(verdict(.isoLimit(.max400), automatic()) == .blocked(.notOffered))
        #expect(verdict(.isoLimit(.max12800), automatic()) == .blocked(.notOffered))
        #expect(verdict(.isoLimit(.max400), automatic { $0.colorMode = .normal }) == .change)
    }

    @Test func aCeilingMeansNothingToAFixedISO() {
        let ceiling = CameraMatchValue.isoLimit(.max1600)
        let fixed = automatic {
            $0.expoMode = .manual
            $0.isoIndex = .iso400
            $0.iso = 400
        }
        #expect(verdict(ceiling, fixed) == .blocked(.isoIsFixed))
        #expect(verdict(ceiling, automatic { $0.expoMode = .manual }) == .change)
    }

    @Test func inDLog2TheCameraSaysWhetherItsISOMoves() {
        let ceiling = CameraMatchValue.isoLimit(.max1600)
        func log2(_ mode: ExpoMode, _ index: IsoIndex) -> CameraStatus {
            automatic {
                $0.colorMode = .dLog2
                $0.expoMode = mode
                $0.isoIndex = index
                $0.iso = index.isoValue ?? 1250
            }
        }
        #expect(verdict(ceiling, log2(.manual, .iso1600)) == .blocked(.isoIsFixed))
        #expect(verdict(ceiling, log2(.auto, .iso1600)) == .blocked(.isoIsFixed))
        #expect(verdict(ceiling, log2(.auto, .auto)) == .change)
        #expect(
            verdict(.isoLimit(.max6400), log2(.auto, .auto)) == .same,
            "what it already has is never refused")
        var low = log2(.auto, .auto)
        low.isoLimit = .max800
        #expect(verdict(.isoLimit(.max6400), low) == .blocked(.notOffered))
    }

    @Test func aCeilingOnlyGoesToPlainVideo() {
        for mode in [ShootingMode.slowMo, .photo] {
            let status = automatic { $0.shootingMode = Int(mode.rawValue) }
            #expect(verdict(.isoLimit(.max1600), status) == .blocked(.notInVideo))
        }
        #expect(
            verdict(.isoLimit(.max1600), automatic { $0.inPlayback = true }) == .blocked(.notInVideo))
    }

    @Test func aCopyNeverIncludesTheCeiling() {
        for fixes in [true, false] {
            let values = CameraMatch.values(from: automatic(), fixingAutomatic: fixes)
            #expect(!values.contains { $0.setting == .isoLimit })
        }
        #expect(CameraMatch.values(from: camera(), fixingAutomatic: true).count == 7)
    }

    @Test func aNativeISOIsTheOneOfItsColorNow() {
        let log = automatic { $0.expoMode = .manual }
        #expect(CameraMatchValue.nativeISO.resolved(on: log) == .iso(.iso400))
        #expect(CameraMatchValue.nativeISO.resolved(on: camera()) == .iso(.iso1600))
        #expect(CameraMatchValue.shutter(50).resolved(on: log) == .shutter(50))
        #expect(verdict(.nativeISO, log) == .change, "manual with an automatic ISO: it is fixed")
        #expect(verdict(.nativeISO, camera()) == .change, "400 is not native in D-Log2")
        let native = camera {
            $0.isoIndex = .iso1600
            $0.iso = 1600
        }
        #expect(verdict(.nativeISO, native) == .same)
        // The same number in D-Log is two stops above: the camera changed its color by itself.
        var moved = native
        moved.colorMode = .dLog
        #expect(verdict(.nativeISO, moved) == .change)
    }

    @Test func aNativeISOIsNotFixedOnAutomaticExposureExceptInDLog2() {
        #expect(verdict(.nativeISO, automatic()) == .blocked(.staysAutomatic))
        let log2 = camera {
            $0.expoMode = .auto
            $0.isoIndex = .iso800
            $0.iso = 800
        }
        #expect(verdict(.nativeISO, log2) == .change)
        var there = log2
        there.isoIndex = .iso1600
        there.iso = 1600
        #expect(verdict(.nativeISO, there) == .same)
        there.isoIndex = .auto
        #expect(verdict(.nativeISO, there) == .change, "1600 for a moment is not 1600 fixed")
    }

    @Test func whereNoNativeISOIsPublishedNoneIsSent() {
        for color in [ColorMode.normal, .hdr] {
            let status = camera { $0.colorMode = color }
            #expect(verdict(.nativeISO, status) == .blocked(.noNativeISO))
            #expect(CameraMatchValue.nativeISO.resolved(on: status) == .nativeISO)
        }
        #expect(verdict(.nativeISO, camera { $0.colorMode = nil }) == .blocked(.notReported))
    }
}
