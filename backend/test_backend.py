import asyncio
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch, AsyncMock
import httpx
from fastapi.testclient import TestClient
from source import article, feed_items, index_links, ROOT
from store import connect, ingest, quiet, setup
import service
import ai_proxy

URL = ROOT + "/circolare/123-assemblea/"
PAGE = """<main id="main-container"><div class="section-title"><h1>123 Assemblea</h1><p>Avviso.</p></div>
<article><div class="wysiwig-text"><p>Con<span>vocazione</span> per lunedì.</p></div>
<a href="/documenti/modulo.pdf">Modulo</a><a href="/documenti/modulo.pdf">Copia</a>
<p data-element="metadata">Pubblicato: 04.12.2026 - Revisione: 05.12.2026</p></article></main>"""
def item(url=URL):
    return article(PAGE,url)


class Extraction(unittest.TestCase):
    def test_published_article(self):
        row = item()
        self.assertEqual(row["body"],"Convocazione per lunedì.")
        self.assertEqual(row["published"],"2026-12-04")
        self.assertEqual(row["revision"],"05.12.2026")
        self.assertEqual(row["attachments"],[{"name":"Modulo","url":ROOT+"/documenti/modulo.pdf"}])

    def test_feed_and_index_filter(self):
        entry = f"<item><link>{URL}</link><pubDate>Fri, 04 Dec 2026 10:00:00 +0100</pubDate></item>"
        self.assertEqual(list(feed_items("<rss><channel>"+entry*2+"</channel></rss>")), [URL])
        html = "".join(f'<a href="{u}">Avviso</a>' for u in [URL, URL, ROOT+"/circolare/page/2/", "https://example.org/circolare/no/"])
        self.assertEqual(index_links(html),[URL])

    def test_layout_and_empty_feed_fail(self):
        with self.assertRaises(ValueError): article("<html></html>",URL)
        with self.assertRaises(ValueError): feed_items("<rss/>")

    def test_quiet(self):
        for hour in range(24):
            self.assertEqual(quiet(hour,22,7), hour >= 22 or hour < 7)
            self.assertEqual(quiet(hour,8,12), 8 <= hour < 12)
            self.assertFalse(quiet(hour,0,0))


