import OpenCineCore

/// What stands in the column of notices, as far as it moves the ones under it. The second tap of a
/// double one falls where the first did: a notice that has just come or moved does not take it.
public struct MultiviewNoticeColumn: Hashable, Sendable {
    let alerts: [MultiviewRecordAlert]
    let warnings: MultiviewTakeWarningsState
    let sounds: Bool
    let pressed: Int?
    let offers: Bool
    let receipt: MultiviewReceiptState
    let away: Bool
    let reminder: String?
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    public var noticeColumn: MultiviewNoticeColumn {
        MultiviewNoticeColumn(
            alerts: recordAlerts, warnings: takeWarnings, sounds: waiting.soundsUnrecorded,
            pressed: readiness.shownNotice?.revision, offers: readiness.offer != nil,
            receipt: receipt, away: away.seconds != nil, reminder: takePause.noticeHour)
    }
}
