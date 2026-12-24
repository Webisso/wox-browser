// ikon.svg dosyasını WebKit ile PNG'ye çevirir: swift ciz.swift ikon.svg cikti.png [boyut]
import AppKit
import WebKit

let a = CommandLine.arguments, size = a.count > 3 ? Double(a[3])! : 1024
_ = NSApplication.shared
final class Load: NSObject, WKNavigationDelegate {
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        let c = WKSnapshotConfiguration()
        c.snapshotWidth = NSNumber(value: size / (NSScreen.main?.backingScaleFactor ?? 2))
        w.takeSnapshot(with: c) { image, error in
            guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print(error as Any); exit(1) }
            try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: URL(filePath: a[2]))
            print(cg.width, cg.height); exit(0)
        }
    }
}
let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 1024)), d = Load()
w.navigationDelegate = d
w.loadHTMLString("<style>body{margin:0}svg{display:block}</style>" + (try! String(contentsOfFile: a[1], encoding: .utf8)), baseURL: nil)
RunLoop.main.run(until: .now + 30)
exit(1)
