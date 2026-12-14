import Darwin
import Foundation
import Security

enum UpdateValidation {
    struct Version: Equatable {
        let version: String
        let build: Int
        let minimumSystem: String

        init(bundle: URL) throws {
            let plist = bundle.appendingPathComponent("Contents/Info.plist")
            guard let fields = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any],
                  fields["CFBundleIdentifier"] as? String == UpdateControl.hostIdentifier,
                  let version = fields["CFBundleShortVersionString"] as? String, AppDistributionAPI.validVersion(version),
                  let rawBuild = fields["CFBundleVersion"] as? String, let build = Int(rawBuild), build > 0,
                  let minimumSystem = fields["LSMinimumSystemVersion"] as? String,
                  AppDistributionAPI.validVersion(minimumSystem) else { throw UpdateFailure.authentication }
            self.version = version
            self.build = build
            self.minimumSystem = minimumSystem
        }

        func matches(_ release: SignedAppRelease) -> Bool {
            version == release.version && build == release.build && minimumSystem == release.minimumSystemVersion
        }

        func accepts(_ release: SignedAppRelease) -> Bool {
            release.build > build && release.version.compare(version, options: .numeric) != .orderedAscending
        }
    }

    static func release(_ envelope: Data, newerThan version: Version) throws -> SignedAppRelease {
        guard let release = try? AppDistributionAPI.verify(envelope), version.accepts(release) else {
            throw UpdateFailure.authentication
        }
        guard AppDistributionAPI.isCompatible(release, with: ProcessInfo.processInfo.operatingSystemVersion) else {
            throw UpdateFailure.incompatible
        }
        return release
    }

    static func verifyCode(at url: URL, identifier: String, assess: Bool = false) throws {
        _ = try codeIdentity(at: url, identifier: identifier, assess: assess)
    }

    static func codeIdentity(at url: URL, identifier: String, assess: Bool = false) throws -> Data {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              let requirement = requirement(identifier),
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw UpdateFailure.authentication
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let fields = information as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data else {
            throw UpdateFailure.authentication
        }
        if assess { try assessNotarization(url) }
        return hash
    }

    /// `guest` names the one running host process (its audit token).
    static func verifyRunningHost(_ guest: [String: Any]) throws {
        var running: SecCode?
        guard let requirement = requirement(UpdateControl.hostIdentifier),
              SecCodeCopyGuestWithAttributes(nil, guest as CFDictionary, [], &running) == errSecSuccess, let running,
              SecCodeCheckValidity(running, [], requirement) == errSecSuccess else { throw UpdateFailure.authentication }
    }

    /// The signing identifier and code directory hash of a team-signed file, for pinning the
    /// code a process must run.
    static func teamCode(at url: URL) throws -> (identifier: String, code: Data) {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        guard SecRequirementCreateWithString(UpdateControl.teamRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw UpdateFailure.authentication }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let fields = information as? [String: Any], let identifier = fields[kSecCodeInfoIdentifier as String] as? String,
              let hash = fields[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else { throw UpdateFailure.authentication }
        return (identifier, hash)
    }

    /// Check the code a process is running rather than a path. `guest` names the process
    /// (an audit token, or a pid that the caller re-checks). The requirement pins the verified
    /// code directory hash, and a fresh dynamic check fails when the kernel's hash for the
    /// process and the copy on disk disagree, so only the pinned code can pass.
    static func verifyRunningCode(_ guest: [String: Any], code: Data, identifier: String) throws {
        var running: SecCode?
        guard code.count == 20, let requirement = requirement(identifier, pinning: code),
              SecCodeCopyGuestWithAttributes(nil, guest as CFDictionary, [], &running) == errSecSuccess, let running,
              SecCodeCheckValidity(running, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else {
            throw UpdateFailure.authentication
        }
    }

    private static func requirement(_ identifier: String, pinning code: Data? = nil) -> SecRequirement? {
        var requirement: SecRequirement?
        var rule = UpdateControl.signatureRequirement(for: identifier)
        if let code { rule += " and cdhash H\"" + code.map { String(format: "%02x", $0) }.joined() + "\"" }
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    private static func assessNotarization(_ url: URL) throws {
        let status = try systemPolicy(["--status"])
        guard String(decoding: status, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "assessments enabled" else {
            throw UpdateFailure.authentication
        }
        let report = try systemPolicy(["--assess", "--type", "execute", "--raw", "--ignore-cache", "--no-cache", url.path])
        guard let result = try? PropertyListSerialization.propertyList(from: report, format: nil) as? [String: Any],
              result["assessment:verdict"] as? Bool == true,
              let authority = result["assessment:authority"] as? [String: Any],
              authority["assessment:authority:source"] as? String == "Notarized Developer ID" else {
            throw UpdateFailure.authentication
        }
    }

    private static func systemPolicy(_ arguments: [String]) throws -> Data {
        let assessor = Process()
        assessor.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        assessor.arguments = arguments
        assessor.environment = ["PATH": "/usr/bin:/usr/sbin:/bin:/sbin", "LC_ALL": "C"]
        let output = Pipe()
        assessor.standardOutput = output
        assessor.standardError = FileHandle.nullDevice
        try assessor.run()
        let report = output.fileHandleForReading.readDataToEndOfFile()
        assessor.waitUntilExit()
        guard assessor.terminationStatus == 0 else { throw UpdateFailure.authentication }
        return report
    }
}
