import Foundation

/// Finding a running emulator's adb serial by its AVD, when no registration file says its port.
extension Adb {
    /// The emulators in `adb devices`' output.
    static func emulatorSerials(fromDevices output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let serial = line.split(whereSeparator: \.isWhitespace).first, serial.hasPrefix("emulator-"),
                Int(serial.dropFirst("emulator-".count)) != nil
            else { return nil }
            return String(serial)
        }
    }

    /// The name in `adb emu avd name`'s output: its first line, when "OK" follows.
    static func avdName(fromConsole output: String) -> String? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.count == 2, lines[1] == "OK", !lines[0].isEmpty else { return nil }
        return lines[0]
    }

    /// adb for the emulator that says it runs `avdName`. Nil when none does, or when more than
    /// one does and it can't be told which is meant.
    public static func running(avdName: String, executable: URL, timeout: Duration) async -> Adb? {
        guard let devices = try? await runProcess(executable, ["devices"], timeout: timeout), devices.status == 0
        else { return nil }
        var matches: [Adb] = []
        for serial in emulatorSerials(fromDevices: String(decoding: devices.data, as: UTF8.self)) {
            let adb = Adb(executable: executable, serial: serial)
            guard let answer = try? await adb.run(["emu", "avd", "name"], timeout: timeout), answer.status == 0,
                Self.avdName(fromConsole: answer.text) == avdName
            else { continue }
            matches.append(adb)
        }
        return matches.count == 1 ? matches[0] : nil
    }
}
