import Foundation

/// RetroArch 셰이더 프리셋(`.slangp`)을 OpenEmuShaders 가 읽을 수 있는 형태로 바꾼다.
///
/// OpenEmuShaders 는 `#reference`, 역슬래시, `0`/`1` 로 쓴 불리언, 공백이 있는 경로를 처리하지 못한다.
enum ShaderPreset {
    private struct Entry {
        let value: String
        /// 값이 상대 경로일 때 기준이 되는 폴더.
        let directory: URL
    }

    /// 모든 참조를 합치고 파일 경로를 절대 URL 로 바꾼 프리셋.
    static func normalizedText(contentsOf url: URL) throws -> String {
        var visitedPaths = Set<String>()
        let entries = try entries(of: url, visitedPaths: &visitedPaths)
        let textureNames = Set((entries["textures"]?.value ?? "").split(separator: ";").map {
            $0.trimmingCharacters(in: .whitespaces)
        })
        return entries.map { key, entry in
            var value = entry.value
            if key.wholeMatch(of: /shader[0-9]+/) != nil || textureNames.contains(key) {
                value = fileURL(entry.value, in: entry.directory).absoluteString
            } else if isBoolean(key) {
                value = ["0": "false", "1": "true"][value] ?? value.lowercased()
            }
            return "\(key) = \"\(value)\""
        }.sorted().joined(separator: "\n")
    }

    /// 참조한 프리셋의 값을 먼저 읽고, 현재 프리셋의 값으로 덮어쓴다.
    private static func entries(of url: URL, visitedPaths: inout Set<String>) throws -> [String: Entry] {
        guard visitedPaths.insert(url.standardizedFileURL.path).inserted else {
            return [:]
        }
        let directory = url.deletingLastPathComponent()
        var referencedEntries: [String: Entry] = [:]
        var ownEntries: [String: Entry] = [:]
        for line in try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines) {
            if let match = line.wholeMatch(of: /\s*#reference\s+(.+)/) {
                let reference = fileURL(value(from: match.1), in: directory)
                referencedEntries.merge(try entries(of: reference, visitedPaths: &visitedPaths)) { $1 }
            } else if let match = line.wholeMatch(of: /\s*([A-Za-z][A-Za-z0-9_]*)\s*=(.*)/) {
                ownEntries[String(match.1)] = Entry(value: value(from: match.2), directory: directory)
            }
        }
        return referencedEntries.merging(ownEntries) { $1 }
    }

    /// 따옴표와 주석을 뺀 값.
    private static func value(from text: Substring) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("\"") {
            return String(text.dropFirst().prefix { $0 != "\"" })
        }
        return text.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
    }

    /// 역슬래시를 바꾸고 상대 경로를 푼 파일 URL.
    private static func fileURL(_ path: String, in directory: URL) -> URL {
        return URL(fileURLWithPath: path.replacingOccurrences(of: "\\", with: "/"), relativeTo: directory).standardizedFileURL
    }

    /// `true`/`false` 로 써야 하는 항목인지 여부.
    private static func isBoolean(_ key: String) -> Bool {
        return key.wholeMatch(of: /(filter_linear|srgb_framebuffer|float_framebuffer|mipmap_input)[0-9]+/) != nil
            || key.hasSuffix("_linear") || key.hasSuffix("_mipmap")
    }
}
