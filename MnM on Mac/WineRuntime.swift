//
//  WineRuntime.swift
//  MnM on Mac
//
//  Created by Matthew Centonze on 9/5/26.
//

import Foundation
import CryptoKit
import Darwin

enum GraphicsBackend: String {
    case metal
    case dxvk
    case kosmicKrisp = "kosmickrisp"
    case d3dMetal = "d3dmetal"

    static var requested: GraphicsBackend {
        guard let value = ProcessInfo.processInfo.environment["MNM_GRAPHICS_BACKEND"] else { return .metal }
        return GraphicsBackend(rawValue: value) ?? .metal
    }
}

struct WinePaths {
    let support: URL
    private let engineOverride: URL?

    init(support: URL, engine: URL? = nil) {
        self.support = support
        engineOverride = engine
    }

    static var current: WinePaths {
        WinePaths(support: AppStorage.directory)
    }
    var runtime: URL { support.appendingPathComponent("Runtime/sikarugir-10.0_6-dxmt-0.80", isDirectory: true) }
    var engine: URL { engineOverride ?? runtime.appendingPathComponent("engine", isDirectory: true) }
    var libraries: URL { runtime.appendingPathComponent("Frameworks", isDirectory: true) }
    var dxvk: URL { runtime.appendingPathComponent("Graphics/dxvk-macos-1.10.3", isDirectory: true) }
    var dxvkPrefix: URL { support.appendingPathComponent("Prefix-DXVK", isDirectory: true) }
    var kosmicKrispPrefix: URL { support.appendingPathComponent("Prefix-KosmicKrisp", isDirectory: true) }
    var kosmicKrispICD: URL { runtime.appendingPathComponent("Graphics/kosmickrisp_mesa_icd.json") }
    var d3dMetal: URL { runtime.appendingPathComponent("Graphics/d3dmetal-3.0", isDirectory: true) }
    var d3dMetalPrefix: URL { support.appendingPathComponent("Prefix-D3DMetal", isDirectory: true) }
    var graphicsLogs: URL { support.appendingPathComponent("Logs/DXVK", isDirectory: true) }
    var graphicsCache: URL { support.appendingPathComponent("Cache/DXVK", isDirectory: true) }
    var setupLog: URL { support.appendingPathComponent("Logs/wine-setup.log") }
    var prefix: URL { support.appendingPathComponent("Prefix", isDirectory: true) }
    var game: URL { support.appendingPathComponent("Game/mnm", isDirectory: true) }
    var selectedGameFile: URL { support.appendingPathComponent("game-path.txt") }
    var prefixMarker: URL { prefix.appendingPathComponent(".mnm-runtime-ready") }

    var wine: URL? {
        for name in ["wine64", "wine"] {
            let candidate = engine.appendingPathComponent("bin/" + name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
    var wineLibrary: URL? {
        for name in ["lib/wine", "lib64/wine"] {
            let directory = engine.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("x86_64-windows/d3d11.dll").path),
               FileManager.default.fileExists(atPath: directory.appendingPathComponent("x86_64-unix/winemetal.so").path) {
                return directory
            }
        }
        return nil
    }
    var engineInstalled: Bool {
        wine != nil && wineLibrary != nil &&
        (try? String(contentsOf: runtime.appendingPathComponent("runtime-version.txt"), encoding: .utf8)) == WineRuntime.version
    }
    var librariesInstalled: Bool {
        guard librariesPresent,
              let version = try? String(contentsOf: libraries.appendingPathComponent(".mnm-support-version"), encoding: .utf8) else { return false }
        return WineRuntime.isSupportVersion(version)
    }
    var librariesPresent: Bool {
        FileManager.default.fileExists(atPath: libraries.appendingPathComponent("libinotify.0.dylib").path)
    }
    var dxvkInstalled: Bool {
        let required = ["dxgi.dll", "d3d11.dll", "d3d10core.dll"]
        return required.allSatisfy { FileManager.default.fileExists(atPath: dxvk.appendingPathComponent($0).path) } &&
        (try? String(contentsOf: dxvk.appendingPathComponent("version.txt"), encoding: .utf8)) == "dxvk-macos-1.10.3"
    }
    var installedD3DMetalVersion: String? {
        let required = [
            "wine/x86_64-windows/d3d11.dll",
            "wine/x86_64-windows/d3d12.dll",
            "wine/x86_64-windows/dxgi.dll",
            "wine/x86_64-unix/d3d11.so",
            "wine/x86_64-unix/dxgi.so",
            "external/libd3dshared.dylib",
            "external/D3DMetal.framework/Versions/A/D3DMetal"
        ]
        guard let version = try? String(contentsOf: d3dMetal.appendingPathComponent("version.txt"), encoding: .utf8),
              version == WineRuntime.d3dMetalVersion || WineRuntime.isSupportVersion(version),
              required.allSatisfy({ FileManager.default.fileExists(atPath: d3dMetal.appendingPathComponent($0).path) }) else { return nil }
        return version
    }
    var d3dMetalInstalled: Bool { installedD3DMetalVersion != nil }
    var installed: Bool { engineInstalled && librariesInstalled }
    var initialized: Bool {
        installed && FileManager.default.fileExists(atPath: prefix.appendingPathComponent("system.reg").path) &&
        (try? String(contentsOf: prefixMarker, encoding: .utf8)) == WineRuntime.version
    }
    var selectedGame: URL? {
        if let saved = try? String(contentsOf: selectedGameFile, encoding: .utf8) {
            let value = saved.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("/") {
                let candidate = URL(fileURLWithPath: value, isDirectory: true)
                if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("mnm.exe").path) { return candidate }
            }
        }
        return FileManager.default.fileExists(atPath: game.appendingPathComponent("mnm.exe").path) ? game : nil
    }
}

enum WineRuntime {
    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static let bundleIdentifier = "local.mnm.wine.desktop-launcher"
    static let version = "sikarugir-10.0_6-dxmt-0.80"
    static let supportVersion = "Template-1.0.18"
    static let d3dMetalVersion = "d3dmetal-3.0-template-1.0.18"

