import asyncio
import tempfile
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

import httpx
import mail
from store import connect, setup


class MailDelivery(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = str(Path(directory.name) / "mail.sqlite")
        with connect(self.path) as db:
            setup(db)
            db.execute("INSERT INTO mail_devices VALUES('device','a@example.org','10',100,unixepoch())")

    def cursor(self):
        with connect(self.path) as db:
            row = db.execute("SELECT cursor FROM mail_devices").fetchone()
            return row[0] if row else None

    def poll(self, handler, deliver):
        async def run():
            async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
                await mail.poll(client, self.path, deliver)
        with patch.object(mail, "google_headers", AsyncMock(return_value={})):
            asyncio.run(run())

    def google(self, req):
        if req.url.path.endswith("/profile"):
            return httpx.Response(200, json={"emailAddress":"A@example.org","historyId":"15"})
        self.assertEqual(req.url.params["labelId"], "INBOX")
        self.assertEqual(req.url.params["startHistoryId"], "10")
        event = {"messagesAdded":[{"message":{"id":"a"}}]}
        if "pageToken" not in req.url.params:
            return httpx.Response(200, json={"history":[event], "nextPageToken":"p", "historyId":"15"})
        return httpx.Response(200, json={"history":[event, {"messagesAdded":[{"message":{"id":"b"}}]}], "historyId":"15"})

    def test_retry_after_rejection_then_checkpoint(self):
        deliver = AsyncMock(side_effect=["retry", "sent"])
        self.poll(self.google, deliver)
        self.assertEqual(self.cursor(), "10")
        self.poll(self.google, deliver)
        self.assertEqual(self.cursor(), "15")
        self.assertEqual(deliver.await_args.args[2], "gmail-15")
        self.assertEqual(deliver.await_args.args[-1]["aps"]["alert"]["body"], "Hai 2 nuove email.")
        self.poll(self.google, deliver)
        self.assertEqual(deliver.await_count, 2)

    def test_expired_history_recovers_inbox_and_invalid_device_is_removed(self):
        def google(req):
            if req.url.path.endswith("/profile"):
                return httpx.Response(200, json={"emailAddress":"a@example.org","historyId":"90"})
            if req.url.path.endswith("/history"):
                return httpx.Response(404)
            self.assertEqual(req.url.params["q"], "after:100")
            return httpx.Response(200, json={"messages":[{"id":"new"}]})
        deliver = AsyncMock(return_value="invalid")
        self.poll(google, deliver)
        self.assertTrue(deliver.await_args.args[-1]["gmail"])
        self.assertIsNone(self.cursor())

    def test_changed_google_account_never_notifies_other_address(self):
        deliver = AsyncMock()
        self.poll(lambda _: httpx.Response(200,json={"emailAddress":"other@example.org","historyId":"22"}), deliver)
        deliver.assert_not_awaited()
        self.assertEqual(self.cursor(), "10")
