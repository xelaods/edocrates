import UIKit
import WebKit
import SafariServices

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UINavigationController(rootViewController: Campus())
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

final class Campus: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let base = URL(string: "https://edocrates.edogawa-u.ac.jp")!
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
        open("my/")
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
