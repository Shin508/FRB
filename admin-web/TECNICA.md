# FRB · Portale di Amministrazione

## Sorgenti e pacchetto

Il ramo `frb-app` riceve tutti i push iOS, compresa la build 13 e la relativa integrazione in `FRB/admin-web`. Il ramo `codex/frb-portale-byethost` conserva la base web della build 9. Prima di pubblicare il portale aggiornato verifica le regole per `suspensionNotices` e `profilePhotos` descritte in `FRB/docs/Firebase.md`. La cartella di lavoro separata su Windows si chiama `SitoFRB`. Per trasferire aggiornamenti tra le due cartelle confrontare solo i sorgenti, escludendo dati locali, file compilati, log, dipendenze e vecchie copie di integrazione. La pubblicazione ByetHost è a cura del proprietario, secondo [README.md](README.md).

L’HTML della radice distingue l’avvio da un server statico locale e quello da Vite. Con Live Server nella cartella del progetto si serve direttamente `dist`. Se un server statico locale serve la radice, `scripts/avvio.js` verifica la presenza della build prima di aprirla. Con Vite viene usato `src/main.jsx`. L’anteprima di produzione funziona senza leggere la configurazione sorgente. La verifica del pacchetto esclude la configurazione locale, i riferimenti agli emulatori e le mappe dei sorgenti. Per identificare lo ZIP corrente usare `Get-FileHash -LiteralPath FRB-Admin-Web.zip`. Le date interne dei file possono cambiare a ogni compilazione.

Il client Web è registrato nel progetto Firebase preesistente. La configurazione pubblica del browser è esclusa da Git e incorporata nella build. Le credenziali amministrative non sono necessarie. L’app usa lo stesso database Standard e il provider password. MFA risulta disattivata. Il vecchio worker Windows resta dismesso.

La versione da installare è l’IPA privata generata localmente. Non distribuire lo ZIP della CI come app configurata. Il proprietario deve rifirmare app e widget con i rispettivi identificativi e lo stesso App Group. Conservare la versione precedente per il ripristino.

## Dati e permessi

- users è domanda, profilo e concessione. Il portale verifica la propria identità, email, ruolo e stato, poi richiede al server una lettura amministrativa su un identificativo riservato del registro. Le regole controllano l’UID in appConfig/owner e la revoca. Sessione e cache Firestore in memoria. Un ricaricamento chiude l’accesso. L’inattività scade dopo 15 minuti.
- Le decisioni aggiornano con transazione users, auditLogs e notifications/{uid}/items verificando versione e data. Il registro è di sola aggiunta per i client. Le nuove funzioni chiedono anche password recente. Il registro del client non costituisce una prova inviolabile.
- appConfig/settings.portal contiene configurazione e orari. configHistory conserva le versioni. school registra cataloghi per anno e classe. Le autorizzazioni operative rimangono nel profilo. La prima configurazione va salvata esplicitamente dal proprietario dopo l’aggiornamento iOS.
- announcements resta la bacheca precedente. dispatch contiene la destinazione e gli orari dei nuovi messaggi. La lettura puntuale del contenuto in bulletins verifica destinatario e finestra temporale sul server. L’app legge fino a 50 metadati per gruppo di destinatari, 5 per il controllo urgente facoltativo. Nessuna push a dispositivo chiuso.
- tickets e replies sono leggibili dal titolare e dall’amministratore, privateNotes solo dall’amministratore. L’app consulta le ultime 50 richieste e 100 risposte. La rimozione dell’account include richieste e risposte. Verificare manualmente note, registro e copie.
- Elenco e coda usano pagine da 25. Ricerca libera, filtri avanzati e statistiche possono richiedere la prima lettura completa dei profili a blocchi di 250, poi aggiornamenti incrementali su updated. I listener Web seguono profilo, coda limitata e foto visibili. La dashboard usa aggregazioni e aggiornamento a vista ogni cinque minuti. Consultare REGOLE.json per limiti e revisione.

## Foto, versione 1.2

Avatar osserva `profilePhotos/{uid}` solo vicino allo schermo e interrompe la lettura quando la riga esce dalla vista. Visualizza il JPEG del server dopo il controllo delle dimensioni. In assenza di un’immagine valida usa le iniziali. Nessuna copia in localStorage, nei report, nelle schede utente esportate o nei file pubblicati. Il calcolo base delle letture esclude gli accessi alle foto, le riconnessioni e le relative verifiche dei permessi. Vedi la sezione Foto profilo di `docs/Firebase.md`.

## Cancellazione dal portale 1.1

Usare le regole aggiornate prima del sito. Due transazioni, ognuna con evento di registro, sostituiscono il profilo non amministrativo con un segnaposto e lo portano da cleanup ad auth. La prima verifica versione e timestamp ed elimina anche i vecchi riferimenti per UID e l’eventuale avviso di sospensione. Dalla 1.2 elimina anche la foto nello stesso commit. Nel mezzo il browser elimina in piccoli lotti notifiche, post dell’autore, token, risposte, note dei ticket prima dei ticket e coppie bulletin/dispatch con quel solo destinatario. Al superamento della finestra di cinque minuti riautenticarsi per riprendere. Il registro descrive il flusso del client, le regole non possono verificare che una query non abbia più risultati.

