# FRB per iPhone e iPad

FRB include l’indice delle circolari pubblicate nell’archivio della scuola e lo aggiorna tramite HTTPS. La ricerca per numero e titolo copre tutte le pagine. Ogni pagina mostra fino a 20 risultati. Aprendo una voce, l’app recupera testo e allegati dal sito ufficiale.

Progetto SwiftUI per iOS 17 e successivi. Le cinque schede principali usano una barra compatta traslucida con il logo della scuola. Se lo spazio è ridotto, la barra dà priorità al titolo e ai comandi.

## Mappa del progetto in Obsidian

Nel vault locale **FRB** apri [Indice](obsidian://open?vault=FRB&file=Mappa%20FRB%2FIndice) o [Francesco Redi.canvas](obsidian://open?vault=FRB&file=Mappa%20FRB%2FFrancesco%20Redi.canvas). Le note collegano schermate, dati, servizi, sorgenti e test. Ogni modifica o rimozione richiede il corrispondente aggiornamento in Obsidian. [AGENTS.md](AGENTS.md) descrive il percorso e i controlli da eseguire. Il vault resta sul computer.

## Privacy e uso personale

Questa versione è un progetto personale indipendente. La schermata **I tuoi dati in FRB** appare prima della registrazione e dopo l’aggiornamento. È sempre disponibile in **Scuola → Impostazioni → Come usiamo i dati**. Continua registra sul dispositivo la versione dell’avviso mostrato. I permessi si scelgono nelle singole funzioni. Il client può funzionare senza backend personale. Anche senza backend, il sito della scuola riceve le richieste HTTPS delle circolari. Gli aggiornamenti automatici si possono disattivare in **Privacy e assistente**.

Prima di una distribuzione scolastica occorre chiarire con l’istituto e il suo RPD chi decide finalità e mezzi per ciascun trattamento. Documentare basi giuridiche, destinatari, fornitori, eventuali trasferimenti extra SEE, conservazione e backup, contatti e modalità per esercitare i diritti. Valutare i rischi per i minori, la necessità di una valutazione d’impatto, la gestione degli incidenti e l’autorizzazione a riutilizzare materiali e marchi. Adattare l’informativa alle decisioni effettive. Non condividere il token o il backend monoutente tra studenti.

L’attivazione dell’IA è facoltativa e riservata in questa versione a chi dichiara di avere almeno 14 anni. Il dispositivo salva un interruttore. L’autodichiarazione non verifica l’età e non raccoglie il consenso di un genitore. Valutare un meccanismo appropriato prima dell’uso con studenti. La soglia italiana per i servizi online basati sul consenso va distinta dai trattamenti scolastici con altre basi giuridiche.

Riferimenti per la verifica con l’istituto — [GDPR, in particolare artt. 2, 5–8, 12–22, 25, 28, 32–35 e 44 ss.](https://eur-lex.europa.eu/eli/reg/2016/679/oj/?locale=it), [Garante e minori](https://www.garanteprivacy.it/it/temi/minori), [legge 132/2025, art. 4](https://www.gazzettaufficiale.it/eli/id/2025/09/25/25G00143/SG), [regolamento IA, art. 50](https://eur-lex.europa.eu/eli/reg/2024/1689/oj/ita).

## Stato della consegna

Il pacchetto contiene un progetto Xcode apribile, sette widget, le suite XCTest e XCUITest, il backend Python, la configurazione di esportazione e un workflow macOS che si avvia su push al ramo principale o manualmente. Il workflow [Test e compilazione iOS](https://github.com/Shin508/FRB/actions) compila la Release per dispositivo e verifica l’app sui simulatori. L’IPA richiede una firma per l’installazione. Le prove su dispositivi fisici e le misure delle prestazioni restano separate.

### Verifiche eseguite il 6 dicembre 2026

- Un ciclo del monitor ha acquisito 20 circolari dal sito ufficiale e le ha salvate nel database temporaneo di collaudo. Il feed RSS conteneva 10 voci. L’archivio HTML ne presentava 20 sulla prima pagina.
- La circolare 207 ha restituito titolo, data del 4 dicembre 2026 e testo originale. Il suo collegamento «Genera PDF» ha restituito HTTP 500 dal sito scolastico.
- La 197 esponeva quattro PDF allegati. Il bando è stato scaricato e il controllo con pypdf ha estratto testo da sette pagine. La verifica del lettore PDFKit su iOS resta da eseguire.
- I test Python hanno verificato estrazione, filtri URL, duplicati, revisioni, transazioni, intervalli silenziosi, API autenticata, preferenze, cancellazione dispositivi, rispetto di robots.txt, richieste condizionali, coda APNs e proxy Gemini. Per Apple e Google sono stati usati trasporti di test.
- I controlli statici verificano sintassi Swift, riferimenti del progetto, plist, storyboard, risorse e schema di build. Il controllo dei tipi con l’SDK Apple richiede Xcode.
- I test iOS vengono eseguiti su macOS. Per verificare la versione corrente consulta il workflow sul relativo commit.

## Aprire il progetto

1. Su macOS con Xcode 26, dalla radice esegui `swift scripts/configure-firebase.swift` e apri FRB.xcodeproj. Usa un runtime simulatore iOS 17 o successivo. Xcode 26 con SDK iOS 26 abilita anche il codice per le superfici Liquid Glass.
2. Seleziona lo schema condiviso FRB e un simulatore iPhone. Usa Product → Test per le suite e Product → Run per aprire l’app.
3. Alla prima apertura il benvenuto con logo, archi blu, nome della scuola e tricolore dura 4 secondi. Agli avvii successivi e al rientro dallo sfondo dura circa 2,8 secondi, con il marchio più piccolo. Con Riduci movimento o risparmio energetico resta una dissolvenza della stessa durata complessiva. Dopo il benvenuto crea il profilo e segui la guida o scegli **Salta**. Per usare i servizi personali, apri Scuola → Impostazioni. Orario, attività, raccolte e documenti si salvano sul telefono. Le lezioni ricorrenti seguono il calendario Europe/Rome. Il prossimo giorno scolastico deriva dall’orario settimanale inserito, senza un calendario automatico delle festività.
4. Apri Circolari, cerca un numero o un titolo e seleziona il risultato. Il testo completo si carica alla prima apertura. Tocca un allegato per salvarlo sul telefono. Le copie già acquisite rimangono disponibili offline.

## Documenti e foto

In **Scuola → Documenti → Importa** scegli **Da File** oppure **Dalla galleria**. Puoi selezionare più foto. FRB salva sul dispositivo solo gli elementi scelti, fino a 20 MB ciascuno, senza ritagliare le immagini. Se due file hanno lo stesso contenuto, trovi una sola copia.

Un singolo elemento si apre subito. Le foto importate insieme compaiono in **Ultima importazione**. Nell’elenco vedi le miniature di immagini e PDF e un estratto dei file di testo. Tocca **Apri anteprima** per consultare il documento con Quick Look. Per altri formati la disponibilità dell’anteprima dipende da iOS. Le foto possono contenere metadati, compresa la posizione. Controllali prima di condividere il file o includerlo nell’esportazione.

## Widget su iPhone

1. In **Scuola → Impostazioni → Widget e Siri** attiva solo le sezioni che vuoi rendere visibili. Le nuove voci sono spente all’inizio. Il vecchio interruttore dell’orario mantiene la sua impostazione.
2. Tieni premuto uno spazio vuoto sulla Home, apri la galleria dei widget e cerca **Francesco Redi**. Puoi aggiungere più widget, anche di dimensioni diverse. Sono disponibili i formati piccolo, medio e grande e il rettangolo per la schermata di blocco.
3. Tocca una sezione per aprirla. Una voce disattivata porta alle impostazioni. Il tema segue Aspetto di FRB quando iOS consente i colori originali. Con la tinta di sistema e sulla schermata di blocco il widget si adatta ai colori di iOS.

| Widget | Cosa mostra |
| --- | --- |
| Raccolte di classe | Raccolte aperte per scadenza, con il numero di partecipanti a posto. |
| Ultime circolari | Ultime pubblicazioni in archivio. Per limitare i risultati attiva **Solo per il mio profilo**. Tocca un titolo per aprire la circolare. |
| Circolari e raccolte | Due aree toccabili. Attiva entrambe le voci per vederle insieme. |
| Agenda | Eventi dei calendari visibili e promemoria incompleti collegati da Scuola → Agenda. |
| Attività | Compiti e verifiche da finire, in ordine di scadenza. |
| Prossime lezioni | Primo giorno con lezioni a partire da domani. L’opzione abilita anche la lettura delle lezioni con Siri. |
| Circolari dal sito | Legge il feed pubblico direttamente dalla scuola, anche quando manca il gruppo condiviso. Funziona senza il filtro del profilo e resta attivo con il blocco di FRB. Per interrompere le richieste rimuovi il widget. |

### Sincronizzazione dopo la rifirma

Installa la versione 2.1 mantenendo l’estensione **FRBWidget** e il gruppo condiviso. Apri FRB, prosegui dopo l’informativa, attiva le sezioni in **Widget e Siri** e aggiungi i widget alla Home. Il widget delle lezioni già presente continua a mostrare l’orario. Per le circolari scegli una nuova voce nella galleria.

**Sincronizza ora** rilegge l’agenda e aggiorna le circolari se attive, quindi chiede il ricaricamento dei widget. La data di lettura compare dopo che l’estensione ha letto la copia corrente. Una firma che rimuove il gruppo impedisce lo scambio dei dati personali. Se non riesci a mantenerlo, usa **Circolari dal sito**. Il widget conserva i titoli pubblici con data e collegamento, riprova dopo circa mezz’ora e mostra la copia precedente per un massimo di un giorno in caso di errore.

FRB aggiorna la copia locale quando cambiano i dati nell’app. Il controllo RSS in background aggiorna anche le circolari senza filtro. Per aggiornare il filtro del profilo o rileggere i dati e i permessi Apple riapri FRB. WidgetKit decide i tempi di visualizzazione. Se la copia non è disponibile dopo la rifirma, controlla che l’IPA mantenga l’estensione e lo stesso App Group autorizzato per entrambi i target.

## Account FRB e Firebase

Il progetto Spark usa Authentication email/password e Firestore Standard in europe-west8. Per gli account sul PC, iPhone e iPad contattano solo Firebase. Il gestore Node in `backend/accounts` apre connessioni in uscita verso Firebase. Il telefono non deve raggiungere l’indirizzo del PC, installare una VPN o collegarsi al suo Wi-Fi. Il servizio personale FastAPI per posta e circolari resta indipendente. Archivio privato, credenziali Gmail, chat e documenti non passano dal gestore.

L’IPA pubblica senza configurazione privata mantiene il profilo locale. Per il servizio con account serve una copia configurata con Firestore o con l’API HTTPS dedicata. In alternativa il simulatore Debug supporta `-FRBEmulators`. Dopo l’associazione con un account reale il profilo locale non si riapre in assenza della configurazione. Le CI usano soltanto dati fittizi.

### PC Windows come gestore degli account

1. Sul PC del proprietario servono Windows con Utilità di pianificazione, Python 3.11 o successivo con pythonw, Node.js 22 o successivo con npm, accesso a Internet e l’account Google proprietario del progetto. Avvia `FRB-Host.cmd` e scegli **1**. La procedura installa le dipendenze Node e, se necessario, apre l’installer ufficiale di Google Cloud. Usa la cartella predefinita. Il programma può chiedere più accessi Google. Controlla ogni volta progetto e account. I servizi facoltativi non sono necessari.
2. Dopo la conferma locale viene preparata l’identità tecnica `frb-pc-host` limitata al progetto FRB. Il PC usa le credenziali predefinite Google con impersonificazione. L’identità dispone del ruolo utente Datastore per i documenti e di tre permessi sugli utenti Auth per leggere, aggiornare ed eliminare. Il proprietario può generare token temporanei di questa identità. Il profilo Windows contiene credenziali personali Google persistenti. Proteggilo, non sincronizzarlo e non condividere la directory di lavoro privata. Non generare chiavi del servizio. La procedura controlla Auth e Firestore prima di proporre la distribuzione delle regole e degli indici. Per la pubblicazione usa Firebase CLI 16.0.1 con rc 1.2.8 in una cartella separata dalla cache npx e dalle dipendenze di esecuzione. Verifica gli indici in console e rifiuta l’eventuale eliminazione di indici estranei.
3. L’attività `FRB-Account-PC` viene eseguita con i normali diritti dell’utente all’accesso Windows. Il menu **2** mostra stato, ora dell’ultimo riscontro e prova di connessione. **5** ferma il gestore anche per gli accessi successivi, **4** lo riavvia. **6** ripubblica regole e indici, **7** ripete la configurazione Google. Se l’identità è stata creata ma il secondo accesso, la pubblicazione o l’avvio si sono interrotti, usa **9** per riprendere da quel punto senza ricreare i ruoli. Nel browser scegli lo stesso proprietario del progetto. Per la dismissione ferma il gestore, rimuovi l’attività, revoca le autorizzazioni e le credenziali di FRB e richiudi le regole del progetto. Se Windows non registra l’attività, la voce **10** avvia il gestore in primo piano. Lascia aperta la finestra e fermalo con Ctrl+C. La procedura non cambia sospensione, firewall o router.
4. Metti il file client dell’app iOS in `Config/GoogleService-Info.plist`. Con **8** usa lo ZIP originale indicato da GitHub. Lo script controlla l’impronta SHA-256 della build, bundle e App Group. Scrive una copia privata in `build/FRB-privata/FRB-studenti-da-rifirmare.ipa` senza modificare lo ZIP originale. La modifica di Info.plist invalida la firma ad hoc. Occorre rifirmare app e widget con una firma Apple compatibile e lo stesso App Group. Per aggiornare la build consentita cambia insieme esecuzione, artefatto e impronta nello script, dopo i controlli CI. Su macOS in alternativa esegui `python3 scripts/accounts-config.py firestore` prima di compilare e firmare. Non caricare mai la copia privata nel repository.
5. Con il gestore connesso, compila il modulo nell’app e verifica l’email. Gli studenti ricevono subito il ruolo studente e l’accesso alla classe scelta, senza approvazione. I rappresentanti e i docenti attendono la decisione dell’amministratore. L’email verificata dimostra il controllo della casella. L’appartenenza alla classe è dichiarata dallo studente. Tienilo presente prima di condividere informazioni riservate in bacheca.
6. Per configurare il primo e unico proprietario, controlla sul PC UID ed email verificata in Authentication. La voce **3** accetta una richiesta in attesa oppure uno studente già attivo. Se esiste esattamente una domanda pendente e nessun proprietario, la voce **11** mostra la casella locale e confronta gli ultimi cinque caratteri dell’UID. Controlla che l’account sia il tuo prima di inserirli. Il server ricontrolla nella transazione che si tratti dell’unica richiesta, allinea profilo e domanda, verifica le autorizzazioni Auth e riavvia il gestore. La voce **12** riavvia soltanto il gestore dopo un aggiornamento. Aggiorna lo stato nell’app. Prova con un secondo utente di collaudo anche su rete mobile, accesso studente, approvazione di ruoli speciali, cambio classe, sospensione e revoca. Le push FCM e App Attest sono disattivate in questa copia. Restano gli avvisi interni. Per predisporre le push servono i requisiti Apple descritti sotto e ulteriori permessi di invio FCM.

#### Comportamento e limiti su Spark

- Firestore conserva una richiesta per UID in `frbJobs`. Le regole ammettono solo operazioni delimitate con email verificata e metadati corrispondenti al token. Il token ID rimane nell’intestazione HTTPS. Il gestore ricontrolla utente, revoca, stato, ruolo e versione, poi esegue le operazioni sui dati applicativi tramite Admin SDK. Le regole vietano l’accesso diretto a questi dati anche agli amministratori dell’app. Prima della distribuzione scolastica riesaminare le regole prototipali, le autorizzazioni IAM, il trattamento dei dati e le quote.
- Il PC deve essere acceso, connesso e con la sessione avviata. Le richieste vecchie di oltre 20 secondi non vengono avviate. Dopo un errore controlla lo stato prima di ripetere una modifica. Il gestore sostituisce la richiesta con la risposta, leggibile per meno di 90 secondi. Pulisce i documenti scaduti all’avvio e circa ogni minuto, fino a 200 per passaggio. I record possono rimanere memorizzati più a lungo durante un’interruzione. I dati applicativi hanno tempi separati.
- Due revisioni opache in `signals` e `frbMeta/config` consentono di controllare gli aggiornamenti ogni 20 secondi durante l’osservazione. Anche queste letture, le risposte e i controlli delle regole consumano le [quote Firestore](https://firebase.google.com/docs/firestore/quotas). Misura l’uso in console prima di ampliare il collaudo. Il gestore non rende il piano Spark illimitato.
- Test locali del programma Windows con `python -m unittest discover -s scripts -p "test*host*.py"`. Gli emulatori verificano anche le richieste REST del telefono e il passaggio dal gestore alla risposta privata.

### Collaudo senza account reali

Occorrono Node 22 o successivo, npm e JDK 25. Dalla radice del repository esegui questi comandi in un terminale con rete per scaricare gli strumenti.

```sh
npm --prefix backend/accounts install --ignore-scripts
npm --prefix backend/accounts test
npx -y firebase-tools@latest emulators:exec --project demo-frb --only auth,firestore "npm --prefix backend/accounts run integration"
npx -y firebase-tools@latest emulators:exec --project demo-frb --only auth,firestore "node backend/accounts/local.js"
```

L’ultimo comando rimane attivo. Avvialo sul Mac del simulatore. Auth ascolta su 9099, Firestore su 8080 e il servizio su 8787, tutti su loopback. Su Windows si possono eseguire le prove di backend indipendentemente da Xcode. Il servizio di prova imposta esplicitamente demo-frb e disabilita FCM. I dati degli emulatori sono temporanei.

1. Esegui `swift scripts/configure-firebase.swift`. I riferimenti alle sorgenti e ai pacchetti Firebase sono già nel progetto Xcode. Lo script idempotente li verifica e la CI controlla che non vi siano differenze o impostazioni Firebase private nell’IPA. In Xcode aggiungi `-FRBEmulators` in Run → Arguments dello schema FRB e scegli un simulatore. Per i test normali usa `bash scripts/test-ios.sh` senza opzioni dello schema personali.
2. Crea un’identità fittizia, apri il link di verifica emesso nel terminale Auth e tocca **Ho verificato l’email**. La conferma invia il modulo compilato. Se chiudi completamente l’app, al rientro devi ricompilare i dati della richiesta. La bozza resta solo in memoria. Il recupero consente di aprire il link nel browser o incollarlo nella schermata di reimpostazione.
3. Per il proprietario di prova usa l’UID dell’emulatore Auth. Per docenti e rappresentanti è visibile anche nella schermata di attesa del simulatore in modalità emulatore. Da un secondo terminale esegui `node backend/accounts/local.js owner UID_DI_PROVA EMAIL_DI_PROVA` dopo aver sostituito entrambi i valori. Il servizio richiede una corrispondenza esatta con la casella verificata e un profilo idoneo. Nessun ruolo amministrativo si assegna dal client e il proprietario non è sospendibile, eliminabile o sostituibile dal pannello.
4. Su un secondo simulatore verifica l’accesso immediato per lo studente. Ripeti il collaudo con rappresentante e docente. Per questi ultimi, come amministratore apri lo scudo in Scuola, verifica richiesta e classe ed effettua la decisione. La versione delle autorizzazioni cambia a ogni decisione. Il client verifica lo stato all’attivazione e ascolta gli aggiornamenti in primo piano. Offline restano utilizzabili i dati già aperti. Al primo avvio serve una verifica online. Le schermate amministrative si disabilitano quando la connessione risulta assente.
5. Le bacheche partono disattivate. Dopo il collaudo degli indici, attivale in Amministrazione → Gestisci servizi. Una classe è identificata da sede, sezione e indirizzo. I rappresentanti possono pubblicare avvisi, promemoria, scadenze e comunicazioni di raccolta. Quote, sigle e note dei partecipanti restano locali. I docenti condividono link HTTPS solo con il permesso dedicato. Le pubblicazioni mostrano al mittente la dicitura “Pubblicato da te”. Assistenza e gestione cooperativa delle quote non sono abilitate.

### Alternativa con API HTTPS propria

- Scegli un host controllato, preferibilmente UE. Esponi il servizio attraverso un proxy HTTPS su una radice dedicata, senza riscrivere /v1. Lascia il processo su loopback. Imposta limiti per indirizzo a monte, richieste JSON fino a 16 KiB, timeout superiore a 45 secondi per /v1/watch e log privi di payload, token ed email. Il limite in memoria è per processo. Prima di scalare, centralizza i limiti e sposta la distribuzione degli avvisi su una coda affidabile.
- Imposta `GCLOUD_PROJECT=frb-francesco-redi` e credenziali predefinite Google sul solo server. Usa un’identità dedicata con privilegi minimi per Auth, documenti Firestore e, se necessario, invio FCM. Non aggiungere le chiavi ai sorgenti. Non impostare variabili degli emulatori. Esegui `node backend/accounts/server.js`. Per il primo amministratore identifica di persona il proprietario e verifica email e UID in Auth. In un ambiente privato del server imposta temporaneamente `FRB_OWNER_UID` e `FRB_OWNER_EMAIL`, esegui `node backend/accounts/server.js owner` e rimuovi le due variabili. Nessun proprietario di produzione viene creato dalla CI.
- Rivedi le regole e gli indici prima della distribuzione. Con la CLI autenticata nel progetto corretto usa `npx -y firebase-tools@latest deploy --only firestore:rules,firestore:indexes --project frb-francesco-redi`. Attendi la prontezza degli indici prima di abilitare le bacheche. Non occorre distribuire Cloud Functions. Se si cambia provider o si amplia il bacino, ricontrollare quote Spark, regioni, uso delle letture e carico della directory che oggi legge le pagine da 50 per calcolare le statistiche.
- Sul Mac colloca il plist Apple in `Config/GoogleService-Info.plist` e genera le impostazioni escluse da Git con `python3 scripts/accounts-config.py https://HOST` sostituendo HOST. Il comando verifica progetto e bundle. Non cambiare il bundle alla rifirma senza registrare la variante e aggiornare la configurazione. I valori client sono leggibili nel binario. Non includere mai credenziali Admin SDK, token e chiavi APNs. Non distribuire agli studenti l’IPA di sviluppo.
- App Check è facoltativo per firme compatibili. Registra App Attest nella console per l’app corretta, abilita la capability e l’entitlement con ambiente coerente, prova su iPhone e abilita insieme `--attest` nel generatore e `FRB_APP_ID` sul server. L’app invia X-Firebase-AppCheck. Il server confronta l’ID Apple Firebase attestato. Non imporre App Attest a una build rifirmata incompatibile.
- Per FCM servono Push Notifications, profilo Apple e aps-environment coerenti con bundle e team, chiave APNs in Firebase Cloud Messaging, `--messaging` nel generatore, `FRB_FCM=1` sul server e consenso in Gestisci account. Il delegate inoltra manualmente il token APNs. Gli avvisi remoti hanno testo generico. Il centro notifiche interno funziona senza queste capability e conserva le 50 voci più recenti in vista. Le push del servizio personale sono distinte. Analytics e Crashlytics non sono integrati.

### Isolamento, privacy e limiti di esercizio

- L’archivio storico rimane sul dispositivo. Al primo ingresso reale si può associarlo una sola volta con autenticazione Apple o iniziare con uno spazio separato. Il profilo locale personalizza filtri e foto. Le autorizzazioni di classe provengono esclusivamente dal server. I nuovi account usano un percorso SwiftData e plist, una suite di preferenze e un servizio Keychain distinti. Alla chiusura vengono rimossi sessioni in memoria, notifiche locali e anteprime. Le autorizzazioni di sistema di EventKit restano legate al dispositivo.
- Firestore conserva users, registrationRequests, classes, classMemberships, announcements, notifications/{uid}/items, deviceTokens, signals, appConfig e auditLogs. La cronologia amministrativa contiene UID, operazione, timestamp, ruoli ed esito. Lo stato deleted impedisce l’accesso anche se la cancellazione si interrompe. Pianifica ogni giorno `node backend/accounts/server.js cleanup` sul server per completare le rimozioni e applicare le durate proposte di 90 giorni per notifiche, messaggi e dispositivi e 180 giorni per audit. Nessun processo di pulizia è schedulato dal repository. Concorda anche i termini delle richieste non concluse e le procedure per identità eliminate direttamente da Auth.
- L’esportazione Firebase è distinta dall’archivio personale. La rimozione dall’app richiede una nuova verifica della password e la conferma esplicita. Le copie esterne e gli altri dispositivi richiedono gestione separata. Provare recupero dopo errori di rete, cancellazione e revoca delle iscrizioni residue al servizio personale.
- Prima della distribuzione con minori, concordare con istituto e RPD informative, base giuridica, abilitazione dei docenti, verifica delle identità, moderazione, accessi ai registri, minimizzazione, trasferimenti e procedure di cancellazione. Completare il collaudo con firma reale, cambio di UID, blocco, Face ID, widget, offline, Gmail, EventKit e VoiceOver. Le prove degli emulatori non certificano la distribuzione.

## Profilo locale

Nel primo passaggio scegli un nome o un alias. Email, cognome e foto sono facoltativi. Con **Continua** passi a **La tua scuola**. Classe, indirizzo e sede sono facoltativi. Scegli fra Belpasso, Biancavilla e Paternò. Un secondo tocco sulla sede annulla la scelta. Puoi tornare indietro senza perdere i dati. Scrivi **3C Informatica**, **terza C RAM Elettronica** o **III C Liceo**. Puoi anche inserire la classe e usare **Scegli indirizzo**. Il riepilogo del filtro mostra cosa ha riconosciuto FRB. La sola sezione non basta a distinguere due corsi diversi. Il campo accetta fino a 64 caratteri. Puoi modificare anche i profili precedenti.

La scheda in alto mostra l’anteprima del profilo mentre scrivi. Puoi usare le iniziali o scegliere una foto dalla libreria. Sposta l’immagine dentro il cerchio, regola lo zoom con due dita o con il cursore e conferma con **Usa foto**. Il dispositivo conserva soltanto il ritaglio. Puoi ritagliarlo ancora dal profilo o scegliere di nuovo la foto originale.

Con **Crea profilo** o **Salva modifiche**, FRB confronta il profilo con le ultime 20 circolari e poi con il resto dell’archivio locale mentre usi l’app. La scheda **Circolari** apre automaticamente **La mia classe**, **Il mio indirizzo** o **La mia sede** in base ai dati disponibili. Anche **Oggi** mostra le due circolari più recenti riconosciute per il profilo. Con il solo indirizzo, gli avvisi limitati a sezioni specifiche restano da verificare. **Tutte** comprende anche gli avvisi incerti, quelli di altre sedi e quelli per cui manca il testo. Controlla l’originale, soprattutto per elenchi complessi e allegati. Le notifiche restano generali.

Con **Crea profilo** inizi la guida in 12 tappe. Tocca il riquadro illuminato o l’esempio per provare una funzione senza salvare dati. **Riprova** ripristina l’esempio. Usa **Avanti**, **Indietro** o l’indice delle tappe per spostarti. Se chiudi l’app riparti dalla tappa raggiunta. Le prove restano in memoria solo durante la guida. **Salta** e **Inizia** chiudono il tour. Puoi riaprirlo dal profilo.

Il cerchio in alto a sinistra su **Oggi** apre il profilo. Puoi anche raggiungerlo da **Scuola → Impostazioni**. Puoi cambiare i dati, inclusa l’email, modificare la foto e rivedere la guida. L’app controlla il formato dell’email senza verificare la proprietà della casella. Il profilo non richiede un server ed è indipendente dall’accesso Google.

**Blocca ed esci** mantiene il profilo e richiede l’autenticazione del dispositivo per rientrare. **Elimina profilo e dati** chiede conferma, cancella l’archivio locale e le credenziali di FRB, scollega Gmail e l’agenda, rimuove le notifiche locali e tenta la revoca delle push. In caso di errore remoto si può riprovare o scegliere la sola eliminazione locale. Restano i file esportati, gli eventuali backup, i permessi di sistema, i dati nelle app esterne e gli script su Google. Revoca le connessioni Google separatamente. Se trova un archivio personale privo di profilo da una versione precedente, FRB richiede l’autenticazione del dispositivo prima di ricollegarlo.

## Gmail su iPhone e iPad

Apri la scheda Gmail e scegli **Accedi con Google**. Scegli **Solo lettura** oppure **Lettura e invio**. Per ridurre i permessi di un account già collegato revoca la concessione precedente nelle [connessioni Google](https://myaccount.google.com/connections) e ricollegalo. Agenda è in **Scuola → Agenda**.

Dal menu dell’account scegli **Aggiungi account** per collegare più caselle. Lo stesso menu permette di cambiarle o scollegarle singolarmente. Verifica il mittente nel campo **Da** della nuova email. La ricerca e il filtro **Da leggere** si applicano ai messaggi caricati nella casella visibile. Su iPad, con spazio sufficiente, il messaggio si apre accanto all’elenco.

Il controllo locale segue tutte le caselle. Le push del servizio personale restano associate alla prima casella collegata. Scollegandola si disattiva l’iscrizione. Lo script Google esterno continua a controllare l’account con cui è stato autorizzato.

Il client OAuth iOS è configurato per `it.personale.stefy`. Durante la rifirma conserva questo Bundle ID e lo schema URL Google presente in Info.plist. Se la firma richiede un altro identificatore, registra un client iOS per il Bundle ID effettivo e aggiorna `GMAIL_CLIENT_PREFIX` in Config/Signing.xcconfig prima della build. Nel progetto Google Cloud del client abilita Gmail API. Se il consenso OAuth esterno è in fase di test, aggiungi il tuo indirizzo agli utenti di test. In questa modalità Google può chiedere di autorizzare nuovamente Gmail dopo sette giorni.

In **Scuola → Impostazioni → Notifiche** trovi il permesso iOS, l’ultimo controllo locale e la configurazione degli avvisi.

## Avvisi gratuiti con firma sideload

Google Apps Script controlla la posta in arrivo ogni minuto circa. Ogni cinque minuti legge anche la cronologia Gmail e il feed delle circolari. Gli avvisi arrivano su iPhone tramite Bark o ntfy, anche quando chiudi FRB o usi un’altra app. Il computer può restare spento dopo la configurazione. Il tocco sull’avviso ha come destinazione la scheda Circolari o Gmail di FRB.

1. Installa **Bark – Custom Notifications** sull’iPhone, consenti le notifiche e copia il tuo URL personale che inizia con `https://api.day.app/`. In alternativa puoi usare **ntfy**. [Bark su App Store](https://apps.apple.com/it/app/bark-custom-notifications/id1403753865) · [ntfy su App Store](https://apps.apple.com/it/app/ntfy/id1625396347)
2. Sul computer apri un **nuovo progetto Apps Script** con lo stesso account Gmail usato in FRB. Sostituisci il contenuto di `Code.gs` con il codice fornito nel progetto. [Nuovo progetto Google](https://script.google.com/create) · [Code.gs](notifications/apps-script/Code.gs)
3. Nell’editor Google apri **Impostazioni progetto** (ingranaggio) e attiva la visualizzazione del file manifest **appsscript.json**. Torna all’editor, sostituisci anche quel file e salva. Il manifest abilita la Gmail API nel progetto Google predefinito e richiede accesso alla posta in sola lettura. [appsscript.json](notifications/apps-script/appsscript.json)
4. Per **Bark**, in **Impostazioni progetto → Proprietà script** aggiungi `BARK_DEVICE_KEY`, incolla il tuo URL come valore e salva. La chiave consente di inviare avvisi al telefono e va tenuta privata. Seleziona **attivaFRB** nella barra dell’editor, premi **Esegui** e autorizza il progetto. Per usare **ntfy**, lascia assente la proprietà Bark e copia dalle proprietà del progetto personale il valore di **NTFY_TOPIC** che inizia con `stefy-`. Su iPhone tocca **+** in ntfy, scegli **ntfy.sh** e incolla il nome nel campo *topic*. Tienilo privato perché chi lo conosce può leggere e pubblicare avvisi.
5. **Verifica a schermo bloccato.** Chiudi FRB, blocca l’iPhone e dal computer esegui **provaFRB**. Attendi il banner «FRB · Prova». Poi fai arrivare un’email da un altro account e attendi il controllo successivo. Per verificare anche la scuola, attendi la prima nuova pubblicazione dopo l’attivazione.

Puoi seguire questi passaggi anche con la versione di FRB già installata. Nella nuova build li trovi in **Scuola → Impostazioni → Notifiche → Configura gli avvisi gratuiti**, insieme ai file da copiare e all’opzione per silenziare i duplicati locali dopo la prova.

Se hai già configurato il progetto Google, aggiorna i due file nello stesso progetto ed esegui di nuovo **attivaFRB**. Riutilizza il topic esistente e aggiunge il controllo al minuto. Il controllo Gmail rilegge una finestra di quindici minuti per recuperare messaggi comparsi in ritardo, scarta gli ID già contati e salva il numero di avvisi in attesa prima di contattare il servizio scelto. La scheda **Esecuzioni** registra quale servizio ha accettato ogni invio.

Il primo controllo registra il punto di partenza di ogni fonte. Il banner Gmail riporta solo il numero dei nuovi messaggi. Per le circolari il banner riporta il titolo pubblico più recente e raggruppa le pubblicazioni dello stesso controllo. Un errore su una fonte lascia proseguire l’altra. Dopo un errore temporaneo il controllo riprova e una risposta incerta del servizio può produrre un duplicato. Il tempo di arrivo dipende dal trigger Google, dalle quote gratuite e dalle impostazioni di notifica su iOS. Se la prova non arriva, controlla il permesso per la schermata di blocco e la chiave Bark o il topic ntfy. In Apps Script la scheda **Esecuzioni** mostra eventuali errori di Gmail, del feed o del servizio di notifica. [Quote Google](https://developers.google.com/apps-script/guides/services/quotas) · [Servizio ntfy](https://ntfy.sh/)

Per fermare entrambi i controlli esegui **disattivaFRB** nell’editor Google. Per scollegare il telefono elimina anche la proprietà Bark o rimuovi il topic da ntfy. Lo script è autonomo rispetto all’accesso Gmail sul telefono. Puoi revocare il suo permesso dalle connessioni del tuo account Google. Un account scolastico richiede che l’amministratore consenta Apps Script e la lettura Gmail.

## Generare l’IPA firmata

1. In Xcode → Settings → Accounts accedi al tuo account Apple sul Mac di build. Per il pacchetto con push e widget servono un team abilitato alle relative capability e profili validi per entrambi i target. Per una build di sviluppo registra l’iPhone sul team.
2. Imposta un bundle ID univoco e un App Group in Config/Signing.xcconfig. Registra il gruppo nel portale Developer. Il bundle del widget deriva da quello dell’app con il suffisso .widget.
3. In Signing & Capabilities seleziona il medesimo team su FRB e FRBWidget. Verifica Push Notifications sull’app e App Groups su entrambi. L’App Group deve corrispondere al valore di STEFY_APP_GROUP. Dopo la rifirma FRB riconosce anche le varianti con suffisso indicate in ALTAppGroups e il gruppo associato al nuovo identificatore dell’app, se autorizzati da iOS. Le chiavi private e i profili restano sul Mac.
4. Dalla radice del progetto, esegui il comando seguente con il Team ID effettivo. Il comando esegue prima i test sul simulatore, archivia per iphoneos ed esporta con Config/ExportOptions.plist.

```bash
APPLE_TEAM_ID=IL_TUO_TEAM_ID bash scripts/export-ipa.sh
```

Il percorso previsto è build/export/FRB.ipa. L’esportazione predefinita usa il metodo debugging con firma automatica. Per una distribuzione ad hoc usa un profilo per i dispositivi registrati e il metodo release-testing. Per TestFlight usa la distribuzione App Store Connect tramite Organizer.

Il workflow .github/workflows/ios.yml può essere avviato manualmente su un repository autorizzato con un runner macOS. Il contenuto di questa cartella, compreso .github, deve trovarsi alla radice del repository. Il workflow esegue i test e compila per iPhone, poi raccoglie il prodotto in una IPA da rifirmare.

Il workflow compila senza credenziali Apple e applica una firma ad hoc a estensione e app per rendere visibile la richiesta dell’App Group durante la rifirma. Per AltStore o Sideloadly, l’IPA da rifirmare richiede una firma valida per il dispositivo. Verifica dopo la rifirma che l’estensione sia presente e che App Group, bundle ID e ambiente APNs coincidano con quelli concessi dai profili. La disponibilità delle funzioni dipende dalle capability effettivamente autorizzate. Il nome file dell’IPA da solo non garantisce installabilità o funzionamento delle push.

Guida Apple alla distribuzione sui dispositivi di sviluppo. [Apple Developer](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)

## Servizio circolari e push

Il backend è personale, a singolo utente. FastAPI espone le API HTTPS dietro un reverse proxy. SQLite conserva le circolari, i token dispositivo e le consegne in attesa. Il monitor condivide il processo con il server web. Esegui una sola istanza con un solo worker e volume persistente.

Dalla cartella backend:

```bash
python3.14 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python -m unittest -v
export STEFY_TOKEN="$(python -c 'import secrets; print(secrets.token_urlsafe(48))')"
export STEFY_DB="$PWD/stefy.sqlite"
uvicorn service:app --host 127.0.0.1 --port 8000 --workers 1 --no-access-log
```

Per l’uso continuativo salva il token nel gestore dei segreti del servizio, configura il riavvio del processo e termina TLS con un certificato valido sul reverse proxy. Il token amministrativo protegge tutte le API, incluse le iscrizioni push. Configuralo solo sul tuo dispositivo personale. .env.example elenca le variabili. Il processo legge l’ambiente del sistema. Con Docker, passa il file compilato tramite --env-file, monta un volume scrivibile dall’UID 10001 in /data e i file segreti in sola lettura.

Per APNs configura APNS_TEAM_ID, APNS_KEY_ID, APNS_KEY_FILE e APNS_TOPIC. Il topic è il bundle ID effettivo dell’app firmata. APNS_KEY_FILE indica la chiave privata .p8 del tuo team sul server. Imposta APNS_PRODUCTION=0 per una build con entitlement development e 1 per production. Con la prima sincronizzazione il servizio stabilisce la base di confronto. Le nuove pubblicazioni successive generano una voce in coda per ciascun dispositivo iscritto. Le consegne transitorie si riprovano al controllo successivo. Un arresto dopo l’accettazione Apple e prima del commit può comportare un nuovo tentativo. Il servizio usa un collapse ID stabile per circolare.

In **Scuola → Impostazioni → Notifiche**, salva l’indirizzo HTTPS del servizio e il token, poi attiva **Push dal servizio personale** sotto Circolari. Per i soli avvisi locali non occorre il server. Puoi anche preconfigurare l’indirizzo con la variabile di build STEFY_PUSH_URL. Le push delle circolari usano il token del dispositivo. Per il controllo locale in background l’app consulta il feed, lasciando la paginazione dell’archivio al primo piano.

### Attivare le push Gmail

1. Nel progetto Google Cloud del servizio abilita Gmail API e crea un client OAuth di tipo **App desktop**. Su un computer di fiducia autorizza la stessa casella collegata nell’app con lo scope di sola lettura `https://www.googleapis.com/auth/gmail.readonly` e accesso offline. Un esempio con la libreria `google-auth-oauthlib`, partendo dal JSON del client scaricato da Google, è riportato qui sotto. Il file generato contiene credenziali personali.
2. Monta il file generato sul server in sola lettura e imposta **GMAIL_OAUTH_FILE** con il percorso leggibile dal processo. Riavvia il servizio con le variabili APNs configurate.
3. In **Scuola → Impostazioni → Notifiche**, salva l’indirizzo HTTPS e il token personale STEFY_TOKEN, poi attiva **Push dal servizio personale** sotto Gmail. Il pulsante **Invia notifica di prova** verifica il percorso dal servizio ad Apple. La conferma d’iscrizione indica che il server ha verificato la casella e salvato il dispositivo. Un test di consegna richiede un iPhone con firma abilitata ad APNs.
4. Metti FRB in background, blocca lo schermo e invia una nuova email alla casella. Il servizio verifica la posta ogni minuto circa e invia ad Apple un avviso con il numero di nuovi messaggi. Il tocco apre Gmail. Per le circolari la prova richiede una nuova pubblicazione successiva alla prima sincronizzazione del server.

```python
from pathlib import Path
from google_auth_oauthlib.flow import InstalledAppFlow

flow = InstalledAppFlow.from_client_secrets_file(
    "client-desktop.json", ["https://www.googleapis.com/auth/gmail.readonly"]
)
credentials = flow.run_local_server(port=0, access_type="offline", prompt="consent")
Path("gmail-authorized-user.json").write_text(credentials.to_json(), encoding="utf-8")
```

Il server conserva in SQLite la casella associata, il token APNs e il punto raggiunto nella cronologia. Le iscrizioni a circolari e Gmail scadono dopo 90 giorni senza rinnovo dall’app. La migrazione assegna alle iscrizioni esistenti un primo periodo di 90 giorni. Il controllo automatico della posta non prolunga il termine. Dopo un errore temporaneo di consegna riprende dallo stesso punto. Scollegare Gmail rimuove l’iscrizione del telefono. Per revocare anche l’accesso del servizio elimina l’autorizzazione del client desktop dall’account Google.

### Origine dei dati

L’indice del sito dichiara un feed RSS dedicato. Il servizio usa il feed per la scoperta, l’archivio per ampliare la finestra, l’URL originale come identificatore e il corpo HTML dell’articolo per il testo. Segue la paginazione in caso di interruzioni tra i controlli. Consulta robots.txt e attende almeno due secondi tra le richieste ai contenuti. Quando presenti usa ETag e Last-Modified sulle pagine di dettaglio. Le revisioni vengono rilevate sulle pagine riesaminate. Un cambiamento sostanziale nella struttura del sito richiederà l’aggiornamento dell’estrattore. La cache iOS conserva le circolari acquisite. L’API restituisce fino a 300 circolari recenti.

Fonti della scuola. [Archivio](https://www.isfrancescoredi.edu.it/circolare/) · [Feed RSS](https://www.isfrancescoredi.edu.it/circolare/feed/) · [Regole di accesso](https://www.isfrancescoredi.edu.it/robots.txt)

## Raccolte di classe

In **Scuola → Raccolte di classe** puoi selezionare quote, autorizzazioni o entrambe. Tocca il nome per modificare gli stati. **Solo mancanti** mostra chi ha almeno una voce ancora da ricevere o da confermare. «Non partecipa» esclude la singola voce. I totali senza nome non saldano le posizioni individuali.

Da **Esporta** scegli **Messaggio** per leggere, copiare o condividere il testo oppure **PDF** per aprire l’anteprima, salvare in File o condividere. Il resoconto riguarda tutta la raccolta, anche quando il filtro è attivo. I nominativi sono esclusi a ogni apertura e puoi includerli con il relativo interruttore. Le note restano escluse. Verifica i destinatari prima di condividere. Il pulsante di copia conserva il testo negli appunti locali per cinque minuti.

## Assistente locale di Francesco Redi

In **IA** attiva l’assistente e scegli **Consulta i dati scolastici** per cercare nell’archivio. Puoi anche aprire una sola circolare e selezionare **Chiedi a Francesco Redi** o allegare un PDF con testo o un file UTF-8. Il pulsante **Apri in FRB** mostra la copia salvata, anche in modalità aereo.

- Chiedi «Quali circolari riguardano la mia classe?» per vedere i destinatari riconosciuti. La ricerca ordinaria conserva anche gli avvisi senza destinatari chiari. Una classe scritta nella domanda prevale sul profilo. Il numero esatto e la circolare aperta permettono di consultare anche comunicazioni per altre classi.
- Con **Sintesi** e **Messaggio** trovi i dati pratici della circolare e dei PDF leggibili già salvati, come film, giorno, orari, quota e scadenza del modulo. Cambiando tono varia il saluto. Controlla la bozza modificabile prima di condividerla.
- Prova «Cosa dice la circolare 42?», «Qual è il numero della circolare sul teatro?» o «Domani si esce prima?». Puoi chiedere «Entro quando?» subito dopo una risposta con una fonte, «E venerdì?» dopo una variazione oppure «Cerca negli allegati della circolare 42» per i file già salvati. Se indichi un anno scolastico come 2025/26, la ricerca si sposta su quell’anno.
- La ricerca esamina titoli, descrizioni e testi disponibili nell’intero anno scolastico, dal 1° settembre al 31 agosto, con orario di Roma. Il numero viene letto dall’intestazione. Il giorno di pubblicazione da solo non conferma una variazione. Per «Domani a che ora usciamo?» confronta data e destinatari anche nelle righe delle tabelle e nei PDF leggibili salvati con la circolare. Evidenzia l’ora quando è univoca. In assenza di avvisi datati pertinenti può indicare la fine dell’ultima lezione come orario settimanale. Controlla la data dell’evento, le classi, le sedi e le rettifiche negli originali. Una comunicazione incompleta, un PDF non esaminato o una modifica successiva possono cambiare la risposta.
- In **Circolari** aggiorna l’indice, poi usa **Scarica testi dell’anno** per salvare i testi mancanti senza allegati. È un’operazione separata dalla chat, interrompibile e ripetibile, con una pausa di due secondi tra le pagine. Può usare dati mobili. Con aggiornamento automatico e una classe, un indirizzo o una sede riconosciuti, FRB recupera i testi mancanti delle ultime 20 pubblicazioni e poi quelli dell’anno scolastico, anche con la chat disattivata. Il recupero automatico usa una rete non cellulare, non costosa e senza limiti di dati, in primo piano e senza risparmio energetico. Riprende dai testi mancanti. Senza classe, indirizzo e sede, IA e consultazione abilitate consentono di preparare fino a otto testi per volta. Classe, indirizzo e sede vengono confrontati sul dispositivo. Il sito riceve le richieste delle pagine. La chat non avvia connessioni.
- La consultazione comprende anche lezioni, attività, totali delle raccolte, documenti ed elementi già visibili nell’agenda di FRB. Sono esclusi Gmail, credenziali e note sui partecipanti. «Crea una raccolta per la gita da 12,50 € a testa», «Aggiungi un compito di matematica» e «Ricordami domani alle 8 di portare il modulo» aprono editor da confermare. Il salvataggio in Calendario o Promemoria è un’azione dell’utente e segue la sincronizzazione Apple.
- Il classificatore a vicini più prossimi usa esempi italiani inclusi in Swift. Per le normali risposte e le sintesi dei documenti seleziona estratti. Le sintesi delle circolari e le bozze per la classe usano campi riconosciuti nel testo. Queste regole possono perdere informazioni o interpretare male una comunicazione complessa. Non è un generatore di testo generalista. Le fonti sono dati e non possono eseguire comandi. L’app non scarica modelli e non richiede un servizio IA. L’aggiornamento elimina i vecchi pesi e file di ripresa dalla cartella dedicata.
- **Privacy e assistente** permette di revocare l’accesso e cancellare la memoria. Con conservazione attiva puoi indicare «breve» o «dettagliata» e abilitare la ricerca delle domande precedenti con «Cosa ti ho chiesto?». L’esportazione del profilo esclude chat e preferenze IA salvo scelta esplicita. Il servizio personale separato può ancora esporre un relay facoltativo, senza client o collegamenti dalla chat iOS.

Per il collaudo esegui `bash scripts/test-ios.sh` su macOS. GitHub Actions usa macOS 26. Se la coda è bloccata, il marcatore `[macos-intel]` nel messaggio del commit seleziona macOS 26 su Intel per quella singola esecuzione. Il simulatore usa l’architettura del Mac. Sul telefono prova la ricerca in modalità aereo e misura memoria, tempi ed energia con l’archivio dell’intero anno. Prima dell’uso con studenti consulta le [indicazioni del Garante per la scuola](https://www.garanteprivacy.it/temi/scuola) e verifica con l’istituto le condizioni descritte in Privacy e uso personale.

## Dati e integrazioni

- **SwiftData** conserva attività, orario, conversazione persistente, documenti deduplicati per SHA-256, riepiloghi e raccolte. Le raccolte permettono di scegliere quote, autorizzazioni o entrambe. I totali senza nome si sommano alle consegne nominali. Gli importi sono in centesimi e il resoconto è condivisibile. Lo stato «Non partecipa» permette di escludere un requisito. L’esportazione JSON non cifrata può includere su richiesta i documenti in Base64 (fino a 64 MB di file originali) ed è destinata a una posizione privata.
- **EventKit** legge eventi e promemoria dopo autorizzazione. L’agenda mostra i prossimi 30 giorni dai calendari personali scrivibili, esclude festività in abbonamento, compleanni e inviti organizzati da altri. Per un evento senza organizzatore in un calendario condiviso, EventKit può omettere l’autore. L’editor propone calendari ed elenchi scrivibili e ricorda l’ultima destinazione. Gli eventi creati da FRB sono modificabili ed eliminabili nell’app. Modifiche e cancellazioni chiedono conferma. La sincronizzazione con iCloud o altri account calendario segue le impostazioni Apple del telefono. Il database scolastico resta locale.
- **Widget e Siri** usa un App Group per le anteprime delle sezioni autorizzate. Titoli, date, materie e conteggi possono essere visibili anche a dispositivo bloccato. Sono esclusi nominativi dei partecipanti, importi, note, allegati e posta. Il blocco di FRB rimuove la copia condivisa e sospende gli aggiornamenti. Cancellare l’archivio disattiva anche la condivisione.
- **Conservazione**. «Solo sessione» conserva la conversazione in memoria. Le modalità a 7 e 30 giorni eliminano le righe scadute al ritorno in primo piano, all’apertura dell’assistente, al cambio della preferenza e prima dell’esportazione. L’utente può cancellare la conversazione, il profilo AI e l’archivio scolastico locale. La cancellazione dell’archivio riguarda i dati di FRB. Gli elementi creati nelle app Apple seguono il ciclo di vita del calendario o elenco scelto. L’esportazione JSON è destinata alla consultazione e alla portabilità. Il ripristino automatico da quel formato non è implementato.
- **Backup del servizio**. Usa la funzione di backup SQLite o arresta il processo prima di copiare l’intero volume, inclusi eventuali file WAL. Per un ripristino ferma il processo, ripristina volume e segreti, quindi riavvia una sola istanza.

## Collaudo ancora necessario sul dispositivo

Verifica avvio e navigazione, leggibilità con testo grande, tema scuro, importazione File e PDFKit, persistenza dopo riavvio e modalità aereo. Prova una sintesi locale, una bozza per la classe e un comando con data ambigua. Crea un evento e un promemoria, controlla il risultato nelle app Apple e modifica l’evento da FRB. Aggiungi il widget alla Home e alla schermata di blocco. Prova la ricezione APNs ad app chiusa, il tocco sulla notifica, l’intervallo silenzioso e la revoca dell’iscrizione. Registra dispositivo, versione iOS, tipo di firma e risultati prima di distribuire una release.

