import AppKit
import Security
import Testing
@testable import WoxBrowser

@Suite(.timeLimit(.minutes(1))) struct SiteInfoTests {
    @Test func problems() {
        func p(_ code: Int) -> PageProblem { PageProblem(NSError(domain: NSURLErrorDomain, code: code)) }
        #expect(p(-1009) == .offline && p(-1003) == .notFound && p(-1004) == .refused && p(-1001) == .timeout)
        #expect(p(-1202) == .certificate && p(-1200) == .secureConnection && p(-1007) == .redirectLoop && p(-9) == .other)
        #expect(PageProblem(NSError(domain: "WebKitErrorDomain", code: 103)) == .blockedPort)
        let local = URL(string: "http://localhost:3000/")!
        #expect(PageProblem.refused.look(for: local).text.contains("localhost:3000"))
        #expect(PageProblem.refused.look(for: URL(string: "https://ornek.com")).title != PageProblem.refused.look(for: local).title)
    }

    @Test func lockState() {
        func s(_ url: String, _ committed: String?, cert: Bool = true, only: Bool = true) -> SiteSecurity {
            .of(URL(string: url), committed: committed.flatMap { URL(string: $0) }, hasCertificate: cert, onlySecureContent: only)
        }
        #expect(s("https://a.com/x", "https://a.com/") == .secure && s("https://a.com", "https://a.com", only: false) == .mixed)
        #expect(s("https://banka.com", "https://a.com") == .neutral)      // yeni site gelmeden eski kilit gösterilmez
        #expect(s("https://a.com", nil) == .neutral && s("https://a.com", "http://a.com") == .neutral && s("https://a.com", "https://a.com", cert: false) == .neutral)
        #expect(s("http://a.com", "http://a.com") == .insecure && s("http://localhost:3000", "http://localhost:3000") == .neutral)
        #expect(s("http://127.0.0.1.kotu.com", "http://127.0.0.1.kotu.com") == .insecure)
        #expect(s("file:///a.html", "file:///a.html") == .hidden && s("wox://gecmis", nil) == .hidden)
    }

    @Test func certificateFields() throws {
        let site = try Site([:])
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/openssl")
        p.arguments = ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", site["k"].path(), "-out", site["c.der"].path(), "-outform", "DER",
                       "-days", "30", "-subj", "/CN=deneme.test/O=Wox", "-addext", "subjectAltName=DNS:deneme.test,DNS:www.deneme.test"]
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        let c = Certificate(try #require(SecCertificateCreateWithData(nil, try Data(contentsOf: site["c.der"]) as CFData)), id: 0)
        #expect(c.name == "deneme.test" && c.organization == "Wox" && c.issuer == "deneme.test" && c.key == "RSA 2048 bit")
        #expect(c.hosts == ["deneme.test", "www.deneme.test"] && c.fingerprint.count == 95 && !c.serial.isEmpty)
        #expect(DateText.remaining(try #require(c.notAfter)) == "29 gün kaldı" && DateText.remaining(.distantPast) == "süresi doldu")
    }

    @Test func domains() {
        func d(_ s: String) -> String? { DomainLookup.domain(from: s) }
        #expect(d(" https://www.Ornek.com:8080/yol?x=1 ") == "www.ornek.com" && d("1.1.1.1") == "1.1.1.1")
        #expect(d("çiçek.com") == "xn--iek-1lab.com")
        for bad in ["", "-x.com", "localhost", "a b.com", "a..com", "a.com;ls", "$(ls).com"] { #expect(d(bad) == nil, "\(bad)") }
        #expect(DomainLookup.registered("www.trt.net.tr") == "trt.net.tr" && DomainLookup.registered("a.b.ornek.com") == "ornek.com")
        #expect(DomainLookup.registered("t.co") == "t.co" && DomainLookup.registered("1.2.3.4") == "1.2.3.4")
    }

    @Test func dnsAnswer() {
        let r = DNSRecord.parse("""
        www.a.com.\t60\tIN\tCNAME\tcdn.b.net.
        cdn.b.net.\t47\tIN\tA\t1.2.3.4
        cdn.b.net. 47 IN A 1.2.3.4
        ;; hata
        a.com.\t300\tIN\tMX\t10 mx1.a.com.
        a.com.\t300\tIN\tTXT\t"v=spf1 ip4:1.2.3.4" " ~all"
        """)
        #expect(r.map(\.type) == ["CNAME", "A", "MX", "TXT"] && r[0].value == "cdn.b.net" && r[2].value == "10 mx1.a.com" && r[3].value == "v=spf1 ip4:1.2.3.4 ~all")
    }

    @Test func subdomains() {
        #expect(Cloudflare.contains("104.16.0.1") && Cloudflare.contains("172.71.255.255") && Cloudflare.contains("173.245.63.9"))
        #expect(!Cloudflare.contains("172.72.0.0") && !Cloudflare.contains("104.28.0.0") && !Cloudflare.contains("8.8.8.8") && !Cloudflare.contains("a.b"))
        #expect(SubdomainFinder.clean(["*.A.com", "a.com", "x.a.com", "X.a.com ", "kotua.com", "b.com", "u@a.com", "-x.a.com", "$(ls).a.com"], root: "a.com") == ["a.com", "x.a.com"])
        #expect(SubdomainFinder.state(of: ";; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1\na.com. 5 IN CNAME b.com.\nb.com. 5 IN A 1.2.3.4") == .open(["1.2.3.4"]))
        #expect(SubdomainFinder.state(of: ";; status: NXDOMAIN") == .closed && SubdomainFinder.state(of: ";; timed out") == .unanswered)
        func json(_ s: String) -> Subdomain.State? { SubdomainFinder.state(ofJSON: Data(s.utf8)) }
        #expect(json(#"{"Status":0,"Answer":[{"type":5,"data":"b.com."},{"type":1,"data":"1.2.3.4"}]}"#) == .open(["1.2.3.4"]))
        #expect(json(#"{"Status":3}"#) == .closed && json(#"{"Status":2}"#) == nil && json("<html>") == nil)
        let list = [Subdomain(name: "b.a.com", state: .open(["104.16.0.1"])), Subdomain(name: "a.a.com", state: .closed), Subdomain(name: "a.com", state: .closed), Subdomain(name: "c.a.com", state: .open(["8.8.8.8"]))]
        #expect(SubdomainsView.sorted(list, root: "a.com").map(\.name) == ["a.com", "b.a.com", "c.a.com", "a.a.com"])
        #expect(list.map(\.isCloudflare) == [true, false, false, false])
        #expect(SubdomainsView.Filter.allCases.map { f in list.count(where: f.accepts) } == [4, 1, 1, 2])
    }

    @Test func redirectSteps() {
        let hops = Hop.parse("HTTP/1.1 301 Moved\r\nLocation: https://a.com/\r\nServer: nginx\r\n\r\nHTTP/2 103 \r\nlink: x\r\n\r\nHTTP/2 302 \r\nlocation: /tr\r\nstrict-transport-security: max-age=1\r\n\r\nHTTP/2 200 \r\n\r\n",
                             start: URL(string: "http://a.com/")!)
        #expect(hops.map(\.url.absoluteString) == ["http://a.com/", "https://a.com/", "https://a.com/tr"] && hops.map(\.status) == [301, 302, 200])
        #expect(hops[0].server == "nginx" && hops[1].hasHSTS && !hops[2].isRedirect)
    }

    @Test func whoisAnswers() throws {
        let com = Whois.parse("created: 1985-01-01\n\n# whois.x.com\n\nRegistrar: Mark Inc.\nCreation Date: 2001-01-13T00:12:14Z\nRegistry Expiry Date: 2028-01-13T00:12:14Z\nRegistrant Organization: REDACTED FOR PRIVACY\nName Server: NS1.A.COM\nName Server: ns1.a.com\nDomain Status: clientHold https://icann.org\n", domain: "a.com")
        #expect(com.registrar == "Mark Inc." && com.created == "13 Ocak 2001" && com.expires == "13 Ocak 2028" && com.owner == "Gizli")
        #expect(com.servers == ["ns1.a.com"] && com.status == ["clientHold"])
        let tr = Whois.parse("# whois.trabis.gov.tr\n\n** Domain Name: trt.net.tr\n\n** Registrant:\nTürkiye Radyo\nHidden upon user request\n\n** Registrar:\nNIC Handle\t\t: tyh14\nOrganization Name\t: Turkticaret.Net A.Ş.\n\n** Domain Servers:\nns1.a.com 1.2.3.4\nns2.a.com 1.2.3.5\n\n** Additional Info:\nCreated on..............: 1998-Sep-21.\nExpires on..............: 2027-Sep-20.\n", domain: "trt.net.tr")
        #expect(tr.owner == "Türkiye Radyo" && tr.registrar == "Turkticaret.Net A.Ş." && tr.created == "21 Eylül 1998" && tr.expires == "20 Eylül 2027")
        #expect(tr.servers == ["ns1.a.com", "ns2.a.com"])
        #expect(!Whois.parse("# whois.x.com\n\nNo match for domain \"YOK.COM\".\n", domain: "yok.com").isRegistered)
        #expect(Whois.parse("created: 1985-07-24\n", domain: "bbc.co.uk").isEmpty)
        let json = #"{"events":[{"eventAction":"registration","eventDate":"2018-10-29T15:57:39Z"}],"nameservers":[{"ldhName":"NS1.x"}],"entities":[{"roles":["registrar"],"vcardArray":["vcard",[["fn",{},"text","Mark"]]]}]}"#
        let r = try #require(Whois.parseRDAP(Data(json.utf8), domain: "web.dev"))
        #expect(r.created == "29 Ekim 2018" && r.registrar == "Mark" && r.servers == ["ns1.x"])
    }

    @Test func lookupPageAddress() {
        let b = Browser(); let t = b.active
        b.open(address: "wox://sorgu/Ornek.com")
        #expect(t.url?.absoluteString == "wox://sorgu/ornek.com" && t.internalPage == .lookup && t.displayTitle == "ornek.com sorgusu")
        b.lookUp("www.trt.net.tr", .whois)                               // açık sorgu sekmesi yeniden kullanılır
        #expect(b.tabs.count == 1 && InternalPage.domain(t.url) == "www.trt.net.tr" && b.lookup(for: "www.trt.net.tr").section == .whois)
        #expect(t.security == .hidden && t.webView == nil)
    }

    /// Boş 404/500 cevabı beyaz ekran bırakmaz; gövdesi olan hata sayfası olduğu gibi kalır.
    @Test func emptyErrorResponse() async throws {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        p.arguments = ["-I", "-c", """
        import http.server
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(s):
                body=b'<title>Kendi</title>ozel' if s.path=='/dolu' else b'<title>A</title>x' if s.path=='/a' else b''
                s.send_response(200 if s.path=='/a' else 404); s.send_header('Content-Type','text/html'); s.send_header('Content-Length',str(len(body))); s.end_headers(); s.wfile.write(body)
            def log_message(s,*a): pass
        http.server.ThreadingHTTPServer(('127.0.0.1',18761),H).serve_forever()
        """]
        try p.run(); defer { p.terminate() }
        let root = "http://127.0.0.1:18761", b = Browser(), t = b.active
        try await eventually("sunucu") { (try? await URLSession.shared.data(from: URL(string: root + "/a")!)) != nil }
        t.load(URL(string: root + "/a")!)
        try await eventually("A") { t.title == "A" && !t.isLoading && t.security == .neutral }
        t.load(URL(string: root + "/bos")!)
        try await eventually("boş 404") { t.failure?.problem == .http(404) }
        #expect(t.canGoBack)
        t.goBack()
        try await eventually("geri") { t.failure == nil && t.url?.path() == "/a" }
        t.load(URL(string: root + "/dolu")!)
        try await eventually("dolu 404") { t.title == "Kendi" && !t.isLoading }
        try await Task.sleep(for: .milliseconds(300))
        #expect(t.failure == nil)
    }
}
