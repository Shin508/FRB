"""Make a local FRB Firebase IPA for re-signing. Never upload the result."""
from pathlib import Path
import copy
import hashlib
import io
import plistlib
import re
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = "14"
OUT = ROOT / "build" / "FRB-privata" / f"FRB-Spark-{BUILD}-da-rifirmare.ipa"
CONFIG = ROOT / "Config" / "GoogleService-Info.plist"
BUNDLE = "it.personale.stefy"
APP = "Payload/FRB.app/"
WIDGET = APP + "PlugIns/FRBWidget.appex/"
BACKUP = APP + "FRBClient.plist"
CLIENT = {"FRBFirebaseAppID":"GOOGLE_APP_ID", "FRBFirebaseSender":"GCM_SENDER_ID", "FRBFirebaseKey":"API_KEY"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def make(archive, settings, output, digest):
    require(archive.is_file() and archive.stat().st_size < 200_000_000, "Seleziona lo ZIP di GitHub.")
    raw = archive.read_bytes()
    require(hashlib.sha256(raw).hexdigest() == digest, "ZIP diverso dalla build verificata. Scarica quello indicato.")
    require(settings.is_file() and not settings.is_symlink(), "Manca Config/GoogleService-Info.plist.")
    config = plistlib.loads(settings.read_bytes())
    require(config.get("PROJECT_ID") == "frb-francesco-redi" and config.get("BUNDLE_ID") == BUNDLE,
            "Controlla progetto e identificativo iOS del file Firebase.")
    values = {key:config.get(source,"") for key,source in CLIENT.items()}
    client = dict(appID=values["FRBFirebaseAppID"], sender=values["FRBFirebaseSender"], key=values["FRBFirebaseKey"])
    require(all(isinstance(v,str) for v in values.values()) and re.fullmatch(r"[0-9]+",client["sender"])
            and re.fullmatch(r"1:"+client["sender"]+r":ios:[a-zA-Z0-9_-]+",client["appID"])
            and re.fullmatch(r"A[A-Za-z0-9_-]{38}",client["key"]),
            "File di configurazione client non valido.")
    with zipfile.ZipFile(io.BytesIO(raw)) as outer:
        require(outer.namelist()==["FRB-da-firmare.ipa"],"Struttura artefatto inattesa.")
        ipa = outer.read("FRB-da-firmare.ipa")
    with zipfile.ZipFile(io.BytesIO(ipa)) as src:
        names = src.namelist()
        require(len(names)==len(set(names)) and APP+"FRB" in names and WIDGET+"FRBWidget" in names and
                not any(n.endswith(("GoogleService-Info.plist","FRBClient.plist")) for n in names), "IPA non valida.")
        info = plistlib.loads(src.read(APP+"Info.plist"))
        widget = plistlib.loads(src.read(WIDGET+"Info.plist"))
        require(info["CFBundleIdentifier"]==BUNDLE and widget["CFBundleIdentifier"]==BUNDLE+".widget"
                and info["FRBAppGroup"]==widget["FRBAppGroup"]=="group."+BUNDLE and info["MinimumOSVersion"]=="17.0",
                "Identificativi dei target non compatibili con questa versione.")
        require(all(not info.get(k) for k in [*CLIENT,"FRBAccountURL"]),"Il pacchetto contiene già impostazioni private.")
        require("FRBAccountURL" not in info and info["CFBundleVersion"] == widget["CFBundleVersion"] == BUILD, f"Build Spark {BUILD} richiesta.")
        info.update(values,FRBAttest="NO",FRBMessaging="NO",FRBPushURL="")
        patched = plistlib.dumps(info,fmt=plistlib.FMT_BINARY,sort_keys=False)
        output.parent.mkdir(exist_ok=True,parents=True)
        require(not output.exists() and not output.is_symlink(), "La copia privata esiste già. Conservala prima di riprovare.")
        with tempfile.TemporaryDirectory(dir=output.parent) as temp:
            path = Path(temp, "FRB.ipa")
            with zipfile.ZipFile(path, "w") as out:
                for entry in src.infolist():
                    data = patched if entry.filename == APP+"Info.plist" else src.read(entry)
                    out.writestr(copy.copy(entry),data)
                # Only the app needs the three client fields if signing replaces Info.plist.
                backup = zipfile.ZipInfo(BACKUP)
                backup.external_attr = 0o100644 << 16
                out.writestr(backup, plistlib.dumps(client,fmt=plistlib.FMT_BINARY))
            with zipfile.ZipFile(path) as check:
                require(check.testzip() is None and check.namelist()==names+[BACKUP] and
                        plistlib.loads(check.read(BACKUP))==client and
                        plistlib.loads(check.read(APP+"Info.plist"))==info,"Copia danneggiata.")
                for name in names:
                    require(check.getinfo(name).external_attr == src.getinfo(name).external_attr,
                            "Attributi del pacchetto non conservati.")
            path.rename(output)


def main():
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("sha256", help="Digest SHA-256 restituito da GitHub Actions per lo ZIP verificato")
    args = parser.parse_args()
    make(args.archive, CONFIG, OUT, args.sha256.removeprefix("sha256:"))
    print("Copia privata verificata:", OUT)
    print("Rifirma app e widget con lo stesso App Group. Non pubblicare questa copia.")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,KeyError,EOFError,zipfile.BadZipFile,plistlib.InvalidFileException) as exc:
        print(str(exc) if type(exc) is ValueError else "Controlla il file Firebase e lo ZIP di GitHub.")
        sys.exit(1)
