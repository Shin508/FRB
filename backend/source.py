"""Official RSS discovery and extraction of the school's published article."""
import re
from datetime import datetime
from email.utils import parsedate_to_datetime
from urllib.parse import urljoin, urlsplit, urldefrag
from bs4 import BeautifulSoup
from defusedxml.ElementTree import fromstring

ROOT = "https://www.isfrancescoredi.edu.it"
FEED = ROOT + "/circolare/feed/"
INDEX = ROOT + "/circolare/"


def school_link(url):
    parts = urlsplit(url)
    return (parts.scheme == "https" and parts.netloc == urlsplit(ROOT).netloc
            and re.fullmatch(r"/circolare/(?!page/|feed/)[^/]+/?", parts.path)
            and not parts.query and not parts.fragment)


def feed_items(raw):
    found = {}
    for item in fromstring(raw).findall("./channel/item"):
        url = (item.findtext("link") or "").strip()
        if school_link(url):
            stamp = parsedate_to_datetime(item.findtext("pubDate"))
            found[url] = stamp.isoformat()
    if not found:
        raise ValueError("Feed vuoto o incompatibile")
    return found


def index_links(raw):
    soup = BeautifulSoup(raw, "html.parser")
    return list(dict.fromkeys(url for a in soup.select("a[href]")
                              if school_link(url := urljoin(ROOT, a["href"]))))


def article(raw, url, rss_date=None):
    soup = BeautifulSoup(raw, "html.parser")
    title = soup.select_one("h1")
    body = soup.select_one("article .wysiwig-text, article .wysiwyg-text, .entry-content")
    if body is None or title is None:
        raise ValueError("Struttura della circolare non riconosciuta")
    meta = soup.select_one('[data-element="metadata"]')
    dates = re.findall(r"\d{2}\.\d{2}\.\d{4}", meta.get_text() if meta else "")
    published = datetime.strptime(dates[0], "%d.%m.%Y").date().isoformat() if dates else (rss_date or "")[:10]
    if not published:
        raise ValueError("Data mancante")
    desc = soup.select_one(".section-title p")
    attachments = {}
    for anchor in soup.select("article a[href], main a[href], #main-container a[href]"):
        target = urldefrag(urljoin(url, anchor["href"])).url
        parts = urlsplit(target)
        if parts.scheme == "https" and (re.search(r"\.(pdf|docx?|xlsx?|odt|zip|p7m|jpe?g|png)$", parts.path, re.I)
                                         or target == url + "?pdf=true"):
            attachments.setdefault(target, anchor.get_text(" ", strip=True) or parts.path.split("/")[-1])
    # Preserve inline word boundaries and paragraph breaks.
    for br in body.select("br"):
        br.replace_with("\n")
    for block in body.select("p, li, tr, h2, h3, div"):
        block.append("\n")
    return dict(url=url, title=title.get_text(strip=True), published=published,
                description=desc.get_text(strip=True) if desc else "",
                body=body.get_text().strip(), revision=dates[-1] if dates else "",
                attachments=[dict(url=u, name=n) for u, n in attachments.items()])

