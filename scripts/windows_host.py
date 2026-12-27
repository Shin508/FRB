"""FRB Windows host. Interacts only with the selected Firebase project.
The PC is an outbound worker. It never publishes an HTTP port.
"""
import argparse
import threading
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "backend" / "accounts"
DATA = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "FRBHost"
GC = DATA / "gcloud"
ADC = GC / "application_default_credentials.json"
PROJECT = "frb-francesco-redi"
ACCOUNT = "frb-pc-host"
SA = ACCOUNT + "@" + PROJECT + ".iam.gserviceaccount.com"
ROLE = "frbPcUsers"
PERMS = {"firebaseauth.users.get", "firebaseauth.users.update", "firebaseauth.users.delete"}
TASK = "FRB-Account-PC"
CLI_VERSION = "16.0.1"
CLI_HOME = DATA / ("firebase-cli-" + CLI_VERSION)
PAUSE = DATA / "fermo"
STATUS = DATA / "stato.txt"


class Problem(Exception):
    pass


def require(ok, message):
    if not ok:
        raise Problem(message)


def executable(name):
    found = shutil.which(name)
    if found:
        return found
    if name == "gcloud.cmd":
        for env in ["LOCALAPPDATA", "ProgramFiles", "ProgramFiles(x86)"]:
            path = Path(os.environ.get(env, "")) / "Google/Cloud SDK/google-cloud-sdk/bin/gcloud.cmd"
            if path.is_file():
                return str(path)
    raise Problem("Programma mancante: " + name)


def clean_env():
    excluded = ("GCLOUD_", "CLOUDSDK_", "GOOGLE_", "FIREBASE_", "FIRESTORE_", "FRB_", "STEFY_",
                "APNS_", "GMAIL_", "NODE_OPTIONS", "NODE_PATH")
    return {k:v for k,v in os.environ.items() if not k.upper().startswith(excluded)}


def run(args, *, capture=False, env=None, optional=False, seconds=900, cwd=ROOT):
    result = subprocess.run(args, cwd=cwd, env=env if env is not None else clean_env(),
                            stdout=subprocess.PIPE if capture else None,
                            stderr=subprocess.PIPE if capture else None, timeout=seconds)
    if result.returncode:
        if optional:
            return None
        raise Problem("Passaggio non riuscito con " + Path(args[0]).name +
                      ". Verifica rete, accesso e autorizzazioni. Puoi riprendere dal menu.")
    raw = result.stdout or b""
    return raw.decode("utf-16" if raw.startswith(b"\xff\xfe") else "utf-8", "replace").strip()


def google(*args, capture=True, optional=False):
    return run([executable("gcloud.cmd"), *args, "--project=" + PROJECT],
               env={**clean_env(), "CLOUDSDK_CONFIG":str(GC), "CLOUDSDK_CORE_DISABLE_PROMPTS":"1"},
               capture=capture, optional=optional)


def validate_adc(path=ADC):
    require(path.is_file() and not path.is_symlink(), "Manca l'accesso Google dedicato. Scegli Configura.")
    info = json.loads(path.read_text(encoding="utf-8-sig"))
    require(info.get("type") == "impersonated_service_account" and
            info.get("service_account_impersonation_url") ==
            "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/" + SA + ":generateAccessToken"
            and info.get("source_credentials",{}).get("type") == "authorized_user",
            "Credenziali diverse dall'identità dedicata prevista. Avvio bloccato.")


def runtime_env():
    validate_adc()
    return {**clean_env(), "GOOGLE_APPLICATION_CREDENTIALS":str(ADC), "GCLOUD_PROJECT":PROJECT}


def node(action, extra=None, **options):
    return run([executable("node.exe"), "server.js", action], cwd=APP,
               env={**runtime_env(), **(extra or {})}, **options)


def dependencies():
    major = int(run([executable("node.exe"), "--version"],capture=True).lstrip("v").split(".")[0])
    require(major >= 22, "Serve Node.js 22 o successivo.")
    print("Preparo il servizio e verifico le regole dei ruoli.",flush=True)
    try:
        import socket
        socket.getaddrinfo("registry.npmjs.org", 443)
    except OSError as exc:
        raise Problem("Windows non raggiunge registry.npmjs.org. Verifica DNS e connessione Internet.") from exc
    run([executable("npm.cmd"), "install", "--omit=dev", "--no-audit", "--no-fund",
         "--ignore-scripts", "--package-lock=false", "--fetch-retries=1", "--fetch-timeout=30000"],cwd=APP,seconds=300)
    run([executable("node.exe"), "--test", "policy.test.js"],cwd=APP)


