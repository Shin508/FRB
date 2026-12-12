"""Single-user deployment. Run one worker on a persistent SQLite volume."""
import asyncio
import hashlib
import hmac
import json
import logging
import os
import time
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path
from urllib.robotparser import RobotFileParser
from zoneinfo import ZoneInfo
import httpx
import jwt
import mail
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi import Depends, FastAPI, Header, HTTPException, Response
from pydantic import BaseModel, Field
from source import ROOT, FEED, INDEX, article, feed_items, index_links
from store import connect, expire_subscriptions, ingest, quiet, setup
from ai_proxy import router as ai_router

DB = os.getenv("STEFY_DB", "stefy.sqlite")
AGENT = "FRBSchoolMonitor/1.0"
log = logging.getLogger("stefy")


def authorize(authorization: str = Header(default="")):
    secret = os.environ.get("STEFY_TOKEN", "")
    if len(secret) < 32 or not hmac.compare_digest(authorization.encode(), ("Bearer " + secret).encode()):
        raise HTTPException(401)


async def sync(client, *, discovery_only=False):
    robots = RobotFileParser()
    response = await client.get(ROOT + "/robots.txt")
    if response.status_code != 404:
        response.raise_for_status()
    robots.parse(response.text.splitlines() if response.is_success else [])
    delay = max(2, robots.crawl_delay(AGENT) or robots.crawl_delay("*") or 0)
    async def read(url, headers=None):
        if not robots.can_fetch(AGENT, url):
            raise PermissionError("robots.txt")
        await asyncio.sleep(delay)
        response = await client.get(url, headers=headers)
        if response.status_code == 304:
            return response
        response.raise_for_status()
        return response
    try:
        urls = feed_items((await read(FEED)).content)
    except (ValueError, httpx.HTTPError):
        urls = {}
    if discovery_only and urls:
        with connect(DB) as db:
            known = {row[0] for row in db.execute("SELECT url FROM circulars")}
        if known.intersection(urls):
            items = [article((await read(url)).content,url,date) for url,date in urls.items() if url not in known]
            with connect(DB) as db:
                ingest(db,items)
            return
    # The archive has a longer window than RSS, covering busy publishing days.
    links = index_links((await read(INDEX)).content)
    if not links:
        raise ValueError("Indice non riconosciuto")
    with connect(DB) as db:
        known = {row[0] for row in db.execute("SELECT url FROM circulars")}
        validators = {row["url"]:row for row in db.execute("SELECT * FROM validators")}
    page = 1
    seen = set()
    while links:
        for url in links:
            urls.setdefault(url, None)
        if not known or known.intersection(links) or not set(links).difference(seen):
            break
        seen.update(links)
        page += 1
        try:
            links = index_links((await read(INDEX + f"page/{page}/")).content)
        except httpx.HTTPStatusError as error:
            if error.response.status_code == 404:
                break
            raise
    items, updated = [], []
    for url,date in urls.items():
        old = validators.get(url)
        headers = {}
        if old and url in known:
            if old["etag"]: headers["If-None-Match"] = old["etag"]
            if old["modified"]: headers["If-Modified-Since"] = old["modified"]
        response = await read(url,headers)
        if response.status_code == 304:
            continue
        items.append(article(response.content,url,date))
        updated.append((url,response.headers.get("etag"),response.headers.get("last-modified")))
    with connect(DB) as db:
        ingest(db, items)
        db.executemany("INSERT OR REPLACE INTO validators VALUES(?,?,?)",updated)
        db.execute("INSERT OR REPLACE INTO state VALUES('sync',?)", (datetime.now(timezone.utc).isoformat(),))


@lru_cache(maxsize=1)
def provider_token(keyfile, team, key_id, half_hour):
    return jwt.encode({"iss": team, "iat": half_hour * 1800}, Path(keyfile).read_bytes(),
                      algorithm="ES256", headers={"kid": key_id})


