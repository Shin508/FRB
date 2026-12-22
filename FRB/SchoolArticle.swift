import WebKit

/// Parse a detached DOM. School scripts are never executed.
@MainActor enum SchoolArticle {
    static func archive(page:Int = 1) async throws -> [Bulletin] {
        let base = "https://www.isfrancescoredi.edu.it/circolare/"
        let url = URL(string:page == 1 ? base : base + "page/\(page)/")!
        let data = try await HTTP.send(URLRequest(url:url,timeoutInterval:20))
        guard data.count <= 4_000_000,let html = String(data:data,encoding:.utf8) else { throw FRBError("Archivio della scuola non disponibile.") }
        let script = """
        const doc = new DOMParser().parseFromString(html, 'text/html');
        const rows = new Map();
        const months = ['gen','feb','mar','apr','mag','giu','lug','ago','set','ott','nov','dic'];
        for (const card of doc.querySelectorAll('article')) {
            const title = card.querySelector('h2,h3')?.textContent.trim();
            const a = card.querySelector('a[href*="/circolare/"]') || card.closest('a[href]') || card.previousElementSibling;
            if (!title || !a?.hasAttribute('href')) continue;
            const url = new URL(a.getAttribute('href'),base);
            if (url.origin !== new URL(base).origin || !/^[/]circolare[/][^/]+[/]?$/.test(url.pathname)) continue;
            const part = s => card.querySelector('.date .' + s)?.textContent.trim() || '';
            const month = months.indexOf(part('month').toLowerCase().slice(0,3))+1;
            const published = month && part('year') && part('day') ? [part('year'),String(month).padStart(2,'0'),part('day').padStart(2,'0')].join('-') : '';
            rows.set(url.href,{url:url.href,title,published,description:card.querySelector('.card-article-content p')?.textContent.trim() || '',body:'',revision:'',attachments:[]});
        }
        return JSON.stringify([...rows.values()]);
        """
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame:.zero,configuration:config)
        let raw = try await web.callAsyncJavaScript(script,arguments:["html":html,"base":url.absoluteString],in:nil,contentWorld:.defaultClient)
        guard let json = raw as? String else { throw FRBError("Archivio non leggibile.") }
        let items = try JSONDecoder().decode([Bulletin].self,from:Data(json.utf8))
        guard !items.isEmpty else { throw FRBError("La scuola non ha restituito circolari leggibili. Riprova più tardi.") }
        return items
    }
    static func fetch(_ item:Bulletin, unmeteredOnly:Bool = false) async throws -> Bulletin {
        guard item.url.scheme == "https", item.url.host == "www.isfrancescoredi.edu.it",
              item.url.path.hasPrefix("/circolare/") else { throw FRBError("Fonte non riconosciuta.") }
        var request = URLRequest(url:item.url)
        request.timeoutInterval = 20
        if unmeteredOnly {
            request.allowsExpensiveNetworkAccess = false
            request.allowsConstrainedNetworkAccess = false
            request.allowsCellularAccess = false
        }
        let data = try await HTTP.send(request)
        guard data.count <= 4_000_000,let html = String(data:data,encoding:.utf8) else { throw FRBError("Pagina non leggibile.") }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame:.zero,configuration:config)
        let script = """
        const doc = new DOMParser().parseFromString(html, 'text/html');
        const node = doc.querySelector('article .wysiwig-text, article .wysiwyg-text, .entry-content');
        if (!node) throw Error('layout');
        for (const br of node.querySelectorAll('br')) br.replaceWith(String.fromCharCode(10));
        for (const cell of node.querySelectorAll('td,th')) cell.append(' ');
        for (const el of node.querySelectorAll('p,li,tr,h2,h3,div')) el.append(String.fromCharCode(10));
        const links = new Map();
        for (const a of doc.querySelectorAll('article a[href], main a[href], #main-container a[href]')) {
            let ref; try { ref = new URL(a.getAttribute('href'), source); } catch { continue; }
            if (ref.protocol === 'https:' && (/[.](pdf|docx?|xlsx?|odt|zip|p7m|jpe?g|png)$/i.test(ref.pathname) || ref.href === source + '?pdf=true')) {
                links.set(ref.href, a.textContent.trim() || ref.pathname.split('/').pop());
            }
        }
        const metadata = doc.querySelector('[data-element="metadata"]')?.textContent || '';
        return JSON.stringify({body:node.textContent.trim(),revision:metadata,attachments:Array.from(links, ([url,name]) => ({url,name}))});
        """
        let result = try await view.callAsyncJavaScript(script,arguments:["html":html,"source":item.id],in:nil,contentWorld:.defaultClient)
        struct Extract:Decodable { let body:String; let revision:String; let attachments:[Attachment] }
        guard let result = result as? String else { throw FRBError("Struttura della pagina non riconosciuta.") }
        let doc = try JSONDecoder().decode(Extract.self,from:Data(result.utf8))
        return Bulletin(url:item.url,title:item.title,published:item.published,description:item.description,
                        body:doc.body,revision:doc.revision,attachments:doc.attachments)
    }
}

