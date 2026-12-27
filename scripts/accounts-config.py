"""Generate ignored build settings for one HTTPS deployment. No credentials in stdout."""
from pathlib import Path
import argparse
import plistlib
import re
from urllib.parse import urlsplit

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("endpoint", help="firestore for the Windows worker, or the HTTPS root of the FRB API (without /v1)")
parser.add_argument("--attest", action="store_true")
parser.add_argument("--messaging", action="store_true")
args = parser.parse_args()
endpoint = urlsplit(args.endpoint)
if args.endpoint != "firestore" and (not re.fullmatch(r"https://[a-zA-Z0-9.-]+(?::\d+)?(?:/[\w./-]*)?", args.endpoint)
        or not endpoint.hostname or "//" in endpoint.path or endpoint.path.endswith("/v1")):
    parser.error("Provide the dedicated HTTPS base URL without parameters or /v1")
config = Path(__file__).resolve().parents[1] / "Config"
settings = plistlib.loads((config / "GoogleService-Info.plist").read_bytes())
if settings["BUNDLE_ID"] != "it.personale.stefy" or settings["PROJECT_ID"] != "frb-francesco-redi":
    parser.error("Unexpected Firebase project or Apple bundle")
values = {"FRB_FIREBASE_KEY": settings["API_KEY"], "FRB_FIREBASE_APP_ID": settings["GOOGLE_APP_ID"],
          "FRB_FIREBASE_SENDER": settings["GCM_SENDER_ID"]}
if not all(re.fullmatch(r"[a-zA-Z0-9:_-]+", value) for value in values.values()):
    parser.error("Invalid client configuration")
values.update(FRB_ACCOUNT_URL=args.endpoint.rstrip("/").replace("://", ":/$()/"),
              FRB_MESSAGING="YES" if args.messaging else "NO", FRB_ATTEST="YES" if args.attest else "NO")
output = config / "Accounts.xcconfig"
if output.is_symlink():
    parser.error("Refusing to overwrite a link")
output.write_text("".join(f"{key} = {value}\n" for key, value in values.items()), encoding="utf-8")
print("Local build settings generated.")
