import Foundation

@main struct GraphicsPrefixRepairTest {
    static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("mnm-graphics-repair-" + UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let paths = WinePaths(support: root)
        let backups = root.appendingPathComponent("Graphics Prefix Backups")
        let uiPath = "drive_c/users/test/AppData/LocalLow/fixture-ui.json"
        let systemPath = "drive_c/windows/system32"
        let registry = Data("fixture registry".utf8)

        func put(_ value: Data, at file: URL) throws {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try value.write(to: file)
        }

        func snapshots() throws -> [URL] {
            guard manager.fileExists(atPath: backups.path) else { return [] }
            return try manager.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        }

        try put(registry, at: paths.prefix.appendingPathComponent("system.reg"))
        try manager.createDirectory(at: paths.prefix.appendingPathComponent(systemPath), withIntermediateDirectories: true)
        let dxvkDLLs = ["dxgi.dll", "d3d11.dll", "d3d10core.dll"]
        for name in dxvkDLLs { try put(Data("DXVK \(name)".utf8), at: paths.dxvk.appendingPathComponent(name)) }
        try put(Data("dxvk-macos-1.10.3".utf8), at: paths.dxvk.appendingPathComponent("version.txt"))
        try put(Data("test driver".utf8), at: paths.libraries.appendingPathComponent("libvulkan_kosmickrisp.dylib"))
        for name in ["wine/x86_64-windows/d3d11.dll", "wine/x86_64-windows/d3d12.dll", "wine/x86_64-windows/dxgi.dll",
                     "wine/x86_64-unix/d3d11.so", "wine/x86_64-unix/dxgi.so", "external/libd3dshared.dylib",
                     "external/D3DMetal.framework/Versions/A/D3DMetal"] {
            try put(Data("D3DMetal \(name)".utf8), at: paths.d3dMetal.appendingPathComponent(name))
        }
        try put(Data(WineRuntime.d3dMetalVersion.utf8), at: paths.d3dMetal.appendingPathComponent("version.txt"))

        let cases: [(GraphicsBackend, URL, String)] = [
            (.d3dMetal, paths.d3dMetalPrefix, ".mnm-d3dmetal-ready"),
            (.dxvk, paths.dxvkPrefix, ".mnm-dxvk-ready"),
            (.kosmicKrisp, paths.kosmicKrispPrefix, ".mnm-kosmickrisp-ready")
        ]
        for (backend, prefix, marker) in cases {
            let before = try snapshots()
            try WineRuntime.prepareGraphicsBackend(backend, paths: paths)
            let ui = prefix.appendingPathComponent(uiPath)
            let markerFile = prefix.appendingPathComponent(marker)
            let originalMarker = try Data(contentsOf: markerFile)
            let customUI = Data([0x00, 0xDA, 0xFF]) + Data(backend.rawValue.utf8)
            try put(customUI, at: ui)
            try WineRuntime.prepareGraphicsBackend(backend, paths: paths)
            let afterHealthy = try snapshots()
            precondition(Set(afterHealthy) == Set(before))

            let graphicsDLL = prefix.appendingPathComponent(systemPath + "/dxgi.dll")
            let goodDLL = try Data(contentsOf: graphicsDLL)
            let stale = Data("stale marker".utf8)
            try put(stale, at: markerFile)
            try manager.removeItem(at: graphicsDLL)
            try WineRuntime.prepareGraphicsBackend(backend, paths: paths)
            let newBackup = try snapshots().filter { !before.contains($0) }
            precondition(newBackup.count == 1 && newBackup[0].lastPathComponent.hasPrefix(prefix.lastPathComponent + "-"))
            let repairedUI = try Data(contentsOf: ui)
            let backedUpUI = try Data(contentsOf: newBackup[0].appendingPathComponent(uiPath))
            let repairedMarker = try Data(contentsOf: markerFile)
            let backedUpMarker = try Data(contentsOf: newBackup[0].appendingPathComponent(marker))
            let repairedDLL = try Data(contentsOf: graphicsDLL)
            precondition(repairedUI == customUI && backedUpUI == customUI)
            precondition(repairedDLL == goodDLL && repairedMarker == originalMarker && backedUpMarker == stale)

            try manager.removeItem(at: graphicsDLL)
            try manager.createDirectory(at: graphicsDLL, withIntermediateDirectories: false)
            do {
                try WineRuntime.prepareGraphicsBackend(backend, paths: paths)
                fatalError("An unexpected DLL directory should block repair")
            } catch {
                let afterFailure = try snapshots()
                let intactUI = try Data(contentsOf: ui)
                let intactMarker = try Data(contentsOf: markerFile)
                precondition(Set(afterFailure) == Set(before + newBackup))
                precondition(intactUI == customUI && intactMarker == originalMarker)
                var stillDirectory: ObjCBool = false
                precondition(manager.fileExists(atPath: graphicsDLL.path, isDirectory: &stillDirectory)
                             && stillDirectory.boolValue)
            }
            print("PASS \(backend.rawValue) first setup, healthy prefix, stale/missing DLL repair, AppData backup, and failure safety")
        }

        let supplemental = root.appendingPathComponent("Supplemental")
        let regular = supplemental.appendingPathComponent("Arial.ttf")
        let italic = supplemental.appendingPathComponent("Arial Italic.ttf")
        let bold = supplemental.appendingPathComponent("Arial Bold.ttf")
        for source in [regular, italic, bold] { try put(Data(source.lastPathComponent.utf8), at: source) }

        for prefix in [paths.prefix, paths.d3dMetalPrefix] {
            let fonts = prefix.appendingPathComponent("drive_c/windows/Fonts")
            let existing = fonts.appendingPathComponent("Arial Italic.ttf")
            let existingData = Data("existing italic".utf8)
            try put(existingData, at: existing)
            WineRuntime.linkSystemArialFonts(in: prefix, from: supplemental)
            WineRuntime.linkSystemArialFonts(in: prefix, from: supplemental)
            let regularTarget = try manager.destinationOfSymbolicLink(atPath: fonts.appendingPathComponent("Arial.ttf").path)
            let boldTarget = try manager.destinationOfSymbolicLink(atPath: fonts.appendingPathComponent("Arial Bold.ttf").path)
            let preservedItalic = try Data(contentsOf: existing)
            precondition(regularTarget == regular.path && boldTarget == bold.path)
            precondition(preservedItalic == existingData)
            precondition(!manager.fileExists(atPath: fonts.appendingPathComponent("Arial Bold Italic.ttf").path))
        }
        print("System Arial links passed: existing prefixes, missing source, repeated launch and installed font preservation.")

        let fakeWine = paths.engine.appendingPathComponent("bin/wine")
        let recorder = #"""
        #!/bin/sh
        printf '%s\n' "$@" >> "$WINEPREFIX/registry-commands"
        """#
        try put(Data(recorder.utf8), at: fakeWine)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeWine.path)
        let commands = paths.d3dMetalPrefix.appendingPathComponent("registry-commands")
        let marker = paths.d3dMetalPrefix.appendingPathComponent(".mnm-mouse-look-workaround")

        try WineRuntime.configureD3DMetalMouseLook(.metal, paths: paths, accessibilityAllowed: true)
        try WineRuntime.configureD3DMetalMouseLook(.d3dMetal, paths: paths, accessibilityAllowed: false)
        precondition(!manager.fileExists(atPath: commands.path) && !manager.fileExists(atPath: marker.path))
        precondition(!manager.fileExists(atPath: paths.prefix.appendingPathComponent("registry-commands").path))

        try WineRuntime.configureD3DMetalMouseLook(.d3dMetal, paths: paths, accessibilityAllowed: true)
        try WineRuntime.configureD3DMetalMouseLook(.d3dMetal, paths: paths, accessibilityAllowed: true)
        let applied = try String(contentsOf: commands, encoding: .utf8).split(separator: "\n").map(String.init)
        let key = #"HKCU\Software\Wine\AppDefaults\mnm.exe\Mac Driver"#
        let value = "UseConfinementCursorClipping"
        precondition(applied == ["reg.exe", "add", key, "/v", value, "/t", "REG_SZ", "/d", "n", "/f"])
        precondition(manager.fileExists(atPath: marker.path))

        try WineRuntime.configureD3DMetalMouseLook(.d3dMetal, paths: paths, accessibilityAllowed: false)
        try WineRuntime.configureD3DMetalMouseLook(.d3dMetal, paths: paths, accessibilityAllowed: false)
        let restored = try String(contentsOf: commands, encoding: .utf8).split(separator: "\n").map(String.init)
        precondition(restored == applied + ["reg.exe", "delete", key, "/v", value, "/f"])
        precondition(!manager.fileExists(atPath: marker.path))
        print("D3DMetal mouse look passed: app-specific registry setting, Accessibility gating and restoration.")
    }
}