def wait_for_identity():
    print("Attendo la disponibilità dell’identità tecnica su Google Cloud.")
    for delay in (0, 3, 6, 12, 24, 30):
        if delay:
            time.sleep(delay)
        if google("iam","service-accounts","describe",SA,"--format=value(email)",optional=True) == SA:
            return
    raise Problem("Identità ancora in propagazione. Attendi un minuto e ripeti Configura.")


def provision():
    try:
        executable("gcloud.cmd")
    except Problem:
        print("Installo gli strumenti ufficiali Google Cloud per Windows.")
        import webbrowser
        print("Apri l’installer scaricato dal sito ufficiale Google e verifica l’editore Google LLC.")
        print("Usa il percorso predefinito. Non è necessario inizializzare gcloud nel programma di installazione.")
        webbrowser.open("https://dl.google.com/dl/cloudsdk/channels/rapid/GoogleCloudSDKInstaller.exe")
        input("Terminata l’installazione, premi Invio qui per proseguire.")
        executable("gcloud.cmd")
    GC.mkdir(parents=True, exist_ok=True)
    print("Accedi a Google con il proprietario del progetto", PROJECT)
    print("Le configurazioni di gcloud per FRB rimangono in una cartella privata del profilo Windows.")
    google("auth", "login", capture=False)
    who = google("auth", "list", "--filter=status:ACTIVE", "--format=value(account)")
    require(re.fullmatch(r"[a-zA-Z0-9._+-]+@[a-zA-Z0-9.-]+",who) and
            not who.endswith(".gserviceaccount.com"), "Accedi con il tuo account personale Google.")
    require(google("projects", "describe", PROJECT, "--format=value(projectId)") == PROJECT,
            "Progetto Firebase non raggiungibile da questo account.")
    print("Progetto",PROJECT,"- utente Google",who)
    print("Il PC gestirà i documenti Firestore e gli utenti di FRB con l'identità",SA)
    require(input("Se sei il proprietario del progetto scrivi FRB per procedere: ").strip() == "FRB",
            "Nessuna modifica ai ruoli.")
    google("services","enable","iam.googleapis.com","iamcredentials.googleapis.com",capture=False)
    current = google("iam","service-accounts","describe",SA,"--format=value(email)",optional=True)
    if not current:
        google("iam","service-accounts","create",ACCOUNT,"--display-name=FRB-PC",capture=False)
        wait_for_identity()
    else:
        require(current == SA,"Identità non corrispondente.")
    print("Verifico i permessi necessari per gli account FRB.")
    found = google("iam","roles","describe",ROLE,"--format=json",optional=True)
    if found:
        role = json.loads(found)
        require(set(role.get("includedPermissions",[])) == PERMS and not role.get("deleted"),
                "Il ruolo esistente ha permessi diversi. Controlla IAM.")
    else:
        google("iam","roles","create",ROLE,"--title=FRB-PC-Users","--stage=GA",
               "--permissions="+",".join(sorted(PERMS)),capture=False)
    print("Assegno i permessi sul solo progetto FRB.")
    for role in ["roles/datastore.user","projects/"+PROJECT+"/roles/"+ROLE]:
        google("projects","add-iam-policy-binding",PROJECT,"--member=serviceAccount:"+SA,
               "--role="+role,"--condition=None")
    google("iam","service-accounts","add-iam-policy-binding",SA,"--member=user:"+who,
           "--role=roles/iam.serviceAccountTokenCreator","--condition=None")
    authorize_worker()
    verify_worker()


def authorize_worker():
    # The impersonation flow requests only cloud-platform. A positional account
    # makes gcloud 596 try to validate an OpenID token that this flow never requests.
    print("Nella finestra di Google seleziona lo stesso proprietario del progetto",PROJECT)
    google("auth","application-default","login","--disable-quota-project",
           "--impersonate-service-account="+SA,capture=False)
    validate_adc()


def verify_worker():
    print("Verifico il collegamento del PC ad Authentication e Firestore.")
    validate_adc()
    for attempt in range(9):
        if node("check",capture=True,optional=True,seconds=50) is not None:
            print("Connessione ad Authentication e Firestore verificata.")
            return
        if attempt != 8:
            time.sleep(10)
    raise Problem("Accesso al progetto non ancora disponibile. Controlla i permessi Google e riprova.")


