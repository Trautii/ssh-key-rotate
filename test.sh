#!/usr/bin/env bash
# Testet ssh-key-rotate.sh gegen drei lokale Wegwerf-sshd in einem Temp-Home, das echte ~/.ssh bleibt unberührt.
# 127.0.0.1 und .2 stehen in der Config, .3 nur in der CSV-Datei.
set -euo pipefail
script=$(dirname "$(realpath "$0")")/ssh-key-rotate.sh
t=$(mktemp -d)
trap 'kill $(cat "$t"/*.pid) "$SSH_AGENT_PID" 2>/dev/null; rm -rf "$t"' EXIT
export HOME=$t/home XDG_RUNTIME_DIR=$t SSH_ASKPASS=$t/askpass SSH_ASKPASS_REQUIRE=force
s=$HOME/.ssh; mkdir -p "$s" "$HOME/.config" "$t"/{1,2,3}/.ssh
printf '#!/bin/sh\necho testtest\n' >"$SSH_ASKPASS"; chmod +x "$SSH_ASKPASS"
eval "$(ssh-agent -a "$t/ssh-agent.socket")" >/dev/null
port=$((20000 + RANDOM % 20000))
# YubiKey-Fälle: Die Bibliothek gibt es erst dort, und ein ssh-add-Ersatz spielt die Karten. -s lädt den Test-Key der
# Karte, die laut $t/folge gerade steckt, -e entfernt die Karten-Keys. Ein echter YubiKey wird nie angesprochen.
export PKCS11_PROVIDER=$t/ykcs11.so
mkdir "$t/bin" "$t/karte"; : >"$t/folge"
cat >"$t/bin/ssh-add" <<EOF
#!/bin/sh
case \$1 in
  -s)
    karte=\$(head -n1 "$t/folge"); sed -i 1d "$t/folge"
    [ -n "\$karte" ] || { echo "keine Karte" >&2; exit 1; }
    exec $(command -v ssh-add) -q "$t/karte/\$karte" ;;
  -e) $(command -v ssh-add) -qd "$t/karte/1" "$t/karte/2" 2>/dev/null; exit 0 ;;
  *) exec $(command -v ssh-add) "\$@" ;;
esac
EOF
chmod +x "$t/bin/ssh-add"; export PATH=$t/bin:$PATH

newkey() { ssh-keygen -q -t ecdsa -b 384 -N testtest -C "$2" -f "$1"; }
ssh-keygen -q -t ed25519 -N '' -f "$t/hostkey"
ssh-keygen -q -t ed25519 -N '' -C fremd -f "$t/fremd"
newkey "$s/bisher" test@example
newkey "$s/neu" test@example
cp "$s/bisher.pub" "$t/alt.pub"

# PerSourcePenalties: Der Test lässt absichtlich mehrere Logins in Sekunden scheitern, das würde sonst kurz gesperrt.
for n in 1 2 3; do
  cat >"$t/$n.conf" <<EOF
Port $port
ListenAddress 127.0.0.$n
HostKey $t/hostkey
PidFile $t/$n.pid
AuthorizedKeysFile $t/$n/.ssh/authorized_keys $t/$n/extra
StrictModes no
PasswordAuthentication no
KbdInteractiveAuthentication no
PerSourcePenalties no
ForceCommand env HOME=$t/$n sh -c "\$SSH_ORIGINAL_COMMAND"
EOF
  cat "$t/fremd.pub" "$s/bisher.pub" >"$t/$n/.ssh/authorized_keys"
done
truncate -s -1 "$t/1/.ssh/authorized_keys" # Datei ohne Zeilenende
cp "$s/bisher.pub" "$t/1/.ssh/kopie.pub"
cat >"$s/config" <<EOF
Host 127.0.0.1
Host zwei
    HostName 127.0.0.2
Host github.com
    IdentityFile ~/.ssh/anderer
Host * !github.com
    Port $port
    IdentityFile ~/.ssh/bisher
    IdentitiesOnly yes
    IdentityAgent $t/ssh-agent.socket
    UserKnownHostsFile $t/known
    StrictHostKeyChecking accept-new
