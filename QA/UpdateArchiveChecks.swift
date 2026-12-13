import AppKit
import Darwin
import Foundation

@main
enum UpdateArchiveChecks {
    static func main() throws {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.first == "--other-team" {
            let external = URL(fileURLWithPath: arguments.dropFirst().first!)
            let codeID = Bundle(url: external)!.bundleIdentifier!
            do {
                try UpdateValidation.verifyCode(at: external, identifier: codeID)
                fatalError("Accepted the external Developer ID signer")
            } catch UpdateFailure.authentication {
                print("PASS rejected an external Developer ID even with its correct bundle identifier")
            }
            return
        }
        let expectsUnnotarized = arguments.first == "--expect-unnotarized"
        let inputs = expectsUnnotarized ? arguments.dropFirst() : arguments
        let archive = try Data(contentsOf: URL(fileURLWithPath: inputs.first!))
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let extraction = try UpdateArchive.extractSealed(archive, into: scratch)
        let extracted = extraction.url
        precondition(extracted.lastPathComponent == "Dynamic Continent.app")
        precondition(FileManager.default.isExecutableFile(atPath: extracted.appendingPathComponent("Contents/MacOS/Dynamic Continent").path))
        let descriptor = open(extracted.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        precondition(descriptor >= 0)
        defer { close(descriptor) }
        try extraction.seal.verify(in: descriptor)
        try UpdateValidation.verifyCode(at: extracted, identifier: UpdateControl.hostIdentifier)
        if expectsUnnotarized {
            do {
                try UpdateValidation.verifyCode(at: extracted, identifier: UpdateControl.hostIdentifier, assess: true)
                fatalError("Expected the assessment to refuse this signed local build")
            } catch UpdateFailure.authentication {
                print("PASS production-configured verifier rejected the signed, unnotarized local package")
            }
            return
        }
        try UpdateValidation.verifyCode(at: extracted, identifier: UpdateControl.hostIdentifier, assess: true)
        print("PASS production-configured verifier unpacked the shipped ZIP and validated its signature and notarization")
        let installed = try UpdateValidation.Version(bundle: extracted)
        precondition(installed.build > 1)
        let lowerBuild = SignedAppRelease(
            schema: 1, version: installed.version, build: installed.build - 1, minimumSystemVersion: installed.minimumSystem,
            packagePath: "/releases/dynamic-continent/Dynamic-Continent-\(installed.version).zip",
            sha256: AppDistributionAPI.digest(archive)
        )
        precondition(!installed.accepts(lowerBuild))
        print("PASS a positive build number below the installed build is ineligible")
        for path in inputs.dropFirst() {
            let bad = try Data(contentsOf: URL(fileURLWithPath: path))
            let fresh = scratch.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: false)
            do {
                _ = try UpdateArchive.extract(bad, into: fresh)
                fatalError("Malformed ZIP was accepted: \(URL(fileURLWithPath: path).lastPathComponent)")
            } catch UpdateFailure.archive {
                print("PASS rejected \(URL(fileURLWithPath: path).lastPathComponent)")
            }
        }
    }
}
