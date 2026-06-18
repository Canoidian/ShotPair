import Foundation

nonisolated enum PairMessage: Codable {
    case capture(triggerID: UUID)
    case photo(triggerID: UUID, jpeg: Data)
    case axisChange(StackAxis)
    case countdown(triggerID: UUID, startsAtMillis: Int64)
    case flashChange(FlashMode)
    case ping(id: UUID, sentAtMillis: Int64)
    case pong(id: UUID, hostSentAtMillis: Int64, peerNowMillis: Int64)
    case clockOffset(peerMinusHostMillis: Int64)
    case leave

    private enum Kind: String, Codable {
        case capture, photo, axisChange, countdown, flashChange, ping, pong, clockOffset, leave
    }

    private enum CodingKeys: String, CodingKey {
        case kind, triggerID, jpeg, axis, startsAtMillis, flash
        case id, sentAtMillis, hostSentAtMillis, peerNowMillis, peerMinusHostMillis
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .capture(let id):
            try c.encode(Kind.capture, forKey: .kind)
            try c.encode(id, forKey: .triggerID)
        case .photo(let id, let jpeg):
            try c.encode(Kind.photo, forKey: .kind)
            try c.encode(id, forKey: .triggerID)
            try c.encode(jpeg, forKey: .jpeg)
        case .axisChange(let axis):
            try c.encode(Kind.axisChange, forKey: .kind)
            try c.encode(axis, forKey: .axis)
        case .countdown(let id, let startsAt):
            try c.encode(Kind.countdown, forKey: .kind)
            try c.encode(id, forKey: .triggerID)
            try c.encode(startsAt, forKey: .startsAtMillis)
        case .flashChange(let f):
            try c.encode(Kind.flashChange, forKey: .kind)
            try c.encode(f, forKey: .flash)
        case .ping(let id, let sentAt):
            try c.encode(Kind.ping, forKey: .kind)
            try c.encode(id, forKey: .id)
            try c.encode(sentAt, forKey: .sentAtMillis)
        case .pong(let id, let hostSent, let peerNow):
            try c.encode(Kind.pong, forKey: .kind)
            try c.encode(id, forKey: .id)
            try c.encode(hostSent, forKey: .hostSentAtMillis)
            try c.encode(peerNow, forKey: .peerNowMillis)
        case .clockOffset(let off):
            try c.encode(Kind.clockOffset, forKey: .kind)
            try c.encode(off, forKey: .peerMinusHostMillis)
        case .leave:
            try c.encode(Kind.leave, forKey: .kind)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .kind)
        switch kind {
        case .capture:
            self = .capture(triggerID: try c.decode(UUID.self, forKey: .triggerID))
        case .photo:
            self = .photo(
                triggerID: try c.decode(UUID.self, forKey: .triggerID),
                jpeg: try c.decode(Data.self, forKey: .jpeg)
            )
        case .axisChange:
            self = .axisChange(try c.decode(StackAxis.self, forKey: .axis))
        case .countdown:
            self = .countdown(
                triggerID: try c.decode(UUID.self, forKey: .triggerID),
                startsAtMillis: try c.decode(Int64.self, forKey: .startsAtMillis)
            )
        case .flashChange:
            self = .flashChange(try c.decode(FlashMode.self, forKey: .flash))
        case .ping:
            self = .ping(
                id: try c.decode(UUID.self, forKey: .id),
                sentAtMillis: try c.decode(Int64.self, forKey: .sentAtMillis)
            )
        case .pong:
            self = .pong(
                id: try c.decode(UUID.self, forKey: .id),
                hostSentAtMillis: try c.decode(Int64.self, forKey: .hostSentAtMillis),
                peerNowMillis: try c.decode(Int64.self, forKey: .peerNowMillis)
            )
        case .clockOffset:
            self = .clockOffset(peerMinusHostMillis: try c.decode(Int64.self, forKey: .peerMinusHostMillis))
        case .leave:
            self = .leave
        }
    }
}
