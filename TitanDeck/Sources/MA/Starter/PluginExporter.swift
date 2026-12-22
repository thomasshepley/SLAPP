// MA/Starter/PluginExporter.swift
import Foundation

/// The starter as a grandMA3 plugin with the recipe inside, for a console the
/// app can't reach: an .xml that names it and the .lua it runs, in the folder
/// a console looks in on a USB stick. Pure apart from writing the files.
struct PluginExporter: Equatable {
    /// Where a console looks for plugins on a stick.
    static let folders = ["grandMA3", "gma3_library", "datapools", "plugins"]

    var title: String
    /// Without its ending: small letters, numbers and underscores.
    var fileName: String
    var lua: String

    init(recipe: ShowRecipe, sources: StarterLua.Sources) {
        let name = recipe.consoleName.isEmpty ? "Show" : recipe.consoleName
        title = "Starter \(name)"
        fileName = Self.fileName(name)
        lua = StarterLua.plugin(recipe, sources: sources)
    }

    static func fileName(_ name: String) -> String {
        let words = FixtureCatalogue.ascii(name).lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return (["titandeck", "starter"] + words.map(String.init)).joined(separator: "_")
    }

    var xmlName: String { fileName + ".xml" }
    var luaName: String { fileName + ".lua" }

    /// The command that brings it in, once its drive is chosen.
    var importCommand: String { "Import Plugin Library \"\(xmlName)\"" }

    /// No Path on it: with one, the console keeps a link to the file rather
    /// than the code, and loses it at the next start.
    var xml: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <GMA3 DataVersion="2.0.0.0">
            <Plugin Name="\(Self.escaped(title))" Author="TitanDeck" Version="1.0.0.0">
                <ComponentLua Name="Starter" FileName="\(luaName)" />
            </Plugin>
        </GMA3>

        """
    }

    static func escaped(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: if scalar.value >= 0x20 { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    // MARK: Writing

    /// Both files side by side, for the share sheet.
    @discardableResult
    func write(to folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = [folder.appendingPathComponent(xmlName), folder.appendingPathComponent(luaName)]
        try Data(xml.utf8).write(to: files[0], options: .atomic)
        try Data(lua.utf8).write(to: files[1], options: .atomic)
        return files
    }

    /// Both files where a console finds them, on the stick or in the folder
    /// that was picked. Picking a folder part of the way down works too.
    @discardableResult
    func write(toStick picked: URL) throws -> [URL] {
        let name = picked.lastPathComponent.lowercased()
        let depth = Self.folders.firstIndex { $0.lowercased() == name }.map { $0 + 1 } ?? 0
        let folder = Self.folders.dropFirst(depth).reduce(picked) { $0.appendingPathComponent($1, isDirectory: true) }
        return try write(to: folder)
    }
}
