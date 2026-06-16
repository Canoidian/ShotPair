import Foundation

nonisolated enum PairMessage: Codable {
    case capture(triggerID: UUID)
    case photo(triggerID: UUID, jpeg: Data)
    case axisChange(StackAxis)

    private enum Kind: String, Codable {
        case capture, photo, axisChange
    }

    private enum CodingKeys: String, CodingKey {
        case kind, triggerID, jpeg, axis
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
        }
    }
}