async def deliver(client, device_token, collapse_id, notice):
    host = "api.push.apple.com" if os.getenv("APNS_PRODUCTION") == "1" else "api.sandbox.push.apple.com"
    token = provider_token(os.environ["APNS_KEY_FILE"], os.environ["APNS_TEAM_ID"], os.environ["APNS_KEY_ID"], int(time.time()) // 1800)
    result = await client.post("https://" + host + "/3/device/" + device_token,
        headers={"authorization":"bearer " + token, "apns-topic":os.environ["APNS_TOPIC"],
                 "apns-push-type":"alert", "apns-priority":"10",
                 "apns-expiration": str(int(time.time()) + 86400), "apns-collapse-id":collapse_id},
        json=notice)
    if result.is_success:
        return "sent"
    if result.status_code == 410 or (result.status_code == 400 and result.json().get("reason") == "BadDeviceToken"):
        return "invalid"
    log.warning("APNs HTTP %s", result.status_code)
    return "retry"


async def push(client):
    keyfile = os.getenv("APNS_KEY_FILE")
    if not keyfile:
        return
    now = datetime.now(ZoneInfo("Europe/Rome"))
    with connect(DB) as db:
        rows = db.execute("""SELECT p.*,payload,quietStart,quietEnd FROM pending p
                             JOIN devices USING(token) JOIN circulars USING(url) ORDER BY published,p.url""").fetchall()
    for row in rows:
        if quiet(now.hour, row["quietStart"], row["quietEnd"]):
            continue
        # A previous delivery may have awaited APNs while this device left.
        with connect(DB) as db:
            if not db.execute("SELECT 1 FROM pending WHERE token=? AND url=?", (row["token"],row["url"])).fetchone():
                continue
        item = json.loads(row["payload"])
        notice = {"aps":{"alert":{"title":item["title"][:160],
                  "body":item["published"]}, "sound":"default"}, "url":row["url"]}
        result = await deliver(client, row["token"], hashlib.sha256(row["url"].encode()).hexdigest(), notice)
        with connect(DB) as db:
            if result == "sent":
                db.execute("DELETE FROM pending WHERE url=? AND token=?", (row["url"],row["token"]))
            elif result == "invalid":
                db.execute("DELETE FROM devices WHERE token=?", (row["token"],))


async def monitor():
    async with httpx.AsyncClient(http2=True, timeout=20, headers={"User-Agent":AGENT}) as client:
        last_full = 0
        while True:
            try:
                full = last_full == 0 or time.monotonic() - last_full >= interval()
                await sync(client,discovery_only=not full)
                if full:
                    last_full = time.monotonic()
            except Exception as error:
                log.warning("sync: %s",type(error).__name__)
            try:
                await push(client)
            except Exception as error:
                log.warning("push: %s",type(error).__name__)
            await asyncio.sleep(120)


async def monitor_mail():
    async with httpx.AsyncClient(http2=True, timeout=20) as client:
        while True:
            try:
                with connect(DB) as db:
                    expire_subscriptions(db)
                await mail.poll(client, DB, deliver)
            except Exception as error:
                log.warning("gmail: %s", type(error).__name__)
            await asyncio.sleep(60)


@asynccontextmanager
async def lifespan(app):
    if len(os.getenv("STEFY_TOKEN","")) < 32:
        raise RuntimeError("Configura STEFY_TOKEN con almeno 32 caratteri")
    with connect(DB) as db:
        setup(db)
    workers = [asyncio.create_task(monitor()), asyncio.create_task(monitor_mail())]
    try:
        yield
    finally:
        for worker in workers:
            worker.cancel()
        await asyncio.gather(*workers, return_exceptions=True)


app = FastAPI(lifespan=lifespan, dependencies=[Depends(authorize)], docs_url=None, redoc_url=None, openapi_url=None)
app.include_router(ai_router)


@app.exception_handler(RequestValidationError)
async def validation_error(request, exc):
    # Validation details may echo addresses, tokens or submitted text.
    return JSONResponse({"detail": "Dati della richiesta non validi"}, status_code=422,
                        headers={"Cache-Control": "no-store"})


def interval():
    with connect(DB) as db:
        row = db.execute("SELECT value FROM state WHERE name='interval'").fetchone()
    return max(900,min(86400,int(row[0] if row else os.getenv("CHECK_SECONDS","3600"))))


class Polling(BaseModel):
    minutes: int = Field(ge=15,le=1440)


@app.put("/v1/interval")
def update_interval(setting:Polling):
    with connect(DB) as db:
        db.execute("INSERT OR REPLACE INTO state VALUES('interval',?)",(str(setting.minutes*60),))
    return Response(status_code=204)


@app.get("/v1/circulars")
def circulars():
    with connect(DB) as db:
        rows = db.execute("SELECT payload FROM circulars ORDER BY published DESC,rowid DESC LIMIT 300")
        items = [json.loads(r[0]) for r in rows]
        last = db.execute("SELECT value FROM state WHERE name='sync'").fetchone()
        if not last:
            raise HTTPException(503, "Prima sincronizzazione in corso")
        return {"items":items, "lastSync":last[0]}


class Device(BaseModel):
    token: str = Field(pattern=r"^[0-9a-f]{32,200}$")
    enabled: bool
    quietStart: int = Field(ge=0, le=23)
    quietEnd: int = Field(ge=0, le=23)


@app.put("/v1/device")
def device(item: Device):
    if item.enabled and not all(os.getenv(name) for name in ("APNS_KEY_FILE","APNS_KEY_ID","APNS_TEAM_ID","APNS_TOPIC")):
        raise HTTPException(503, "APNs non configurato")
    with connect(DB) as db:
        if item.enabled:
            db.execute("""INSERT INTO devices VALUES(?,?,?,unixepoch()) ON CONFLICT(token) DO UPDATE SET renewed=excluded.renewed,
             quietStart=excluded.quietStart,quietEnd=excluded.quietEnd""",(item.token,item.quietStart,item.quietEnd))
        else:
            db.execute("DELETE FROM devices WHERE token=?", (item.token,))
    return Response(status_code=204)


# Keep the old URL under the same authorization dependency as /v1/device.
app.put("/subscriptions/device")(device)


class MailDevice(BaseModel):
    token: str = Field(pattern=r"^[0-9a-f]{32,200}$")
    address: str = Field(min_length=1, max_length=320)
    enabled: bool


@app.put("/v1/mail-device")
async def mail_device(item: MailDevice):
    address = item.address.strip().casefold()
    if not item.enabled:
        with connect(DB) as db:
            db.execute("DELETE FROM mail_devices WHERE token=? AND address=?", (item.token, address))
        return Response(status_code=204)
    if not all(os.getenv(name) for name in ("APNS_KEY_FILE", "APNS_TEAM_ID", "APNS_KEY_ID", "APNS_TOPIC", "GMAIL_OAUTH_FILE")):
        raise HTTPException(503, "Configura Gmail e APNs sul servizio")
    try:
        async with httpx.AsyncClient(timeout=15) as client:
            account = await mail.profile(client, await mail.google_headers(client))
    except (OSError, KeyError, ValueError, httpx.HTTPError):
        raise HTTPException(503, "Verifica le credenziali Gmail del servizio")
    if account["emailAddress"].casefold() != address:
        raise HTTPException(409, "La casella del servizio è diversa da quella collegata in Francesco Redi")
    with connect(DB) as db:
        db.execute("""INSERT INTO mail_devices VALUES(?,?,?,?,unixepoch()) ON CONFLICT(token) DO UPDATE SET
                   renewed=excluded.renewed,
                   cursor=CASE WHEN mail_devices.address=excluded.address THEN mail_devices.cursor ELSE excluded.cursor END,
                   checked=CASE WHEN mail_devices.address=excluded.address THEN mail_devices.checked ELSE excluded.checked END,
                   address=excluded.address""",
                   (item.token, address, account["historyId"], int(time.time())))
    return Response(status_code=204)


class PushTest(BaseModel):
    token: str = Field(pattern=r"^[0-9a-f]{32,200}$")


@app.post("/v1/push-test")
async def push_test(item: PushTest):
    with connect(DB) as db:
        enrolled = db.execute("SELECT token FROM devices WHERE token=? UNION SELECT token FROM mail_devices WHERE token=?",
                              (item.token, item.token)).fetchone()
    if not enrolled:
        raise HTTPException(404, "Dispositivo non iscritto")
    notice = {"aps":{"alert":{"title":"Francesco Redi","body":"La notifica di prova è arrivata."},"sound":"default"}}
    try:
        async with httpx.AsyncClient(http2=True, timeout=15) as client:
            result = await deliver(client, item.token, "stefy-test", notice)
    except (OSError, KeyError, ValueError, httpx.HTTPError):
        raise HTTPException(503, "Controlla la configurazione APNs")
    if result != "sent":
        raise HTTPException(502, "Apple non ha accettato la notifica")
    return Response(status_code=204)
