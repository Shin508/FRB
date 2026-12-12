"""Gmail metadata checks for explicitly paired devices on a single-user server."""
import json
import os
import time
from pathlib import Path

import httpx

from store import connect

API = "https://gmail.googleapis.com/gmail/v1/users/me/"


async def google_headers(client):
    credentials = json.loads(Path(os.environ["GMAIL_OAUTH_FILE"]).read_text(encoding="utf-8"))
    fields = {k: credentials[k] for k in ("client_id", "refresh_token")}
    if credentials.get("client_secret"):
        fields["client_secret"] = credentials["client_secret"]
    response = await client.post("https://oauth2.googleapis.com/token", data=dict(fields, grant_type="refresh_token"))
    response.raise_for_status()
    return {"Authorization": "Bearer " + response.json()["access_token"]}


async def profile(client, headers):
    result = await client.get(API + "profile", headers=headers)
    result.raise_for_status()
    return result.json()


async def additions(client, headers, cursor, since, latest):
    params = {"labelId": "INBOX", "historyTypes": "messageAdded", "startHistoryId": cursor}
    path = "history"
    found = set()
    while True:
        response = await client.get(API + path, headers=headers, params=params)
        if response.status_code == 404 and path == "history":
            # The history cursor expired. Look for arrivals since the last successful check.
            path = "messages"
            params = {"labelIds": "INBOX", "q": f"after:{since}", "fields": "messages/id,nextPageToken"}
            continue
        response.raise_for_status()
        page = response.json()
        if path == "history":
            latest = page["historyId"]
            for entry in page.get("history", []):
                found.update(add["message"]["id"] for add in entry.get("messagesAdded", []))
        else:
            found.update(message["id"] for message in page.get("messages", []))
        if not page.get("nextPageToken"):
            return latest, len(found)
        params["pageToken"] = page["nextPageToken"]


async def poll(client, db_path, deliver):
    with connect(db_path) as db:
        devices = db.execute("SELECT * FROM mail_devices").fetchall()
    if not devices:
        return
    headers = await google_headers(client)
    checked = int(time.time())
    account = await profile(client, headers)
    for device in devices:
        if account["emailAddress"].casefold() != device["address"]:
            continue
        if account["historyId"] == device["cursor"]:
            latest, count = device["cursor"], 0
        else:
            latest, count = await additions(client, headers, device["cursor"], device["checked"], account["historyId"])
        with connect(db_path) as db:
            if not db.execute("SELECT 1 FROM mail_devices WHERE token=? AND address=? AND cursor=?",
                              (device["token"], device["address"], device["cursor"])).fetchone():
                continue
        if count:
            notice = {"aps": {"alert": {"title": "Gmail", "body": "Hai una nuova email." if count == 1
                      else f"Hai {count} nuove email."}, "sound": "default"}, "gmail": True}
            try:
                result = await deliver(client, device["token"], "gmail-" + latest, notice)
            except httpx.RequestError:
                continue
            if result == "invalid":
                with connect(db_path) as db:
                    db.execute("DELETE FROM mail_devices WHERE token=? AND address=?",
                               (device["token"], device["address"]))
                continue
            if result != "sent":
                continue
        with connect(db_path) as db:
            db.execute("UPDATE mail_devices SET cursor=?,checked=? WHERE token=? AND address=? AND cursor=?",
                       (latest, checked, device["token"], device["address"], device["cursor"]))
