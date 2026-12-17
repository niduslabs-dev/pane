import Foundation

/// Finding a running emulator's adb serial by its process, when no registration file says its port.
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

    /// adb for the emulator that `process` runs. Nil unless adb lists a console port this very
    /// process listens on, and the emulator behind it says it runs `avdName`: a name alone isn't
    /// proof, since two emulators can share one.
    public static func console(
        of process: EmulatorProcess, avdName: String, executable: URL, timeout: Duration
    ) async -> Adb? {
        guard let devices = try? await runProcess(executable, ["devices"], timeout: timeout), devices.status == 0
        else { return nil }
        let own = Set(process.listeningPorts.compactMap(serial(consolePort:)))
        for serial in emulatorSerials(fromDevices: String(decoding: devices.data, as: UTF8.self))
        where own.contains(serial) {
            let adb = Adb(executable: executable, serial: serial)
            guard let answer = try? await adb.run(["emu", "avd", "name"], timeout: timeout), answer.status == 0,
                Self.avdName(fromConsole: answer.text) == avdName
            else { continue }
            return adb
        }
        return nil
    }
}
