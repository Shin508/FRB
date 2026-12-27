"""Make a local FRB Firebase IPA for re-signing. Never upload the result."""
from pathlib import Path
import copy
import hashlib
import io
import plistlib
import re
import sys
import tempfile
import webbrowser
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build" / "FRB-privata" / "FRB-studenti-da-rifirmare.ipa"
CONFIG = ROOT / "Config" / "GoogleService-Info.plist"
RUN = "52184282216"
ARTIFACT = "18007135008"
DIGEST = "1761779353183bd70be377b6663596802244b601af31e511093a2b1f6cf63da8"
URL = f"https://github.com/Shin508/FRB/actions/runs/{RUN}/artifacts/{ARTIFACT}"
BUNDLE = "it.personale.stefy"
APP = "Payload/FRB.app/"
WIDGET = APP + "PlugIns/FRBWidget.appex/"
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
    require(all(isinstance(v,str) and re.fullmatch(r"[a-zA-Z0-9:_-]+",v) for v in values.values()),
            "File di configurazione client non valido.")
    with zipfile.ZipFile(io.BytesIO(raw)) as outer:
        require(outer.namelist()==["FRB-da-firmare.ipa"],"Struttura artefatto inattesa.")
        ipa = outer.read("FRB-da-firmare.ipa")
    with zipfile.ZipFile(io.BytesIO(ipa)) as src:
        names = src.namelist()
        require(len(names)==len(set(names)) and APP+"FRB" in names and WIDGET+"FRBWidget" in names and
                not any(n.endswith("GoogleService-Info.plist") for n in names), "IPA non valida.")
        info = plistlib.loads(src.read(APP+"Info.plist"))
        widget = plistlib.loads(src.read(WIDGET+"Info.plist"))
        require(info["CFBundleIdentifier"]==BUNDLE and widget["CFBundleIdentifier"]==BUNDLE+".widget"
                and info["FRBAppGroup"]==widget["FRBAppGroup"]=="group."+BUNDLE and info["MinimumOSVersion"]=="17.0",
                "Identificativi dei target non compatibili con questa versione.")
        require(all(not info.get(k) for k in [*CLIENT,"FRBAccountURL"]),"Il pacchetto contiene già impostazioni private.")
        info.update(values,FRBAccountURL="firestore",FRBAttest="NO",FRBMessaging="NO",FRBPushURL="")
        patched = plistlib.dumps(info,fmt=plistlib.FMT_BINARY,sort_keys=False)
        output.parent.mkdir(exist_ok=True,parents=True)
        require(not output.exists() and not output.is_symlink(), "La copia privata esiste già. Conservala prima di riprovare.")
        with tempfile.TemporaryDirectory(dir=output.parent) as temp:
            path = Path(temp, "FRB.ipa")
            with zipfile.ZipFile(path, "w") as out:
                for entry in src.infolist():
                    data = patched if entry.filename == APP+"Info.plist" else src.read(entry)
                    out.writestr(copy.copy(entry),data)
            with zipfile.ZipFile(path) as check:
                require(check.testzip() is None and check.namelist()==names and
                        plistlib.loads(check.read(APP+"Info.plist"))==info,"Copia danneggiata.")
                for name in names:
                    require(check.getinfo(name).external_attr == src.getinfo(name).external_attr,
                            "Attributi del pacchetto non conservati.")
            path.rename(output)


def discover():
    for folder in (ROOT/"build"/"FRB-privata", Path.home()/"Downloads"):
        for path in folder.glob("FRB-da-firmare*.zip"):
            if path.is_file() and path.stat().st_size < 200_000_000 and hashlib.sha256(path.read_bytes()).hexdigest()==DIGEST:
                return path
    return None


def main():
    require(re.fullmatch("[a-f0-9]{64}",DIGEST),"La compilazione per iPhone è ancora in corso.")
    archive = discover()
    if not archive:
        print("Scarica lo ZIP originale da GitHub con il tuo account, senza estrarlo.", URL)
        webbrowser.open(URL)
        entered = input("Premi Invio dopo il download oppure trascina qui lo ZIP e premi Invio: ").strip().strip('"')
        archive = Path(entered) if entered else discover()
    require(archive, "ZIP non trovato o non corrispondente alla build richiesta.")
    make(archive,CONFIG,OUT,DIGEST)
    print("Copia privata verificata:", OUT)
    print("Prima di installarla firma di nuovo app e widget con lo stesso App Group. Non pubblicare questa copia.")


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,KeyError,EOFError,zipfile.BadZipFile,plistlib.InvalidFileException) as exc:
        print(str(exc) if type(exc) is ValueError else "Controlla il file Firebase e lo ZIP di GitHub.")
        sys.exit(1)