def resume():
    require(GC.is_dir() and (APP/"node_modules"/"firebase-admin"/"package.json").is_file(),
            "Prima installa il gestore con la voce 1.")
    require(google("iam","service-accounts","describe",SA,"--format=value(email)")==SA,
            "Manca l’identità di FRB. Ripeti la configurazione con la voce 1.")
    if ADC.exists():
        validate_adc()
        if node("check",capture=True,optional=True,seconds=50) is None:
            authorize_worker()
    else:
        authorize_worker()
    verify_worker()
    deploy()
    schedule()


def firebase_command():
    # Keep the deployment tool separate from the server and the shared npx cache.
    CLI_HOME.mkdir(parents=True,exist_ok=True)
    entry=CLI_HOME/"node_modules"/"firebase-tools"/"lib"/"bin"/"firebase.js"
    version_file=CLI_HOME/"node_modules"/"firebase-tools"/"package.json"
    rc=CLI_HOME/"node_modules"/"rc"/"package.json"
    command=[executable("node.exe"),str(entry)]
    if not (entry.is_file() and version_file.is_file() and rc.is_file() and
            json.loads(version_file.read_text(encoding="utf-8")).get("version")==CLI_VERSION and
            run([*command,"--version"],optional=True,capture=True,seconds=35) is not None):
        print("Installo gli strumenti Firebase nella cartella privata del gestore. Attendi il completamento.")
        run([executable("npm.cmd"),"install","--prefix",str(CLI_HOME),"--cache",str(CLI_HOME/"cache"),
             "--no-audit","--no-fund","--ignore-scripts","--no-save","--package-lock=false",
             "--fetch-retries=2","firebase-tools@"+CLI_VERSION,"rc@1.2.8"],cwd=CLI_HOME)
        require(entry.is_file() and rc.is_file(),"Installazione degli strumenti Firebase incompleta.")
        run([*command,"--version"],seconds=35)
    return command


def deploy():
    print("Pubblico soltanto le regole e gli indici del progetto Firebase",PROJECT)
    print("Per le proposte facoltative Gemini e statistiche rispondi N.")
    print("Se Firebase propone di eliminare indici esistenti, rifiuta la rimozione.")
    cmd=firebase_command()
    run([*cmd,"login","--no-localhost"] if os.environ.get("FRB_MANUAL_LOGIN")=="1" else [*cmd,"login"])
    run([*cmd,"deploy","--project",PROJECT,"--only","firestore:rules,firestore:indexes"])
    record("Regole e indici pubblicati. Avvio del gestore da verificare.")


def owner():
    print("Usa solo il tuo account FRB con email verificata, studente attivo o con domanda in attesa.")
    print("Confronta l'UID con quello visibile in Firebase Authentication.")
    uid=input("UID Firebase del proprietario: ").strip()
    email=input("Email verificata del proprietario: ").strip()
    require(re.fullmatch("[a-zA-Z0-9_-]{1,128}",uid) and "@" in email, "Dati incompleti.")
    require(input("Per attivare il tuo ruolo amministratore scrivi CONFERMO: ").strip()=="CONFERMO",
            "Operazione annullata.")
    node("owner",{"FRB_OWNER_UID":uid,"FRB_OWNER_EMAIL":email},capture=True,seconds=75)
    print("Proprietario verificato. Aggiorna lo stato nell'app.")


def restart_worker():
    validate_adc()
    print("Riavvio il gestore con la nuova procedura per gli studenti.")
    PAUSE.touch()
    for _ in range(15):
        if not STATUS.exists() or "Gestore fermato" in STATUS.read_text(encoding="utf-8"):
            break
        time.sleep(1)
    schedule()


