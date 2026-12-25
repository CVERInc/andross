import Foundation

extension AndrossParse {
    /// `package base64` per line, as scripts/app-icons/AppIcons.java prints it.
    public static func appIcons(from output: String) -> [String: Data] {
        var icons: [String: Data] = [:]
        for line in output.components(separatedBy: .newlines) {
            let parts = line.trimmingCharacters(in: .whitespaces).components(separatedBy: " ")
            guard parts.count == 2, isPackageName(parts[0]), let png = Data(base64Encoded: parts[1]),
                  png.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { continue }
            icons[parts[0]] = png
        }
        return icons
    }

    /// Safe to put in a shell command and a file name.
    public static func isPackageName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"#, options: .regularExpression) != nil
    }
}

extension EmulatorManager {
    static let appIconsHelper = "app-icons.jar"

    /// The apps' own icons, as PNG. Android draws them, through a small helper
    /// that is put on the phone for the question and removed after it.
    public func appIcons(serial: String, packages: [String]) -> [String: Data] {
        let names = Set(packages).filter(AndrossParse.isPackageName).sorted()
        guard !names.isEmpty, let helper = ScrcpyClient.resourceURL(Self.appIconsHelper) else { return [:] }
        let path = "/data/local/tmp/andross-icons-\(UUID().uuidString).jar"
        guard adb(serial, ["push", helper.path, path]).ok else { return [:] }
        let result = adb(serial, ["shell",
            "CLASSPATH=\(path) app_process / AppIcons \(names.joined(separator: " ")) 2>/dev/null; rm -f \(path)"])
        return AndrossParse.appIcons(from: result.stdout)
    }
}