class StorageAndAPI(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = str(Path(temp.name)/"test.sqlite")
        self.addCleanup(patch.stopall)
        patch.object(service,"DB",self.path).start()
        self.secret = os.urandom(24).hex()
        patch.dict(os.environ,STEFY_TOKEN=self.secret).start()
        self.headers = {"authorization":"Bearer "+self.secret}
        self.client = TestClient(service.app)
        self.addCleanup(self.client.close)
        self.token = "ab"*32
        with connect(self.path) as db:
            setup(db)
            db.execute("INSERT INTO devices VALUES(?,?,?,unixepoch())",(self.token,0,0))

    def test_app_subscription_requires_credentials(self):
        body = {"token":"cd"*32,"enabled":True,"quietStart":0,"quietEnd":0}
        with patch.dict(os.environ, APNS_KEY_FILE="configured",APNS_TEAM_ID="team",APNS_KEY_ID="key",APNS_TOPIC="app"):
            self.assertEqual(self.client.put("/subscriptions/device",json=body).status_code,401)
            self.assertEqual(self.client.put("/subscriptions/device",json=body,headers=self.headers).status_code,204)
            self.assertEqual(self.client.put("/v1/interval",json={"minutes":15}).status_code,401)
            self.assertEqual(self.client.put("/subscriptions/v1/interval",json={"minutes":15}).status_code,404)
            with connect(self.path) as db:
                self.assertIsNotNone(db.execute("SELECT token FROM devices WHERE token=?",(body["token"],)).fetchone())
            body["enabled"] = False
            self.assertEqual(self.client.put("/subscriptions/device",json=body).status_code,401)
            self.assertEqual(self.client.put("/subscriptions/device",json=body,headers=self.headers).status_code,204)
            with connect(self.path) as db:
                self.assertIsNone(db.execute("SELECT token FROM devices WHERE token=?",(body["token"],)).fetchone())

    def test_validation_does_not_echo_private_data(self):
        result = self.client.post("/v1/push-test",json={"token":"personal@example.org"},headers=self.headers)
        self.assertEqual(result.status_code,422)
        self.assertNotIn("personal",result.text)

    def test_expired_subscriptions_cleanup_even_after_restart(self):
        with connect(self.path) as db:
            ingest(db,[item()])
            ingest(db,[item(URL+"next/")])
            db.execute("UPDATE devices SET renewed=1")
            db.execute("INSERT INTO mail_devices VALUES(?,?,?,unixepoch(),1)",(self.token,"a@example.org","1"))
            db.execute("INSERT INTO devices VALUES(?,0,0,unixepoch())",("cd"*32,))
            setup(db)
            self.assertEqual([r[0] for r in db.execute("SELECT token FROM devices")],["cd"*32])
            self.assertFalse(db.execute("SELECT * FROM pending").fetchall())
            self.assertFalse(db.execute("SELECT * FROM mail_devices").fetchall())

    def test_private_mail_enrollment_preserves_cursor_and_unsubscribes(self):
        body = {"token":self.token,"address":"me@example.org","enabled":True}
        url = "/v1/mail-device"
        self.assertEqual(self.client.put(url,json=body).status_code,401)
        profile = AsyncMock(return_value={"emailAddress":"me@example.org","historyId":"100"})
        with patch.dict(os.environ,GMAIL_OAUTH_FILE="oauth",APNS_KEY_FILE="apns",APNS_KEY_ID="k",APNS_TEAM_ID="t",APNS_TOPIC="app"), \
             patch.object(service.mail,"google_headers",AsyncMock(return_value={})), patch.object(service.mail,"profile",profile):
            self.assertEqual(self.client.put(url,json=dict(body,address="other@example.org"),headers=self.headers).status_code,409)
            self.assertEqual(self.client.put(url,json=body,headers=self.headers).status_code,204)
            profile.return_value["historyId"] = "190"
            self.assertEqual(self.client.put(url,json=body,headers=self.headers).status_code,204)
            with connect(self.path) as db:
                self.assertEqual(db.execute("SELECT cursor FROM mail_devices").fetchone()[0],"100")
            self.assertEqual(self.client.put(url,json=dict(body,enabled=False),headers=self.headers).status_code,204)
            with connect(self.path) as db:
                self.assertIsNone(db.execute("SELECT token FROM mail_devices").fetchone())
                self.assertIsNotNone(db.execute("SELECT token FROM devices").fetchone())

    def test_push_probe_requires_authorization_and_an_enrolled_device(self):
        url = "/v1/push-test"
        body = {"token":self.token}
        self.assertEqual(self.client.post(url,json=body).status_code,401)
        self.assertEqual(self.client.post(url,json={"token":"cc"*32},headers=self.headers).status_code,404)
        with patch.object(service,"deliver",AsyncMock(side_effect=["retry","sent"])):
            self.assertEqual(self.client.post(url,json=body,headers=self.headers).status_code,502)
            self.assertEqual(self.client.post(url,json=body,headers=self.headers).status_code,204)

    def test_seed_repeated_sync_and_revision(self):
        with connect(self.path) as db:
            ingest(db,[item()])
            self.assertEqual(db.execute("SELECT COUNT(*) FROM pending").fetchone()[0],0)
            changed = dict(item(),body="Correzione")
            second = item(URL+"seconda/")
            ingest(db,[changed,second])
            ingest(db,[changed,second])
            self.assertEqual(db.execute("SELECT COUNT(*) FROM pending").fetchone()[0],1)
            self.assertEqual(db.execute("SELECT COUNT(*) FROM circulars").fetchone()[0],2)

    def test_rollback_on_failure(self):
        with self.assertRaises(KeyError):
            with connect(self.path) as db: ingest(db,[item(),{}])
        with connect(self.path) as db: self.assertEqual(db.execute("SELECT COUNT(*) FROM circulars").fetchone()[0],0)

    def test_authorization_and_first_sync(self):
        self.assertEqual(self.client.get("/v1/circulars").status_code,401)
        self.assertEqual(self.client.get("/v1/circulars",headers=self.headers).status_code,503)
        with connect(self.path) as db:
            ingest(db,[item()])
            db.execute("INSERT INTO state VALUES('sync','2026-12-04T10:00:00Z')")
        self.assertEqual(self.client.get("/v1/circulars",headers=self.headers).json()["items"],[item()])

    def test_device_removal_cascades_and_validates(self):
        with connect(self.path) as db: ingest(db,[item()]); ingest(db,[item(URL+"b/")])
        body = dict(token=self.token,enabled=False,quietStart=22,quietEnd=7)
        self.assertEqual(self.client.put("/v1/device",headers=self.headers,json=dict(body,quietStart=24)).status_code,422)
        self.assertEqual(self.client.put("/v1/device",headers=self.headers,json=body).status_code,204)
        with connect(self.path) as db: self.assertFalse(db.execute("SELECT * FROM pending").fetchall())

    def test_apns_retry_then_accept(self):
        with connect(self.path) as db: ingest(db,[item()]); ingest(db,[item(URL+"b/")])
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.hazmat.primitives import serialization
        key = ec.generate_private_key(ec.SECP256R1())
        keypath = Path(self.path).with_suffix(".p8")
        keypath.write_bytes(key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
        statuses = iter([503,200])
        def apple(req):
            self.assertEqual(req.headers["apns-topic"],"it.example.stefy")
            self.assertEqual(json.loads(req.content)["url"],URL+"b/")
            return httpx.Response(next(statuses))
        async def run():
            async with httpx.AsyncClient(transport=httpx.MockTransport(apple)) as client:
                await service.push(client)
                with connect(self.path) as db: self.assertEqual(len(db.execute("SELECT * FROM pending").fetchall()),1)
                await service.push(client)
        with patch.dict(os.environ,APNS_KEY_FILE=str(keypath),APNS_TEAM_ID="test",APNS_KEY_ID="test",APNS_TOPIC="it.example.stefy"):
            asyncio.run(run())
        with connect(self.path) as db: self.assertFalse(db.execute("SELECT * FROM pending").fetchall())

    def test_sync_honors_robots(self):
        def handler(req):
            self.assertEqual(req.url.path,"/robots.txt")
            return httpx.Response(200,text="User-agent: *\nDisallow: /circolare/")
        async def run():
            async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
                with self.assertRaises(PermissionError): await service.sync(client)
        asyncio.run(run())

    def test_monitor_round_trip_and_conditional_revalidation(self):
        hits = []
        def school(req):
            if req.url.path == "/robots.txt":
                return httpx.Response(200,text="User-agent: *\nAllow: /")
            if req.url.path.endswith("/feed/"):
                return httpx.Response(200,text=f"<rss><channel><item><link>{URL}</link><pubDate>Fri, 04 Dec 2026 10:00:00 +0100</pubDate></item></channel></rss>")
            if req.url.path == "/circolare/":
                return httpx.Response(200,text=f'<a href="{URL}">Assemblea</a>')
            self.assertEqual(str(req.url),URL)
            hits.append(req.headers.get("If-None-Match"))
            if hits[-1]:
                return httpx.Response(304)
            return httpx.Response(200,text=PAGE,headers={"etag":'"article-1"'})
        async def run():
            async with httpx.AsyncClient(transport=httpx.MockTransport(school)) as client:
                await service.sync(client)
                await service.sync(client)
        with patch.object(service.asyncio,"sleep",new_callable=AsyncMock): asyncio.run(run())
        self.assertEqual(hits,[None,'"article-1"'])
        self.assertEqual(self.client.get("/v1/circulars",headers=self.headers).json()["items"],[item()])

    def test_polling_limits_and_persistence(self):
        route = "/v1/interval"
        self.assertEqual(self.client.put(route,headers=self.headers,json={"minutes":1}).status_code,422)
        self.assertEqual(self.client.put(route,headers=self.headers,json={"minutes":30}).status_code,204)
        self.assertEqual(service.interval(),1800)

    def test_ai_relay_keeps_keys_server_side(self):
        testkey = os.urandom(16).hex()
        keyfile = Path(self.path).with_suffix(".json")
        keyfile.write_text(json.dumps([testkey]),encoding="utf-8")
        def google(req):
            self.assertEqual(req.url.host,"generativelanguage.googleapis.com")
            self.assertEqual(req.headers["x-goog-api-key"],testkey)
            self.assertNotIn("authorization",req.headers)
            return httpx.Response(200,json={"models":[]})
        factory = httpx.AsyncClient
        with patch.dict(os.environ,GEMINI_KEYS_FILE=str(keyfile)):
            self.assertEqual(self.client.get("/v1/ai/keys").status_code,401)
            self.assertEqual(self.client.get("/v1/ai/keys",headers=self.headers).json(),{"count":1})
            self.assertEqual(self.client.get("/v1/ai/7/models",headers=self.headers).status_code,404)
            with patch.object(ai_proxy.httpx,"AsyncClient",side_effect=lambda **kw:factory(transport=httpx.MockTransport(google),**kw)):
                response = self.client.get("/v1/ai/0/models?pageSize=100",headers=self.headers)
            self.assertEqual(response.json(),{"models":[]})
            self.assertNotIn(testkey,response.text)


if __name__ == "__main__":
    unittest.main()

