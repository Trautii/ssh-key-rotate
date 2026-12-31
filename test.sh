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
echo "Alle Tests bestanden."
