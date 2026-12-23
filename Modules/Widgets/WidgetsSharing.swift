/// macOS only lets a process into a group container that carries its own team identifier in front.
enum WidgetsSharing {
    private static let teamIdentifierLength = 10

    static func isUsable(appGroup: String) -> Bool {
        let team = appGroup.prefix { $0 != "." }
        return team.count == teamIdentifierLength && team.allSatisfy { $0.isLetter || $0.isNumber }
    }
}
