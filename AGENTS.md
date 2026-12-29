# FRB e Obsidian

## Ramo dell’app iOS

Per tutti i lavori sull’app iPhone, iPad e widget usa **`frb-app`** in
`Shin508/FRB`. Controlla il ramo prima di iniziare. Per ogni consegna
autorizzata fai un solo push finale su `origin/frb-app` e attendi
**Test e compilazione iOS** per quel commit. Verifica sia i test sia
`build_ipa` e indica l’IPA corrispondente. Non inviare modifiche dell’app a
`main` o al ramo del portale e non avviare compilazioni duplicate.

## Mappa del progetto

Il progetto ha un vault Obsidian **FRB**. Su Windows si trova in
`%USERPROFILE%\Desktop\Obsidian\FRB\FRB`. La mappa parte da
`Mappa FRB/Indice.md` e comprende `Mappa FRB/Francesco Redi.canvas`.

1. Prima di lavorare leggi l'indice, le note delle aree coinvolte e le loro dipendenze. Confrontale con il codice corrente.
2. **Per ogni aggiunta, modifica, rinomina o rimozione** aggiorna nella stessa attività le note, i flussi, i rimandi, le verifiche e il canvas se interessato. Vale anche per risorse, test, configurazione, widget, server, automazioni e documentazione. Aggiorna il registro nell'indice. Rimuovi i riferimenti superati anche nelle note collegate.
3. Ogni file versionato deve comparire sotto `## Sorgenti` in almeno una nota, su una riga come `` - `FRB/App.swift` ``. Usa percorsi dalla radice del repository. Non inserire credenziali, contenuti personali o dati degli utenti nelle note o in Git.
4. Dopo aver preparato le modifiche esegui `python scripts/obsidian.py --write`, poi `python scripts/obsidian.py`. Il primo aggiorna soltanto l'inventario generato. Il secondo verifica copertura, collegamenti e corrispondenza dei file. La descrizione delle funzioni va aggiornata a mano. Controlla in Obsidian che la mappa resti leggibile.
5. Se il vault non è disponibile, usa `--vault` con il percorso corretto o segnala cosa resta da sincronizzare. Non dichiarare aggiornata una mappa che non hai verificato. Il vault è esterno al repository.