def pending_owner():
    # An operator must identify the request locally. Never accept a role or an identity from the phone.
    result=node("owner-candidate",capture=True,optional=True,seconds=60)
    require(result is not None, "Serve una sola domanda pendente con email verificata e nessun proprietario. Controlla lo stato.")
    account=json.loads(result)
    uid=account.get("uid","")
    email=account.get("email","")
    require(re.fullmatch("[a-zA-Z0-9_-]{6,128}",uid) and re.fullmatch(r"[^@\s]+@[^@\s]+",email)
            and email.isprintable(),"Risposta di Authentication non valida.")
    print("Unica richiesta verificata per",email)
    print("Questo account diventerà l’amministratore di FRB. Controlla che l’email sia la tua.")
    suffix=input("Inserisci gli ultimi 5 caratteri dell’UID da Authentication (Invio per annullare): ").strip()
    require(suffix==uid[-5:],"UID diverso o operazione annullata. Nessuna promozione.")
    confirmed=node("owner-pending",{"FRB_OWNER_UID":uid,"FRB_OWNER_EMAIL":email},
                   capture=True,optional=True,seconds=75)
    require(confirmed=="Owner verified","Impossibile verificare il proprietario. Controlla richieste e connessione.")
    (DATA/"prima-attivazione.txt").write_text(
        time.strftime("%Y-%m-%d %H:%M:%S")+" Amministratore verificato in Firestore e Authentication.\n",encoding="utf-8")
    print("Ruolo amministratore verificato in Firestore e Authentication.")
    restart_worker()


def record(status):
    STATUS.write_text(time.strftime("%Y-%m-%d %H:%M:%S") + " " + status + "\n",encoding="utf-8")


def worker():
    # The task scheduler prevents overlapping runs. No HTTP server, background login or device VPN.
    child=None
    try:
        while not PAUSE.exists():
            record("Connessione a Firebase in corso")
            child=subprocess.Popen([executable("node.exe"),"server.js","worker"],cwd=APP,
                env=runtime_env(),stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
                creationflags=subprocess.CREATE_NO_WINDOW)
            def monitor(pipe):
                automatic = False
                for raw in pipe:
                    if raw.startswith(b"FRB worker started. Student auto-activation."):
                        automatic = True
                        record("Gestore avviato. Accesso studenti automatico.")
                    elif raw.startswith(b"FRB worker started"):
                        record("Gestore avviato. Authentication e Firestore raggiunti.")
                    elif raw.startswith(b"FRB cannot reach"):
                        record("Connessione fallita. Controlla rete e accesso Google.")
                    elif raw.startswith(b"FRB request interrupted"):
                        record("Richiesta interrotta. Controlla rete e permessi.")
                    elif raw.startswith(b"FRB worker online"):
                        record("Gestore collegato a Firestore. Accesso studenti automatico." if automatic else "Gestore collegato a Firestore.")
            reader=threading.Thread(target=monitor,args=(child.stdout,),daemon=True)
            reader.start()
            while child.poll() is None and not PAUSE.exists():
                time.sleep(1)
            if child.poll() is None:
                child.terminate()
            child.wait()
            reader.join(2)
            if not PAUSE.exists():
                record("Servizio interrotto. Nuovo tentativo tra 30 secondi.")
                for _ in range(30):
                    if PAUSE.exists(): break
                    time.sleep(1)
    finally:
        if child and child.poll() is None:
            child.terminate()
        record("Gestore fermato")


def task_xml(user, python, script):
    return f"""<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Account FRB via Firebase. Nessuna porta in ingresso.</Description></RegistrationInfo>
  <Triggers><LogonTrigger><Enabled>true</Enabled><UserId>{escape(user)}</UserId></LogonTrigger></Triggers>
  <Principals><Principal id="FRB"><UserId>{escape(user)}</UserId><LogonType>InteractiveToken</LogonType>
    <RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable><ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <RestartOnFailure><Interval>PT1M</Interval><Count>3</Count></RestartOnFailure>
  </Settings>
  <Actions Context="FRB"><Exec><Command>{escape(str(python))}</Command>
    <Arguments>-I -X utf8 &quot;{escape(str(script))}&quot; worker</Arguments>
    <WorkingDirectory>{escape(str(script.parent.parent))}</WorkingDirectory>
  </Exec></Actions>
</Task>"""


def manual():
    validate_adc()
    PAUSE.unlink(missing_ok=True)
    print("Avvio in primo piano. Tieni aperta questa finestra. Per fermare usa Ctrl+C.")
    try:
        # Keep Node in the console so the operator sees connection and restart errors.
        node("worker",seconds=None)
    except KeyboardInterrupt:
        print("Gestore interrotto.")