EOF
cp "$s/config" "$t/config.vorher"
echo 'sshkey=~/.ssh/bisher' >"$HOME/.config/konsolesshconfig"
printf 'IP;Name\r\n127.0.0.1;eins\r\n# Kommentar\r\n\r\n127.0.0.2;zwei\r\n127.0.0.3;nur hier\r\n' >"$HOME/server.csv"

up() { /usr/bin/sshd -f "$t/$1.conf" -E "$t/$1.sshdlog"; for _ in {1..50}; do [ -s "$t/$1.pid" ] && return; sleep 0.1; done; return 1; }
down() { local pid; pid=$(cat "$t/$1.pid"); kill "$pid"; while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done; rm -f "$t/$1.pid"; }
rotate() { printf '%b\n' "$1" | "$script" "${@:2}" >"$t/out" 2>&1; }
csv() { rotate "$1" -key '~/.ssh/neu.pub' -server '~/server.csv'; } # Tilde absichtlich nicht aufgelöst
fail() { echo "FEHLER: $1"; cat "$t/out"; exit 1; }
says() { grep -q -- "$1" "$t/out" || fail "Meldung fehlt: $1"; }
has() { grep -qF "$(cut -d' ' -f2 "$2")" "$t/$1/.ssh/authorized_keys"; }
untouched() {
  cmp -s "$s/bisher.pub" "$t/alt.pub" && cmp -s "$s/config" "$t/config.vorher" && [ ! -e "$s/neu.old" ] || fail "lokal geändert"
  for n in 1 2 3; do has $n "$t/alt.pub" || fail "alter Key fehlt auf $n"; done
}
ok() { echo "ok - $1"; }

up 1; up 2
if rotate ''; then fail "ohne -key"; fi; says Aufruf
if rotate j -key "$s/neu" -server 127.0.0.1,127.0.0.3; then fail "unvollständige Liste"; fi; says 'zwei nutzt.*fehlt aber'
if rotate j -key "$s/neu" -server "$HOME/tippfehler.csv"; then fail "fehlende Datei"; fi; says 'Weder Datei'
printf -- '-oProxyCommand=touch${IFS}%s/boese\n' "$t" >"$t/boese.csv"
if rotate j -key "$s/neu" -server "$t/boese.csv"; then fail "Option als Server"; fi; says 'Weder Datei'; [ ! -e "$t/boese" ] || fail "Befehl ausgeführt"
if rotate j -key "$s/bisher" ; then fail "aktueller Key"; fi; says 'schon der aktuelle'
cp "$s/neu.pub" "$s/halb.pub"
if rotate j -key "$s/halb.pub"; then fail "privater Key fehlt"; fi; says 'fehlt der private Key'
for n in 1 2 3; do ! has $n "$s/neu.pub" || fail "zu früh eingetragen"; done
untouched; ok "falsche Angaben: Abbruch ohne Änderung"

if csv j; then fail "muss scheitern, 3 ist aus"; fi
says 'FEHLER  127.0.0.3'; untouched; ok "Server aus: nichts ausgetragen"

up 3
if csv n; then fail "muss bei n abbrechen"; fi
says 'Achtung.*kopie'; untouched; ok "Antwort n: nichts ausgetragen, Kopie gemeldet"

csv j || fail "Rotation"
for n in 1 2 3; do
  has $n "$s/neu.pub" && has $n "$t/fremd.pub" && ! has $n "$t/alt.pub" || fail "authorized_keys auf $n"
  [ "$(wc -l <"$t/$n/.ssh/authorized_keys")" = 2 ] || fail "Zeilenzahl auf $n"
done
[ ! -e "$s/bisher" ] && [ ! -e "$s/bisher.pub" ] && [ ! -e "$s/neu.old" ] && [ ! -e "$s/neu.old.pub" ] || fail "alte Dateien"
diff <(sed 's#~/.ssh/bisher$#~/.ssh/neu#' "$t/config.vorher") "$s/config" || fail "Config"
grep -qx 'sshkey=~/.ssh/neu' "$HOME/.config/konsolesshconfig" || fail "Konsole"
ok "Rotation per CSV: Server, Config und Konsole umgestellt, fremder Key bleibt"

