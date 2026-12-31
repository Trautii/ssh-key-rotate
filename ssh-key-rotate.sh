#!/usr/bin/env bash
# Ersetzt den Standard-Key aus ~/.ssh/config auf allen angegebenen Servern durch einen neuen.
# Läuft nur lokal und über SSH, übertragen werden ausschließlich öffentliche Schlüssel.
#
#   1. neuen Key überall zusätzlich eintragen     4. alten Key austragen, Gegenprobe
#   2. Login nur mit dem neuen Key testen         5. alte Dateien löschen
#   3. lokal umschalten, der alte heißt dann <neuer Key>.old
#
# Bricht etwas ab: Ursache beheben und genauso neu starten, es geht an derselben Stelle weiter.
# Ablauf angelehnt an github.com/vigyanbytes/niyantrak-keys, kein Code übernommen.
set -euo pipefail

usage='Aufruf: ssh-key-rotate.sh -key <neuer Key> [-server <Datei oder IP,IP,...>]

  -key     Pfad zum neuen Key, mit oder ohne .pub. Gibt es ihn nicht, wird er auf Wunsch erzeugt.
  -server  CSV-Datei, eine Zeile je Server: IP oder user@IP zuerst, weitere Spalten sind egal.
           Oder die IPs direkt, mit Komma getrennt.
           Ohne Angabe: alle Server aus ~/.ssh/config, die den bisherigen Key nutzen.

Beispiel: ssh-key-rotate.sh -key ~/.ssh/neu.pub -server ~/server.csv'

die() { echo "$*" >&2; exit 1; }
# Ein "~/..." in Anführungszeichen löst die Shell nicht selbst auf.
path() { realpath -ms -- "${1/#\~\//$HOME/}"; }

key='' servers=''
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$usage"
  case $1 in
    -key | --key) key=$(path "${2%.pub}") ;;
    -server | --server) servers=$2 ;;
    *) die "$usage" ;;
  esac
  shift 2
done
[ -n "$key" ] || die "$usage"

export SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/ssh-agent.socket
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

setting() { ssh -F "$1" -G "$2" 2>/dev/null | sed -n "s/^$3 //p"; } # Config-Datei, Server, Einstellung

target() { echo "$(setting "$tmp/new" "$1" user)@$(setting "$tmp/new" "$1" hostname):$(setting "$tmp/new" "$1" port)"; }

# Config-Kopie, in der nur dieser Key gilt: So gelingt ein Test nie versehentlich mit dem anderen.
config_for() { sed "s#^\([[:space:]]*IdentityFile[[:space:]]\+\)$current[[:space:]]*\$#\1$2#I" ~/.ssh/config >"$tmp/$1"; }

# Weder andere Keys im Agent noch eine schon offene, geteilte Verbindung dürfen einen Login ermöglichen.
login() {
  ssh -F "$tmp/$1" -o IdentitiesOnly=yes -o PreferredAuthentications=publickey -o ControlMaster=no -o ControlPath=none \
    -o BatchMode=yes -o ConnectTimeout=8 -o LogLevel=ERROR "${@:2}"
}

use_keys() {
  config_for old "$1"
  config_for new "$2"
  old_blob=$(cut -d' ' -f2 "$1.pub")
  new_blob=$(cut -d' ' -f2 "$2.pub")
  new_line=$(<"$2.pub")
  local k
  for k in "$1" "$2"; do
    ssh-add -T "$k.pub" 2>/dev/null || ssh-add "$k"
  done
}

# Führt eine Funktion für alle Server gleichzeitig aus und scheitert, wenn sie bei einem scheitert.
# Nicht mit || oder if aufrufen, das schaltet "set -e" in den Funktionen ab.
on_all() {
  local h rc=0
  local -A pid
  printf '\n%s\n' "$1"
  for h in "${hosts[@]}"; do "$2" "$h" >"$tmp/$h.log" 2>&1 & pid[$h]=$!; done
  for h in "${hosts[@]}"; do
    if wait "${pid[$h]}"; then echo "  ok      $h"; else echo "  FEHLER  $h"; rc=1; fi
    sed 's/^/            /' "$tmp/$h.log"
  done
  return $rc
}