def schedule():
    validate_adc()
    xml=DATA / "attivita.xml"
    user=run([executable("whoami.exe")],capture=True)
    python=Path(sys.executable).with_name("pythonw.exe")
    require(python.is_file(),"Manca pythonw.exe nella cartella Python.")
    text=task_xml(user,python,Path(__file__).resolve())
    sch=executable("schtasks.exe")
    print("Configuro l’avvio del gestore all’accesso Windows.")
    existing=run([sch,"/Query","/TN",TASK,"/XML"],capture=True,optional=True)
    if existing is None:
        require(not xml.is_symlink(),"File di attività non valido.")
        xml.write_text(text,encoding="utf-16")
        if run([sch,"/Create","/TN",TASK,"/XML",str(xml)],optional=True) is None:
            print("Windows non ha registrato l’avvio automatico per questo utente.")
            if input("Per tenere acceso il gestore in questa finestra scrivi AVVIA: ").strip()=="AVVIA":
                manual()
                return
            raise Problem("Attività non registrata. Per l’avvio manuale scegli 10.")
    else:
        require(str(Path(__file__).resolve()).casefold() in existing.replace("\x00","").casefold()
                and " worker" in existing, "Esiste un'altra attività con lo stesso nome. Nessuna sovrascrittura.")
    if PAUSE.exists():
        time.sleep(2)
        PAUSE.unlink(missing_ok=True)
    run([sch,"/Run","/TN",TASK])
    time.sleep(6)
    status()


def status():
    print(STATUS.read_text(encoding="utf-8").strip() if STATUS.is_file() else "Nessun avvio registrato.")
    if STATUS.exists() and time.time()-STATUS.stat().st_mtime>150 and not PAUSE.exists():
        print("Nessuna conferma recente dal gestore. Controlla lo stato dell’attività e la connessione.")
    run([executable("schtasks.exe"),"/Query","/TN",TASK],optional=True)
    node("check",seconds=60)
    if not PAUSE.exists() and STATUS.is_file() and time.time()-STATUS.stat().st_mtime < 150:
        if any(s in STATUS.read_text(encoding="utf-8") for s in ("Gestore avviato.", "Gestore collegato")):
            print("FRB è connesso. Puoi chiudere questa finestra. Per il controllo successivo scegli 2.")


def setup():
    DATA.mkdir(parents=True,exist_ok=True)
    print("Il gestore parte al tuo accesso a Windows. Il PC deve essere acceso, connesso e non in sospensione.")
    dependencies()
    provision()
    deploy()
    schedule()


def package_ipa():
    run([sys.executable,"-I","-X","utf8",str(ROOT/"scripts"/"host_ipa.py")])


def menu():
    options={"1":setup,"2":status,"3":owner,"4":schedule,"5":stop,"6":deploy,"7":provision,
             "8":package_ipa,"9":resume,"10":manual,"11":pending_owner,"12":restart_worker}
    print("\nFRB | Account su questo PC tramite Firebase\n")
    print("1   Configura e avvia\n2   Verifica stato\n3   Attiva il proprietario")
    print("4   Avvia o riprendi\n5   Ferma\n6   Aggiorna regole e indici\n7   Rinnova accesso Google")
    print("8   Prepara IPA privata per Firebase")
    print("9   Riprendi da accesso Google, regole e avvio")
    print("10  Avvio manuale in questa finestra")
    print("11  Rendi amministratore l’unico richiedente e riavvia il gestore")
    print("12  Riavvia il gestore aggiornato")
    print("0   Esci")
    selected=input("\nScelta: ").strip()
    if selected in options:
        options[selected]()


def stop():
    DATA.mkdir(parents=True,exist_ok=True)
    PAUSE.touch()
    print("Arresto dell’attività richiesto. Se usi la voce 10, premi Ctrl+C nella finestra di avvio manuale.")


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("action",choices=["menu","setup","worker","status","owner","stop","start","deploy"])
    command=parser.parse_args().action
    try:
        {"menu":menu,"setup":setup,"worker":worker,"status":status,"owner":owner,
         "stop":stop,"start":schedule,"deploy":deploy}[command]()
    except (OSError,ValueError,Problem,subprocess.TimeoutExpired,EOFError) as error:
        if command=="worker":
            record("Errore di avvio. Apri FRB-Host e verifica lo stato.")
        else:
            if isinstance(error,Problem):
                print(str(error))
            elif isinstance(error,OSError):
                print("Errore Windows",getattr(error,"winerror",None) or error.errno,
                      "su",Path(error.filename).name if error.filename else "file o programma",error.strerror or "")
            elif isinstance(error,subprocess.TimeoutExpired):
                print("Tempo scaduto durante",Path(error.cmd[0]).name,". Verifica la rete e riprova.")
            else:
                print("Dati incompleti o non validi. Controlla accesso e file.")
        sys.exit(1)