# Neuer Key wird erzeugt, IPs direkt; Server 2 akzeptiert den alten danach noch über eine zweite Datei
cp "$s/neu.pub" "$t/2/extra"
if rotate 'j\nj\n' -key "$s/drei" -server 127.0.0.1,127.0.0.2,127.0.0.3; then fail "2 akzeptiert den alten Key noch"; fi
says 'noch akzeptiert'; [ -e "$s/drei.old" ] && grep -q '~/.ssh/drei$' "$s/config" || fail "alter Key muss lokal bleiben"
ok "Key erzeugt, Gegenprobe erkennt noch gültigen alten Key"

rm "$t/2/extra"; down 1
if rotate '' -key "$s/drei" -server 127.0.0.1,127.0.0.2,127.0.0.3; then fail "muss scheitern, 1 ist aus"; fi
[ -e "$s/drei.old" ] || fail "alter Key muss bleiben, solange 1 fehlt"
up 1
rotate '' -key "$s/drei" -server 127.0.0.1,127.0.0.2,127.0.0.3 || fail "Fortsetzen"
for n in 1 2 3; do has $n "$s/drei.pub" && ! has $n "$s/halb.pub" || fail "Endzustand auf $n"; done
[ ! -e "$s/drei.old" ] && [ ! -e "$s/neu" ] || fail "Aufräumen"
ok "Fortsetzen nach Abbruch räumt auf"

newkey "$s/vier" test@example
if rotate n -key "$s/vier"; then fail "muss bei n abbrechen"; fi
says 'ok      zwei'; says 'ok      127.0.0.1'; ! grep -qE 'github|127.0.0.3' "$t/out" || fail "falsche Server"
ok "ohne -server: Server aus der Config"

cp "$s/config" "$t/config.gut"
printf 'Host anderer-port\n    HostName 127.0.0.1\n    Port 1\n' | cat - "$t/config.gut" >"$s/config"
if rotate j -key "$s/vier" -server 127.0.0.1,127.0.0.2; then fail "Server auf anderem Port übersehen"; fi
says 'anderer-port nutzt.*fehlt aber'
ok "gleiche IP, anderer Port: fehlt in der Liste und wird erkannt"

# Server 3 liest eine andere Datei: Der neue Key wird eingetragen, funktioniert dort aber nicht.
down 3; sed -i "s#^AuthorizedKeysFile.*#AuthorizedKeysFile $t/3/extra#" "$t/3.conf"; cp "$s/drei.pub" "$t/3/extra"; up 3
for variante in 's/IdentitiesOnly yes/IdentitiesOnly no/' "s#IdentitiesOnly yes#&\n    ControlMaster auto\n    ControlPath $t/cm-%C\n    ControlPersist 3#"; do
  sed "$variante" "$t/config.gut" >"$s/config"
  if rotate j -key "$s/vier" -server 127.0.0.1,127.0.0.2,127.0.0.3; then fail "neuer Key geht auf 3 nicht"; fi
  says 'FEHLER  127.0.0.3'; [ -e "$s/drei" ] && has 1 "$s/drei.pub" || fail "alter Key muss bleiben: $variante"
done
ok "Login-Test gelingt nicht über den Agent oder eine geteilte Verbindung"

# Ab hier: mehrere neue Keys und YubiKey-Keys. Ausgangslage je Fall (frisch): "drei" ist der aktuelle Key.
down 3; sed -i "s#^AuthorizedKeysFile.*#AuthorizedKeysFile $t/3/.ssh/authorized_keys $t/3/extra#" "$t/3.conf"; up 3
: >"$t/ykcs11.so"
for n in 1 2; do
  ssh-keygen -q -t ecdsa -b 384 -N '' -C 'Public key for PIV Authentication' -f "$t/karte/$n"
  cp "$t/karte/$n.pub" "$s/yubi$n.pub"
done
cp "$s/drei" "$s/drei.pub" "$t/"
sed 's#^\([[:space:]]*\)IdentityFile ~/.ssh/drei$#\1IdentityFile ~/.ssh/yubi1.pub\n\1IdentityFile ~/.ssh/yubi2.pub\n\1PKCS11Provider '"$t/ykcs11.so#" \
  "$t/config.gut" >"$t/config.yubi"
