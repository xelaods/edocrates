import SwiftUI
import UIKit
import WebKit
import SafariServices

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: StudentApp())
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

final class Campus: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let base = URL(string: "https://edocrates.edogawa-u.ac.jp")!
    var initialURL: URL?
    let web = WKWebView()
    let progress = UIProgressView(progressViewStyle: .bar)
    var observation: NSKeyValueObservation?
    var downloads: [ObjectIdentifier: URL] = [:]
    lazy var back = button("chevron.backward", "戻る", #selector(goBack))
    lazy var forward = button("chevron.forward", "進む", #selector(goForward))

    func button(_ icon: String, _ label: String, _ action: Selector) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: icon), style: .plain, target: self, action: action)
        item.accessibilityLabel = label
        return item
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.title = "エドクラテス"
        navigationItem.rightBarButtonItem = button("arrow.clockwise", "再読み込み", #selector(refresh))
        let menu = UIMenu(children: [
            UIAction(title: "ダッシュボード", image: UIImage(systemName: "rectangle.grid.2x2")) { [weak self] _ in self?.open("my/") },
            UIAction(title: "カレンダー", image: UIImage(systemName: "calendar")) { [weak self] _ in self?.open("calendar/view.php") },
            UIAction(title: "サイトホーム", image: UIImage(systemName: "house")) { [weak self] _ in self?.open("") }
        ])
        let pages = UIBarButtonItem(title: "ページ", image: UIImage(systemName: "square.grid.2x2"), primaryAction: nil, menu: menu)
        pages.accessibilityLabel = "ページを選択"
        func space() -> UIBarButtonItem { UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil) }
        toolbarItems = [back, space(), forward, space(), pages]
        navigationController?.setToolbarHidden(false, animated: false)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        for element in [web as UIView, progress as UIView] {
            element.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(element)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([web.topAnchor.constraint(equalTo: safe.topAnchor), web.bottomAnchor.constraint(equalTo: safe.bottomAnchor), web.leadingAnchor.constraint(equalTo: safe.leadingAnchor), web.trailingAnchor.constraint(equalTo: safe.trailingAnchor), progress.topAnchor.constraint(equalTo: web.topAnchor), progress.leadingAnchor.constraint(equalTo: web.leadingAnchor), progress.trailingAnchor.constraint(equalTo: web.trailingAnchor)])
        observation = web.observe(\.estimatedProgress, options: [.new]) { [weak self] page, _ in
            self?.progress.progress = Float(page.estimatedProgress)
            self?.progress.isHidden = page.estimatedProgress >= 1
            self?.syncHistory()
        }
        syncHistory()
        web.load(URLRequest(url: initialURL ?? base.appendingPathComponent("my/")))
    }
    func syncHistory() { back.isEnabled = web.canGoBack; forward.isEnabled = web.canGoForward }
    func open(_ path: String) { web.load(URLRequest(url: base.appendingPathComponent(path))) }
    @objc func goBack() { web.goBack() }
    @objc func goForward() { web.goForward() }
    @objc func refresh() { if web.url == nil { open("my/") } else { web.reload() } }
    func webView(_ page: WKWebView, didFinish navigation: WKNavigation!) { syncHistory() }
    func webViewWebContentProcessDidTerminate(_ page: WKWebView) { refresh() }
    func webView(_ page: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        if action.targetFrame == nil, let url = action.request.url {
            decisionHandler(.cancel)
            if ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != base.host {
                present(SFSafariViewController(url: url), animated: true)
            } else { page.load(action.request) }
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ page: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        decisionHandler(!response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") ? .download : .allow)
    }
    func webView(_ page: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ page: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = (suggestedFilename as NSString).lastPathComponent
            let url = dir.appendingPathComponent(["", ".", "..", "/"].contains(name) ? "資料" : name)
            downloads[ObjectIdentifier(download)] = url
            completionHandler(url)
        } catch { completionHandler(nil); showError(error) }
    }
    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { downloads.removeValue(forKey: ObjectIdentifier(download)); showError(error) }
    func webView(_ page: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { showError(error) }
    func webView(_ page: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { showError(error) }
    func showError(_ error: Error) {
        let ns = error as NSError
        guard !(ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled), !(ns.domain == "WebKitErrorDomain" && ns.code == 102), presentedViewController == nil else { return }
        let alert = UIAlertController(title: "読み込めませんでした", message: ns.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "閉じる", style: .cancel))
        present(alert, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }
}

private let site = URL(string: "https://edocrates.edogawa-u.ac.jp/")!
private func address(_ path: String) -> URL { URL(string: path, relativeTo: site)!.absoluteURL }

struct Entry: Identifiable {
    let title: String
    let url: URL
    let group: String
    let symbol: String
    var id: URL { url }
}

struct Reader: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UINavigationController {
        let campus = Campus()
        campus.initialURL = url
        return UINavigationController(rootViewController: campus)
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}
struct Document: View {
    let url: URL
    var body: some View { Reader(url: url).ignoresSafeArea(edges: .bottom).navigationTitle("詳細").navigationBarTitleDisplayMode(.inline) }
}

enum Shelf: Equatable {
    case courses, events, tasks, catalog(URL), activities(URL), assignment(URL)
    var url: URL {
        switch self {
        case .courses: return address("my/")
        case .tasks: return address("my/")
        case .catalog(let url): return url
        case .events: return address("calendar/view.php?view=upcoming")
        case .activities(let url), .assignment(let url): return url
        }
    }
}
@MainActor final class Loader: NSObject, ObservableObject, WKNavigationDelegate {
    let browser = WKWebView()
    let shelf: Shelf
    @Published var rows: [Entry] = []
    @Published var status = "読み込み中…"
    @Published var details: [[String]] = []
    @Published var instructions = ""
    @Published var needsLogin = false
    @Published var busy = true
    private var revision = 0
    init(_ shelf: Shelf) {
        self.shelf = shelf
        super.init()
        browser.navigationDelegate = self
    }
    func reload() {
        revision += 1
        busy = true
        needsLogin = false
        status = "読み込み中…"
        rows = []; details = []; instructions = ""
        browser.load(URLRequest(url: shelf.url, cachePolicy: .reloadIgnoringLocalCacheData))
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let version = revision
        let mode: String
        switch shelf { case .catalog: mode = "catalog"; case .tasks: mode = "tasks"; case .courses: mode = "courses"; case .events: mode = "events"; case .assignment: mode = "assignment"; case .activities: mode = "activities" }
        Task {
            do {
                guard webView.url?.host == site.host else { needsLogin = true; busy = false; return }
                let result = try await webView.callAsyncJavaScript(Self.extract, arguments: ["mode": mode], in: nil, contentWorld: .page)
                guard version == revision else { return }
                guard let payload = result as? [String: Any] else { throw URLError(.cannotParseResponse) }
                details = payload["details"] as? [[String]] ?? []
                instructions = payload["instructions"] as? String ?? ""
                needsLogin = payload["login"] as? Bool == true
                rows = (payload["rows"] as? [[String:String]] ?? []).compactMap { item in
                    guard let title = item["title"], let href = item["url"], let url = URL(string: href), url.scheme == "https", url.host == site.host else { return nil }
                    return Entry(title: title, url: url, group: item["group"] ?? "", symbol: item["symbol"] ?? "doc")
                }
                status = shelf == .events ? "表示できる予定はありません" : "表示できる項目はありません"
                busy = false
            } catch { if version == revision { fail() } }
        }
    }
    func fail() { busy = false; status = "一覧を取得できませんでした" }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { if (error as NSError).code != NSURLErrorCancelled { fail() } }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { if (error as NSError).code != NSURLErrorCancelled { fail() } }
    static let extract = #"""
    const rows=[], seen=new Set();
    const clean=s=>(s||'').replace(/\s+/g,' ').trim();
    function add(title,href,group,symbol){
      if(!href||!clean(title))return;
      const url=new URL(href,location.href);
      if(url.origin!==location.origin||seen.has(url.href))return;
      seen.add(url.href); rows.push({title:clean(title),url:url.href,group:clean(group),symbol});
    }
    if(document.querySelector('input[type=password],body.notloggedin')||location.pathname.includes('/login/'))return {login:true};
    const main=document.querySelector('[role=main],#region-main')||document;
    if(mode==='catalog'){
      for(const a of main.querySelectorAll('.categoryname a,.coursename a,.coursebox h3 a,a[href*="/course/index.php?categoryid="],a[href*="/course/view.php?id="]')){
        const isCourse=a.pathname.endsWith('/view.php');
        add(a.textContent,a.href,isCourse?'授業':'年度・学科',isCourse?'book.closed':'folder');
      }
    }else if(mode==='tasks'){
      let after=0;
      const methodname='core_calendar_get_action_events_by_timesort';
      while(true){
        const args={timesortfrom:Math.floor(Date.now()/1000)-86400*30,limitnum:100,aftereventid:after};
        const response=await fetch('/lib/ajax/service.php?sesskey='+encodeURIComponent(M.cfg.sesskey)+'&info='+methodname,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify([{index:0,methodname,args}])});
        const [result]=await response.json();if(result.error)throw Error();
        const events=result.data.events||[];
        for(const ev of events){
          if(ev.modulename!=='assign'&&ev.modulename!=='quiz')continue;
          const due=new Date(ev.timesort*1000).toLocaleDateString('ja-JP',{month:'long',day:'numeric',weekday:'short'});
          add(ev.name,ev.action?.url||ev.url||(ev.instance&&ev.cmid?'/mod/'+ev.modulename+'/view.php?id='+ev.cmid:null),due,ev.modulename==='assign'?'tray.and.arrow.up':'checklist');
        }
        if(events.length<100||events[events.length-1].id===after)break;
        after=events[events.length-1].id;
      }
    }else if(mode==='courses'){
      try {
        let offset=0;
        while(true){
          const methodname='core_course_get_enrolled_courses_by_timeline_classification';
          const response=await fetch('/lib/ajax/service.php?sesskey='+encodeURIComponent(M.cfg.sesskey)+'&info='+methodname,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify([{index:0,methodname,args:{classification:'all',limit:100,offset,sort:'fullname'}}])});
          const [result]=await response.json();
          if(result.error)throw Error();
          for(const c of result.data.courses)add(c.fullname,c.viewurl||('/course/view.php?id='+c.id),c.coursecategory||'登録授業','book.closed');
          const next=result.data.nextoffset;
          if(result.data.courses.length<100||!(next>offset))break;
          offset=next;
        }
      }catch(e){}
      for(const a of document.querySelectorAll('a[href*="/course/view.php?id="]')) add(a.getAttribute('title')||a.textContent,a.href,'登録授業','book.closed');
     }else if(mode==='assignment'){
      const details=[];
      for(const r of main.querySelectorAll('.submissionstatustable tr,.feedbacktable tr')){
        if(r.cells.length===2)details.push([clean(r.cells[0].innerText),clean(r.cells[1].innerText)]);
      }
      for(const a of main.querySelectorAll('a[href*="pluginfile.php"],a[href*="action=editsubmission"]'))add(a.innerText||a.title,a.href,'提出・添付ファイル','doc');
      for(const f of main.querySelectorAll('form')){
        if(f.querySelector('[name=action][value=editsubmission]')||f.action.includes('action=editsubmission')){
          const u=new URL(location.href);u.searchParams.set('action','editsubmission');
          add(f.querySelector('button,input[type=submit]')?.textContent||'提出を編集',u.href,'提出・添付ファイル','tray.and.arrow.up');
        }
      }
      return {rows,details,instructions:clean(main.querySelector('#intro,.activity-description')?.innerText)};
    }else if(mode==='activities'){
      for(const a of main.querySelectorAll('a[href*="/mod/"][href*="/view.php"]')){
        const section=a.closest('li.section,section.section,[data-for=section]');
        const name=a.querySelector('.instancename')?.cloneNode(true);
        name?.querySelectorAll('.accesshide,.sr-only').forEach(x=>x.remove());
        const mod=a.pathname.split('/')[2], icons={assign:'tray.and.arrow.up',quiz:'checklist',forum:'bubble.left.and.bubble.right',resource:'doc',folder:'folder',url:'link',choice:'list.bullet',feedback:'text.bubble'};
        add(name?.textContent||a.textContent||a.title,a.href,section?.querySelector('.sectionname,.section-title,h3')?.textContent||'授業内容',icons[mod]||'doc.text');
      }
    }else{
      for(const el of main.querySelectorAll('.event,[data-event-id]')){
        const heading=el.querySelector('.eventname,h3,.name,.card-title');
        const link=el.querySelector('a[href*="/mod/"],a[href*="event="]');
        const id=el.dataset.eventId||el.getAttribute('data-event-id');
        add(heading?.textContent||link?.textContent,link?.href||(id?'/calendar/view.php?view=day&event='+id:null),el.querySelector('time,.date,.dimmed_text')?.textContent||'今後の予定','calendar');
      }
    }
    return {rows};
    """#
}
struct IndexView: View {
    @StateObject private var loader: Loader
    @State private var query = ""
    @State private var showPage = false
    @State private var filter = 0
    let shelf: Shelf
    let title: String
    init(_ shelf: Shelf, _ title: String) {
        self.shelf = shelf; self.title = title
        _loader = StateObject(wrappedValue: Loader(shelf))
    }
    var filtered: [Entry] {
        loader.rows.filter { row in
            (query.isEmpty || row.title.localizedCaseInsensitiveContains(query)) &&
            (filter == 0 || (filter == 1 ? row.url.path.contains("/assign/") : ["resource","folder","page","url","book"].contains(row.url.pathComponents.dropFirst(2).first ?? "")))
        }
    }
    var body: some View {
        List {
            if case .activities = shelf {
                Picker("種類", selection: $filter) { Text("すべて").tag(0); Text("課題").tag(1); Text("教材").tag(2) }.pickerStyle(.segmented)
            }
            if !loader.instructions.isEmpty { Section("課題の説明") { Text(loader.instructions).textSelection(.enabled) } }
            if !loader.details.isEmpty { Section("提出状況") { ForEach(loader.details.indices, id: \.self) { i in let pair = loader.details[i]; if pair.count == 2 { VStack(alignment: .leading, spacing: 4) { Text(pair[0]).font(.caption).foregroundStyle(.secondary); Text(pair[1]) } } } } }
            if loader.busy { ProgressView("読み込み中…") }
            else if loader.needsLogin { Button("EDO-NETでログイン") { showPage = true } }
            else if filtered.isEmpty && loader.details.isEmpty && loader.instructions.isEmpty { Text(loader.rows.isEmpty ? loader.status : "一致する項目はありません").foregroundStyle(.secondary) }
            ForEach(filtered.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { group in
                Section(group) { ForEach(filtered.filter { $0.group == group }) { row in
                    NavigationLink { if row.url.path == "/course/index.php" { IndexView(.catalog(row.url),row.title) } else if shelf == .courses || row.url.path == "/course/view.php" { IndexView(.activities(row.url), row.title) } else if (shelf == .tasks || row.url != shelf.url) && row.url.path == "/mod/assign/view.php" && !(URLComponents(url: row.url, resolvingAgainstBaseURL:false)?.queryItems?.contains(where: { $0.name == "action" }) ?? false) { IndexView(.assignment(row.url),row.title) } else { Document(url: row.url) } } label: {
                        Label(row.title, systemImage: row.symbol).padding(.vertical, 6)
                    }
                } }
            }
        }
        .navigationTitle(title).searchable(text: $query, prompt: "名前で検索")
        .toolbar { Button { showPage = true } label: { Image(systemName:"rectangle.and.text.magnifyingglass") }.accessibilityLabel("大学のページを開く") }
        .task { loader.reload() }
        .refreshable { loader.reload(); while loader.busy && !Task.isCancelled { try? await Task.sleep(nanoseconds: 120_000_000) } }
        .sheet(isPresented: $showPage, onDismiss: { loader.reload() }) {
            VStack(spacing: 0) { HStack { Spacer(); Button("完了") { showPage = false }.padding() }; Reader(url: shelf.url) }
        }
    }
}
struct StudentApp: View {
    var body: some View {
        TabView {
            NavigationStack { IndexView(.courses, "マイコース") }.tabItem { Label("授業", systemImage:"books.vertical") }
            NavigationStack { IndexView(.tasks, "課題・小テスト") }.tabItem { Label("課題",systemImage:"checklist") }
            NavigationStack { IndexView(.events, "今後の予定") }.tabItem { Label("予定",systemImage:"calendar") }
            NavigationStack {
                List {
                    Section("授業を探す") {
                        NavigationLink { IndexView(.catalog(address("course/index.php")), "年度・学科") } label: { Label("年度・学科から探す",systemImage:"folder") }
                        destination("授業名で探す","magnifyingglass","course/search.php")
                    }
                    Section("学生メニュー") {
                        destination("成績","chart.bar","grade/report/overview/index.php")
                        destination("通知","bell","message/output/popup/notifications.php")
                        destination("メッセージ","bubble.left.and.bubble.right","message/index.php")
                        destination("プロフィール","person.crop.circle","user/profile.php")
                    }
                    Section("サポート") {
                        destination("学生向けマニュアル","book","mod/resource/view.php?id=75847")
                        destination("よくある質問","questionmark.circle","mod/page/view.php?id=136335")
                        destination("サイトホーム","house","")
                    }
                }.navigationTitle("その他")
            }.tabItem { Label("その他",systemImage:"ellipsis.circle") }
        }
    }
    func destination(_ title: String,_ icon: String,_ path: String) -> some View {
        NavigationLink { Document(url: address(path)) } label: { Label(title, systemImage:icon) }
    }
}
