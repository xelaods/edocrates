import Foundation

final class Stub: URLProtocol {
    static var responses: [String] = []
    static var calls: [String] = []
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest {request}
    override func startLoading() {
        guard !Self.responses.isEmpty else { fatalError("Unexpected request") }
        Self.calls.append(request.url!.path)
        let data = Data(Self.responses.removeFirst().utf8)
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
@main struct Check {
    @MainActor static func main() async throws {
        let valid = #"{"userid":42,"fullname":"Test"}"#
        let invalid = #"{"exception":"webservice_access_exception","errorcode":"invalidtoken","message":"Invalid token"}"#
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let account = Account(enableWebSession:false,network:URLSession(configuration:config))
        Stub.responses = [#"{"token":"fixture"}"#, valid, invalid, valid, "[]"]
        try await account.login("fixture","fixture")
        _ = try await account.call("core_calendar_get_action_events_by_timesort")
        precondition(account.signedIn && Stub.responses.isEmpty)
        Stub.responses = [invalid, valid, invalid]
        do { _ = try await account.call("core_calendar_get_calendar_upcoming_view"); fatalError("Expected tab error") } catch {}
        precondition(account.signedIn && Stub.responses.isEmpty)
        Stub.responses = [invalid, valid]
        do { _ = try await account.call("mod_assign_save_submission"); fatalError("Unexpected success") } catch {}
        precondition(account.signedIn && Stub.responses.isEmpty)
        Stub.responses = [invalid,invalid,#"{"token":"renewed"}"#,"[]"]
        _ = try await account.call("core_enrol_get_users_courses")
        precondition(account.signedIn && !account.reconnectNeeded && Stub.responses.isEmpty)
        Stub.responses = [invalid,invalid,#"{"token":"renewed-again"}"#]
        do { _ = try await account.call("mod_assign_save_submission"); fatalError("Repeated write") } catch {}
        precondition(account.signedIn && Stub.responses.isEmpty)
        account.logout()
        Stub.responses = [#"{"token":"fixture"}"#, valid, invalid, invalid]
        try await account.login("fixture","fixture",keepForSession:false)
        do { _ = try await account.call("core_enrol_get_users_courses"); fatalError("Expected reconnect prompt") } catch {}
        precondition(account.signedIn && account.reconnectNeeded && Stub.responses.isEmpty)
        account.logout()
        print("Session regression checks passed")
    }
}