frisch() {
  rm -f "$s"/*.old "$s"/*.old.pub
  cp "$t/drei" "$t/drei.pub" "$s/"
  cp "$t/config.gut" "$s/config"
  echo 'sshkey=~/.ssh/drei' >"$HOME/.config/konsolesshconfig"
  for n in 1 2 3; do cat "$t/fremd.pub" "$t/drei.pub" >"$t/$n/.ssh/authorized_keys"; rm -f "$t/$n/extra"; done
  : >"$t/folge"
}
yubi() { rotate "$1" -key '~/.ssh/yubi1.pub,~/.ssh/yubi2.pub' -server 127.0.0.1,127.0.0.2,127.0.0.3; } # Tilde auch nach dem Komma
ohne_karte() {
  local l n
  l=$(ssh-add -L || true)
  for n in 1 2; do [[ $l != *"$(cut -d' ' -f2 "$t/karte/$n.pub")"* ]] || fail "Karten-Key $n noch im Agent"; done
}
unveraendert() { # alter Key überall noch da, lokal nichts umgestellt
  cmp -s "$s/config" "$t/config.gut" && cmp -s "$s/drei.pub" "$t/drei.pub" && [ -e "$s/drei" ] && [ ! -e "$s/yubi1.old" ] || fail "lokal geändert"
  for n in 1 2 3; do has $n "$t/drei.pub" || fail "alter Key fehlt auf $n"; done
  ohne_karte
}
ende() { # beide neuen und der fremde Key auf jedem Server, der alte weg, Config umgestellt, nichts übrig
  for n in 1 2 3; do
    has $n "$s/yubi1.pub" && has $n "$s/yubi2.pub" && has $n "$t/fremd.pub" && ! has $n "$t/drei.pub" || fail "authorized_keys auf $n"
    [ "$(wc -l <"$t/$n/.ssh/authorized_keys")" = 3 ] || fail "Zeilenzahl auf $n"
  done
  diff "$t/config.yubi" "$s/config" || fail "Config"
  grep -qx 'sshkey=~/.ssh/yubi1.pub' "$HOME/.config/konsolesshconfig" || fail "Konsole"
  [ ! -e "$s/drei" ] && [ ! -e "$s/drei.pub" ] && [ ! -e "$s/yubi1.old" ] && [ ! -e "$s/yubi1.old.pub" ] || fail "alte Dateien"
  ohne_karte
}

# Fall 1: untaugliche .pub
frisch
cp "$s/yubi1.pub" "$s/doppelt.pub"; : >"$s/leer.pub"; cat "$s/yubi1.pub" "$s/yubi2.pub" >"$s/beide.pub"
for fall in 'doppelt:enthalten denselben Key' 'leer:nicht genau einen öffentlichen' 'beide:nicht genau einen öffentlichen'; do
  if rotate j -key "$s/yubi1.pub,$s/${fall%%:*}.pub" -server 127.0.0.1,127.0.0.2,127.0.0.3; then fail "${fall%%:*}.pub angenommen"; fi
  says "${fall#*:}"; unveraendert
  for n in 1 2 3; do ! has $n "$s/yubi1.pub" || fail "zu früh eingetragen"; done
done
ok "derselbe Key doppelt, leere oder mehrzeilige .pub: Abbruch ohne Änderung"

# Fall 2: zweite Karte kommt nie
frisch; echo 1 >"$t/folge"
if yubi ''; then fail "ohne zweite Karte"; fi
says 'berühren: 127.0.0.3  ok'; ! grep -q 'falsche YubiKey' "$t/out" || fail "EOF muss abbrechen"; unveraendert
ok "zweite Karte nie eingesteckt: alter Key bleibt, kein Karten-Key im Agent"

# Fall 3: Server 2 nimmt den zweiten Key nicht an
frisch; printf '1\n2\n' >"$t/folge"
cat "$t/drei.pub" "$s/yubi1.pub" >"$t/2/nur"
cp "$t/2.conf" "$t/2.conf.vorher"; down 2; sed -i "s#^AuthorizedKeysFile.*#AuthorizedKeysFile $t/2/nur#" "$t/2.conf"; up 2
if yubi '\n\nj'; then fail "2 nimmt den zweiten Key nicht an"; fi
says 'berühren: 127.0.0.2  FEHLER'; [ "$(grep -c 'berühren: 127.0.0.3  ok' "$t/out")" = 2 ] || fail "3 nach FEHLER nicht getestet"
unveraendert
down 2; cp "$t/2.conf.vorher" "$t/2.conf"; up 2
ok "ein Server nimmt den zweiten Key nicht an: FEHLER dort, alter Key und Config bleiben"

# Fall 4: falsche Karte zuerst, dann bis zum Ende
frisch; printf '2\n1\n2\n' >"$t/folge"
yubi '\n\n\nj' || fail "Rotation auf zwei YubiKeys"
[ "$(grep -c 'falsche YubiKey' "$t/out")" = 1 ] || fail "falsche Karte nicht gemeldet"
says "$(ssh-keygen -lf "$s/yubi1.pub" | cut -d' ' -f2)"; says "$(ssh-keygen -lf "$s/yubi2.pub" | cut -d' ' -f2)"
! grep -q 'Passphrase sichern' "$t/out" || fail "YubiKey-Keys haben keine Datei zum Sichern"
ende
ok "falsche Karte: neue Frage, dann beide YubiKey-Keys überall und der alte weg"

# Fall 5: Abbruch nach dem Umschalten, Fortsetzen ohne Karte (leere folge: jedes Laden würde scheitern)
frisch; printf '1\n2\n' >"$t/folge"; cp "$t/drei.pub" "$t/2/extra"
if yubi '\n\nj'; then fail "2 akzeptiert den alten Key noch"; fi
says 'noch akzeptiert'; [ -e "$s/yubi1.old" ] || fail "alter Key muss lokal bleiben"
diff "$t/config.yubi" "$s/config" || fail "Config"; ohne_karte
rm "$t/2/extra"
# Fehlt inzwischen einer der neuen Keys auf einem Server, bleibt der alte dort stehen.
cat "$t/fremd.pub" "$t/drei.pub" "$s/yubi1.pub" >"$t/2/.ssh/authorized_keys"
if yubi ''; then fail "zweiter neuer Key fehlt auf 2"; fi
says 'FEHLER  127.0.0.2'; has 2 "$t/drei.pub" || fail "alter Key ausgetragen, obwohl ein neuer fehlt"
cat "$s/yubi2.pub" >>"$t/2/.ssh/authorized_keys"
yubi '' || fail "Fortsetzen ohne Karte"
ende
ok "Fortsetzen ohne YubiKey, Config-Zeilen nicht doppelt"

# Fall 6: baut auf dem Endzustand von Fall 5 auf
if yubi ''; then fail "schon umgestellt"; fi; says 'schon der aktuelle Key'
sed -i '/yubi2/d' "$s/config" # jetzt ist allein ein YubiKey-Key der aktuelle
newkey "$s/acht" test@example
if rotate j -key "$s/acht" -server 127.0.0.1,127.0.0.2,127.0.0.3; then fail "alter YubiKey-Key ersetzt"; fi; says 'liegt auf einem YubiKey'
for n in 1 2 3; do ! has $n "$s/acht.pub" || fail "zu früh eingetragen"; done
ok "noch einmal: schon aktuell; ein YubiKey-Key als alter Key wird abgelehnt"

# Fall 7: zwei Datei-Keys, einer wird erzeugt
frisch
newkey "$s/sechs" test@example
rotate 'j\nj' -key '~/.ssh/sechs,~/.ssh/sieben.pub' -server 127.0.0.1,127.0.0.2,127.0.0.3 || fail "zwei Datei-Keys"
for n in 1 2 3; do has $n "$s/sechs.pub" && has $n "$s/sieben.pub" && ! has $n "$t/drei.pub" || fail "authorized_keys auf $n"; done
diff <(sed 's#^\([[:space:]]*\)IdentityFile ~/.ssh/drei$#\1IdentityFile ~/.ssh/sechs\n\1IdentityFile ~/.ssh/sieben#' "$t/config.gut") \
  "$s/config" || fail "Config"
[ "$(grep -c 'Passphrase sichern' "$t/out")" = 2 ] || fail "Hinweis je Datei-Key"
ok "zwei Datei-Keys per Komma-Liste: beide eingetragen und in der Config, kein PKCS11Provider"
echo "Alle Tests bestanden."
