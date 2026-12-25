// Modified in 2026. See CHANGES.md at the top of the repository.
import Foundation
import OpenCineAppKit
import OpenPocketViewCore

/// Structured expo lines for the agent loop: os.Logger + a capped Documents journal
/// (OpenCine's `DiagnosticJournal`). Pull with `tools/pull-control-log.sh` (no sudo, no pcap).
/// The cap holds a whole shoot with three cameras; the shared report still takes only its tail.
let ControlLiveLog = DiagnosticJournal(
    subsystem: "com.opencapture.openpocketcine", category: "session",
    file: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent("control-live.log"),
    cap: 20_000,
    redact: { DJICameraNetwork.redact($0) })
