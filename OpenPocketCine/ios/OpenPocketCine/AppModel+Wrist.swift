import Foundation
import OpenCineAppKit
import OpenCineRelay
import OpenPocketViewCore

/// The Multiview on the Apple Watch: while the stage is on screen the watch shows its cameras and
/// sends it orders. The stage decides everything (`MultiviewCoordinator.wristGroup`, `wristCommand`);
/// this only carries it. The one-camera monitor uses the same link and gets it back at the end.
extension AppModel {
    /// Runs for as long as the stage is on screen.
    func runWrist(_ stage: MultiviewSession) async {
        #if !targetEnvironment(macCatalyst)
            activateWatchRelay()
            wristStage = stage
            watchRelay.retireSource()
            defer {
                if wristStage === stage {
                    wristStage = nil
                    wristGroup = nil
                    watchRelay.retireSource()
                    publishWatchState()
                }
            }
            while !Task.isCancelled {
                publishWrist()
                try? await Task.sleep(for: .milliseconds(500))
            }
        #endif
    }

    #if !targetEnvironment(macCatalyst)
        /// Sends the stage's state if anything changed, or the heartbeat that says the phone is alive.
        func publishWrist() {
            guard let stage = wristStage else { return }
            watchRelay.refreshLink()
            let link = "companion=\(watchRelay.hasCompanion) reachable=\(watchRelay.isReady)"
            if link != wristLink {
                wristLink = link
                ControlLiveLog.line("multiview: wrist \(link)")
            }
            guard watchRelay.hasCompanion || watchRelay.isReady else { return }
            #if DEBUG
                let group = WristDemo.shared?.group(previous: wristGroup)
                    ?? stage.coordinator.wristGroup(previous: wristGroup)
            #else
                let group = stage.coordinator.wristGroup(previous: wristGroup)
            #endif
            wristGroup = group
            watchRelay.ingestState(WatchRelayState(group: group))
        }

        /// Explicit orders, checked by the stage against its cameras now: no admission to compare.
        func wristCommand(_ command: WatchGroupCommand) -> WatchCommandResult {
            guard let stage = wristStage else {
                return WatchCommandResult(
                    accepted: false, isRecording: false, error: WatchGroupCopy.openMultiview)
            }
            #if DEBUG
                let result = WristDemo.shared?.answer(command, shown: wristGroup)
                    ?? stage.coordinator.wristCommand(command, shown: wristGroup)
                // Made-up cameras answer, but a mark also goes where it always does: the report.
                if WristDemo.shared != nil, command.isMark {
                    _ = stage.coordinator.wristCommand(command, shown: wristGroup)
                }
            #else
                let result = stage.coordinator.wristCommand(command, shown: wristGroup)
            #endif
            // The next states carry it on: the wrist hears of it even if the reply gets lost.
            wristGroup = (wristGroup ?? stage.coordinator.wristGroup()).after(command, result)
            var line = "multiview: wrist order=\(command.name) accepted=\(result.accepted)"
            if case .mark(let mark) = command {
                line += String(format: " ago=%.1f s", mark.elapsed)
            }
            ControlLiveLog.line(line + " note=\(result.error ?? result.note ?? "-")")
            // The order starts on the next turn: the wrist then sees it under way at once.
            Task { @MainActor in self.publishWrist() }
            return result
        }
    #endif
}

#if DEBUG
    /// Three made-up cameras that answer the wrist, to try the watch without any: they start one
    /// after another, the third one warns of its card four seconds into the first take, and the
    /// second one stops by itself after eight. That take also starts with something to say.
    /// `MULTIVIEW_WRIST_DEMO=1`.
    @MainActor final class WristDemo {
        static let shared: WristDemo? =
            ProcessInfo.processInfo.environment["MULTIVIEW_WRIST_DEMO"] == "1" ? WristDemo() : nil

        private var startsAt: [Date?] = [nil, nil, nil]
        private var stopsAt: Date?
        private var warnsAt: Date?
        private var busyUntil = Date.distantPast
        private var fails = true
        private var failed = false
        private var since: Date?

        func answer(_ command: WatchGroupCommand, shown: WatchGroup?) -> WatchCommandResult {
            let now = Date()
            var error: String?
            var note: String?
            switch command {
            case .startAll, .startReady:
                startsAt = (0..<3).map { now.addingTimeInterval(0.6 + Double($0) * 0.3) }
                if fails {
                    stopsAt = now.addingTimeInterval(8)
                    warnsAt = now.addingTimeInterval(4)
                    note = WatchGroupCopy.startedAnyway([WatchGroupCopy.doubt(.speed, ["C"], value: "30")])
                }
                fails = false
                busyUntil = now.addingTimeInterval(1.5)
            case .stopAll, .stopReady:
                startsAt = [nil, nil, nil]
                (stopsAt, failed, warnsAt) = (nil, false, nil)
                busyUntil = now.addingTimeInterval(1)
            case .startMissing:
                startsAt[1] = now.addingTimeInterval(0.6)
                (stopsAt, failed) = (nil, false)
                busyUntil = now.addingTimeInterval(1)
            case .dismissAlerts: failed = false
            case .mark(let mark):
                if shown?.marks == nil, shown?.lastMark?.id != mark.id { error = WatchGroupCopy.nothingToMark }
            }
            return WatchCommandResult(
                accepted: error == nil, isRecording: startsAt.contains { $0 != nil }, error: error,
                note: note)
        }

        func group(previous: WatchGroup?) -> WatchGroup {
            let now = Date()
            let warns = warnsAt.map { now >= $0 } ?? false
            let card = warns ? [WatchGroupCopy.card(minutes: 10, estimated: false)] : []
            if let stop = stopsAt, now >= stop {
                startsAt[1] = nil
                (stopsAt, failed) = (nil, true)
            }
            let rolling = startsAt.map { $0.map { now >= $0 } ?? false }
            let any = rolling.contains(true)
            let waiting = now < busyUntil
            since = WatchGroup.rollingSince(
                seconds: zip(startsAt, rolling).compactMap { start, on in
                    on ? Int(now.timeIntervalSince(start!)) : nil
                }, previous: since, now: now)
            let names = ["OsmoPocket4P-4A17", "OsmoPocket4P-7C2E", "OsmoPocket4P-B903"]
            let charge = [87, 34, 64]
            let cameras = (0..<3).map { index -> WatchGroup.Camera in
                WatchGroup.Camera(
                    id: ["A", "B", "C"][index], name: names[index], recording: rolling[index],
                    problem: index == 1 && failed ? .stopped : nil, batteryPercent: charge[index],
                    warnings: index == 2 ? card : [])
            }
            let press: WatchGroup.Press = waiting ? .waiting : .all
            let ready = waiting ? 0 : any ? rolling.filter { $0 }.count : 3
            let marks: Int? = any ? previous?.marks ?? 0 : nil
            return WatchGroup(
                cameras: cameras, press: press, stops: any, ready: ready,
                canStartMissing: !waiting && any && rolling.contains(false), rollingSince: since,
                marks: marks, lastMark: previous?.lastMark,
                advice: WatchGroup.advice(previous: previous, press: press, rolling: any),
                sentAt: now)
        }
    }
#endif
