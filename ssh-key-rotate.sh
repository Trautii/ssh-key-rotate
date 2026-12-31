#!/usr/bin/env bash
# Ersetzt den Standard-Key aus ~/.ssh/config auf allen angegebenen Servern durch einen oder mehrere neue.
# Läuft nur lokal und über SSH, übertragen werden ausschließlich öffentliche Schlüssel.
#
#   1. neue Keys überall zusätzlich eintragen     4. alten Key austragen, Gegenprobe
#   2. je Key Login nur mit diesem Key testen     5. alte Dateien löschen
#   3. lokal umschalten, der alte heißt dann <erster neuer Key>.old
#
# Gibt es zu einem Key nur die .pub, liegt der private Teil auf einem YubiKey (PIV, Zugriff über PKCS#11).
# Bricht etwas ab: Ursache beheben und genauso neu starten, es geht an derselben Stelle weiter.
# Ablauf angelehnt an github.com/vigyanbytes/niyantrak-keys, kein Code übernommen.
set -euo pipefail

usage='Aufruf: ssh-key-rotate.sh -key <neuer Key>[,<weiterer>...] [-server <Datei oder IP,IP,...>]

  -key     Pfad zum neuen Key, mit oder ohne .pub, mehrere mit Komma. Gibt es ihn nicht, wird er auf Wunsch erzeugt.
           Gibt es nur die .pub, liegt der Key auf einem YubiKey. Bibliothek dafür: PKCS11_PROVIDER.
  -server  CSV-Datei, eine Zeile je Server: IP oder user@IP zuerst, weitere Spalten sind egal.
           Oder die IPs direkt, mit Komma getrennt.
           Ohne Angabe: alle Server aus ~/.ssh/config, die den bisherigen Key nutzen.

Beispiel: ssh-key-rotate.sh -key ~/.ssh/neu.pub -server ~/server.csv
          ssh-key-rotate.sh -key ~/.ssh/yubi1.pub,~/.ssh/yubi2.pub'

die() { echo "$*" >&2; exit 1; }
# Ein "~/..." in Anführungszeichen löst die Shell nicht selbst auf.
path() { realpath -ms -- "${1/#\~\//$HOME/}"; }

keys=() servers=''
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$usage"
  case $1 in
    -key | --key) IFS=, read -ra keys <<<"$2" ;;
    -server | --server) servers=$2 ;;
    *) die "$usage" ;;
  esac
  shift 2
