import Darwin
import Foundation

@main enum UpdateSafetyChecks {
    static func main() throws {
        let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let stage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        let extraction = try UpdateArchive.extractSealed(archive, into: stage)
        let bundle = extraction.url
        for (name, mode) in [("plain", 0o644), ("tool", 0o755)] {
            let file = bundle.appendingPathComponent("Contents/" + name)
            let output = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? UInt16
            guard let output, Int(output) == mode else {
                FileHandle.standardError.write(Data("FAIL extracted \(name) mode \(String(describing: output))\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        print("PASS normalized modes")

        let root = open(bundle.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        precondition(root >= 0)
        defer { close(root) }
        try extraction.seal.verify(in: root)
        try Data("synthetic fixturE".utf8).write(to: bundle.appendingPathComponent("Contents/plain"))
        do {
            try extraction.seal.verify(in: root)
            fatalError("Seal accepted different bytes")
        } catch UpdateFailure.authentication {
            print("PASS extracted file seal rejects different bytes")
        }

        let first = UpdateControl.Consent(directory: stage, requestID: UUID())
        try first.grant()
        precondition(first.cancel())
        do {
            try first.commit()
            fatalError("Cancelled consent committed")
        } catch UpdateFailure.interrupted {
            print("PASS cancelled approval cannot commit")
        }
        let second = UpdateControl.Consent(directory: stage, requestID: UUID())
        try second.grant()
        try second.commit()
        precondition(second.isCommitted && !second.cancel())
        second.finish()
        print("PASS the deadline cannot cancel an already committed request")
    }
}
