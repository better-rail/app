/// Whether the planned time is when to leave or when to arrive (`DateType` in `route-plan.ts`).
public enum DateType: String, Sendable, Codable, Hashable {
    case departure
    case arrival
}
