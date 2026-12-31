# Mitschrift: mehrere neue Keys und YubiKey-Keys (PIV)

Auftrag: `2026-12-31-yubikey-keys-auftrag.md`. Engine: `bau`.

## Verlauf

- 14:42 Auftrag, Skript, Test, README gelesen. Ausgangslage: `./test.sh` grün, 9 `ok -`-Zeilen.
- Vorhandene Suche laut Auftrag: nichts übernommen; nichts weiter gesucht.
- Als Nächstes: neue Testfälle in `test.sh` (nur ergänzt), RED je Fall, dann Skript, dann README.
- Testfälle 1-7 und ssh-add-Ersatz in `test.sh` ergänzt. RED gegen das unveränderte Skript, je Fall einzeln
  (Kopie von `test.sh` im Scratchpad: gemeinsamer Teil plus ein Fall). Alle 7 rot, Ausgabe unten.
- Als Nächstes: Skript.
- Skript umgebaut, erster Lauf mit allen neuen Fällen grün (16 `ok -`).
- Fall 5 um die Prüfung "ein neuer Key fehlt auf einem Server, alter bleibt" ergänzt (Auftrag Punkt 5.5 war sonst
  ungeprüft). Gegenproben mit absichtlich kaputten Skriptkopien (Scratchpad, über Kopien von `test.sh`).
- README angepasst, letzter Lauf grün.

## Abschlussbericht

Geändert: `ssh-key-rotate.sh`, `test.sh` (nur ergänzt, 0 entfernte Zeilen laut `git diff`), `README.md`, diese Mitschrift.
Nicht committet, nicht gepusht. Echtes `~/.ssh`, echter Agent und echter YubiKey nicht angefasst.

### RED (unverändertes Skript, je Fall einzeln, jeweils nach den 9 bestehenden `ok -`-Zeilen)

Gemeinsamer Grund: Das alte Skript nimmt die Komma-Liste als einen Pfad und bricht mit
`Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: …/yubi1.pub,…` ab.

```
Fall 1  FEHLER: Meldung fehlt: enthalten denselben Key
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/yubi1.pub,$t/home/.ssh/doppelt
Fall 2  FEHLER: Meldung fehlt: berühren: 127.0.0.3  ok
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/yubi1.pub,~/.ssh/yubi2
Fall 3  FEHLER: Meldung fehlt: berühren: 127.0.0.2  FEHLER
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/yubi1.pub,~/.ssh/yubi2
Fall 4  FEHLER: Rotation auf zwei YubiKeys
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/yubi1.pub,~/.ssh/yubi2
Fall 5  FEHLER: Meldung fehlt: noch akzeptiert
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/yubi1.pub,~/.ssh/yubi2
Fall 6  FEHLER: Meldung fehlt: schon der aktuelle Key
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/yubi1.pub,~/.ssh/yubi2
Fall 7  FEHLER: zwei Datei-Keys
        Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $t/home/.ssh/sechs,~/.ssh/sieben
```

Gegenproben (je eine Sache im fertigen Skript entfernt):

| Entfernt | Ergebnis |
|---|---|
| `ssh-add -e` beim Aufräumen | rot: `Karten-Key 1 noch im Agent` |
| Doppel-Key-Prüfung | rot: `Meldung fehlt: enthalten denselben Key` |
| Prüfung "alle neuen Keys in der Datei" | rot: `zweiter neuer Key fehlt auf 2` |
| `</dev/null` beim Login mit Berührung | rot: `Meldung fehlt: berühren: 127.0.0.2  FEHLER` |
| Zeilen der weiteren Keys aus `$tmp/base` entfernen | rot: `Meldung fehlt: FEHLER  127.0.0.2` |
| `-o PKCS11Provider=none` | **grün**, Punkt 9 prüft kein Test (ohne echte Bibliothek nicht beobachtet) |

### GREEN: `./test.sh`

