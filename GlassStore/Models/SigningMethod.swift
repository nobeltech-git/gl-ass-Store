enum SigningMethod: String, CaseIterable, Identifiable {
    case appleID = "Apple ID"
    case certificate = "Imported certificate"
    var id: String { rawValue }
}