    static func isSupportVersion(_ version: String) -> Bool {
        version.range(of: #"\ATemplate-[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil
    }

    static func prepareGameEngine(paths: WinePaths, bundledUser32: URL) throws -> WinePaths {
        let user32 = "lib/wine/x86_64-windows/user32.dll"
        let stockDigest = "52b981363ba79a50bcbe92fab041640630ee77806d99dbe29eb759c624c1323a"
        let patchedDigest = "0737f3ccce6ec3ac1d155d3ccf64481b2d35e2d868080fa500f96451261ef426"
        guard (try? sha256(of: paths.engine.appendingPathComponent(user32))) == stockDigest else {
            throw PatcherSetupError.message("The installed Wine engine does not match Sikarugir 10.0_6. Use Set Up Wine to restore the supported game engine.")
        }
        guard (try? sha256(of: bundledUser32)) == patchedDigest else {
            throw PatcherSetupError.message("The game cursor fix is missing or damaged. Restore the complete MnM on Mac app.")
        }

        let manager = FileManager.default
        let parent = paths.runtime.deletingLastPathComponent()
        let destination = parent.appendingPathComponent("\(version)-game-cursor-\(patchedDigest)", isDirectory: true)
        func gamePaths(in directory: URL) -> WinePaths {
            WinePaths(support: paths.support, engine: directory.appendingPathComponent("engine", isDirectory: true))
        }
        func isReady(_ candidate: WinePaths) -> Bool {
            candidate.wine != nil && candidate.wineLibrary != nil &&
            manager.isExecutableFile(atPath: candidate.engine.appendingPathComponent("bin/wineserver").path) &&
            (try? sha256(of: candidate.engine.appendingPathComponent(user32))) == patchedDigest
        }

        let installed = gamePaths(in: destination)
        if isReady(installed) { return installed }

        let stage = parent.appendingPathComponent(".game-cursor-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        let staged = gamePaths(in: stage)
        try runQuiet(URL(fileURLWithPath: "/usr/bin/ditto"), [paths.engine.path, staged.engine.path],
                     environment: [:], timeout: 180, step: "Copy game Wine engine", log: paths.setupLog)

        let stagedUser32 = staged.engine.appendingPathComponent(user32)
        let values = try stagedUser32.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        let expected = staged.engine.resolvingSymlinksInPath().appendingPathComponent(user32)
        guard values.isRegularFile == true, values.isSymbolicLink == false,
              stagedUser32.resolvingSymlinksInPath().path == expected.path else {
            throw PatcherSetupError.message("The copied game Wine engine has an unexpected DLL layout.")
        }
        try Data(contentsOf: bundledUser32).write(to: stagedUser32, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stagedUser32.path)
        guard isReady(staged) else {
            throw PatcherSetupError.message("The staged game Wine engine could not be verified.")
        }

        // Publish the complete copy at once. A failed copy leaves the cache untouched.
        if isReady(installed) { return installed }
        if manager.fileExists(atPath: destination.path) ||
            (try? manager.destinationOfSymbolicLink(atPath: destination.path)) != nil {
            let result = stage.path.withCString { stagedPath in
                destination.path.withCString { destinationPath in
                    renameatx_np(AT_FDCWD, stagedPath, AT_FDCWD, destinationPath, UInt32(RENAME_SWAP))
                }
            }
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } else {
            do { try manager.moveItem(at: stage, to: destination) }
            catch { if !isReady(installed) { throw error } }
        }
        return installed
    }

    static var rosettaAvailable: Bool { RosettaSetup.available }
    static var readiness: String { readiness(requiringSavedLogin: true) }
    static func readiness(requiringSavedLogin: Bool) -> String {
        let paths = WinePaths.current
        if AppStorage.requiresMigration { return "needs_storage_migration" }
        if !rosettaAvailable { return "needs_rosetta" }
        if paths.engineInstalled && paths.librariesPresent && !paths.librariesInstalled { return "needs_runtime_update" }
        if paths.engineInstalled && !paths.librariesInstalled { return "needs_libraries" }
        if !paths.installed { return "needs_wine" }
        if !paths.initialized { return "needs_prefix" }
        if requiringSavedLogin && !GameSession.hasValidLogin { return "needs_login" }
        if paths.selectedGame == nil { return "needs_game" }
        return "ready"
    }

    static func environment(paths: WinePaths, graphicsBackend: GraphicsBackend = .metal, showHUD: Bool = false, msyncEnabled: Bool = true, metalFXUpscaling: Bool = false) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in Array(environment.keys) where key.hasPrefix("WINE") || key.hasPrefix("CX_") || key.hasPrefix("DYLD_") || key.hasPrefix("VK_") || key.hasPrefix("DXMT_") || key.hasPrefix("MTL_") || key.hasPrefix("METAL_") || key.hasPrefix("MNM_PLAY_") || key.hasPrefix("MNM_GRAPHICS_") || key == "MNM_METALFX_UPSCALING" || key == "MNM_MSYNC" || key == "MNM_TERMINAL_LOG" {
            environment.removeValue(forKey: key)
        }
        switch graphicsBackend {
        case .metal: environment["WINEPREFIX"] = paths.prefix.path
        case .dxvk: environment["WINEPREFIX"] = paths.dxvkPrefix.path
        case .kosmicKrisp: environment["WINEPREFIX"] = paths.kosmicKrispPrefix.path
        case .d3dMetal: environment["WINEPREFIX"] = paths.d3dMetalPrefix.path
        }
        environment["WINEARCH"] = "win64"
        let terminalLogEnabled = ProcessInfo.processInfo.environment["MNM_TERMINAL_LOG"] == "1"
        environment["WINEDEBUG"] = terminalLogEnabled ? "+timestamp,+pid,+tid,+seh,+loaddll,+msync" : "-all"
        if msyncEnabled { environment["WINEMSYNC"] = "1" }
        switch graphicsBackend {
        case .metal:
            environment["WINEDLLOVERRIDES"] = "mscoree,mshtml=d;dxgi,d3d11,d3d10core=b"
            if metalFXUpscaling {
                environment["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "1"
                environment["DXMT_CONFIG"] = "d3d11.metalSpatialUpscaleFactor=1.5;"
            }
        case .dxvk, .kosmicKrisp:
            environment["WINEDLLOVERRIDES"] = "mscoree,mshtml=d;dxgi,d3d11,d3d10core=n"
        case .d3dMetal:
            environment["WINEDLLOVERRIDES"] = "mscoree,mshtml=d;dxgi,d3d11=n,b"
        }
        environment["PATH"] = paths.engine.appendingPathComponent("bin").path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        var fallbackLibraries = [paths.libraries.path,
            paths.engine.appendingPathComponent("lib").path,
            paths.engine.appendingPathComponent("lib/wine/x86_64-unix").path,
            paths.engine.appendingPathComponent("lib/external").path, "/usr/lib"]
        if graphicsBackend == .d3dMetal {
            let external = paths.d3dMetal.appendingPathComponent("external", isDirectory: true)
            fallbackLibraries.insert(external.path, at: 0)
            environment["WINEDLLPATH_PREPEND"] = paths.d3dMetal.appendingPathComponent("wine", isDirectory: true).path
            environment["CX_ACTIVE_GRAPHICS_BACKEND"] = "d3dmetal"
            environment["WINED3DMETAL"] = "1"
            environment["CX_D3DMETALPATH"] = external.path
            environment["CX_APPLEGPTK_LIBD3DSHARED_PATH"] = external.appendingPathComponent("libd3dshared.dylib").path
            environment["CX_APPLEGPT_LIBD3DSHARED_PATH"] = external.appendingPathComponent("libd3dshared.dylib").path
        } else if graphicsBackend == .kosmicKrisp {
            environment["VK_DRIVER_FILES"] = paths.kosmicKrispICD.path
            environment["VK_ICD_FILENAMES"] = paths.kosmicKrispICD.path
        }
        environment["DYLD_FALLBACK_LIBRARY_PATH"] = fallbackLibraries.joined(separator: ":")
        if graphicsBackend == .dxvk || graphicsBackend == .kosmicKrisp {
            environment["DXVK_LOG_LEVEL"] = "info"
            let variant = graphicsBackend == .kosmicKrisp ? "KosmicKrisp" : "DXVK"
            environment["DXVK_LOG_PATH"] = paths.graphicsLogs.appendingPathComponent(variant, isDirectory: true).path
            environment["DXVK_STATE_CACHE_PATH"] = paths.graphicsCache.appendingPathComponent(variant, isDirectory: true).path
            if showHUD { environment["DXVK_HUD"] = "version,devinfo,fps" }
        } else if showHUD {
            environment["MTL_HUD_ENABLED"] = "1"
        }
        return environment
    }

    static func configureD3DMetalMouseLook(_ backend: GraphicsBackend, paths: WinePaths,
                                            accessibilityAllowed: Bool) throws {
        guard backend == .d3dMetal, let wine = paths.wine else { return }
        let manager = FileManager.default
        let marker = paths.d3dMetalPrefix.appendingPathComponent(".mnm-mouse-look-workaround")
        let applied = manager.fileExists(atPath: marker.path)
        guard applied != accessibilityAllowed else { return }

        let key = "HKCU\\Software\\Wine\\AppDefaults\\mnm.exe\\Mac Driver"
        let value = "UseConfinementCursorClipping"
        var registryEnvironment = environment(paths: paths, graphicsBackend: backend)
        registryEnvironment["WINEDEBUG"] = "-all"
        if accessibilityAllowed {
            try runQuiet(wine, ["reg.exe", "add", key, "/v", value, "/t", "REG_SZ", "/d", "n", "/f"],
                         environment: registryEnvironment, timeout: 5, step: "Apply D3DMetal mouse look workaround", log: paths.setupLog)
            try Data().write(to: marker, options: .atomic)
        } else {
            try runQuiet(wine, ["reg.exe", "delete", key, "/v", value, "/f"],
                         environment: registryEnvironment, timeout: 5, step: "Restore D3DMetal mouse look defaults", log: paths.setupLog)
            try manager.removeItem(at: marker)
        }
    }

    static func linkSystemArialFonts(in prefix: URL, from supplementalFonts: URL = URL(
        fileURLWithPath: "/System/Library/Fonts/Supplemental", isDirectory: true
    )) {
        var fonts = prefix
        for component in ["drive_c", "windows", "Fonts"] {
            fonts = fonts.appendingPathComponent(component, isDirectory: true)
            guard let values = try? fonts.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink == false else { return }
        }

        let manager = FileManager.default
        for name in ["Arial.ttf", "Arial Bold.ttf", "Arial Italic.ttf", "Arial Bold Italic.ttf"] {
            let source = supplementalFonts.appendingPathComponent(name)
            guard manager.isReadableFile(atPath: source.path) else { continue }
            // Link to the Mac's own copy. An existing Wine font takes precedence.
            try? manager.createSymbolicLink(at: fonts.appendingPathComponent(name), withDestinationURL: source)
        }
    }

    static func prepareGraphicsBackend(_ backend: GraphicsBackend, paths: WinePaths) throws {
        guard backend != .metal else { return }
        if backend == .d3dMetal {
            try prepareD3DMetal(paths: paths)
            return
        }
        let manager = FileManager.default
        guard paths.dxvkInstalled else {
            throw PatcherSetupError.message("DXVK is not installed. Select it again from Graphics Backend.")
        }
        let usesKosmicKrisp = backend == .kosmicKrisp
        if usesKosmicKrisp {
            let driver = paths.libraries.appendingPathComponent("libvulkan_kosmickrisp.dylib")
            guard manager.fileExists(atPath: driver.path) else {
                throw PatcherSetupError.message("KosmicKrisp is missing from the installed Sikarugir support package.")
            }
            let manifest: [String: Any] = [
                "file_format_version": "1.0.1",
                "ICD": ["api_version": "1.4.359", "library_path": driver.path]
            ]
            let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try manager.createDirectory(at: paths.kosmicKrispICD.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: paths.kosmicKrispICD, options: .atomic)
        }
        let variant = usesKosmicKrisp ? "KosmicKrisp" : "DXVK"
        try manager.createDirectory(at: paths.graphicsLogs.appendingPathComponent(variant, isDirectory: true), withIntermediateDirectories: true)
        try manager.createDirectory(at: paths.graphicsCache.appendingPathComponent(variant, isDirectory: true), withIntermediateDirectories: true)
        try repairGraphicsPrefix(
            target: usesKosmicKrisp ? paths.kosmicKrispPrefix : paths.dxvkPrefix,
            base: paths.prefix,
            dllDirectory: paths.dxvk,
            dlls: ["dxgi.dll", "d3d11.dll", "d3d10core.dll"],
            marker: usesKosmicKrisp ? ".mnm-kosmickrisp-ready" : ".mnm-dxvk-ready",
            version: "\(WineRuntime.version)|dxvk-macos-1.10.3|macos-three-dll-restored"
        )
    }

    private static func prepareD3DMetal(paths: WinePaths) throws {
        guard let rendererVersion = paths.installedD3DMetalVersion else {
            throw PatcherSetupError.message("D3DMetal is not installed. Select it again from Graphics.")
        }
        try repairGraphicsPrefix(
            target: paths.d3dMetalPrefix,
            base: paths.prefix,
            dllDirectory: paths.d3dMetal.appendingPathComponent("wine/x86_64-windows", isDirectory: true),
            dlls: ["dxgi.dll", "d3d11.dll"],
            marker: ".mnm-d3dmetal-ready",
            version: "\(WineRuntime.version)|\(rendererVersion)"
        )
    }

    private static func repairGraphicsPrefix(target: URL, base: URL, dllDirectory: URL,
                                             dlls: [String], marker: String, version: String) throws {
        let manager = FileManager.default
        func exists(_ url: URL) -> Bool {
            manager.fileExists(atPath: url.path) || (try? manager.destinationOfSymbolicLink(atPath: url.path)) != nil
        }
        func requireDirectory(_ url: URL) throws {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink == false else {
                throw PatcherSetupError.message("The graphics prefix could not be repaired safely. Check that \(url.lastPathComponent) is a directory.")
            }
        }
        func system32(in prefix: URL) throws -> URL {
            try requireDirectory(prefix)
            var location = prefix
            for name in ["drive_c", "windows", "system32"] {
                location = location.appendingPathComponent(name, isDirectory: true)
                try requireDirectory(location)
            }
            return location
        }
        func dllsMatch(in system: URL) -> Bool {
            dlls.allSatisfy { name in
                let installed = system.appendingPathComponent(name)
                let values = try? installed.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return values?.isRegularFile == true && values?.isSymbolicLink == false
                    && manager.contentsEqual(atPath: installed.path, andPath: dllDirectory.appendingPathComponent(name).path)
            }
        }

        let hasExistingPrefix = exists(target)
        let source = hasExistingPrefix ? target : base
        let sourceSystem = try system32(in: source)
        let stamp = target.appendingPathComponent(marker)
        if hasExistingPrefix, (try? String(contentsOf: stamp, encoding: .utf8)) == version,
           dllsMatch(in: sourceSystem) { return }
        let registry = source.appendingPathComponent("system.reg")
        let registryValues = try? registry.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard registryValues?.isRegularFile == true, registryValues?.isSymbolicLink == false else {
            throw PatcherSetupError.message("The graphics prefix is missing its Wine registry. Its files and AppData were left in place.")
        }

        let support = target.deletingLastPathComponent()
        let stagingParent: URL
        if hasExistingPrefix {
            stagingParent = support.appendingPathComponent("Graphics Prefix Backups", isDirectory: true)
            if !exists(stagingParent) {
                try manager.createDirectory(at: stagingParent, withIntermediateDirectories: false)
            }
            try requireDirectory(stagingParent)
        } else {
            stagingParent = support
        }
        let stage = stagingParent.appendingPathComponent(".\(target.lastPathComponent)-\(UUID().uuidString)", isDirectory: true)
        var removeStage = true
        defer { if removeStage { try? manager.removeItem(at: stage) } }
        try manager.copyItem(at: source, to: stage)
        let stagedSystem = try system32(in: stage)
        for name in dlls {
            let destination = stagedSystem.appendingPathComponent(name)
            if exists(destination) {
                let values = try destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true || values.isSymbolicLink == true else {
                    throw PatcherSetupError.message("An unexpected item is blocking graphics repair: \(name).")
                }
                try manager.removeItem(at: destination)
            }
            try manager.copyItem(at: dllDirectory.appendingPathComponent(name), to: destination)
        }
        guard dllsMatch(in: stagedSystem) else {
            throw PatcherSetupError.message("The repaired graphics files could not be verified.")
        }
        let stagedMarker = stage.appendingPathComponent(marker)
        if exists(stagedMarker) {
            let values = try stagedMarker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true || values.isSymbolicLink == true else {
                throw PatcherSetupError.message("An unexpected item is blocking the graphics repair marker.")
            }
            try manager.removeItem(at: stagedMarker)
        }
        try version.write(to: stagedMarker, atomically: true, encoding: .utf8)
        if hasExistingPrefix {
            let result = stage.path.withCString { stagedPath in
                target.path.withCString { targetPath in
                    renameatx_np(AT_FDCWD, stagedPath, AT_FDCWD, targetPath, UInt32(RENAME_SWAP))
                }
            }
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            removeStage = false
            let backup = stagingParent.appendingPathComponent(String(stage.lastPathComponent.dropFirst()), isDirectory: true)
            do { try manager.moveItem(at: stage, to: backup) }
            catch { NSLog("Previous graphics prefix retained at %@: %@", stage.path, error.localizedDescription) }
        } else {
            try manager.moveItem(at: stage, to: target)
            removeStage = false
        }
    }

    static func initialize(paths: WinePaths, progress: (String) -> Void) throws {
        guard rosettaAvailable else { throw PatcherSetupError.message("Rosetta is required to run this Wine engine. Install Apple's Rosetta, then try Set Up Wine again.") }
        guard paths.installed, let wine = paths.wine, let library = paths.wineLibrary else {
            throw PatcherSetupError.message("The Wine runtime is incomplete. Use Set Up Wine again.")
        }
        if paths.initialized { return }
        progress("Preparing the Windows environment…")
        try FileManager.default.createDirectory(at: paths.prefix, withIntermediateDirectories: true)
        let environment = environment(paths: paths)
        try runQuiet(wine, ["--version"], environment: environment, timeout: 30, step: "Check Wine", log: paths.setupLog)
        try runQuiet(wine, ["wineboot.exe", "--init"], environment: environment, timeout: 180, step: "Create Windows environment", log: paths.setupLog)
        try runQuiet(paths.engine.appendingPathComponent("bin/wineserver"), ["-w"], environment: environment, timeout: 180, step: "Wait for Windows setup", log: paths.setupLog)
        let system32 = paths.prefix.appendingPathComponent("drive_c/windows/system32")
        guard FileManager.default.fileExists(atPath: system32.path) else { throw PatcherSetupError.message("Wine did not finish creating its Windows environment.") }
        let metal = library.appendingPathComponent("x86_64-windows/winemetal.dll")
        let destination = system32.appendingPathComponent("winemetal.dll")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: metal, to: destination)
        try runQuiet(wine, ["reg.exe", "add", "HKCU\\Software\\Wine", "/v", "Version", "/d", "win10", "/f"], environment: environment, timeout: 60, step: "Configure Windows version", log: paths.setupLog)
        try version.write(to: paths.prefixMarker, atomically: true, encoding: .utf8)
    }

    static func runQuiet(_ executable: URL, _ arguments: [String], environment: [String: String], timeout: TimeInterval,
                         step: String = "Wine setup", log: URL? = nil,
                         allowedTerminationStatuses: Set<Int32> = [0]) throws {
        var logHandle: FileHandle?
        if let log = log {
            try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: log.path) {
                FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle = try FileHandle(forWritingTo: log)
            let size = try handle.seekToEnd()
            if size > 2_000_000 { try handle.truncate(atOffset: 0); try handle.seek(toOffset: 0) }
            try handle.write(contentsOf: Data("\n[\(Date())] \(step)\n".utf8))
            logHandle = handle
        }
        defer { try? logHandle?.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = logHandle ?? FileHandle.nullDevice
        process.standardError = logHandle ?? FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() }
        catch {
            try? logHandle?.write(contentsOf: Data((error.localizedDescription + "\n").utf8))
            throw PatcherSetupError.message("\(step) could not start. See Open Setup Log for details.")
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { process.terminate() }
            throw PatcherSetupError.message("\(step) timed out. See Open Setup Log for details.")
        }
        guard allowedTerminationStatuses.contains(process.terminationStatus) else {
            throw PatcherSetupError.message("\(step) failed (code \(process.terminationStatus)). See Open Setup Log for the actual error.")
        }
    }
}

enum GameSession {
    static var launcherDatabase: URL {
        let candidates = [WinePaths.current.selectedGame?.deletingLastPathComponent().appendingPathComponent("launcher.db"),
                          AppStorage.windowsLauncherDatabase, AppStorage.officialLauncherDatabase].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? AppStorage.officialLauncherDatabase
    }
    private static func query(_ sql: String) -> String? {
        let database = launcherDatabase
        guard FileManager.default.fileExists(atPath: database.path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-readonly", "-cmd", ".timeout 1500", database.path, sql]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch { return nil }
    }
    private static func token() -> String? {
        let current = query("SELECT a.token FROM accounts a JOIN settings s ON s.variable='active_account' AND s.value=a.username LIMIT 1;")
        if let current = current, !current.isEmpty { return current }
        return query("SELECT value FROM settings WHERE variable='token' LIMIT 1;")
    }
    static func isValid(_ token: String, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return false }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let expiry = json["exp"] as? Double else { return false }
        return expiry > now + 60
    }
    static var hasValidLogin: Bool { token().map { isValid($0) } ?? false }
    static var hasRecordedInstallation: Bool {
        query("SELECT EXISTS(SELECT 1 FROM game_versions LIMIT 1);") == "1"
    }
    static func process(for arguments: [String], paths: WinePaths, sessionCredential: String? = nil) throws -> Process {
        if arguments == ["--from-app"] { return try makeProcess(paths: paths) }
        if arguments == ["--from-session"] {
            guard let sessionCredential, isValid(sessionCredential) else {
                throw PatcherSetupError.message("The official launcher supplied an invalid or expired game session. Sign in again and retry Play.")
            }
            return try makeProcess(paths: paths, credential: sessionCredential)
        }
        guard arguments.count == 4, arguments[0] == "--from-patcher", arguments[2] == "--token" else {
            throw PatcherSetupError.message("The game launch request was not recognized.")
        }
        let requested = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
        let candidates = [paths.game, paths.selectedGame].compactMap { $0 }
        guard candidates.contains(where: { $0.appendingPathComponent("mnm.exe").resolvingSymlinksInPath().path == requested.path }) else {
            throw PatcherSetupError.message("The launcher requested a game outside this app's configured installation.")
        }
        return try makeProcess(paths: paths, credential: arguments[3], gameDirectory: requested.deletingLastPathComponent())
    }

