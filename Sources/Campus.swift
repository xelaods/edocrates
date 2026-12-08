import SwiftUI
import WebKit
import QuickLook
import Security
import UniformTypeIdentifiers

let orange = Color(red: 249/255, green: 128/255, blue: 18/255)
let ocean = Color(red: 25/255, green: 72/255, blue: 102/255)
let ink = Color(white: 40/255)
let host = "edocrates.edogawa-u.ac.jp"
typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String { self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? "" }
    func items(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
    func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
}
func readable(_ html: String) -> String {
    html.replacingOccurrences(of: "(?i)<(?:br\\s*/?|/p|/div|/li)>", with: "\n", options:.regularExpression)
        .replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
        .replacingOccurrences(of:"&nbsp;",with:" ").replacingOccurrences(of:"&lt;",with:"<").replacingOccurrences(of:"&gt;",with:">").replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&#39;",with:"'").replacingOccurrences(of:"&amp;",with:"&").trimmingCharacters(in:.whitespacesAndNewlines)
}
struct Problem: LocalizedError { let message:String; var errorDescription:String? { message } }
struct ServiceFailure: LocalizedError {
    let code: String
    let message: String
    var errorDescription: String? { message }
}
final class CampusTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,task: URLSessionTask,willPerformHTTPRedirection response: HTTPURLResponse,newRequest request: URLRequest,completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor final class WebsiteSession: NSObject, WKNavigationDelegate {
    private let web = WKWebView()
    private var navigation: CheckedContinuation<Void, Error>?
    private var ready = false
    override init() { super.init(); web.navigationDelegate = self }
    private func load(_ request:URLRequest) async throws {
        guard navigation == nil else {throw Problem(message:"大学に接続中です。少し待って再読み込みしてください。")}
        try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
            navigation=continuation;web.load(request)
        }
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {self.navigation?.resume();self.navigation=nil}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){self.navigation?.resume(throwing:error);self.navigation=nil}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){self.navigation?.resume(throwing:error);self.navigation=nil}
    func login(_ user:String,_ password:String) async throws {
        ready=false
        let url=URL(string:"https://"+host+"/login/index.php")!
        try await load(URLRequest(url:url))
        let hidden=try await web.callAsyncJavaScript(#"""
            const f=document.querySelector('form input[type=password]')?.form;
            if(!f)throw Error('ログインフォームがありません');
            const result={};
            for(const e of f.elements)if(e.type==='hidden'&&e.name)result[e.name]=e.value;
            return result;
        """#,arguments:[:],in:nil,contentWorld:.page) as? [String:String] ?? [:]
        var fields=hidden;fields["username"]=user;fields["password"]=password
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var req=URLRequest(url:url);req.httpMethod="POST";req.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        req.httpBody=Data(fields.map{($0.key.addingPercentEncoding(withAllowedCharacters:allowed) ?? "")+"="+($0.value.addingPercentEncoding(withAllowedCharacters:allowed) ?? "")}.joined(separator:"&").utf8)
        try await load(req)
        let logged=try await web.callAsyncJavaScript("return !!window.M?.cfg?.sesskey && !document.querySelector('input[type=password]') && !document.body.classList.contains('notloggedin');",arguments:[:],in:nil,contentWorld:.page) as? Bool ?? false
        guard logged else {throw Problem(message:"大学のWebログインを確認できませんでした。")}
        ready=true
    }
    func call(_ fn:String,_ args:[String:String]) async throws -> Any {
        guard ready else {throw Problem(message:"大学への接続を更新してください。")}
        let value=try await web.callAsyncJavaScript(#"""
            const values={};
            for(const [key,value] of Object.entries(parameters)){
                const parts=key.match(/[^\[\]]+/g)||[];
                let current=values;
                for(let i=0;i<parts.length;i++){
                    const part=parts[i];
                    if(i===parts.length-1)current[part]=value;
                    else current=current[part]??=(/^\d+$/.test(parts[i+1])?[]:{});
                }
            }
            const response=await fetch('/lib/ajax/service.php?sesskey='+encodeURIComponent(M.cfg.sesskey),{
                method:'POST',headers:{'Content-Type':'application/json'},
                body:JSON.stringify([{index:0,methodname:method,args:values}])
            });
            const data=await response.json();
            if(!Array.isArray(data)||!data[0])throw Error('大学からの応答を確認できません');
            return data[0];
        """#,arguments:["method":fn,"parameters":args],in:nil,contentWorld:.page) as? Object ?? [:]
        if value["error"] as? Bool == true {
            let e=value.object("exception")
            throw ServiceFailure(code:e.str("errorcode"),message:e.str("message"))
        }
        guard let result=value["data"] else {throw Problem(message:"大学からデータが返りませんでした。")}
        return result
    }
    func clear(){ready=false;web.loadHTMLString("",baseURL:nil)}
}

@MainActor final class Account: ObservableObject {
    @Published var person:Object = [:]
    @Published var restoring = true
    @Published var problem = ""
    @Published var signedIn = false
    private let key:Object = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"jp.xelaods.edocrates.session",kSecAttrAccount as String:"current"]
    let network: URLSession
    @Published var reconnectNeeded = false
    private var credential: (user:String,password:String)?
    private var renewal: Task<String,Error>?
    private var sessionID = UUID()
    private let enableWebSession:Bool
    init(enableWebSession:Bool = true, network: URLSession = URLSession(configuration:.ephemeral,delegate:CampusTransport(),delegateQueue:nil)) { self.network = network; self.enableWebSession=enableWebSession }
    @Published var functions:Set<String> = []
    private lazy var website=WebsiteSession()
    private var token = ""
    func restore() async {
        defer { restoring = false }
        var query = key; query[kSecReturnData as String] = true
        var result:CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&result) == errSecSuccess, let data = result as? Data, let saved = String(data:data,encoding:.utf8) else {return}
        token = saved
        do { try await identify() } catch { problem = error.localizedDescription }
    }
    func identify() async throws {
        let info = try await call("core_webservice_get_site_info") as? Object ?? [:]
        guard !info.str("userid").isEmpty else {throw Problem(message:"アカウント情報を取得できませんでした。")}
        functions=Set(info.items("functions").map{$0.str("name")}); person = info; signedIn = true; problem = ""
    }
    func login(_ user:String,_ password:String, keepForSession:Bool = true) async throws {
        let response = try await post("login/token.php",["username":user.trimmingCharacters(in:.whitespacesAndNewlines),"password":password,"service":"moodle_mobile_app"]) as? Object
        guard let value=response?["token"] as? String,!value.isEmpty else {throw Problem(message:"大学からログイン情報が返りませんでした。")}
        renewal?.cancel(); renewal=nil; credential=nil; sessionID=UUID(); token=value
        try await identify()
        if enableWebSession {try? await website.login(user,password)}
        credential = keepForSession ? (user,password) : nil
        reconnectNeeded=false
        saveToken(value)
    }
    private func saveToken(_ value:String) {
        var record=key; record[kSecValueData as String]=Data(value.utf8); record[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemDelete(key as CFDictionary); SecItemAdd(record as CFDictionary,nil)
    }
    func logout(){if enableWebSession {website.clear()};renewal?.cancel(); renewal=nil; credential=nil; reconnectNeeded=false; sessionID=UUID(); SecItemDelete(key as CFDictionary); token=""; person=[:]; signedIn=false; problem=""}
    func post(_ path:String,_ values:[String:String]) async throws -> Any {
        guard let url=URL(string:"https://"+host+"/"+path) else {throw URLError(.badURL)}
        var request=URLRequest(url:url); request.httpMethod="POST"; request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        request.httpBody=Data(values.map{ ($0.key.addingPercentEncoding(withAllowedCharacters:allowed) ?? "")+"="+($0.value.addingPercentEncoding(withAllowedCharacters:allowed) ?? "") }.joined(separator:"&").utf8)
        let (data,response)=try await network.data(for:request)
        guard let http=response as? HTTPURLResponse,200..<300 ~= http.statusCode else {throw Problem(message:"大学サーバーに接続できませんでした。")}
        guard let json=try? JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) else {throw Problem(message:"大学サーバーからアプリ用の応答を取得できませんでした。")}
        if let o=json as? Object, o["exception"] != nil || o["error"] != nil {
            throw ServiceFailure(code:o.str("errorcode"),message:readable(o.str("message").isEmpty ? o.str("error") : o.str("message")))
        }
        return json
    }
    func call(_ fn:String,_ args:[String:String]=[:]) async throws -> Any {
        guard !token.isEmpty else {throw Problem(message:"再ログインしてください。")}
        if !functions.isEmpty && !functions.contains(fn) { return try await website.call(fn,args) }
        let session = sessionID
        let parameters = args.merging(["wsfunction":fn,"wstoken":token,"moodlewsrestformat":"json"]){_,v in v}
        let endpoint = "webservice/rest/server.php"
        do {
            let value = try await post(endpoint, parameters)
            guard sessionID == session else { throw CancellationError() }
            return value
        } catch let failure as ServiceFailure where ["invalidtoken","accessexception","servicenotavailable"].contains(failure.code) {
            if enableWebSession, signedIn,let value=try? await website.call(fn,args){return value}
            guard sessionID == session, !Task.isCancelled else { throw CancellationError() }
            if fn != "core_webservice_get_site_info" {
                do {
                    let info = try await post(endpoint, ["wsfunction":"core_webservice_get_site_info","wstoken":token,"moodlewsrestformat":"json"]) as? Object
                    guard sessionID == session, !Task.isCancelled else { throw CancellationError() }
                    guard info?.str("userid") == person.str("userid"), !person.str("userid").isEmpty else { throw Problem(message:"大学側でアカウントを確認できませんでした。再読み込みしてください。") }
                    if fn.contains("_get_") || fn == "core_course_search_courses" {
                        return try await retryRead(endpoint, parameters, session)
                    }
                    throw Problem(message:"大学側でこの操作を確認できませんでした。内容を再読み込みしてください。")
                } catch let check as ServiceFailure where check.code == "invalidtoken" {
                    guard sessionID == session, !Task.isCancelled else { throw CancellationError() }
                }
            }
            guard signedIn, fn != "core_webservice_get_site_info" else { throw failure }
            let refreshed = try await renew(for:session, failed:parameters["wstoken"] ?? "")
            guard session == sessionID, !Task.isCancelled else { throw CancellationError() }
            guard fn.contains("_get_") || fn == "core_course_search_courses" else {
                throw Problem(message:"大学に再接続しました。提出状況を確認してください。")
            }
            var updated = parameters
            updated["wstoken"] = refreshed
            return try await retryRead(endpoint, updated, session)
        }
    }
    private func renew(for session:UUID, failed:String) async throws -> String {
        guard sessionID == session else { throw CancellationError() }
        if token != failed { return token }
        if let renewal { return try await renewal.value }
        guard let credential else {
            reconnectNeeded = true
            throw Problem(message:"接続を更新するには「大学に再接続」を選んでください。")
        }
        let task = Task { @MainActor () throws -> String in
            let response = try await post("login/token.php", ["username":credential.user.trimmingCharacters(in:.whitespacesAndNewlines),"password":credential.password,"service":"moodle_mobile_app"]) as? Object
            guard let fresh=response?["token"] as? String, !fresh.isEmpty else { throw Problem(message:"大学から新しい接続情報が返りませんでした。") }
            try Task.checkCancellation()
            guard sessionID == session else { throw CancellationError() }
            token=fresh; saveToken(fresh); reconnectNeeded=false
            return fresh
        }
        renewal=task
        defer { if sessionID == session {renewal=nil} }
        do {return try await task.value}
        catch let error as ServiceFailure {
            if sessionID == session { self.credential=nil; reconnectNeeded=true }
            throw error
        }
    }
    private func retryRead(_ endpoint:String,_ parameters:[String:String],_ session:UUID) async throws -> Any {
        do {
            let value = try await post(endpoint, parameters)
            guard sessionID == session else { throw CancellationError() }
            return value
        } catch let issue as ServiceFailure where issue.code == "invalidtoken" {
            throw Problem(message:"大学がこの項目の認証を受け付けませんでした。時間をおいて再読み込みしてください。")
        }
    }
    func upload(_ source:URL, itemID:String? = nil) async throws -> String {
        let access=source.startAccessingSecurityScopedResource()
        defer{if access{source.stopAccessingSecurityScopedResource()}}
        guard let endpoint=URL(string:"https://"+host+"/webservice/upload.php") else{throw URLError(.badURL)}
        let boundary=UUID().uuidString
        var body=Data()
        func append(_ value:String){body.append(contentsOf:value.utf8)}
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"token\"\r\n\r\n\(token)\r\n")
        if let itemID {append("--\(boundary)\r\nContent-Disposition: form-data; name=\"itemid\"\r\n\r\n\(itemID)\r\n")}
        let name=source.lastPathComponent.components(separatedBy:CharacterSet(charactersIn:"\"\r\n")).joined(separator:"_")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file_1\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
        body.append(try Data(contentsOf:source));append("\r\n--\(boundary)--\r\n")
        var req=URLRequest(url:endpoint);req.httpMethod="POST";req.setValue("multipart/form-data; boundary="+boundary,forHTTPHeaderField:"Content-Type")
        let (data,res)=try await network.upload(for:req,from:body)
        guard let h=res as? HTTPURLResponse,200..<300 ~= h.statusCode,let arr=try JSONSerialization.jsonObject(with:data) as? [Object],let id=arr.first?.str("itemid"),!id.isEmpty else{throw Problem(message:"ファイルを大学サーバーに保存できませんでした。")}
        return id
    }
    func file(_ f:Object) async throws -> URL {
        guard var c=URLComponents(string:f.str("fileurl")),c.scheme=="https",c.host==host,c.user==nil,c.password==nil,c.port==nil,c.path.contains("/pluginfile.php/") else {throw Problem(message:"大学のファイル配信に対応していない資料です。")}
        if c.path.hasPrefix("/pluginfile.php/"){c.path="/webservice"+c.path}
        c.queryItems=(c.queryItems ?? [])+[URLQueryItem(name:"token",value:token)]
        guard let url=c.url else {throw URLError(.badURL)}
        let (temp,response)=try await network.download(from:url)
        guard let http=response as? HTTPURLResponse,200..<300 ~= http.statusCode, !["text/html","application/json"].contains(http.mimeType ?? "") else {throw Problem(message:"ファイルをダウンロードできませんでした。")}
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let name=(f.str("filename") as NSString).lastPathComponent
        let dest=dir.appendingPathComponent(["",".","..","/"].contains(name) ? "教材" : name)
        try FileManager.default.moveItem(at:temp,to:dest);return dest
    }
}
extension View {
    @ViewBuilder func lens() -> some View {
        if #available(iOS 26.0,*) { self.glassEffect(.regular,in:.rect(cornerRadius:24)) }
        else { self.background(.regularMaterial,in:RoundedRectangle(cornerRadius:24)) }
    }
}
struct CanvasBackground: View {
    @Environment(\.colorScheme) var scheme
    var body:some View { ZStack(alignment:.topTrailing){
        Color(uiColor:.systemGroupedBackground)
        RadialGradient(colors:[orange.opacity(scheme == .dark ? 0.20 : 0.24),.clear],center:.topTrailing,startRadius:0,endRadius:360)
    }.ignoresSafeArea() }
}
struct Login:View {
    @EnvironmentObject var account:Account
    @State private var keepForSession=true
    @State private var name=""
    @State private var password=""
    @State private var busy=false
    func submit(){guard !busy && !name.isEmpty && !password.isEmpty else{return};busy=true;account.problem=""
        Task {defer{busy=false};do{try await account.login(name,password,keepForSession:keepForSession);password=""}catch{account.problem=error.localizedDescription}}}
    var body:some View {ZStack{CanvasBackground();ScrollView{
        VStack(alignment:.leading,spacing:22){
            HStack(spacing:8){Circle().fill(orange).frame(width:10,height:10);Text("EDOCRATES").font(.caption.bold()).tracking(2)}
            Text("エドクラテス").font(.system(.largeTitle,design:.rounded,weight:.bold))
            Text("江戸川大学 学習支援システム").foregroundStyle(.secondary)
            VStack(spacing:0){
                TextField("EDO-NET ID",text:$name).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                Divider().padding(.vertical,14)
                SecureField("パスワード",text:$password).textContentType(.password).onSubmit(submit)
            }.padding(22).lens()
            Toggle("アプリ終了まで自動再認証",isOn:$keepForSession).font(.subheadline)
            Button(action:submit){HStack{Text("ログイン").bold();Spacer();if busy{ProgressView()}else{Image(systemName:"arrow.right")}}.padding(17).foregroundStyle(ink).background(orange,in:Capsule())}.disabled(busy || name.isEmpty || password.isEmpty)
            if !account.problem.isEmpty{Text(account.problem).font(.callout).accessibilityLabel("ログインエラー "+account.problem)}
        }.padding(26).padding(.top,65).frame(maxWidth:520)
    }}}
}
struct Item:Identifiable {
    let id:String;let title:String;let subtitle:String;let icon:String;let data:Object
}
func row(_ o:Object,_ title:String,_ detail:String,_ icon:String)->Item {
    Item(id:o.str("id").isEmpty ? title+detail : o.str("id"),title:readable(title),subtitle:readable(detail),icon:icon,data:o)
}
struct Tile:View {
    let item:Item
    var body:some View{HStack(spacing:13){
        Image(systemName:item.icon).font(.system(size:19,weight:.medium)).foregroundStyle(ocean).frame(width:44,height:44).background(Color(red:255/255,green:236/255,blue:219/255),in:RoundedRectangle(cornerRadius:14))
        VStack(alignment:.leading,spacing:3){Text(item.title).font(.headline).foregroundStyle(.primary);if !item.subtitle.isEmpty{Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)}}
        Spacer(minLength:4);Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
    }.padding(.vertical,10).contentShape(Rectangle())}
}
enum Page {case courses, course(String), tasks, calendar, notifications, grades, conversations, thread(String), search(String)}
struct CourseSection:Identifiable {
    let id:String
    let name:String
    let summary:String
    let entries:[Item]
}
struct Feed:View {
    let page:Page;let title:String
    @EnvironmentObject var account:Account
    @State private var items:[Item]=[]
    @State private var sections:[CourseSection]=[]
    @State private var draftMessage=""
    @State private var sending=false
    @State private var error=""
    @State private var loading=true
    @State private var query=""
    @State private var didLoad=false
    func load() async {
        loading=true;error="";defer{loading=false}
        do{
            let uid=account.person.str("userid")
            switch page {
            case .courses:
                let result=try await account.call("core_enrol_get_users_courses",["userid":uid]) as? [Object] ?? []
                items=result.map{row($0,$0.str("fullname"),$0.str("shortname"),"books.vertical")}
            case .course(let id):
                let result=try await account.call("core_course_get_contents",["courseid":id]) as? [Object] ?? []
                sections=result.enumerated().map{ index, section in
                    let entries=section.items("modules").map{row($0.merging(["courseid":id]){old,_ in old},$0.str("name"),"", $0.str("modname")=="assign" ? "tray.and.arrow.up":"doc.text")}
                    return CourseSection(id:section.str("id").isEmpty ? String(index):section.str("id"),name:readable(section.str("name").isEmpty ? "第"+section.str("section")+"回":section.str("name")),summary:readable(section.str("summary")),entries:entries)
                }
                items=sections.flatMap(\.entries)
            case .tasks:
                let courses=try await account.call("core_enrol_get_users_courses",["userid":uid]) as? [Object] ?? []
                var args:[String:String]=[:]
                for (i,course) in courses.enumerated(){args["courseids[\(i)]"]=course.str("id")}
                guard !courses.isEmpty else {items=[];return}
                let result=try await account.call("mod_assign_get_assignments",args) as? Object ?? [:]
                items=result.items("courses").flatMap{course in course.items("assignments").map{assignment in
                    var data=assignment
                    data["instance"]=assignment["id"]
                    data["id"]=assignment["cmid"] ?? assignment["id"]
                    data["courseid"]=course["id"]
                    data["modname"]="assign"
                    let due=Double(assignment.str("duedate")) ?? 0
                    return row(data,assignment.str("name"),course.str("fullname")+(due>0 ? " · "+Date(timeIntervalSince1970:due).formatted(date:.abbreviated,time:.shortened):""),"tray.and.arrow.up")
                }}
            case .calendar:
                let result=try await account.call("core_calendar_get_calendar_upcoming_view") as? Object ?? [:]
                items=result.items("events").map{e in
                    let t=Double(e.str("timestart")) ?? 0
                    return row(e,e.str("name"),t>0 ? Date(timeIntervalSince1970:t).formatted(date:.abbreviated,time:.shortened):"","calendar")}
            case .notifications:
                let result=try await account.call("message_popup_get_popup_notifications",["useridto":uid,"limitnum":"100"]) as? Object ?? [:]
                items=result.items("notifications").map{row($0,$0.str("subject"),$0.str("smallmessage"),"bell")}
            case .grades:
                let result=try await account.call("gradereport_overview_get_course_grades",["userid":uid]) as? Object ?? [:]
                let courses=try await account.call("core_enrol_get_users_courses",["userid":uid]) as? [Object] ?? []
                items=result.items("grades").map{g in row(g,courses.first{$0.str("id")==g.str("courseid")}?.str("fullname") ?? g.str("courseid"),g.str("grade"),"chart.bar")}
            case .conversations:
                let r=try await account.call("core_message_get_conversations",["userid":uid,"limitnum":"100"]) as? Object ?? [:]
                items=r.items("conversations").map{c in row(c,c.str("name").isEmpty ? (c.items("members").first?.str("fullname") ?? "会話"):c.str("name"),c.items("messages").first?.str("text") ?? "","bubble.left")}
            case .thread(let id):
                let r=try await account.call("core_message_get_conversation_messages",["currentuserid":uid,"convid":id,"limitnum":"100","newest":"1"]) as? Object ?? [:]
                items=r.items("messages").reversed().map{message in row(message,message.str("text"),message.str("useridfrom")==uid ? "自分":title,"text.bubble")}
            case .search(let text):
                let r=try await account.call("core_course_search_courses",["criterianame":"search","criteriavalue":text,"perpage":"100"]) as? Object ?? [:]
                items=r.items("courses").map{row($0,$0.str("fullname"),$0.str("categoryname"),"book.closed")}
            }
        }catch{self.error=error.localizedDescription}
    }
    func send(_ id:String){
        guard !sending else{return}
        let content=draftMessage
        sending=true
        Task{
            defer{sending=false}
            do{
                let response=try await account.call("core_message_send_messages_to_conversation",["conversationid":id,"messages[0][text]":content,"messages[0][textformat]":"0"])
                if let messages=response as? [Object], let failed=messages.first(where:{!$0.str("errormessage").isEmpty}){throw Problem(message:failed.str("errormessage"))}
                if draftMessage==content{draftMessage=""}
                await load()
            }catch{self.error=error.localizedDescription}
        }
    }
    @ViewBuilder func detail(_ item:Item)->some View{
        switch page {
        case .courses,.search: Feed(page:.course(item.id),title:item.title)
        case .conversations: Feed(page:.thread(item.id),title:item.title)
        default: Activity(item:item)
        }
    }
    var body:some View {ZStack{CanvasBackground();ScrollView{
        LazyVStack(alignment:.leading,spacing:0){
            if loading {ProgressView().frame(maxWidth:.infinity).padding()}
            else if !error.isEmpty {Text(error);Button("もう一度読み込む"){Task{await load()}}}
            else if items.isEmpty {Label("表示する項目はありません",systemImage:"tray").foregroundStyle(.secondary).padding(.vertical)}
            if case .course=page {
                ForEach(sections.filter{section in query.isEmpty || section.name.localizedCaseInsensitiveContains(query) || section.entries.contains{$0.title.localizedCaseInsensitiveContains(query)}}){section in
                    VStack(alignment:.leading,spacing:6){
                        Text(section.name).font(.title3.bold()).padding(.top,22)
                        if !section.summary.isEmpty{Text(section.summary).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)}
                        ForEach(section.entries.filter{query.isEmpty || section.name.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query)}){item in
                            NavigationLink{detail(item)}label:{Tile(item:item)}.buttonStyle(.plain)
                            Divider()
                        }
                        if section.entries.isEmpty{Text("教材はありません").font(.caption).foregroundStyle(.secondary)}
                    }
                }
            } else if case .thread=page {
                ForEach(items){item in VStack(alignment:.leading,spacing:4){Text(item.subtitle).font(.caption).foregroundStyle(.secondary);Text(item.title).textSelection(.enabled)}.frame(maxWidth:.infinity,alignment:item.subtitle=="自分" ? .trailing:.leading).padding(.vertical,10)}
            } else {
                ForEach(items.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)}){item in
                    NavigationLink{detail(item)} label:{Tile(item:item)}.buttonStyle(.plain);Divider()
                }
            }
        }.padding(.horizontal,22)
    }.refreshable{await load()}}.safeAreaInset(edge:.bottom){
        if case .thread(let id)=page {
            HStack{
                TextField("メッセージ",text:$draftMessage,axis:.vertical).lineLimit(1...5)
                Button {send(id)}label:{if sending{ProgressView()}else{Image(systemName:"arrow.up.circle.fill").font(.title2)}}.disabled(sending || draftMessage.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).accessibilityLabel("送信")
            }.padding(14).background(.regularMaterial)
        }
    }.navigationTitle(title).searchable(text:$query,prompt:"一覧から探す").task{if !didLoad{didLoad=true;await load()}}
    }
}
struct Activity:View {
    let item:Item
    @EnvironmentObject var account:Account
    @State private var pick=false
    @State private var confirming=false
    @State private var finalize=false
    @State private var accepted=false
    @State private var selected:[URL]=[]
    @State private var existing:[Object]=[]
    @State private var assignID=""
    @State private var info=""
    @State private var status=""
    @State private var statement=""
    @State private var text=""
    @State private var textEnabled=false
    @State private var fileEnabled=false
    @State private var canEdit=false
    @State private var canFinalize=false
    @State private var error=""
    @State private var files:[Object]=[]
    @State private var preview:URL?
    @State private var loading=false
    @State private var maxFiles=0
    @State private var maxBytes=0
    @State private var acceptedTypes=""
    @State private var notice=""
    var module:String{item.data.str("modname").isEmpty ? item.data.str("modulename"):item.data.str("modname")}
    func load() async{
        let o=item.data
        info=readable([o.str("description"),o.str("fullmessage"),o.str("text")].first{ !$0.isEmpty } ?? item.subtitle)
        files=o.items("contents").filter{!$0.str("fileurl").isEmpty && $0.str("type") != "url"}
        if module=="page", !o.str("courseid").isEmpty {
            do {
                let response=try await account.call("mod_page_get_pages_by_courses", ["courseids[0]":o.str("courseid")]) as? Object
                if let page=response?.items("pages").first(where:{$0.str("coursemodule")==o.str("id")}) {
                    info=readable(page.str("content"));files=page.items("contentfiles").filter{!$0.str("fileurl").isEmpty}
                }
            } catch {self.error=error.localizedDescription}
            return
        }
        if module=="quiz" {
            let quiz=o.str("instance").isEmpty ? o.str("instanceid") : o.str("instance")
            if !quiz.isEmpty {
                do { let result=try await account.call("mod_quiz_get_user_attempts",["quizid":quiz,"userid":account.person.str("userid"),"status":"all"]) as? Object
                    let attempts=result?.items("attempts") ?? []
                    info+="\n\n受験履歴　"+String(attempts.count)+"件"
                } catch {self.error=error.localizedDescription}
            }
            info+="\n設問への回答はこのバージョンでは利用できません。"
            return
        }
        if ["folder","resource"].contains(module),files.isEmpty,!o.str("courseid").isEmpty {
            let fn=module=="folder" ? "mod_folder_get_folders_by_courses":"mod_resource_get_resources_by_courses"
            do {let r=try await account.call(fn,["courseids[0]":o.str("courseid")]) as? Object ?? [:]
                let entries=r.items(module=="folder" ? "folders":"resources")
                if let resource=entries.first(where:{$0.str("coursemodule")==o.str("id")}) {files=resource.items("contentfiles");info=readable(resource.str("intro"))}
            }catch{self.error=error.localizedDescription}
        }
        guard module=="assign" else{return}
        let id=o.str("instance").isEmpty ? (o.str("instanceid").isEmpty ? o.str("instance_id"):o.str("instanceid")):o.str("instance")
        guard !id.isEmpty else{error="課題の識別情報を取得できませんでした。授業から開き直してください。";return}
        assignID=id
        do{
            let result=try await account.call("mod_assign_get_submission_status",["assignid":id]) as? Object ?? [:]
            let last=result.object("lastattempt")
            let sub=last.object("submission")
            let raw=sub.str("status")
            status=["new":"未提出","submitted":"提出済み","draft":"下書き","reopened":"再提出受付中"][raw] ?? raw
            canEdit=(last["canedit"] as? Bool)==true || last.str("canedit")=="1"
            canFinalize=((last["cansubmit"] as? Bool)==true || last.str("cansubmit")=="1") && raw=="draft"
            existing=sub.items("plugins").flatMap{$0.items("fileareas")}.flatMap{$0.items("files")}
            for plugin in sub.items("plugins") where plugin.str("type")=="onlinetext" {
                text=readable(plugin.items("editorfields").first?.str("text") ?? "")
                textEnabled=true
            }
            fileEnabled=sub.items("plugins").contains{$0.str("type")=="file"}
            statement=readable(result.object("assignmentdata").str("submissionstatement"))
            let courseID=o.str("courseid").isEmpty ? o.object("course").str("id"):o.str("courseid")
            if !courseID.isEmpty {
                let metadata=try await account.call("mod_assign_get_assignments",["courseids[0]":courseID]) as? Object ?? [:]
                if let assignment=metadata.items("courses").flatMap({$0.items("assignments")}).first(where:{$0.str("id")==id}) {
                    info=readable(assignment.str("intro"));files+=assignment.items("introattachments")
                    for c in assignment.items("configs") where c.str("subtype")=="assignsubmission" {
                        if c.str("plugin")=="file" {
                            if c.str("name")=="enabled" {fileEnabled=c.str("value")=="1"}
                            if c.str("name")=="maxfilesubmissions" {maxFiles=Int(c.str("value")) ?? 0}
                            if c.str("name")=="maxsubmissionsizebytes" {maxBytes=Int(c.str("value")) ?? 0}
                            if c.str("name")=="filetypeslist" {acceptedTypes=c.str("value")}
                        }
                        if c.str("plugin")=="onlinetext" && c.str("name")=="enabled" {textEnabled=c.str("value")=="1"}
                    }
                }
            }
        }catch{self.error=error.localizedDescription}
    }
    func save() async {
        guard !loading else{return}
        loading=true;error="";notice=""
        defer{loading=false}
        do {
            var response:Any
            if finalize {
                response=try await account.call("mod_assign_submit_for_grading",["assignmentid":assignID,"acceptsubmissionstatement":accepted ? "1":"0"])
            } else {
                var args=["assignmentid":assignID]
                if fileEnabled && (!selected.isEmpty || !existing.isEmpty) {
                    if maxFiles>0 && selected.count+existing.count>maxFiles {throw Problem(message:"提出できるファイルは合計"+String(maxFiles)+"個までです。")}
                    var draft:String?
                    // Retain every previously saved file when adding new files.
                    for file in existing {let local=try await account.file(file);draft=try await account.upload(local,itemID:draft)}
                    for url in selected {
                        let access=url.startAccessingSecurityScopedResource()
                        defer{if access{url.stopAccessingSecurityScopedResource()}}
                        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                        if maxBytes>0 && size>maxBytes {throw Problem(message:url.lastPathComponent+" が提出可能なサイズを超えています。")}
                        draft=try await account.upload(url,itemID:draft)
                    }
                    if let draft {args["plugindata[files_filemanager]"]=draft}
                }
                if textEnabled {
                    args["plugindata[onlinetext_editor][text]"]=text
                    args["plugindata[onlinetext_editor][format]"]="0"
                    args["plugindata[onlinetext_editor][itemid]"]="0"
                }
                guard selected.count>0 || textEnabled else {throw Problem(message:"提出する内容を選んでください。")}
                response=try await account.call("mod_assign_save_submission",args)
            }
            let warnings=(response as? [Object]) ?? (response as? Object)?.items("warnings") ?? []
            if let warning=warnings.first {throw Problem(message:warning.str("message"))}
            selected=[];accepted=false
            await load()
            if error.isEmpty {notice=finalize ? "提出を確定しました。":"保存しました。提出状況を確認してください。"}
        }catch{self.error=error.localizedDescription}
    }
    func fileButton(_ file:Object)->some View {
        Button {Task{loading=true;defer{loading=false};do{preview=try await account.file(file)}catch{self.error=error.localizedDescription}}}
        label:{Label(file.str("filename"),systemImage:"doc").frame(minHeight:36)}
    }
    var body:some View {
        Form {
            Section {Text(item.title).font(.headline);if !status.isEmpty{LabeledContent("提出状況",value:status)}}
            if !info.isEmpty{Section("説明"){Text(info).textSelection(.enabled)}}
            if !files.isEmpty{Section("教材・添付資料"){ForEach(files.indices,id:\.self){i in fileButton(files[i])}}}
            if !existing.isEmpty{Section("保存済みの提出ファイル"){ForEach(existing.indices,id:\.self){i in fileButton(existing[i])}}}
            if canEdit {
                if fileEnabled {Section("ファイルを提出"){
                    Button {pick=true}label:{Label("ファイルを追加",systemImage:"paperclip")}
                    ForEach(selected.indices,id:\.self){i in HStack{Text(selected[i].lastPathComponent);Spacer();Button(role:.destructive){selected.remove(at:i)}label:{Image(systemName:"minus.circle")}}}
                    if maxFiles>0{Text("最大"+String(maxFiles)+"ファイル").font(.caption).foregroundStyle(.secondary)}
                    if !acceptedTypes.isEmpty{Text("受付形式　"+acceptedTypes).font(.caption).foregroundStyle(.secondary)}
                }}
                if textEnabled{Section("オンラインテキスト"){TextEditor(text:$text).frame(minHeight:160)}}
                if fileEnabled || textEnabled {Section{Button("変更を保存"){finalize=false;confirming=true}.disabled(selected.isEmpty && !textEnabled)}}
            }
            if canFinalize {Section("提出を確定"){
                if !statement.isEmpty {Text(statement);Toggle("上記の内容に同意します",isOn:$accepted)}
                Button("提出を確定"){finalize=true;confirming=true}.disabled(!statement.isEmpty && !accepted)
            }}
            if loading{ProgressView("処理中…")}
            if !notice.isEmpty{Section{Label(notice,systemImage:"checkmark.circle")}}
            if !error.isEmpty{Section{Text(error);Button("再読み込み"){Task{error="";await load()}}}}
        }.navigationTitle("課題・教材").navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview)
        .fileImporter(isPresented:$pick,allowedContentTypes:[.item],allowsMultipleSelection:true){result in
            do{selected+=try result.get()}catch{self.error=error.localizedDescription}
        }
        .confirmationDialog(finalize ? "提出を確定しますか？":"大学に変更を保存しますか？",isPresented:$confirming){
            Button(finalize ? "提出を確定":"保存"){Task{await save()}}
        }.disabled(loading).task{await load()}
    }
}
struct Profile:View {
    @EnvironmentObject var account:Account
    @AppStorage("appearance") private var appearance="system"
    @State private var user:Object=[:]
    @State private var error=""
    @State private var search=""
    @State private var confirm=false
    var body:some View {ScrollView{VStack(alignment:.leading,spacing:18){
        VStack(alignment:.leading,spacing:12){
            Image(systemName:"person.crop.circle.fill").font(.largeTitle).foregroundStyle(orange)
            Text(account.person.str("fullname")).font(.title.bold())
            Text(account.person.str("username")).foregroundStyle(.secondary)
            ForEach(["email","department","institution"],id:\.self){k in if !user.str(k).isEmpty{Text(user.str(k)).font(.callout)}}
        }.padding(22).frame(maxWidth:.infinity,alignment:.leading).lens()
        Picker("表示モード",selection:$appearance){
            Text("端末に合わせる").tag("system");Text("ライト").tag("light");Text("ダーク").tag("dark")
        }.pickerStyle(.menu)
        TextField("大学の授業を検索",text:$search).textFieldStyle(.roundedBorder)
        if !search.isEmpty{NavigationLink("「"+search+"」を検索"){Feed(page:.search(search),title:"授業を探す")}}
        menu("成績","chart.bar",.grades);menu("通知","bell",.notifications);menu("メッセージ","bubble.left.and.bubble.right",.conversations)
        if !error.isEmpty{Text(error).font(.footnote)}
        Button("ログアウト",role:.destructive){confirm=true}
    }.padding(22)}.background(CanvasBackground()).navigationTitle("プロフィール").confirmationDialog("ログアウトしますか？",isPresented:$confirm){Button("ログアウト",role:.destructive){account.logout()}}.task{
        do{let r=try await account.call("core_user_get_users_by_field",["field":"id","values[0]":account.person.str("userid")]) as? [Object];user=r?.first ?? [:]}catch{self.error=error.localizedDescription}
    }}
    func menu(_ title:String,_ icon:String,_ page:Page)->some View{NavigationLink{Feed(page:page,title:title)} label:{Tile(item:row([:],title,"",icon))}.buttonStyle(.plain)}
}
@main struct EdocratesApp:App {
    @AppStorage("appearance") private var appearance="system"
    @StateObject private var account=Account()
    var body:some Scene {WindowGroup{Group{
        if account.restoring{ProgressView().task{await account.restore()}}
        else if account.signedIn{TabView{
            NavigationStack{Feed(page:.courses,title:"マイコース")}.tabItem{Label("授業",systemImage:"books.vertical")}
            NavigationStack{Feed(page:.tasks,title:"課題")}.tabItem{Label("課題",systemImage:"checklist")}
            NavigationStack{Feed(page:.calendar,title:"予定")}.tabItem{Label("予定",systemImage:"calendar")}
            NavigationStack{Profile()}.tabItem{Label("自分",systemImage:"person.crop.circle")}
        }}else{Login()}
    }.safeAreaInset(edge:.top){if account.signedIn && account.reconnectNeeded {
        Button("大学に再接続"){account.logout()}.buttonStyle(.borderedProminent).padding(4)
    }}.environmentObject(account).tint(orange).preferredColorScheme(appearance=="dark" ? .dark:appearance=="light" ? .light:nil)}}
}