Lo strumento Windows manuale richiede Node 24, npm ci con dipendenze di sviluppo e la sessione gcloud dedicata FRBHost. Usa Firebase Admin con token breve in memoria. Opera solo su un UID per volta dopo verifica del proprietario, dello stato auth, del registro e della conferma. Dopo il controllo di assenza dell’identità rimuove i metadati di ripresa e registra eraseLogin. Nessun servizio in ascolto. La cancellazione personale iOS rimane indipendente. In caso di errore controllare lo stato prima di riprovare, verificare gli eventuali residui e proteggere i backup.

## Riproduzione dei controlli

In `admin-web` usare Node 24 e `npm ci`. Eseguire `npm test`, `npm run build`, `npm run test:avvio` e `node tests/visual.mjs`. Per la build occorre la configurazione locale descritta in [Prima compilazione](README.md#prima-compilazione). Installare i motori di prova con `npx playwright install chromium firefox webkit`. Chrome, Edge e Brave vengono rilevati separatamente in Windows. Per verificare le dipendenze usare `npm audit`.

Per l’integrazione servono Java 25 e gli emulatori. Dalla radice FRB eseguire il comando seguente. Il test avvia autonomamente Vite sulla porta 5181. Se gli emulatori sono già aperti usare invece `npm run integration` dalla cartella del sito con FIRESTORE_EMULATOR_HOST e FIREBASE_AUTH_EMULATOR_HOST impostati rispettivamente a `127.0.0.1:8080` e `127.0.0.1:9099`.

```sh
npx -y firebase-tools@16.0.1 emulators:exec --project demo-frb --only auth,firestore "npm --prefix admin-web run integration"
```

Le prove azzerano esclusivamente i dati sintetici dell’emulatore. Leggono il file firestore.rules della copia di FRB. Per ripetere le sessioni autenticate nei cinque browser aggiuntivi impostare `FRB_ALL_BROWSERS=1` con tutti i motori installati. La modalità emulator inoltra solo le chiamate Firestore di test al servizio in loopback tramite Vite, per evitare gli errori di reinvio delle richieste di WebKit su Windows. La build rifiuta questa modalità. La configurazione reale non serve ai test con emulatori.

I controlli su Windows includono sei prove JS, i controlli dell’apertura, schermate da 320 a 1440 pixel, sessioni da proprietario, esclusione dei ruoli senza permessi, directory, approvazioni, cambio classe, sospensione e ripristino, assistenza e note private, avvisi, manutenzione, promozione con annullamento, scadenza e logout. CSV ed Excel sono stati confrontati e il testo del PDF è stato riletto. La suite account separata comprende 2.000 profili e 100 sessioni sintetiche. WebKit su Windows non copre Safari su un dispositivo fisico.

## Stima Spark

Eseguire node scripts/estimate.mjs. Alle stime ordinarie di scripts/spark-cost.py si aggiungono una sessione Web, quattro panoramiche, quattro pagine, una lettura completa dei profili, dieci operazioni e venti consultazioni di assistenza. A 1.500 attivi si stimano 32.215 letture e 1.610 scritture al giorno. A 2.000 si stimano 42.221 e 2.110. Un controllo urgente vuoto aggiuntivo per ciascuno, stimato con quattro letture incluse le regole, porterebbe il totale a 50.221. Il controllo è disattivato inizialmente. I costi reali variano con letture dipendenti, riconnessioni e contenuti. Consultare le [quote ufficiali](https://firebase.google.com/docs/firestore/quotas) e i [criteri di conteggio](https://firebase.google.com/docs/firestore/pricing).

## Ripresa, rilascio ed emergenze

1. Controllare [CI iOS 52](https://github.com/Shin508/FRB/actions/runs/52409352712) e [CI account e portale](https://github.com/Shin508/FRB/actions/workflows/firebase.yml). Verificare che iOS, regole e indici coincidano con quelli testati. Non usare dati reali per le prove.
2. Verificare lo ZIP dell’artefatto con il digest SHA-256 fornito da GitHub prima di eseguire `python scripts/host_ipa.py PERCORSO_ZIP SHA256_GITHUB` in FRB. Nessuna IPA privata deve essere inclusa nel sito o in Git.
3. Prima di ogni rilascio, verificare che la versione pubblicata corrisponda alla base attesa e ripetere il backup privato come descritto in docs/Firebase.md. Distribuire i nuovi indici in modo additivo sul solo progetto frb-francesco-redi, attendere READY, quindi pubblicare soltanto le regole. Verificare contenuto pubblicato, proprietario e dati. Non distribuire Auth o Hosting insieme alle regole.
4. Aggiornare l’app, pubblicare il contenuto dello ZIP sul dominio HTTPS dedicato, controllare login e impostazioni prima del primo salvataggio. Verificare su telefono reale ricezione, assistenza e funzionamento a PC spento.
5. In emergenza sospendere gli accessi interessati, salvare lo stato e ritirare il sito. Ripristinare il precedente ZIP o la configurazione da Storico. Prima di tornare alle regole ba59c95 controllare i nuovi campi, le concessioni e i documenti aggiunti. Non sovrascrivere i profili col backup e non riavviare il worker. Le regole precedenti non supportano le nuove raccolte. Conservare una via di recupero IAM indipendente.
