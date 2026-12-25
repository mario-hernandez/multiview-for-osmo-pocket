import Foundation
import OpenCineAppKit

/// The little that the take's tools keep between sessions, each under its own key.
extension MultiviewSession {
    func takeValue(_ key: MultiviewTakeKey) -> Data? { takeValues?.data(forKey: Self.name(key)) }

    func keepTakeValue(_ value: Data?, _ key: MultiviewTakeKey) {
        guard let value else {
            takeValues?.removeObject(forKey: Self.name(key))
            return
        }
        takeValues?.set(value, forKey: Self.name(key))
    }

    private static func name(_ key: MultiviewTakeKey) -> String { "multiview.take.\(key.rawValue)" }
}
