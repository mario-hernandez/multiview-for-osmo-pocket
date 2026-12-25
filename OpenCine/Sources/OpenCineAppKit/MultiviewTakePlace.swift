import MonitorPresentation

extension MultiviewPresentationLayout {
    /// The one square the take's own button uses: «Mark» while a take runs, «Ready?» otherwise
    /// (`takeToolMarks`). Portrait: the corner left of DISP, with DISP between it and Record.
    /// Landscape: under the Wi-Fi button, across the screen from Record. A phone's cutout covers
    /// the column there: the button moves in past it, over the edge of the picture, as the tool
    /// palette does. Never beside Record: a press meant to mark must not stop the take.
    public var takeTool: MonitorRect {
        portrait
            ? MonitorRect(
                x: display.x - 8 - display.width, y: display.y, width: display.width,
                height: display.height)
            : MonitorRect(
                x: hasCutout ? network.x + 38 : network.x, y: network.maxY + 8,
                width: network.width, height: network.height)
    }

    /// How far from the left edge of `tile` its bottom lines (battery, card, format) have to start.
    /// Landscape lays the tool palette and the take's button, with up to three lines under it, over
    /// the edge of the pictures: in Grid they covered the battery of two cameras.
    public func footerLeading(of tile: MonitorRect) -> Double {
        guard !portrait else { return 0 }
        let take = MonitorRect(
            x: takeTool.x - 5, y: takeTool.y, width: takeTool.width + 10, height: takeTool.height + 44)
        let lines = tile.maxY - 44
        return [assists, take]
            .filter { $0.width > 0 && $0.y < tile.maxY && $0.maxY > lines && $0.x < tile.maxX }
            .reduce(0) { max($0, $1.maxX - tile.x) }
    }
}

@available(macOS 14, *)
extension MultiviewCoordinator {
    /// Whether the take's own button is «Mark»: a camera rolls, or every camera of an open take is
    /// being opened again and none has spoken yet. The first one that says it is stopped brings
    /// «Ready?» back: a take waits minutes for a lost camera, and only that button opens the sheet.
    public var takeToolMarks: Bool {
        anyRecording
            || (canMark && !memberSlots.isEmpty
                && memberSlots.allSatisfy { recordingActive(slot: $0) == nil })
    }
}