    static func makeProcess(paths: WinePaths, credential suppliedCredential: String? = nil, gameDirectory: URL? = nil) throws -> Process {
        guard paths.initialized else { throw PatcherSetupError.message("Use Set Up Wine first.") }
        guard let game = gameDirectory ?? paths.selectedGame else { throw PatcherSetupError.message("Install the game or choose its folder first.") }
        guard let credential = suppliedCredential ?? token(), isValid(credential) else { throw PatcherSetupError.message("Sign in again using Update / Log In.") }
        let bridge = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let resources = bridge.deletingLastPathComponent()
        let contents = resources.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard bridge.lastPathComponent == "MnMGameBridge", resources.lastPathComponent == "Resources",
              contents.lastPathComponent == "Contents", app.pathExtension == "app" else {
            throw PatcherSetupError.message("The game launch helper must run from the complete MnM on Mac app.")
        }
        let bundledUser32 = resources.appendingPathComponent("LauncherCompatibilityAssets/GameCursor/x86_64-windows/user32.dll")
        let gamePaths = try WineRuntime.prepareGameEngine(paths: paths, bundledUser32: bundledUser32)
        guard let wine = gamePaths.wine else { throw PatcherSetupError.message("The staged game Wine executable is missing.") }

        let graphicsBackend = GraphicsBackend.requested
        let msyncEnabled = ProcessInfo.processInfo.environment["MNM_MSYNC"] != "0"
        let showHUD = ProcessInfo.processInfo.environment["MNM_GRAPHICS_HUD"] == "1"
        let metalFXUpscaling = graphicsBackend == .metal && ProcessInfo.processInfo.environment["MNM_METALFX_UPSCALING"] == "1"
        try WineRuntime.prepareGraphicsBackend(graphicsBackend, paths: paths)
        let target: URL
        switch graphicsBackend {
        case .metal: target = paths.prefix
        case .dxvk: target = paths.dxvkPrefix
        case .kosmicKrisp: target = paths.kosmicKrispPrefix
        case .d3dMetal: target = paths.d3dMetalPrefix
        }
        WineRuntime.linkSystemArialFonts(in: target)
        let accessibilityAllowed = ProcessInfo.processInfo.environment["MNM_GRAPHICS_MOUSE_LOOK_FIX"] == "1"
        try? WineRuntime.configureD3DMetalMouseLook(graphicsBackend, paths: gamePaths, accessibilityAllowed: accessibilityAllowed)
        _ = try? WineGamePreferences.reconcile(into: target, prefixes: [paths.prefix, paths.dxvkPrefix, paths.kosmicKrispPrefix, paths.d3dMetalPrefix])
        let process = Process()
        process.executableURL = wine
        process.currentDirectoryURL = game
        var environment = WineRuntime.environment(paths: gamePaths, graphicsBackend: graphicsBackend, showHUD: showHUD, msyncEnabled: msyncEnabled, metalFXUpscaling: metalFXUpscaling)
        environment.removeValue(forKey: "MNM_GAME_DOCK_PREFIX")
        let renderer = resources.appendingPathComponent("MnMLauncherRetina.dylib")
        if FileManager.default.isReadableFile(atPath: renderer.path) {
            environment["DYLD_INSERT_LIBRARIES"] = renderer.path
            environment["MNM_GAME_DOCK_PREFIX"] = environment["WINEPREFIX"]
        }
        process.environment = environment
        let graphicsAPIArgument = "-force-d3d11"
        // Put Unity's renderer switch immediately after the executable. The game
        // also parses its own --token argument, so keeping the engine flags first
        // avoids a launcher wrapper accidentally consuming them.
        let gameArguments = [game.appendingPathComponent("mnm.exe").path, graphicsAPIArgument, "--token", credential]
        process.arguments = gameArguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

}

// Cache the executable probe: readiness is refreshed frequently by the UI.
// Running an Intel binary also works on Intel Macs and avoids relying on
// Rosetta's private installation paths or package receipts.
enum RosettaSetup {
    private static let lock = NSLock()
    private static var cachedAvailable: Bool?
    #if DEBUG
    private static var simulatedInstallationCompleted = false
    private static var simulation: String? {
        ProcessInfo.processInfo.environment["MNM_ROSETTA_TEST"]
    }
    #endif