add_new() {
  login old "$1" "NEW='$new_line' OLD='$old_blob' bash -s" <<'EOF'
set -e
f=~/.ssh/authorized_keys
if ! grep -qxF "$NEW" "$f"; then
  [ -z "$(tail -c1 "$f")" ] || echo >>"$f"
  echo "$NEW" >>"$f"
fi
for p in ~/.ssh/*.pub; do
  if grep -qsF "$OLD" "$p"; then echo "Achtung: Der alte Key liegt auch hier als ${p%.pub}. Nutzt der Server ihn selbst für Logins, erst umstellen."; fi
done
EOF
  login new "$1" true
}

remove_old() {
  login new "$1" "NEW='$new_blob' OLD='$old_blob' bash -s" <<'EOF'
set -e
f=~/.ssh/authorized_keys
if grep -qF "$OLD" "$f"; then
  t=$(mktemp "$f.XXXXXX"); trap 'rm -f "$t"' EXIT
  grep -vF "$OLD" "$f" >"$t"
  grep -qF "$NEW" "$t"
  mv "$t" "$f"
fi
EOF
  login new "$1" true
  local out
  if out=$(login old "$1" true 2>&1); then echo "Der alte Key wird noch akzeptiert."; return 1; fi
  if [[ $out != *"Permission denied"* ]]; then echo "$out"; return 1; fi
}

# Bisheriger Key = der, den ~/.ssh/config für einen beliebigen Server vorgibt
current=$(setting ~/.ssh/config beliebig.invalid identityfile)
for p in "$current" "$key"; do
  [[ $p =~ ^[A-Za-z0-9_./~-]+$ ]] || die "Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $p"
done
config_for new "$key"

# Server, die laut Config den bisherigen Key nutzen
in_config=()
for h in $(awk 'tolower($1) == "host" { for (i = 2; i <= NF; i++) if ($i !~ /[*?!]/) print $i }' ~/.ssh/config | sort -u); do
  if [ "$(setting "$tmp/new" "$h" identityfile)" = "$key" ]; then in_config+=("$h"); fi
done

if [ -z "$servers" ]; then
  hosts=("${in_config[@]}")
else
  file=$(path "$servers")
  if [ -f "$file" ]; then cat "$file"; else tr ',; ' '\n' <<<"$servers"; fi >"$tmp/list"
  mapfile -t hosts < <(awk -F'[,;]' '
    { sub(/\r$/, ""); gsub(/[ \t"]/, "", $1) }
    $1 == "" || $1 ~ /^#/ || (NR == 1 && tolower($1) ~ /^(ip|host|server)$/) || seen[$1]++ { next }
    { print $1 }' "$tmp/list")
fi
[ ${#hosts[@]} -gt 0 ] || die "Keine Server gefunden."

targets=' '
for h in "${hosts[@]}"; do
  [[ $h =~ ^[A-Za-z0-9_][A-Za-z0-9_.:@-]*$ ]] || die "Weder Datei noch gültiger Server: $h"
  [ "$(setting "$tmp/new" "$h" identityfile)" = "$key" ] || die "$h nutzt laut ~/.ssh/config einen anderen Key als $current."
  targets+="$(target "$h") "
done
for h in "${in_config[@]}"; do
  [[ $targets == *" $(target "$h") "* ]] ||
    die "$h nutzt laut ~/.ssh/config auch den bisherigen Key, fehlt aber in der Liste. Der Key wird am Ende gelöscht, also dort ergänzen."
done

echo "Neuer Key: $key"
echo "Server:"
printf '  %s\n' "${hosts[@]}"
trap 'rc=$?; rm -rf "$tmp"; [ $rc = 0 ] || echo "Nicht fertig. Alles Bisherige bleibt gültig, einfach genauso neu starten." >&2' EXIT

if [ ! -e "$key.old" ]; then
  old=$(path "$current")
  [ "$old" != "$key" ] || die "$key ist schon der aktuelle Key."
  if [ ! -e "$key" ]; then
    [ ! -e "$key.pub" ] || die "Zu $key.pub fehlt der private Key $key."
    read -rp "Den Key gibt es noch nicht. Jetzt erzeugen? [j/N] " answer
    [ "$answer" = j ]
    ssh-keygen -q -t ecdsa -b 384 -C "$(cut -d' ' -f3- "$old.pub")" -f "$key"
  fi
  use_keys "$old" "$key"
  on_all "Neuen Key eintragen und testen" add_new
  echo
  read -rp "Alten Key $old überall austragen und löschen? [j/N] " answer
  [ "$answer" = j ]
  mv "$old.pub" "$key.old.pub"
  mv "$old" "$key.old"
fi

use_keys "$key.old" "$key"
new_ref=${key/#$HOME\//\~/}
sed -i --follow-symlinks "s#^\([[:space:]]*IdentityFile[[:space:]]\+\)$current[[:space:]]*\$#\1$new_ref#I" ~/.ssh/config
[ ! -e ~/.config/konsolesshconfig ] || sed -i "s#^sshkey=$current\$#sshkey=$new_ref#" ~/.config/konsolesshconfig

on_all "Alten Key austragen, Gegenprobe" remove_old
ssh-add -qd "$key.old"
rm "$key.old" "$key.old.pub"
printf '\nFertig. Jetzt gilt nur noch:\n  %s\nBitte %s und die Passphrase sichern.\n' "$(ssh-keygen -lf "$key.pub")" "$key"
