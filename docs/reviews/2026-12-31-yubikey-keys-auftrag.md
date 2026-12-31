# Auftrag: mehrere neue Keys und YubiKey-Keys (PIV) in ssh-key-rotate.sh

Vom Owner freigegeben am 2026-12-31. Engine: Agent `bau` (Sonnet).

## Ziel

`ssh-key-rotate.sh -key ~/.ssh/yubi1.pub,~/.ssh/yubi2.pub` trägt beide Keys auf allen Servern ein, testet mit
jedem YubiKey einen echten Login je Server und entfernt erst danach den alten Key. So bleibt beim Verlust eines
YubiKeys der andere als Zugang. Der private Teil liegt nur im YubiKey, lokal gibt es nur die `.pub`-Datei.

Nicht-Ziele: Keys auf dem YubiKey erzeugen, GitHub, `sshd_config` auf den Servern, andere Keys in
`authorized_keys`, späterer Wechsel weg von YubiKey-Keys.

## Vorher gesucht

`gh search repos` mit "ssh key rotation", "ssh key rotate", "yubikey piv ssh", "authorized_keys rotate",
"ssh yubikey deploy", "ssh schlüssel rotation": Ansible-Rollen und Cloud-Lambdas, nichts mit YubiKey/PKCS#11 und
mehreren neuen Keys. Übernommen wird nichts.

## Ansätze

1. **`-key` nimmt mehrere Keys, eine `.pub` ohne privaten Key gilt als YubiKey-Key (gewählt).** Eine Logik, ein Skript.
2. Zweites Skript nur für YubiKeys: doppelte Sicherungen, verworfen.
3. Skript zweimal laufen lassen: Beim zweiten Lauf würde der erste neue Key als alter gelöscht, verworfen.

## Erlaubte Dateien

- `ssh-key-rotate.sh`
- `test.sh`: nur ergänzen. Kein bestehender Testfall und kein bestehender Assert wird geändert, gelöscht oder
  übersprungen. Erlaubt am Bestehenden ist nur: im Kopf zusätzliche Exporte/Hilfsdateien für die neuen Fälle.
- `README.md` (englisch, Stil beibehalten)
- `docs/reviews/2026-12-31-yubikey-keys-mitschrift.md` (fortlaufende Mitschrift und Abschlussbericht)

Nicht committen, nicht pushen. Das echte `~/.ssh` und der echte Agent dürfen nicht angefasst werden. Das Repo ist
öffentlich: keine echten IPs, Hostnamen, Key-Namen oder Fingerprints.

## Entscheidungen

Kleinste vollständige Änderung, Stil des Skripts beibehalten (deutsche Meldungen, kurze Funktionen, Kommentare nur fürs Warum).

1. **`-key`** nimmt eine Komma-Liste. Jeder Eintrag mit oder ohne `.pub`, `~/` wird auch hinter dem Komma aufgelöst
   (`path` nutzen). Ergebnis ist das Array `keys`.
2. **Art des Keys:** Private Datei vorhanden → Datei-Key, Eintrag ohne `.pub` wie bisher. Nur die `.pub` vorhanden →
   YubiKey-Key, Eintrag ist der Pfad **mit** `.pub`; `[[ $k == *.pub ]]` ist danach das Erkennungsmerkmal. Keins von
   beiden vorhanden → wie bisher anbieten, einen Datei-Key zu erzeugen.
3. **PKCS#11-Bibliothek:** `pkcs11=${PKCS11_PROVIDER:-/usr/lib/libykcs11.so}`. Gibt es sie nicht und fehlt der private
   Key, abbrechen mit `Zu X.pub fehlt der private Key X.` plus Hinweis, dass für einen YubiKey-Key diese Bibliothek
   fehlt (Paket yubico-piv-tool, anderer Pfad per PKCS11_PROVIDER). Im Kopf von `test.sh` PKCS11_PROVIDER auf einen
   nicht vorhandenen Pfad setzen, damit der bestehende Fall "privater Key fehlt" unverändert gilt.
4. **Prüfung vor jeder Änderung an Servern:** Jede `.pub` enthält genau eine Zeile und ist für `ssh-keygen -lf` gültig.
   Zwei Einträge mit demselben Schlüssel → Abbruch (`... enthalten denselben Key.`). Grund: Sonst hält man einen
   doppelt ausgelesenen YubiKey für zwei und sperrt sich bei Verlust aus.
5. **Ablauf:**
   1. Alle neuen Zeilen mit dem alten Key eintragen, alle Server gleichzeitig (`on_all`).
   2. Je neuem Key ein Login-Test auf jedem Server, nur mit diesem Key. Datei-Key: `on_all`. YubiKey-Key: erst laden
      (Punkt 6), dann Server **nacheinander**, vorher sichtbar `  berühren: <server>`, danach ok/FEHLER in der Zeile.
      Bei FEHLER die übrigen Server trotzdem testen, dann abbrechen.
   3. Rückfrage wie bisher, dann alten Key in `<erster neuer Key ohne .pub>.old` umbenennen.
   4. `~/.ssh/config` umstellen (Punkt 7).
   5. Alten Key **über den alten Key** austragen, für Datei- und YubiKey-Keys gleich. Das spart Berührungen. Auf dem
      Server vor dem `mv` prüfen, dass **alle** neuen Keys in der neuen Datei stehen, sonst abbrechen. Meldet der
      Login mit dem alten Key `Permission denied`, ist er dort schon weg (Fortsetzung nach Abbruch). Gegenprobe
      "alter Key wird abgelehnt" bleibt wie bisher und entscheidet am Ende.
   6. Alte Dateien löschen.