    static var available: Bool {
        lock.lock()
        defer { lock.unlock() }
        #if DEBUG
        if ["missing", "failure"].contains(simulation ?? ""), !simulatedInstallationCompleted { return false }
        #endif
        if let cachedAvailable { return cachedAvailable }
        let result = probe()
        // Recheck failures so an installation outside the app is recognized.
        if result { cachedAvailable = true }
        return result
    }

    private static func probe() -> Bool {
        do {
            try WineRuntime.runQuiet(URL(fileURLWithPath: "/usr/bin/arch"),
                                     ["-x86_64", "/usr/bin/true"], environment: ProcessInfo.processInfo.environment, timeout: 10,
                                     step: "Check Rosetta")
            return true
        } catch { return false }
    }

    static func ensureInstalled(log: URL, progress: (String) -> Void,
                                approveInstallation: () -> Bool) throws {
        progress("Checking Rosetta…")
        guard !available else { return }
        guard approveInstallation() else {
            throw PatcherSetupError.message("Rosetta installation was cancelled. Choose Set Up Wine to try again.")
        }
        progress("Installing Rosetta…")
        #if DEBUG
        if ["missing", "failure"].contains(simulation ?? "") {
            Thread.sleep(forTimeInterval: 2)
            if simulation == "failure" {
                throw PatcherSetupError.message("Simulated Rosetta installation failure. Choose Set Up Wine to retry.")
            }
            // Never bypass the real prerequisite on a Mac without translation.
            guard probe() else {
                throw PatcherSetupError.message("The Rosetta success simulation requires Rosetta to already be installed. Disable MNM_ROSETTA_TEST to install it.")
            }
            lock.lock()
            simulatedInstallationCompleted = true
            cachedAvailable = true
            lock.unlock()
            return
        }
        #endif
        try WineRuntime.runQuiet(URL(fileURLWithPath: "/usr/sbin/softwareupdate"),
                                 ["--install-rosetta", "--agree-to-license"],
                                 environment: ProcessInfo.processInfo.environment, timeout: 600, step: "Install Rosetta", log: log)
        guard probe() else {
            throw PatcherSetupError.message("Rosetta installation finished, but Intel apps still cannot run. Open Setup Log for details, then try Set Up Wine again.")
        }
        lock.lock()
        cachedAvailable = true
        lock.unlock()
    }
}
