import AppKit
import Foundation
import CryptoKit

@main struct AppDistributionChecks {
    actor Fixture {
        var release: (Data,Int)
        var requests = [URLRequest]()
        var activityStatus = 204
        var holdActivity = false
        var pendingActivity: CheckedContinuation<Void, Never>?
        func setActivityStatus(_ code: Int) { activityStatus = code }
        func suspendActivity() { holdActivity = true }
        func resumeActivity() {
            holdActivity = false
            pendingActivity?.resume()
            pendingActivity = nil
        }
        init(_ data: Data) { release = (data,200) }
        func respond(_ data: Data, status: Int) { release = (data,status) }
        func call(_ r: URLRequest, _ limit: Int) async -> (Data,HTTPURLResponse) {
            requests.append(r)
            let activity = r.url == AppDistributionAPI.activityURL
            if activity && holdActivity {
                await withCheckedContinuation { pendingActivity = $0 }
            }
            let (data,code) = activity ? (Data(),activityStatus) : release
            return (data, HTTPURLResponse(url: r.url!,statusCode: code,httpVersion: nil,headerFields: nil)!)
        }
        func count(_ url: URL) -> Int { requests.filter { $0.url == url }.count }
        func manifestRequests() -> [URLRequest] { requests.filter { $0.url == AppDistributionAPI.manifestURL } }
        func bodies() -> [[String:String]] {
            requests.compactMap { r in
                guard let body = r.httpBody else { return nil }
                return try? JSONDecoder().decode([String:String].self, from:body)
            }
        }
    }
    @MainActor static func main() async throws {
        let signer = Curve25519.Signing.PrivateKey()
        let publicKey = signer.publicKey.rawRepresentation
        func envelope(_ fields: [String:Any]) throws -> Data {
            let raw = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
            return try JSONEncoder().encode(["payload":raw.base64EncodedString(),"signature":try signer.signature(for:raw).base64EncodedString()])
        }
        let fields: [String:Any] = ["schema":1, "version":"0.3.8","build":12,"minimumSystemVersion":"27.2",
                                  "packagePath":"/releases/dynamic-continent/Dynamic-Continent-0.3.8.zip",
                                  "sha256":AppDistributionAPI.digest(Data([1,2,3]))]
        let data = try envelope(fields)
        let verified = try AppDistributionAPI.verify(data,key:publicKey)
        precondition(verified.version == "0.3.8")
        precondition((try? AppDistributionAPI.verify(data)) == nil)
        for (name,value) in [("packagePath","/releases/other.zip"),("sha256","short"),("version","v.8")] {
            var invalid = fields; invalid[name]=value
            let bad = try envelope(invalid)
            precondition((try? AppDistributionAPI.verify(bad,key: publicKey)) == nil)
        }
        precondition(!AppDistributionAPI.isCompatible(verified, with: .init(majorVersion:27,minorVersion:1,patchVersion:9)))
        let content = try await AppDistributionAPI.download(verified) { request, limit in
            precondition(request.url?.host == "apps.flyjung.kr" && request.url?.path == verified.packagePath && limit > 1024)
            return (Data([1,2,3]), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        precondition(content == Data([1,2,3]))
        do {
            _ = try await AppDistributionAPI.download(verified) { request, _ in
                (Data([1,2,0]), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            fatalError("Mismatched archive was accepted")
        } catch DistributionError.authentication {}
        print("PASS archive retrieval uses the fixed release origin and checks its digest before publishing any file")
        let suite = "kr.flyjung.DynamicContinent.test.update." + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        // Simulate a prior version's explicitly saved preference.
        prefs.set(false, forKey: AppDistribution.statisticsKey)
        let fixture = Fixture(data)
        var date = Date(timeIntervalSince1970: 1_790_000_000), offers = [SignedAppRelease]()
        let client = AppDistribution(defaults:prefs, now:{date}, verificationKey:publicKey,
                                     installedBuild:11, installedVersion:"0.3.7",system:.init(majorVersion:27,minorVersion:2,patchVersion:0),
                                     fetch: { r, limit in await fixture.call(r,limit) }, offer: { offers.append($0) })
        func settle() async throws {
            for _ in 0..<100 {
                if !client.checking { return }
                try await Task.sleep(for:.milliseconds(10))
            }
            fatalError("Update did not finish")
        }
        client.tick(); try await settle()
        client.tick(); try await settle()
        let initial = await fixture.count(AppDistributionAPI.manifestURL)
        let optedOutReports = await fixture.count(AppDistributionAPI.activityURL)
        precondition(initial == 1 && optedOutReports == 0 && offers == [verified])
        precondition(client.versionLabel.contains("0.3.7") && client.lastCheck == date)
        precondition(client.status.contains("0.3.7") && client.status.contains(verified.version))
        client.check(manual:true); try await settle()
        precondition(offers.count == 2)
        prefs.set(false,forKey:AppDistribution.automaticKey)
        date.addTimeInterval(86400); client.tick(); try await settle()
        let checks = await fixture.count(AppDistributionAPI.manifestURL)
        precondition(checks == 2)
        var old = fields; old["build"] = 10
        await fixture.respond(try envelope(old),status:200)
        client.check(manual:true); try await settle()
        precondition(offers.count == 2 && client.status == DCText("업데이트를 확인할 수 없습니다. 잠시 후 다시 시도하세요."))
        await fixture.respond(Data(),status:204)
        client.check(manual:true); try await settle()
        precondition(client.status.contains("0.3.7"))
        let optedOutChecks = await fixture.manifestRequests()
        precondition(optedOutChecks.count == 4)
        for request in optedOutChecks {
            precondition(request.httpMethod == "GET" && request.url?.query == nil && request.httpBody == nil)
            precondition(request.allHTTPHeaderFields?.isEmpty != false)
        }
        client.setStatistics(true)
        for _ in 0..<100 where !prefs.bool(forKey:"distributionInstallAcknowledged") { try await Task.sleep(for:.milliseconds(5)) }
        client.tick()
        date.addTimeInterval(86400)
        client.tick()
        for _ in 0..<100 where prefs.string(forKey:"distributionActivityDay") != AppDistributionAPI.day(date) { try await Task.sleep(for:.milliseconds(5)) }
        let payloads = await fixture.bodies()
        precondition(payloads.count == 2 && payloads[0].count == 3 && payloads[1].count == 2)
        precondition(payloads[0]["install"] != nil && payloads[1]["install"] == nil)
        precondition(payloads[0]["activity"] != payloads[1]["activity"] && payloads[0]["activity"] != payloads[0]["install"])
        client.setStatistics(false)
        precondition(prefs.data(forKey:"distributionActivitySecret") == nil)
        date.addTimeInterval(86400); client.tick()
        let ended = await fixture.count(AppDistributionAPI.activityURL)
        precondition(ended == 2)
        await fixture.setActivityStatus(429)
        client.setStatistics(true)
        for _ in 0..<100 where await fixture.count(AppDistributionAPI.activityURL) < 3 { try await Task.sleep(for:.milliseconds(5)) }
        date.addTimeInterval(3601)
        client.tick()
        client.setStatistics(false); client.setStatistics(true)
        client.tick()
        let attemptsAfterThrottle = await fixture.count(AppDistributionAPI.activityURL)
        precondition(attemptsAfterThrottle == 3)
        client.setStatistics(false)
        print("PASS failed submission and consent changes cannot cause another attempt on the same UTC date")
        let newSuite = suite + ".default"
        let fresh = UserDefaults(suiteName: newSuite)!
        defer { fresh.removePersistentDomain(forName: newSuite) }
        let freshFixture = Fixture(data)
        await freshFixture.suspendActivity()
        let defaultClient = AppDistribution(defaults:fresh, now:{date}, verificationKey:publicKey,
            installedBuild:12, fetch: { request, limit in await freshFixture.call(request, limit) })
        defaultClient.tick()
        for _ in 0..<100 where await freshFixture.count(AppDistributionAPI.activityURL) == 0 {
            try await Task.sleep(for:.milliseconds(5))
        }
        let pending = await freshFixture.bodies()
        precondition(pending.count == 1 && pending[0]["install"] != nil && pending[0]["activity"] != nil)
        precondition(fresh.object(forKey: AppDistribution.statisticsKey) as? Bool == true)
        defaultClient.setStatistics(false)
        precondition(fresh.data(forKey:"distributionActivitySecret") == nil)
        await freshFixture.resumeActivity()
        try await Task.sleep(for:.milliseconds(10))
        precondition(!fresh.bool(forKey:"distributionInstallAcknowledged"))
        precondition(fresh.string(forKey:"distributionActivityDay") == nil)
        precondition(fresh.object(forKey: AppDistribution.statisticsKey) as? Bool == false)
        defaultClient.setStatistics(true)
        defaultClient.tick()
        try await Task.sleep(for:.milliseconds(10))
        let afterCancellation = await freshFixture.count(AppDistributionAPI.activityURL)
        precondition(afterCancellation == 1)
        for (marker, value, saved) in [
            ("distributionLastCheck", date as Any, nil as Bool?),
            (AppDistribution.automaticKey, false as Any, nil),
            ("distributionLastCheck", date as Any, true)
        ] {
            let legacySuite = suite + ".legacy." + UUID().uuidString
            let legacy = UserDefaults(suiteName: legacySuite)!
            defer { legacy.removePersistentDomain(forName: legacySuite) }
            legacy.set(value, forKey: marker)
            if let saved { legacy.set(saved, forKey: AppDistribution.statisticsKey) }
            _ = AppDistribution(defaults: legacy)
            precondition(legacy.object(forKey: AppDistribution.statisticsKey) as? Bool == (saved ?? false))
            legacy.removeObject(forKey: marker)
            _ = AppDistribution(defaults: legacy)
            precondition(legacy.object(forKey: AppDistribution.statisticsKey) as? Bool == (saved ?? false))
        }
        // The helper that relaunched this app stays registered while the app runs; a launch that
        // prefers a running instance would go to it and start nothing (-600).
        let launch = AppDistribution.updaterLaunchConfiguration()
        precondition(launch.createsNewApplicationInstance && !launch.activates && !launch.addsToRecentItems && !launch.promptsUserIfNeeded)
        print("PASS signed release, pinned signer, constrained archive path and digest, platform minimum and anti-rollback")
        print("PASS the updater is started as a new instance, never handed to an earlier updater's record")
        print("PASS update checks stay independent of statistics, with an unmarked GET, daily interval, separate automatic toggle and on-demand checks")
        print("PASS first installation defaults to sharing, legacy default-off and saved choices persist, and withdrawal prevents a stale response from acknowledging activity")
    }
}
