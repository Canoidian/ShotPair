import Foundation

nonisolated enum StackAxis: String, Codable, CaseIterable, Identifiable {
    case vertical
    case horizontal

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}
