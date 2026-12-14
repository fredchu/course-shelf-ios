public enum PlayerTitles {
    public static func make(videoTitle: String, courseTitle: String, parts: [Part], partIndex: Int?)
        -> (title: String, subtitle: String?) {
        if let index = partIndex, parts.indices.contains(index) {
            return (videoTitle, "\(index + 1). \(parts[index].title)")
        }
        return (videoTitle, courseTitle.isEmpty ? nil : courseTitle)
    }
}