done
[ ${#keys[@]} -gt 0 ] || die "$usage"

# Ab hier heißt ein Eintrag mit .pub am Ende: YubiKey-Key, den privaten Key gibt es nicht als Datei.
pkcs11=${PKCS11_PROVIDER:-/usr/lib/libykcs11.so}
yubi=''
for i in "${!keys[@]}"; do
  [ -n "${keys[i]}" ] || die "$usage"
  k=$(path "${keys[i]%.pub}")
  if [ ! -e "$k" ] && [ -e "$k.pub" ]; then
    [ -e "$pkcs11" ] || die "Zu $k.pub fehlt der private Key $k.
Für einen YubiKey-Key fehlt die Bibliothek $pkcs11 (Paket yubico-piv-tool, anderer Pfad per PKCS11_PROVIDER)."
    k+=.pub
    yubi=1
  fi
  keys[i]=$k
done
key=${keys[0]}

export SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/ssh-agent.socket
tmp=$(mktemp -d)
# Ein abgezogener YubiKey im Agent lässt spätere Logins scheitern, deshalb auch bei Abbruch entladen.
cleanup() {
  [ -z "$yubi" ] || ssh-add -e "$pkcs11" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

setting() { ssh -F "$1" -G "$2" 2>/dev/null | sed -n "s/^$3 //p"; } # Config-Datei, Server, Einstellung

target() { echo "$(setting "$tmp/new" "$1" user)@$(setting "$tmp/new" "$1" hostname):$(setting "$tmp/new" "$1" port)"; }

# Config-Kopie, in der nur dieser Key gilt: So gelingt ein Test nie versehentlich mit dem anderen.
config_for() { sed "s#^\([[:space:]]*IdentityFile[[:space:]]\+\)$current[[:space:]]*\$#\1$2#I" "$tmp/base" >"$tmp/$1"; }

# Weder andere Keys im Agent noch eine schon offene, geteilte Verbindung dürfen einen Login ermöglichen.
# YubiKey-Keys laufen über den Agent, mit PKCS11Provider würde ssh je Verbindung nach der PIN fragen.
login() {
  ssh -F "$tmp/$1" -o IdentitiesOnly=yes -o PreferredAuthentications=publickey -o ControlMaster=no -o ControlPath=none \
    -o PKCS11Provider=none -o BatchMode=yes -o ConnectTimeout=8 -o LogLevel=ERROR "${@:2}"
}

# Alter Key für die Logins mit ihm, dazu alle Datei-Keys in den Agent. YubiKey-Keys lädt erst load_card.
use_keys() {
  config_for old "$1"
  old_blob=$(cut -d' ' -f2 "$1.pub")
  local k
  for k in "$1" "${keys[@]}"; do
    [[ $k == *.pub ]] || ssh-add -T "$k.pub" 2>/dev/null || ssh-add "$k"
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
  login old "$1" "NEW='$new_lines' OLD='$old_blob' bash -s" <<'EOF'
set -e
f=~/.ssh/authorized_keys
while IFS= read -r line; do
  if ! grep -qxF "$line" "$f"; then
    [ -z "$(tail -c1 "$f")" ] || echo >>"$f"
    echo "$line" >>"$f"
  fi
done <<<"$NEW"
for p in ~/.ssh/*.pub; do
  if grep -qsF "$OLD" "$p"; then echo "Achtung: Der alte Key liegt auch hier als ${p%.pub}. Nutzt der Server ihn selbst für Logins, erst umstellen."; fi
done
EOF
}

check_login() { login new "$1" true; }

load_card() { # .pub des YubiKey-Keys
  while :; do
    read -rp "YubiKey für $1 einstecken, dann Enter: " _
    ssh-add -e "$pkcs11" >/dev/null 2>&1 || true
    ssh-add -s "$pkcs11" || true
    [[ $(ssh-add -L) == *"$(cut -d' ' -f2 "$1")"* ]] && return
    echo "Das war der falsche YubiKey oder die falsche PIN. Nach drei falschen Eingaben ist die PIN gesperrt."
  done
}

# Login nur mit diesem Key auf jedem Server. Beim YubiKey nacheinander, weil jeder Login eine Berührung braucht.
test_key() {
  local h rc=0 title="Login nur mit $1 testen"
  config_for new "$1"
  if [[ $1 != *.pub ]]; then
    on_all "$title" check_login
    return
  fi
  load_card "$1"
  printf '\n%s\n' "$title"
  for h in "${hosts[@]}"; do
    printf '  berühren: %s  ' "$h"
    # stdin gehört den Rückfragen, ssh würde es sonst leerlesen.
    if check_login "$h" </dev/null >"$tmp/$h.log" 2>&1; then echo ok; else echo FEHLER; rc=1; fi
    sed 's/^/            /' "$tmp/$h.log"
  done
  return $rc
}

# Über den alten Key, das spart Berührungen. "Permission denied" heißt: dort schon ausgetragen, die Gegenprobe entscheidet.
remove_old() {
  local out
  out=$(login old "$1" "NEW='$new_blobs' OLD='$old_blob' bash -s" 2>&1 <<'EOF'
set -e
f=~/.ssh/authorized_keys
if grep -qF "$OLD" "$f"; then
  t=$(mktemp "$f.XXXXXX"); trap 'rm -f "$t"' EXIT
  grep -vF "$OLD" "$f" >"$t"
  for k in $NEW; do grep -qF "$k" "$t"; done
  mv "$t" "$f"
fi
EOF
  ) || [[ $out == *"Permission denied"* ]] || { echo "$out"; return 1; }
  if out=$(login old "$1" true 2>&1); then echo "Der alte Key wird noch akzeptiert."; return 1; fi
  if [[ $out != *"Permission denied"* ]]; then echo "$out"; return 1; fi
}

# Die Pfade landen in sed-Ausdrücken und in der Config.
valid_path() { [[ $1 =~ ^[A-Za-z0-9_./~-]+$ ]] || die "Kein eindeutiger Standard-Key in ~/.ssh/config oder Sonderzeichen im Pfad: $1"; }
for p in "${keys[@]}" ${yubi:+"$pkcs11"}; do valid_path "$p"; done

# Nach dem Umschalten stehen alle neuen Keys in der Config. Ohne die weiteren bleibt wieder genau ein Standard-Key.
cp ~/.ssh/config "$tmp/base"
for k in "${keys[@]:1}"; do
  ref=${k/#$HOME\//\~/}
  sed -i "\#^[[:space:]]*IdentityFile[[:space:]]\+\($ref\|$k\)[[:space:]]*\$#Id" "$tmp/base"
done

# Bisheriger Key = der, den ~/.ssh/config für einen beliebigen Server vorgibt
current=$(setting "$tmp/base" beliebig.invalid identityfile)
valid_path "$current"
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

printf 'Neuer Key: %s\n' "${keys[@]}"
echo "Server:"
printf '  %s\n' "${hosts[@]}"
trap 'rc=$?; cleanup; [ $rc = 0 ] || echo "Nicht fertig. Alles Bisherige bleibt gültig, einfach genauso neu starten." >&2' EXIT

oldfile=${key%.pub}.old
if [ ! -e "$oldfile" ]; then
  old=$(path "$current")
  [ "$old" != "$key" ] || die "$key ist schon der aktuelle Key."
  [[ $old != *.pub ]] || die "Der bisherige Key $old liegt auf einem YubiKey. Den kann das Skript nicht ersetzen."
  for k in "${keys[@]}"; do
    if [[ $k == *.pub || -e $k ]]; then continue; fi
    read -rp "Den Key $k gibt es noch nicht. Jetzt erzeugen? [j/N] " answer
    [ "$answer" = j ]
    ssh-keygen -q -t ecdsa -b 384 -C "$(cut -d' ' -f3- "$old.pub")" -f "$k"
  done
fi

# Vor jeder Änderung an Servern. Ein doppelt ausgelesener YubiKey sähe aus wie zwei, bei Verlust wäre man ausgesperrt.
declare -A seen
new_lines='' new_blobs=''
for k in "${keys[@]}"; do
  p=${k%.pub}.pub
  [ "$(grep -c '' "$p")" = 1 ] && ssh-keygen -lf "$p" >/dev/null 2>&1 || die "$p enthält nicht genau einen öffentlichen Schlüssel."
  blob=$(cut -d' ' -f2 "$p")
  [ -z "${seen[$blob]-}" ] || die "${seen[$blob]} und $p enthalten denselben Key."
  seen[$blob]=$p
  new_lines+=${new_lines:+$'\n'}$(<"$p")
  new_blobs+="$blob "
done

if [ ! -e "$oldfile" ]; then
  use_keys "$old"
  on_all "Neue Keys eintragen" add_new
  for k in "${keys[@]}"; do test_key "$k"; done
  echo
  read -rp "Alten Key $old überall austragen und löschen? [j/N] " answer
  [ "$answer" = j ]
  mv "$old.pub" "$oldfile.pub"
  mv "$old" "$oldfile"
fi

use_keys "$oldfile"
# Nur beim ersten Mal, sonst verdoppeln sich die Zeilen.
if [ "$(path "$current")" != "$key" ]; then
  lines=''
  for k in "${keys[@]}"; do
    ref=${k/#$HOME\//\~/}
    lines+=${lines:+'\n'}'\1\2'$ref
  done
  [ -z "$yubi" ] || lines+='\n\1PKCS11Provider '$pkcs11
  sed -i --follow-symlinks "s#^\([[:space:]]*\)\(IdentityFile[[:space:]]\+\)$current[[:space:]]*\$#$lines#I" ~/.ssh/config
  ref=${key/#$HOME\//\~/}
  [ ! -e ~/.config/konsolesshconfig ] || sed -i "s#^sshkey=$current\$#sshkey=$ref#" ~/.config/konsolesshconfig
fi

on_all "Alten Key austragen, Gegenprobe" remove_old
ssh-add -qd "$oldfile"
rm "$oldfile" "$oldfile.pub"
printf '\nFertig. Jetzt gilt nur noch:\n'
files=()
for k in "${keys[@]}"; do
  echo "  $(ssh-keygen -lf "${k%.pub}.pub")"
  [[ $k == *.pub ]] || files+=("$k")
done
[ ${#files[@]} = 0 ] || printf 'Bitte %s und die Passphrase sichern.\n' "${files[@]}"
