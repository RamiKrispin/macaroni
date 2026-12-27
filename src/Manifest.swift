import Foundation

// Deliberately small YAML mapping grammar. Each scalar is checked against the
// release schema before it can reach a provider. No object loader or evaluator.
let schema = try! JSONDecoder().decode([String: String].self, from: asset("catalog/schema-v1.json"))
let tools = schema.keys.filter {
    ($0.hasPrefix("apps.") || $0.hasPrefix("packages.")) && $0.hasSuffix(".enabled")
}.map { String($0.dropLast(8)) }.sorted()

func matches(_ s: String, _ pattern: String) -> Bool {
    s.range(of: pattern, options: .regularExpression) != nil
}
extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
struct Manifest {
    var fields = [String: String]()
    var maps = Set<String>()
    subscript(_ key: String) -> String? { fields[key] }
    func yes(_ key: String) -> Bool { fields[key] == "true" }
    func on(_ tool: String) -> Bool { yes(tool + ".enabled") }
    func pkg(_ id: String) -> Bool { on("packages." + id) }
    func app(_ id: String) -> Bool { on("apps." + id) }

    static func value(_ input: String, for key: String) throws -> String {
        guard let rule = schema[key] else { throw Problem("Unknown option in setup") }
        var v = input
        let quoted = v.first == "\"" || v.first == "'"
        if quoted {
            guard v.count >= 2, v.last == v.first else { throw Problem("Unclosed quote at \(key)") }
            v = String(v.dropFirst().dropLast())
        }
        let good: Bool
        if rule == "bool" {
            good = !quoted && ["true", "false"].contains(v)
        } else if rule.hasPrefix("int:") {
            let limits = rule.split(separator: ":")
            good =
                !quoted && matches(v, "^(0|[1-9][0-9]{0,3})$")
                && (Int(limits[1])!...Int(limits[2])!).contains(Int(v) ?? -1)
        } else if rule == "opacity" {
            good = !quoted && matches(v, #"^(0(\.[0-9]{1,4})?|1(\.0{1,4})?)$"#)
        } else {
            good = rule.components(separatedBy: "|").contains(v) && !(quoted && key == "schema_version")
        }
        guard good else { throw Problem("Invalid value at \(key) (expected \(rule))") }
        return v
    }

    init(_ data: Data) throws {
        guard data.count <= 65536, let text = String(data: data, encoding: .utf8), !text.contains("\t")
        else { throw Problem("Expected UTF-8 YAML up to 64 KiB with spaces, no tabs") }
        var parents = [String]()
        var pending = false
        for (number, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.replacingOccurrences(of: #"(^| +)#.*$"#, with: "", options: .regularExpression)
            if line.trimmed.isEmpty { continue }
            let level = line.prefix(while: { $0 == " " }).count
            let bad = Problem("Invalid, duplicate or unknown YAML field at line \(number+1)")
            guard level <= 6, level % 2 == 0, level / 2 <= parents.count,
                !pending || level / 2 == parents.count
            else { throw bad }
            parents = Array(parents.prefix(level / 2))
            pending = false
            func pair(_ s: String, _ path: [String]) throws -> (String, String) {
                guard let colon = s.firstIndex(of: ":") else { throw bad }
                let k = String(s[..<colon]).trimmed
                let v = String(s[s.index(after: colon)...])
                let id = (path + [k]).joined(separator: ".")
                guard matches(k, "^[a-z][a-z0-9_-]*$"), v.isEmpty || v.hasPrefix(" "),
                    fields[id] == nil, !maps.contains(id)
                else { throw bad }
                return (id, v.trimmed)
            }
            let (key, v) = try pair(line, parents)
            if schema[key] != nil {
                fields[key] = try Self.value(v, for: key)
            } else {
                guard schema.keys.contains(where: { $0.hasPrefix(key + ".") }) else { throw bad }
                maps.insert(key)
                let nested = parents + [String(key.split(separator: ".").last!)]
                if v.isEmpty {
                    parents = nested
                    pending = true
                } else if v == "{}" || (key == "macos_preferences" && v == "[]") {
                    continue
                } else if v.hasPrefix("{") && v.hasSuffix("}") {
                    for item in v.dropFirst().dropLast().components(separatedBy: ",") {
                        let (sub, val) = try pair(item, nested)
                        fields[sub] = try Self.value(val, for: sub)
                    }
                } else {
                    throw bad
                }
            }
        }
        guard !pending, fields["schema_version"] == "1" else {
            throw Problem("Expected complete schema_version 1 mapping")
        }
        try validate()
    }

    func validate() throws {
        for t in tools where maps.contains(t) && fields[t + ".enabled"] == nil {
            throw Problem("Supply \(t).enabled or omit the tool")
        }
        if pkg("colorls") && !pkg("ruby") {
            throw Problem("ColorLS requires packages.ruby. Select both or disable ColorLS.")
        }
        if pkg("oh-my-zsh") && !pkg("git") { throw Problem("Oh My Zsh requires packages.git") }
        if app("ghostty") && yes("apps.ghostty.manage_config") {
            for k in schema.keys.sorted() where k.hasPrefix("apps.ghostty.") && fields[k] == nil {
                throw Problem("Missing \(k) for managed Ghostty")
            }
        }
    }

    mutating func customize(_ flags: Options) throws {
        for t in flags.only.union(flags.exclude) {
            guard tools.contains(t), maps.contains(t) else {
                throw Problem("Select a tool present in the starter using apps.NAME or packages.NAME")
            }
        }
        if !flags.only.isEmpty {
            let completion = fields["shell.tab_completion"]
            for t in tools where maps.contains(t) {
                fields[t + ".enabled"] = flags.only.contains(t) ? "true" : "false"
            }
            for k in fields.keys
            where !["schema_version", "apps", "packages", "provisioning"].contains(
                String(k.split(separator: ".")[0]))
            {
                fields.removeValue(forKey: k)
            }
            // Keep integration only for the selected terminal tools.
            if ["starship", "zoxide", "zsh-syntax-highlighting", "oh-my-zsh", "zsh-autosuggestions", "colorls"]
                .contains(where: pkg)
            {
                fields["shell.zsh"] = "true"
                if pkg("zoxide") { fields["shell.tab_completion"] = completion }
                if pkg("colorls") { fields["shell.aliases.lc"] = "colorls-long-almost-all-directories-first" }
            }
        }
        for t in flags.exclude { fields[t + ".enabled"] = "false" }
        for (k, v) in flags.settings {
            guard k != "schema_version", !k.hasSuffix(".enabled") || k == "github_ssh.enabled",
                schema[k] != nil
            else { throw Problem("Invalid --set option") }
            if let t = tools.first(where: { k.hasPrefix($0 + ".") }), !on(t) {
                throw Problem("Cannot override an unselected tool")
            }
            if !flags.only.isEmpty && !k.hasPrefix("apps.") && !k.hasPrefix("packages.") && fields[k] == nil {
                throw Problem("Cannot add unrelated settings in --only mode")
            }
            fields[k] = try Self.value(v, for: k)
        }
        try validate()
    }

    var yaml: Data {
        func render(_ prefix: String, _ indent: String) -> String {
            let names = Set(
                fields.keys.filter { $0.hasPrefix(prefix) }.map {
                    String($0.dropFirst(prefix.count).split(separator: ".")[0])
                })
            return names.sorted().map { name in
                let key = prefix + name
                let start = indent + name + ":"
                if let v = fields[key] { return start + " " + (v.contains(" ") ? "\"" + v + "\"" : v) + "\n" }
                return start + "\n" + render(key + ".", indent + "  ")
            }.joined()
        }
        return Data(render("", "").utf8)
    }
}

struct Options {
    var name: String?
    var file: String?
    var only = Set<String>()
    var exclude = Set<String>()
    var settings = [String: String]()
    init(_ args: [String]) throws {
        guard args.count % 2 == 0 else { throw Problem("Every init flag needs a value") }
        for i in stride(from: 0, to: args.count, by: 2) {
            let v = args[i + 1]
            switch args[i] {
            case "--profile" where name == nil && file == nil && matches(v, #"^[a-z][a-z0-9-]*$"#): name = v
            case "--profile-file" where name == nil && file == nil && !v.contains("://") && !v.isEmpty:
                file = v
            case "--only": only.insert(v)
            case "--exclude": exclude.insert(v)
            case "--set":
                let parts = v.components(separatedBy: "=")
                guard parts.count == 2, settings[parts[0]] == nil || settings[parts[0]] == parts[1] else {
                    throw Problem("Expected nonconflicting --set KEY=VALUE")
                }
                settings[parts[0]] = parts[1]
            default: throw Problem("Invalid init flags. Choose one starter by name or local path.")
            }
        }
        if !only.isEmpty && !exclude.isEmpty { throw Problem("Use --only or --exclude, never both") }
    }
    func make() throws -> Data {
        let data: Data
        if let path = file {
            data = try readRegular(URL(fileURLWithPath: path).path, limit: 65536)
        } else {
            let key = "profiles/\(name ?? "default").yaml"
            guard embedded[key] != nil else { throw Problem("Starter unavailable in this release") }
            data = asset(key)
        }
        var config = try Manifest(data)
        if file == nil && only.isEmpty && exclude.isEmpty && settings.isEmpty { return data }
        try config.customize(self)
        let result = config.yaml
        _ = try Manifest(result)
        return result
    }
}