```
ok - falsche Angaben: Abbruch ohne Änderung
ok - Server aus: nichts ausgetragen
ok - Antwort n: nichts ausgetragen, Kopie gemeldet
ok - Rotation per CSV: Server, Config und Konsole umgestellt, fremder Key bleibt
ok - Key erzeugt, Gegenprobe erkennt noch gültigen alten Key
ok - Fortsetzen nach Abbruch räumt auf
ok - ohne -server: Server aus der Config
ok - gleiche IP, anderer Port: fehlt in der Liste und wird erkannt
ok - Login-Test gelingt nicht über den Agent oder eine geteilte Verbindung
ok - derselbe Key doppelt, leere oder mehrzeilige .pub: Abbruch ohne Änderung
ok - zweite Karte nie eingesteckt: alter Key bleibt, kein Karten-Key im Agent
ok - ein Server nimmt den zweiten Key nicht an: FEHLER dort, alter Key und Config bleiben
ok - falsche Karte: neue Frage, dann beide YubiKey-Keys überall und der alte weg
ok - Fortsetzen ohne YubiKey, Config-Zeilen nicht doppelt
ok - noch einmal: schon aktuell; ein YubiKey-Key als alter Key wird abgelehnt
ok - zwei Datei-Keys per Komma-Liste: beide eingetragen und in der Config, kein PKCS11Provider
Alle Tests bestanden.
```

`bash -n ssh-key-rotate.sh` und `bash -n test.sh`: ohne Ausgabe (ok). `shellcheck` ist nicht installiert.

`ok -`-Zeilen: vorher 9, nachher 16.

### Abweichungen und Ergänzungen

- Rückfrage beim Erzeugen nennt jetzt den Pfad (`Den Key <pfad> gibt es noch nicht. …`), sonst bei mehreren unklar.
- Überschriften: statt `Neuen Key eintragen und testen` jetzt `Neue Keys eintragen` und je Key `Login nur mit … testen`.
- `Bitte … und die Passphrase sichern.` erscheint einmal je Datei-Key.
- Leerer Eintrag in der `-key`-Liste (`a,,b`): Aufruf-Hilfe.
- Tests über die Liste hinaus: mehrzeilige `.pub` (Punkt 4), alter Key ist YubiKey-Key (Punkt 10), neuer Key fehlt vor
  dem Austragen (Punkt 5.5).
- RED und Gegenproben liefen über Kopien von `test.sh` im Scratchpad (gleiche Isolation), nicht über die Repo-Datei.

### Folgen der Vorgaben, die der Controller kennen sollte

- Punkt 10 greift nur, wenn genau eine YubiKey-Zeile in der Config steht. Nach einer Rotation auf zwei YubiKeys endet
  ein Lauf mit einem anderen Key an der bisherigen Meldung `Kein eindeutiger Standard-Key …` (Punkt 8).
- Punkt 5.5: `Permission denied` mit dem alten Key zählt als "schon ausgetragen". Scheitert der Login aus einem anderen
  Grund mit dieser Meldung, bliebe der alte Key auf dem Server, lokal würde er gelöscht. Zugang über die neuen bleibt.
- Nicht mit echter Hardware geprüft: `ssh-add -s` mit `libykcs11`, PIN, Berührung, `ssh` mit `PKCS11Provider` und zwei
  `.pub`-Zeilen. Vor dem Umstellen der `sshd_config` mit jedem YubiKey einzeln `ssh <server>` probieren.
- Eine Berührung verlangt nur ein Key, der mit entsprechender Touch-Policy erzeugt wurde. Das Skript prüft das nicht.

## Kontrolle durch den Controller

- Engine des Bau-Jobs: `bau` (Sonnet). Diff von Skript, Tests und README vollständig gelesen, keine Nacharbeit nötig.
- `test.sh`: 0 entfernte Zeilen, kein übersprungener Fall, drei Läufe hintereinander mit je 16 `ok -` und ohne weitere Ausgabe.
- Zusätzlich ein voller Ablauf ohne `ssh-add`-Ersatz: echter `ssh-agent`, zwei PIV-Karten mit SoftHSM simuliert, drei
  lokale sshd, zuerst absichtlich die falsche Karte. Ergebnis: beide Keys eingetragen, alter Key überall weg, Agent leer.
  Danach mit der umgestellten Config (`PKCS11Provider`, zwei `.pub`-Zeilen): Login mit jeder Karte einzeln möglich, ohne
  Karte abgelehnt. Damit ist auch `-o PKCS11Provider=none` im Zusammenspiel mit einer echten Bibliothek gelaufen.
- Offen: echter YubiKey (PIN-Abfrage, Berührung, `libykcs11`).