6. **YubiKey laden:** `YubiKey für <datei>.pub einstecken, dann Enter: ` mit `read` (EOF bricht ab), dann
   `ssh-add -e "$pkcs11"` (Fehler egal) und `ssh-add -s "$pkcs11"`. Danach muss der Schlüssel in `ssh-add -L` stehen.
   Sonst melden, dass es der falsche YubiKey oder die falsche PIN war und die PIN nach drei falschen Eingaben gesperrt
   ist, und erneut fragen. Am Ende **und bei jedem Abbruch** `ssh-add -e "$pkcs11"`, wenn YubiKey-Keys im Spiel sind:
   Ein abgezogener YubiKey im Agent würde spätere Logins scheitern lassen. Beide EXIT-Traps beachten.
7. **Config:** Die Zeile mit dem alten Key wird durch je eine `IdentityFile`-Zeile pro neuem Key ersetzt (Einrückung
   behalten, `~/`-Schreibweise wie bisher), bei mindestens einem YubiKey-Key zusätzlich `PKCS11Provider <pfad>`.
   `konsolesshconfig` bekommt den ersten Key.
8. **Fortsetzen:** Nach dem Umstellen stehen mehrere `IdentityFile`-Zeilen in der Config. Dafür eine Kopie
   `$tmp/base` anlegen, aus der die Zeilen der weiteren neuen Keys (`keys[1..]`) entfernt sind; `current` und
   `config_for` arbeiten auf dieser Kopie. Die Umstellung läuft nur, wenn `current` nicht schon der erste neue Key
   ist, sonst verdoppeln sich Zeilen. Zwei fremde `IdentityFile`-Zeilen brechen weiter mit der bisherigen Meldung ab.
   Beim Fortsetzen nach dem Umbenennen wird kein YubiKey mehr gebraucht.
9. **`login`** bekommt `-o PKCS11Provider=none`: Getestet wird über den Agent, sonst fragt ssh je Verbindung nach der PIN.
10. Ist der bisherige Key selbst ein YubiKey-Key (und nicht der erste neue) → mit klarer Meldung abbrechen.
11. **Schlussmeldung:** alle neuen Fingerprints; der Satz zum Sichern von Datei und Passphrase nur für Datei-Keys.

## Tests (zuerst schreiben, RED zeigen, dann bauen)

`test.sh` braucht keinen echten YubiKey und kein neues Paket: ein `ssh-add`-Ersatz vorn im `PATH`, der `-s` und `-e`
abfängt und alles andere an das echte `ssh-add` weitergibt. `-s` lädt den Test-Key der gerade "eingesteckten" Karte in
den Test-Agent (Reihenfolge aus einer Datei), `-e` entfernt die Karten-Keys. Die privaten Test-Keys liegen außerhalb
von `$s`. Vor den neuen Fällen Config und Server 3 wieder in den Normalzustand bringen.

1. Beide `.pub` mit demselben Inhalt: Abbruch, nichts auf den Servern geändert. Ebenso leere `.pub`.
2. Zweite Karte wird nie eingesteckt (EOF): alter Key überall noch da, Config unverändert, kein Karten-Key im Agent.
3. Ein Server nimmt den zweiten Key nicht an: `FEHLER` bei diesem Server, alter Key und Config bleiben.
4. Falsche Karte zuerst: erneute Frage, danach läuft es weiter bis zum Erfolg. Endzustand: beide neuen Keys und der
   fremde Key auf jedem Server, alter Key weg, Config exakt wie erwartet (`diff`), alte Dateien gelöscht, kein
   Karten-Key im Agent.
5. Fortsetzen: Ein Server akzeptiert den alten Key noch über seine zweite Datei → Abbruch. Danach neu starten ohne
   Karte (leere Eingabe) → Erfolg, Config-Zeilen nicht doppelt.
6. Noch einmal starten: `schon der aktuelle Key`.
7. Zwei Datei-Keys per Komma-Liste: beide eingetragen und in der Config, kein `PKCS11Provider`.

Die Fälle dürfen zusammengelegt werden, solange jeder Punkt geprüft wird.

## README

Abschnitt zu YubiKeys (Aufruf, was passiert, eine Berührung je Server und YubiKey, Voraussetzung libykcs11 und pcscd,
PKCS11_PROVIDER, nur PIV-Keys), `-key` mit Komma-Liste, Tabelle "Why you don't get locked out" und Beispielausgabe an den
neuen Ablauf anpassen, neue Meldungen in die Tabelle, Hinweis dass der YubiKey-Teil mit simulierten Karten und nicht mit
echter Hardware getestet ist.

## Abschlussbericht

Unten in der Mitschrift: RED-Ausgabe mit Fehlgrund je neuem Fall, vollständige GREEN-Ausgabe von `./test.sh`,
`bash -n`, Zahl der `ok -`-Zeilen vorher/nachher, jede Abweichung vom Auftrag.
