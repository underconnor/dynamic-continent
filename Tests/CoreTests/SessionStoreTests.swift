import AppKit
import Foundation
@testable import IslandCore
import Testing

@MainActor
struct SessionStoreTests {
    @Test
    func loadsPrivateDirectoryAndRestoresDraftAcrossRealReopen() throws {
        let fixture = try Fixture()
        let file = try fixture.makeFile("공유 문서.txt")
        var first: SessionStore? = try SessionStore(directory: fixture.store)
        try #require(first).add([file])
        let expected = try #require(first?.session)
        #expect(throws: SessionStoreError.alreadyOpen) { try SessionStore(directory: fixture.store) }
        first = nil

        let second = try SessionStore(directory: fixture.store)
        #expect(second.session == expected)
        let attempt = try #require(try second.beginShare())
        let stage = try second.vault.stage(attempt)
        #expect(try Data(contentsOf: stage.urls[0]) == Data("fixture".utf8))
    }

    @Test
    func rejectsUnsupportedInputsAndDeduplicatesFilesByIdentity() throws {
        let fixture = try Fixture()
        let a = try fixture.makeFile("first.txt")
        let other = try fixture.makeFile("other.txt")
        let hardLink = fixture.root.appendingPathComponent("same.txt")
        let symlink = fixture.root.appendingPathComponent("symbolic.txt")
        let manager = FileManager.default
        try manager.linkItem(at: a, to: hardLink)
        try manager.createSymbolicLink(at: symlink, withDestinationURL: a)

        let store = try SessionStore(directory: fixture.store)
        let result = try store.add([a, a, hardLink, other, symlink, fixture.root,
                                    try #require(URL(string: "https://example.invalid/file"))])
        #expect(result.added == 2)
        #expect(result.duplicates == 2)
        #expect(result.rejected == [.unsupportedFile, .unsupportedFile, .unsupportedFile])
        #expect(store.session.files.map(\.name) == ["first.txt", "other.txt"])
    }

    @Test
    func failedAtomicWriteKeepsLastCommittedSessionAndStage() throws {
        let fixture = try Fixture()
        let original = try fixture.makeFile("first.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([original])
        let attempt = try #require(try store.beginShare())
        let batch = try store.vault.stage(attempt)
        try store.markPresenting(batch)
        let expected = store.session
        let state = fixture.store.appendingPathComponent("session.json")
        let committed = try Data(contentsOf: state)
        let previous = fixture.store.appendingPathComponent("saved.json")
        try FileManager.default.moveItem(at: state, to: previous)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false)

        #expect(throws: (any Error).self) { try store.finish(attempt.id, as: .serviceEnded) }
        #expect(store.session == expected)
        #expect(try Data(contentsOf: previous) == committed)
        #expect(try Data(contentsOf: batch.urls[0]) == Data("fixture".utf8))

        try FileManager.default.removeItem(at: state)
        try FileManager.default.moveItem(at: previous, to: state)
        #expect(try store.finish(attempt.id, as: .serviceEnded))
        #expect(!fixture.exists(batch.urls[0]))
        #expect(fixture.exists(original))
    }

    @Test
    func outdatedActionsAndDuplicateSharesCannotChangeActiveAttempt() throws {
        let fixture = try Fixture()
        let store = try SessionStore(directory: fixture.store)
        try store.add([fixture.makeFile("a.txt")])
        let link = try #require(SessionLink(linkURL(store.session)))
        #expect(link.matches(store.session))

        let attempt = try #require(try store.beginShare())
        #expect(!link.matches(store.session))
        #expect(try store.beginShare() == nil)
        #expect(try !store.finish(attempt.id, as: .completed))
        let batch = try store.vault.stage(attempt)
        #expect(try store.markPresenting(batch))
        #expect(try !store.markPresenting(batch))
        #expect(try !store.markWillShare(UUID()))
        #expect(try store.markWillShare(attempt.id))
        #expect(try !store.markWillShare(attempt.id))
        #expect(try !store.finish(UUID(), as: .completed))
        #expect(try store.finish(attempt.id, as: .cancelled))
        #expect(store.session.phase == .cancelled)
        #expect(try !store.finish(attempt.id, as: .completed))
    }

    @Test
    func staleOrMalformedLinksAreRejected() throws {
        let fixture = try Fixture()
        let store = try SessionStore(directory: fixture.store)
        let emptyID = store.session.id
        try store.add([fixture.makeFile("a.txt")])
        let session = store.session
        let base = "dynamiccontinent://session/\(session.id)"
        for value in [
            "\(base)?action=share",
            "\(base)?action=share&action=open&revision=\(session.revision)",
            "\(base)?action=share&revision=04",
            "\(base)?action=delete&revision=\(session.revision)",
            "\(base)/?action=share&revision=\(session.revision)",
            "\(base)?action=share&revision=\(session.revision)#x",
            "dynamiccontinent://proxy@session/\(session.id)?action=share&revision=\(session.revision)"
        ] {
            let url = try #require(URL(string: value))
            #expect(SessionLink(url) == nil)
        }

        let wrongID = try #require(SessionLink(URL(string:
            "dynamiccontinent://session/\(emptyID)?action=open&revision=\(session.revision)"
        )!))
        #expect(!wrongID.matches(session))
        let close = try #require(SessionLink(linkURL(session, action: "close")))
        #expect(close.matches(session))
        try store.setActivityHidden(true)
        #expect(store.session.activityFileCount == 0)
        #expect(!close.matches(store.session))
        try store.setActivityHidden(false)
        #expect(store.session.activityFileCount == 1)
        #expect(store.session.id != session.id)
    }

    @Test
    func selectedShareStagesOnlyRequestedFilesInTrayOrderAndKeepsShareAllAvailable() throws {
        let fixture = try Fixture()
        let originals = try ["first.txt", "excluded.txt", "last.txt"].map { name in
            let url = try fixture.makeFile(name)
            try Data(name.utf8).write(to: url)
            return url
        }
        let store = try SessionStore(directory: fixture.store)
        try store.add(originals)
        let files = store.session.files
        let attempt = try #require(try store.beginShare(selectedFileIDs: [files[2].id, files[0].id]))
        #expect(attempt.files == [files[0], files[2]])
        let batch = try store.vault.stage(attempt)
        #expect(batch.urls.map(\.lastPathComponent) == ["first.txt", "last.txt"])
        #expect(try batch.urls.map { try Data(contentsOf: $0) } == ["first.txt", "last.txt"].map { Data($0.utf8) })
        #expect(try store.markPresenting(batch))
        #expect(try store.finish(attempt.id, as: .completed))
        #expect(store.session.files == files)
        #expect(try store.beginShare()?.files == files)
    }

    @Test
    func selectedShareRejectsEmptyAndStaleRequestsWithoutChangingTheSession() throws {
        let fixture = try Fixture()
        let first = try fixture.makeFile("first.txt")
        let second = try fixture.makeFile("second.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([first, second])
        let originalFiles = store.session.files
        try store.remove([originalFiles[1].id])
        try store.add([second])
        let current = store.session
        #expect(throws: ShelfShareError.invalidSelection) { try store.beginShare(selectedFileIDs: []) }
        #expect(throws: ShelfShareError.invalidSelection) {
            try store.beginShare(selectedFileIDs: [originalFiles[0].id, originalFiles[1].id])
        }
        #expect(store.session == current)
        #expect(!store.isSharing)
    }

    @Test
    func removingASelectedEntryAfterStagingPreventsHandoffAndAllowsCleanup() throws {
        let fixture = try Fixture()
        let originals = try [fixture.makeFile("first.txt"), fixture.makeFile("second.txt")]
        let store = try SessionStore(directory: fixture.store)
        try store.add(originals)
        let ids = Set(store.session.files.map(\.id))
        let attempt = try #require(try store.beginShare(selectedFileIDs: ids))
        let batch = try store.vault.stage(attempt)

        try store.remove([attempt.files[1].id])
        try store.add([originals[1]])
        #expect(throws: ShelfShareError.invalidSelection) { try store.markPresenting(batch) }
        #expect(store.session.phase == .preparing)
        #expect(try !store.markWillShare(attempt.id))
        #expect(try store.preparationFailed(attempt.id))
        #expect(!fixture.exists(fixture.stage(attempt.id)))
        #expect(!store.isSharing)
        #expect(originals.allSatisfy(fixture.exists))
    }

    @Test
    func missingSelectedOriginalDiscardsTheEntireBatch() throws {
        let fixture = try Fixture()
        let first = try fixture.makeFile("first.txt")
        let excluded = try fixture.makeFile("excluded.txt")
        let missing = try fixture.makeFile("missing.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([first, excluded, missing])
        let files = store.session.files
        let attempt = try #require(try store.beginShare(selectedFileIDs: [files[0].id, files[2].id]))

        try FileManager.default.removeItem(at: missing)
        #expect(throws: FileVaultError.unavailable) { try store.vault.stage(attempt) }
        #expect(!fixture.exists(fixture.stage(attempt.id)))
        #expect(try store.preparationFailed(attempt.id))
        #expect(store.session.files == files)
        #expect([first, excluded].allSatisfy(fixture.exists))
    }

    @Test
    func appKitCallbackWithDifferentServiceAndItemProvidersEndsTheBoundAttempt() throws {
        let fixture = try Fixture()
        let store = try SessionStore(directory: fixture.store)
        let originals = try [fixture.makeFile("original.txt"), fixture.makeFile("second.txt")]
        try store.add(originals)
        let attempt = try #require(try store.beginShare())
        let batch = try store.vault.stage(attempt)
        try store.markPresenting(batch)

        var outcomes: [ShareOutcome] = []
        let delegate = AirDropAttemptDelegate(
            attemptID: attempt.id,
            sourceWindow: nil,
            willShare: { id in #expect((try? store.markWillShare(id)) == true) },
            finish: { id, outcome in
                outcomes.append(outcome)
                return (try? store.finish(id, as: outcome)) == true
            }
        )
        let service = syntheticService()
        service.delegate = delegate
        let callbackService = syntheticService()
        #expect(callbackService !== service)
        delegate.sharingService(callbackService, willShareItems: batch.urls)
        #expect(store.session.phase == .serviceWillShare)

        let items = [NSItemProvider(), NSItemProvider()]
        delegate.sharingService(callbackService, didShareItems: items)
        delegate.sharingService(callbackService, didFailToShareItems: [], error: CocoaError(.userCancelled))
        delegate.timedOut()

        #expect(outcomes == [.serviceEnded])
        #expect(store.session.phase == .outcomeUnknown)
        #expect(store.session.lastOutcome == .serviceEnded)
        #expect(store.session.attempt == nil)
        #expect(store.session.files == attempt.files)
        #expect(!fixture.exists(fixture.stage(attempt.id)))
        #expect(originals.allSatisfy(fixture.exists))
    }

    @Test
    func lateAppKitCallbackAfterTimeoutReclaimsOnlyItsOwnStage() throws {
        let fixture = try Fixture()
        let store = try SessionStore(directory: fixture.store)
        try store.add([fixture.makeFile("original.txt")])
        let older = try #require(try store.beginShare())
        let oldBatch = try store.vault.stage(older)
        try store.markPresenting(oldBatch)
        let delegate = AirDropAttemptDelegate(
            attemptID: older.id,
            sourceWindow: nil,
            willShare: { _ in },
            finish: { id, outcome in (try? store.finish(id, as: outcome)) == true }
        )

        delegate.timedOut()
        #expect(store.session.lastOutcome == .unknown)
        #expect(fixture.exists(fixture.stage(older.id)))
        let newer = try #require(try store.beginShare())
        let newBatch = try store.vault.stage(newer)
        try store.markPresenting(newBatch)
        let expected = store.session

        delegate.sharingService(syntheticService(), didShareItems: [NSItemProvider()])
        #expect(store.session == expected)
        #expect(!fixture.exists(fixture.stage(older.id)))
        #expect(fixture.exists(fixture.stage(newer.id)))
    }

    @Test
    func editsDuringShareAffectOnlyDraftAndTerminalCallbackReclaimsStaging() throws {
        let fixture = try Fixture()
        let a = try fixture.makeFile("dir-a/report.txt")
        let b = try fixture.makeFile("dir-b/report.txt")
        let c = try fixture.makeFile("dir-c/report.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([a, b])
        let attempt = try #require(try store.beginShare())
        let batch = try store.vault.stage(attempt)
        #expect(batch.urls[0] != batch.urls[1])
        #expect(batch.urls.map(\.lastPathComponent) == ["report.txt", "report.txt"])
        try store.markPresenting(batch)
        try store.remove(Set(store.session.files.map(\.id)))
        try store.add([c])
        #expect(store.session.attempt?.files == attempt.files)
        #expect(batch.urls.allSatisfy(fixture.exists))

        #expect(try store.finish(attempt.id, as: .serviceEnded))
        #expect(store.session.phase == .ready)
        #expect(store.session.lastOutcome == .serviceEnded)
        #expect(store.session.files.count == 1)
        #expect(batch.urls.allSatisfy { !fixture.exists($0) })
        #expect([a, b, c].allSatisfy(fixture.exists))
    }

    @Test
    func missingFileAbortsBatchAndNeverTouchesOriginals() throws {
        let fixture = try Fixture()
        let store = try SessionStore(directory: fixture.store)
        let a = try fixture.makeFile("original.txt")
        let vanished = try fixture.makeFile("vanished.txt")
        try store.add([a, vanished])
        try FileManager.default.removeItem(at: vanished)
        let attempt = try #require(try store.beginShare())
        #expect(throws: FileVaultError.unavailable) { try store.vault.stage(attempt) }
        #expect(try store.preparationFailed(attempt.id))
        #expect(store.session.phase == .failed)
        #expect(store.session.files.count == 2)
        #expect(!fixture.exists(fixture.stage(attempt.id)))
        #expect(try Data(contentsOf: a) == Data("fixture".utf8))
    }

    @Test
    func bookmarkFollowsMovedOriginalAndReadsLatestContentsAfterReopen() throws {
        let fixture = try Fixture()
        let selected = try fixture.makeFile("original.txt")
        var store: SessionStore? = try SessionStore(directory: fixture.store)
        try #require(store).add([selected])
        store = nil

        let moved = fixture.root.appendingPathComponent("renamed.txt")
        try FileManager.default.moveItem(at: selected, to: moved)
        let updated = Data("edited in place".utf8)
        try updated.write(to: moved)
        let reopened = try SessionStore(directory: fixture.store)
        let attempt = try #require(try reopened.beginShare())
        let stage = try reopened.vault.stage(attempt)
        let selectedFile = try #require(reopened.session.files.first)
        let revealed = try reopened.vault.withOriginalURL(of: selectedFile) { $0 }
        let snapshot = try reopened.vault.shelfSnapshot(of: selectedFile)
        #expect(revealed.lastPathComponent == moved.lastPathComponent)
        #expect(stage.urls[0].lastPathComponent == moved.lastPathComponent)
        #expect(snapshot.url.lastPathComponent == moved.lastPathComponent)
        #expect(try Data(contentsOf: snapshot.url) == updated)
        #expect(try Data(contentsOf: stage.urls[0]) == updated)
        #expect(try Data(contentsOf: moved) == updated)
    }

    @Test
    func reusedPathCannotSilentlySubstituteAnotherFile() throws {
        let fixture = try Fixture()
        let first = try fixture.makeFile("first.txt")
        let selected = try fixture.makeFile("selected.txt")
        var previous: SessionStore? = try SessionStore(directory: fixture.store)
        try #require(previous).add([first, selected])
        previous = nil

        let moved = fixture.root.appendingPathComponent("moved.txt")
        try FileManager.default.moveItem(at: selected, to: moved)
        let replacement = Data("replacement".utf8)
        try replacement.write(to: selected)

        let store = try SessionStore(directory: fixture.store)
        let attempt = try #require(try store.beginShare())
        #expect(throws: FileVaultError.replacedFile) { try store.vault.stage(attempt) }
        #expect(try store.preparationFailed(attempt.id))
        #expect(!fixture.exists(fixture.stage(attempt.id)))
        #expect(store.session.files.count == 2)
        #expect(try Data(contentsOf: moved) == Data("fixture".utf8))
        #expect(try Data(contentsOf: selected) == replacement)

        let oldEntry = try #require(store.session.files.first { $0.name == "selected.txt" })
        #expect(throws: FileVaultError.replacedFile) {
            try store.vault.withOriginalURL(of: oldEntry) { _ in Issue.record("Unexpected replacement was revealed.") }
        }
        #expect(throws: FileVaultError.replacedFile) { try store.vault.shelfSnapshot(of: oldEntry) }
        try store.remove([oldEntry.id])
        #expect(try store.add([selected]).added == 1)
        let retry = try #require(try store.beginShare())
        let stage = try store.vault.stage(retry)
        #expect(try Data(contentsOf: stage.urls[1]) == replacement)
    }

    @Test
    func shelfSnapshotLivesThroughRemovalAndReleasesOnlyItsOwnCopy() throws {
        let fixture = try Fixture()
        let original = try fixture.makeFile("preview.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([original])
        let file = try #require(store.session.files.first)
        let attempt = try #require(try store.beginShare())
        let batch = try store.vault.stage(attempt)

        var snapshot: ShelfFileSnapshot? = try store.vault.shelfSnapshot(of: file)
        let previewURL = try #require(snapshot?.url)
        try store.remove([file.id])
        let edited = Data("edited in place".utf8)
        try edited.write(to: original)

        #expect(store.session.files.isEmpty)
        #expect(store.session.attempt?.id == attempt.id)
        #expect(try Data(contentsOf: previewURL) == Data("fixture".utf8))
        snapshot = nil
        #expect(!fixture.exists(previewURL))
        #expect(try Data(contentsOf: batch.urls[0]) == Data("fixture".utf8))
        #expect(try Data(contentsOf: original) == edited)
    }

    @Test(arguments: [false, true])
    func concurrentShelfAndShareCopiesRespectTheSameRootLimit(shareSecondFile: Bool) async throws {
        let fixture = try Fixture()
        let root = fixture.root.appendingPathComponent("staging", isDirectory: true)
        let firstVault = try FileVault(root: root, byteLimit: 36 * 1024 * 1024)
        let secondVault = try FileVault(root: root, byteLimit: 36 * 1024 * 1024)
        let contents = Data(repeating: 0x61, count: 24 * 1024 * 1024)
        let first = try fixture.makeFile("first.bin")
        let second = try fixture.makeFile("second.bin")
        try contents.write(to: first)
        try contents.write(to: second)
        let firstFile = try FileVault.reference(to: first)
        let secondFile = try FileVault.reference(to: second)
        let share = ShareAttempt(id: UUID(), files: [secondFile])

        enum Copy {
            case snapshot(ShelfFileSnapshot)
            case share(StagedBatch)
        }

        let preview = Task.detached { Result { Copy.snapshot(try firstVault.shelfSnapshot(of: firstFile)) } }
        let other = Task.detached {
            Result {
                if shareSecondFile { return Copy.share(try secondVault.stage(share)) }
                return Copy.snapshot(try secondVault.shelfSnapshot(of: secondFile))
            }
        }
        let results = await [preview.value, other.value]
        let successes = results.compactMap { try? $0.get() }
        #expect(successes.count == 1)
        for case .failure(let error) in results {
            #expect(error as? FileVaultError == .stagingFull)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { UUID(uuidString: $0) != nil }.count == 1)
        for copy in successes {
            switch copy {
            case .snapshot(let snapshot):
                #expect(try FileVault.metadata(snapshot.url).st_size == contents.count)
            case .share(let batch):
                #expect(try FileVault.metadata(batch.urls[0]).st_size == contents.count)
            }
        }
        secondVault.discard(share.id)
    }

    @Test
    func stagingLimitFailureReclaimsAnIncompleteBatch() throws {
        let fixture = try Fixture()
        let root = fixture.root.appendingPathComponent("staging", isDirectory: true)
        let vault = try FileVault(root: root, byteLimit: 36 * 1024 * 1024)
        let contents = Data(repeating: 0x62, count: 24 * 1024 * 1024)
        let originals = try [fixture.makeFile("first.bin"), fixture.makeFile("second.bin")]
        for url in originals { try contents.write(to: url) }
        let files = try originals.map { try FileVault.reference(to: $0) }
        let attempt = ShareAttempt(id: UUID(), files: files)

        #expect(throws: FileVaultError.stagingFull) { try vault.stage(attempt) }
        #expect(!fixture.exists(root.appendingPathComponent(attempt.id.uuidString)))
        let snapshot = try vault.shelfSnapshot(of: files[1])
        #expect(try FileVault.metadata(snapshot.url).st_size == contents.count)
    }

    @Test
    func cancelledCopyLeavesTheLockQueueBeforeTheOtherCopyFinishes() async throws {
        let fixture = try Fixture()
        let root = fixture.root.appendingPathComponent("staging", isDirectory: true)
        let vault = try FileVault(root: root)
        let file = try FileVault.reference(to: fixture.makeFile("original.txt"))
        let path = root.appendingPathComponent(".copy.lock").path
        let lock = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        try #require(lock >= 0)
        defer { close(lock) }
        try #require(flock(lock, LOCK_EX) == 0)
        let probe = open(path, O_RDWR | O_CLOEXEC)
        try #require(probe >= 0)
        defer { close(probe) }
        let waiting = Task.detached { try vault.shelfSnapshot(of: file) }
        try await Task.sleep(for: .milliseconds(100))
        waiting.cancel()
        // Release on timeout so the test can report if staging still blocks in flock.
        let watchdog = Task.detached {
            try await Task.sleep(for: .seconds(2))
            _ = flock(lock, LOCK_UN)
        }
        await #expect(throws: CancellationError.self) { try await waiting.value }
        watchdog.cancel()
        _ = await watchdog.result
        let stillHeld = flock(probe, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK
        #expect(stillHeld)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [".copy.lock"])
    }

    @Test
    func shelfExportPublishesOnlyACompleteCopyAndPreservesConflicts() async throws {
        let fixture = try Fixture()
        let source = try fixture.makeFile("original.txt")
        let existing = try fixture.makeFile("destination/existing.txt")
        let bytes = Data("existing file must survive".utf8)
        try bytes.write(to: existing)
        let directory = existing.deletingLastPathComponent()
        let destination = directory.appendingPathComponent("copy.txt")
        let cancelled = directory.appendingPathComponent("cancelled.txt")
        let file = try FileVault.reference(to: source)
        let vault = try FileVault(root: fixture.root.appendingPathComponent("staging", isDirectory: true))
        let snapshot = try vault.shelfSnapshot(of: file)

        #expect(throws: POSIXError(.EEXIST)) { try snapshot.export(to: existing) }
        #expect(try Data(contentsOf: existing) == bytes)
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            try snapshot.export(to: cancelled)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!fixture.exists(cancelled))

        try snapshot.export(to: destination)
        #expect(try Data(contentsOf: destination) == Data(contentsOf: source))
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)) == ["existing.txt", "copy.txt"])
    }

    @Test(arguments: [UInt32(0), UInt32(UF_HIDDEN)])
    func shelfCopiesPreserveAttributesAndKeepPrivatePermissions(flags: UInt32) throws {
        let fixture = try Fixture()
        let source = try fixture.makeFile("original.txt")
        let attribute = "com.flyjung.DynamicContinent.fixture"
        let value = Data("synthetic metadata".utf8)
        try #require(value.withUnsafeBytes {
            setxattr(source.path, attribute, $0.baseAddress, $0.count, 0, 0)
        } == 0)
        try #require(chflags(source.path, flags) == 0)
        try #require(chmod(source.path, 0o444) == 0)
        let file = try FileVault.reference(to: source)
        let vault = try FileVault(root: fixture.root.appendingPathComponent("staging", isDirectory: true))
        let snapshot = try vault.shelfSnapshot(of: file)
        let destination = fixture.root.appendingPathComponent("exported.txt")
        try snapshot.export(to: destination)

        let metadata = try FileVault.metadata(source)
        for (copy, permissions) in [(snapshot.url, 0o600), (destination, 0o400)] {
            let info = try FileVault.metadata(copy)
            #expect(info.st_flags == 0)
            #expect(info.st_mode & 0o777 == permissions)
            #expect(info.st_ino != metadata.st_ino)
            var stored = Data(count: value.count)
            let count = stored.withUnsafeMutableBytes {
                getxattr(copy.path, attribute, $0.baseAddress, $0.count, 0, 0)
            }
            #expect(count == value.count)
            #expect(stored == value)
            #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
        }
    }

    @Test(arguments: [0o755, 0o700, 0o4755])
    func executableShelfCopiesPreserveOnlySafeOwnerPermissions(originalMode: Int) throws {
        let fixture = try Fixture()
        let source = try fixture.makeFile("executable-fixture")
        let aclText = "!#acl 1\ngroup:ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C:everyone:12:allow:read\n"
        let acl = try #require(acl_from_text(aclText))
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        try #require(acl_set_file(source.path, ACL_TYPE_EXTENDED, acl) == 0)
        try #require(chmod(source.path, mode_t(originalMode)) == 0)
        let file = try FileVault.reference(to: source)
        let vault = try FileVault(root: fixture.root.appendingPathComponent("staging", isDirectory: true))
        let snapshot = try vault.shelfSnapshot(of: file)
        let clipboard = try vault.shelfClipboardCopy(of: file)
        let destination = fixture.root.appendingPathComponent("exported-fixture")
        try snapshot.export(to: destination)

        #expect(try FileVault.metadata(source).st_mode & 0o7777 == originalMode)
        #expect(try FileVault.metadata(snapshot.url).st_mode & 0o7777 == 0o600)
        for copy in [clipboard.url, destination] {
            #expect(try FileVault.metadata(copy).st_mode & 0o7777 == 0o700)
            #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
        }
        for copy in [snapshot.url, clipboard.url, destination] {
            if let copiedACL = acl_get_file(copy.path, ACL_TYPE_EXTENDED) {
                defer { acl_free(UnsafeMutableRawPointer(copiedACL)) }
                var entry: acl_entry_t?
                #expect(acl_get_entry(copiedACL, Int32(ACL_FIRST_ENTRY.rawValue), &entry) != 0)
            } else {
                #expect(errno == ENOENT)
            }
        }
    }

    @Test(.enabled(if: geteuid() != 0))
    func revokedReadAccessAbortsWholeBatchAndCanRecover() throws {
        let fixture = try Fixture()
        let first = try fixture.makeFile("first.txt")
        let restricted = try fixture.makeFile("restricted.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([first, restricted])
        let mode = try FileVault.metadata(restricted).st_mode & 0o777
        defer { _ = chmod(restricted.path, mode) }
        try #require(chmod(restricted.path, 0) == 0)
        let attempt = try #require(try store.beginShare())
        #expect(throws: FileVaultError.unavailable) { try store.vault.stage(attempt) }
        #expect(try store.preparationFailed(attempt.id))
        #expect(!fixture.exists(fixture.stage(attempt.id)))
        #expect(store.session.files.count == 2)
        try #require(chmod(restricted.path, mode) == 0)
        let retry = try #require(try store.beginShare())
        let stage = try store.vault.stage(retry)
        #expect(try stage.urls.map { try Data(contentsOf: $0) } == [first, restricted].map { try Data(contentsOf: $0) })
    }

    @Test
    func interruptedPreparationDiscardsCopiesButInterruptedSharingRetainsThem() throws {
        let fixture = try Fixture()
        var store: SessionStore? = try SessionStore(directory: fixture.store)
        try #require(store).add([fixture.makeFile("original.txt")])
        let preparing = try #require(try store?.beginShare())
        let stage = try #require(store).vault.stage(preparing)
        store = nil

        store = try SessionStore(directory: fixture.store)
        #expect(store?.session.phase == .outcomeUnknown)
        #expect(!fixture.exists(stage.urls[0]))
        let presented = try #require(try store?.beginShare())
        let batch = try #require(store).vault.stage(presented)
        try store?.markPresenting(batch)
        store = nil

        store = try SessionStore(directory: fixture.store)
        #expect(store?.session.phase == .outcomeUnknown)
        #expect(store?.canPurgePreviousStages == true)
        #expect(fixture.exists(batch.urls[0]))
        #expect(store?.session.attempt == nil)
    }

    @Test
    func explicitPurgePreservesCurrentRunStagesAndLateCallbackLeavesNewerStateIntact() throws {
        let fixture = try Fixture()
        var store: SessionStore? = try SessionStore(directory: fixture.store)
        try #require(store).add([fixture.makeFile("original.txt")])
        let earlier = try makeUnknown(try #require(store))
        #expect(store?.canPurgePreviousStages == false)
        store = nil

        let recovered = try SessionStore(directory: fixture.store)
        let current = try makeUnknown(recovered)
        let expected = recovered.session
        #expect(recovered.canPurgePreviousStages)
        try recovered.purgePreviousStages()
        #expect(!fixture.exists(earlier.urls[0]))
        #expect(fixture.exists(current.urls[0]))
        #expect(recovered.session == expected)
        #expect(!recovered.canPurgePreviousStages)

        let next = try #require(try recovered.beginShare())
        let stagedNext = try recovered.vault.stage(next)
        try recovered.markPresenting(stagedNext)
        let presenting = recovered.session
        #expect(try recovered.finish(current.attemptID, as: .serviceEnded))
        #expect(recovered.session == presenting)
        #expect(!fixture.exists(current.urls[0]))
        #expect(fixture.exists(stagedNext.urls[0]))
    }

    @Test
    func expiredStageIsPrunedOnColdRecovery() throws {
        let fixture = try Fixture()
        let start = Date(timeIntervalSince1970: 1_000_000)
        var store: SessionStore? = try SessionStore(directory: fixture.store, clock: { start })
        try #require(store).add([fixture.makeFile("original.txt")])
        let old = try makeUnknown(try #require(store))
        store = nil

        store = try SessionStore(directory: fixture.store, clock: { start.addingTimeInterval(6 * 86_400) })
        #expect(fixture.exists(old.urls[0]))
        let newer = try makeUnknown(try #require(store))
        store = nil

        let recovered = try SessionStore(directory: fixture.store, clock: { start.addingTimeInterval(7 * 86_400) })
        #expect(!fixture.exists(old.urls[0]))
        #expect(fixture.exists(newer.urls[0]))
        #expect(recovered.canPurgePreviousStages)
    }

    @Test
    func stagingRejectsSymlinkDirectoriesAndDoesNotDeleteTheirTargets() throws {
        let fixture = try Fixture()
        let original = try fixture.makeFile("external/original.txt")
        var store: SessionStore? = try SessionStore(directory: fixture.store)
        try #require(store).add([original])
        let attempt = try #require(try store?.beginShare())
        let stage = fixture.stage(attempt.id)
        try FileManager.default.createSymbolicLink(
            at: stage, withDestinationURL: original.deletingLastPathComponent()
        )
        #expect(throws: FileVaultError.stagingUnavailable) { try #require(store).vault.stage(attempt) }
        store = nil
        _ = try SessionStore(directory: fixture.store)
        #expect(fixture.exists(stage))
        #expect(try Data(contentsOf: original) == Data("fixture".utf8))
    }

    @Test
    func dropStagesOnlyThisSelectionAndLeavesTheDraftAndItsPriorResultIntact() throws {
        let fixture = try Fixture()
        let first = try fixture.makeFile("prior-only.txt")
        let selectedAgain = try fixture.makeFile("selected-again.txt")
        let newFile = try fixture.makeFile("new-drop.txt")
        let store = try SessionStore(directory: fixture.store)
        try store.add([first, selectedAgain])
        let prior = try #require(try store.beginShare())
        let priorBatch = try store.vault.stage(prior)
        try store.markPresenting(priorBatch)
        try store.finish(prior.id, as: .cancelled)
        let unchangedDraft = store.session

        let drop = try store.beginDrop([selectedAgain, newFile])
        #expect(store.session == unchangedDraft)
        #expect(try store.beginShare() == nil)
        #expect(throws: DroppedShareError.alreadySharing) { try store.beginDrop([first]) }
        let batch = try store.vault.stage(drop)
        #expect(batch.urls.map(\.lastPathComponent) == ["selected-again.txt", "new-drop.txt"])
        #expect(try store.markPresenting(batch))
        #expect(try store.markWillShare(drop.id))
        #expect(try store.finish(drop.id, as: .serviceEnded))

        #expect(store.session == unchangedDraft)
        #expect(store.lastDropOutcome == .serviceEnded)
        #expect(!store.isSharing)
        #expect(!fixture.exists(fixture.stage(drop.id)))
        #expect([first, selectedAgain, newFile].allSatisfy(fixture.exists))
        let data = try String(contentsOf: fixture.store.appendingPathComponent("session.json"), encoding: .utf8)
        #expect(!data.contains("new-drop.txt"))
    }

    @Test
    func externalIntakeRemainsIndependentWhileADropIsBeingPrepared() throws {
        let fixture = try Fixture()
        let external = try fixture.makeFile("external-input.txt")
        let selected = try fixture.makeFile("selected.txt")
        let store = try SessionStore(directory: fixture.store)
        let drop = try store.beginDrop([selected])
        try store.add([external])
        #expect(store.isSharing)
        let externalDraft = store.session
        let batch = try store.vault.stage(drop)
        #expect(batch.urls.map(\.lastPathComponent) == ["selected.txt"])

        try store.markPresenting(batch)
        #expect(try store.finish(drop.id, as: .cancelled))
        #expect(store.session == externalDraft)
        #expect(store.session.files.map(\.name) == ["external-input.txt"])
    }

    @Test
    func emptyDuplicateAndMixedInvalidDropsDoNotReserveOrChangeTheDraft() throws {
        let fixture = try Fixture()
        let valid = try fixture.makeFile("valid.txt")
        let hardLink = fixture.root.appendingPathComponent("alias-of-valid.txt")
        try FileManager.default.linkItem(at: valid, to: hardLink)
        let store = try SessionStore(directory: fixture.store)
        try store.add([valid])
        let unchangedDraft = store.session

        #expect(throws: DroppedShareError.empty) { try store.beginDrop([]) }
        #expect(throws: DroppedShareError.duplicateFile) { try store.beginDrop([valid, valid]) }
        #expect(throws: DroppedShareError.duplicateFile) { try store.beginDrop([valid, hardLink]) }
        #expect(throws: FileVaultError.unsupportedFile) { try store.beginDrop([valid, fixture.root]) }
        #expect(store.session == unchangedDraft)
        #expect(!store.isSharing)

        let normal = try #require(try store.beginShare())
        #expect(throws: DroppedShareError.alreadySharing) { try store.beginDrop([valid]) }
        #expect(store.session.attempt?.id == normal.id)
    }

    @Test
    func fileLostAfterDropIntakeDiscardsPartialStagingInBackground() async throws {
        let fixture = try Fixture()
        let valid = try fixture.makeFile("valid.txt")
        let lost = try fixture.makeFile("lost.txt")
        let store = try SessionStore(directory: fixture.store)
        let unchangedDraft = store.session
        let drop = try store.beginDrop([valid, lost])
        try FileManager.default.removeItem(at: lost)

        let vault = store.vault
        let task = Task.detached { try vault.stage(drop) }
        await #expect(throws: FileVaultError.unavailable) { try await task.value }
        #expect(try store.preparationFailed(drop.id))
        #expect(store.session == unchangedDraft)
        #expect(store.lastDropOutcome == .failed)
        #expect(!fixture.exists(fixture.stage(drop.id)))
        #expect(fixture.exists(valid))

        let nextOnly = try fixture.makeFile("next-only.txt")
        let next = try store.beginDrop([nextOnly])
        let newBatch = try store.vault.stage(next)
        #expect(newBatch.urls.map(\.lastPathComponent) == ["next-only.txt"])
        try store.markPresenting(newBatch)
        #expect(try store.finish(next.id, as: .cancelled))
        #expect(store.lastDropOutcome == .cancelled)
        #expect(!fixture.exists(fixture.stage(next.id)))
    }

    @Test
    func interruptedDropRetainsOnlyCopiesThatMayBeInUseAndRestoresTheDraft() throws {
        let fixture = try Fixture()
        let earlier = try fixture.makeFile("existing-draft.txt")
        let selected = try fixture.makeFile("drop.txt")
        var store: SessionStore? = try SessionStore(directory: fixture.store)
        try store?.add([earlier])
        let expected = try #require(store?.session)
        let preparing = try #require(try store?.beginDrop([selected]))
        let first = try #require(store).vault.stage(preparing)
        store = nil

        store = try SessionStore(directory: fixture.store)
        #expect(store?.recoveredInterruptedDrop == true)
        #expect(store?.lastDropOutcome == .unknown)
        #expect(store?.session == expected)
        #expect(!fixture.exists(first.urls[0]))
        let presenting = try #require(try store?.beginDrop([selected]))
        let second = try #require(store).vault.stage(presenting)
        try store?.markPresenting(second)
        store = nil

        store = try SessionStore(directory: fixture.store)
        #expect(store?.recoveredInterruptedDrop == true)
        #expect(store?.lastDropOutcome == .unknown)
        #expect(store?.session == expected)
        #expect(store?.isSharing == false)
        #expect(store?.canPurgePreviousStages == true)
        #expect(fixture.exists(second.urls[0]))
        try store?.purgePreviousStages()
        #expect(!fixture.exists(second.urls[0]))
        #expect(fixture.exists(selected))
    }

    @Test
    func timedOutDropCallbackCanOnlyCleanItsOwnFilesDuringTheNextDrop() throws {
        let fixture = try Fixture()
        let first = try fixture.makeFile("first.txt")
        let second = try fixture.makeFile("second.txt")
        let store = try SessionStore(directory: fixture.store)
        let drop = try store.beginDrop([first])
        let batch = try store.vault.stage(drop)
        try store.markPresenting(batch)
        #expect(try store.finish(drop.id, as: .unknown))
        #expect(fixture.exists(batch.urls[0]))

        let next = try store.beginDrop([second])
        let nextBatch = try store.vault.stage(next)
        try store.markPresenting(nextBatch)
        #expect(try store.finish(drop.id, as: .serviceEnded))
        #expect(try !store.finish(drop.id, as: .serviceEnded))
        #expect(store.lastDropOutcome == nil)
        #expect(store.droppedAttemptID == next.id)
        #expect(!fixture.exists(batch.urls[0]))
        #expect(fixture.exists(nextBatch.urls[0]))
    }

    private func syntheticService() -> NSSharingService {
        NSSharingService(title: "Test", image: NSImage(size: .init(width: 1, height: 1)), alternateImage: nil) {}
    }

    private func makeUnknown(_ store: SessionStore) throws -> StagedBatch {
        let attempt = try #require(try store.beginShare())
        let batch = try store.vault.stage(attempt)
        try store.markPresenting(batch)
        #expect(try store.finish(attempt.id, as: .unknown))
        return batch
    }

    private func linkURL(_ session: ShareSession, action: String = "share") -> URL {
        URL(string: "dynamiccontinent://session/\(session.id)?action=\(action)&revision=\(session.revision)")!
    }
}

private final class Fixture {
    let root: URL
    var store: URL { root.appendingPathComponent("state", isDirectory: true) }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func makeFile(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: url)
        return url
    }

    func stage(_ id: UUID) -> URL {
        store.appendingPathComponent("Staging", isDirectory: true).appendingPathComponent(id.uuidString)
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
