<img src="assets/hero.svg" width="100%" alt="ssh-key-rotate: put a new SSH key on every server, retire the old one, and never lock yourself out.">

Replace your SSH key on all your servers with one command. The script adds the new key everywhere and checks that you can log in with it before it removes the old one. The new key can also live on a YubiKey, or on two, so losing one doesn't lock you out. It's a single Bash file that runs on your machine and connects only to your own servers. The only keys it sends are public ones.

```bash
ssh-key-rotate.sh -key ~/.ssh/servers-2027.pub -server ~/server.csv
```

## Why you don't get locked out

<img src="assets/overlap.svg" width="100%" alt="Timeline with five steps: add, test, you confirm, switch, remove. Both keys open every server from add to remove. If something fails before you confirm, the old key still works everywhere. If something fails later, the new key already works everywhere.">

| Step | What happens |
|---|---|
| Add | Your new public keys are added to `~/.ssh/authorized_keys` on all servers in parallel. |
| Test | For each new key, the script logs in to every server using only that key. With a YubiKey it goes one server at a time, and you touch it for each. |
| You confirm | If any server failed, the script has already stopped by now. Otherwise it asks before going on, and you answer `j` (yes). |
| Switch | `~/.ssh/config` is changed to use the new keys. The old key is renamed to `<first new key>.old`. |
| Remove | The old key is removed from every server, over a login with the old key itself. A server keeps it unless every new key is in its file. The script checks that each server now rejects the old key, then deletes the old key files on your machine. |

If it stops along the way, fix the cause and run the same command again. It picks up where it left off.

## Setup

Your machine needs Linux, Bash and OpenSSH. The servers need Bash. I tested it on CachyOS (Arch) with OpenSSH 10.6.

```bash
git clone https://github.com/Trautii/ssh-key-rotate.git
ln -s "$PWD/ssh-key-rotate/ssh-key-rotate.sh" ~/.local/bin/
systemctl --user enable --now ssh-agent.socket
```

The script replaces the default key from `~/.ssh/config`, so that file needs a block like this:

```
Host *
    IdentityFile ~/.ssh/servers
    IdentitiesOnly yes
    AddKeysToAgent yes
    IdentityAgent ${XDG_RUNTIME_DIR}/ssh-agent.socket
```

With this block, you type your passphrase once after logging in, and the agent remembers it until you log out or reboot. If you use a separate key for GitHub, write `Host * !github.com` instead and give `github.com` its own block.

On some distributions the agent socket is in a different place. If yours is, change `IdentityAgent` here and `SSH_AUTH_SOCK` near the top of the script.

## Usage

- **`-key`** is the path to the new key, with or without `.pub`. Separate several keys with commas. If there's no key there yet, the script offers to create one. If only the `.pub` is there, the script takes it for a [YubiKey key](#yubikeys).
- **`-server`** takes a CSV file or a comma-separated list of addresses, such as `192.0.2.10,192.0.2.11`. If you leave it out, the script uses every server in `~/.ssh/config` that has the current key.

The script reads only the first column of the CSV file, so you can use the others for notes:

```csv
ip,name
192.0.2.10,web-1
192.0.2.11,web-2
admin@192.0.2.20,nas
```

Each server must already accept your current key. You also need to have connected to it once before, so that your machine knows its host key.

### Example run

The script's messages are in German. Here it is running against four local test servers:

```console
$ ssh-key-rotate.sh -key ~/.ssh/servers-2027.pub -server ~/server.csv
Neuer Key: /home/you/.ssh/servers-2027
Server:
  web-1
  web-2
  nas
  pi

Neue Keys eintragen
  ok      web-1
  ok      web-2
  ok      nas
  ok      pi

Login nur mit /home/you/.ssh/servers-2027 testen
  ok      web-1
  ok      web-2
  ok      nas
  ok      pi

Alten Key /home/you/.ssh/servers überall austragen und löschen? [j/N] j

Alten Key austragen, Gegenprobe
  ok      web-1
  ok      web-2
  ok      nas
  ok      pi

Fertig. Jetzt gilt nur noch:
  384 SHA256:lcGq18a7RvMHOs8zZ52v+zP9bc+t+9f9cJmX6j1Ra1U you@laptop (ECDSA)
Bitte /home/you/.ssh/servers-2027 und die Passphrase sichern.
```

| Message | Meaning |
|---|---|
| `Den Key … gibt es noch nicht. Jetzt erzeugen? [j/N]` | That key doesn't exist yet. Create it now? |
| `YubiKey für … einstecken, dann Enter:` | Plug in the YubiKey that holds this key, then press Enter. |
| `berühren: <server>` | Touch the YubiKey now. `ok` or `FEHLER` follows on the same line. |
| `Das war der falsche YubiKey oder die falsche PIN. …` | Wrong YubiKey or wrong PIN. Three wrong PINs in a row block it. Ctrl+C stops the script. |
| `… und … enthalten denselben Key.` | Two of your `.pub` files hold the same key, for example because you read one YubiKey twice. |
| `… enthält nicht genau einen öffentlichen Schlüssel.` | A `.pub` file is empty, broken or has several lines. |
| `Zu … fehlt der private Key …` | Only the `.pub` is there, and the YubiKey library isn't installed. |
| `Der bisherige Key … liegt auf einem YubiKey. …` | The script can't replace a key that lives on a YubiKey. |
| `Alten Key … überall austragen und löschen? [j/N]` | Remove the old key everywhere and delete it? |
| `FEHLER` | This server failed. The next line tells you why. |
| `Nicht fertig. …` | Not finished. Everything so far is still valid, so just run the same command again. |
| `Fertig. Jetzt gilt nur noch:` | Done. The old key is gone and these are the new ones. |

## YubiKeys

With a key on a YubiKey, the private part never exists as a file. Register two YubiKeys, and a lost or stolen one doesn't lock you out:

```bash
ssh-key-rotate.sh -key ~/.ssh/yubi1.pub,~/.ssh/yubi2.pub -server ~/server.csv
```

Only PIV keys work, not FIDO (`-sk`) keys. The script doesn't create keys on a YubiKey, so do that first. Then save each public key as its own file with exactly one line, such as `~/.ssh/yubi1.pub`. `ssh-keygen -D /usr/lib/libykcs11.so` lists all keys on the plugged-in YubiKey, so keep only the line you want. Whether a login needs a touch depends on the touch policy you set when you created the key. The script can't check that.

You need `libykcs11` (package `yubico-piv-tool`) and `pcscd` (`sudo systemctl enable --now pcscd.socket`). If the library isn't at `/usr/lib/libykcs11.so`, set `PKCS11_PROVIDER` to its path. `ssh-agent` only loads libraries from `/usr/lib*/` and `/usr/local/lib*/` unless you start it with `-P`.

For each YubiKey, the script asks you to plug it in, and `ssh-add` asks for its PIN. Then it logs in to one server after the other, which means one touch per server and YubiKey:

```console
YubiKey für /home/you/.ssh/yubi1.pub einstecken, dann Enter:

Login nur mit /home/you/.ssh/yubi1.pub testen
  berühren: web-1  ok
  berühren: web-2  ok
```

After the rotation, a normal `ssh` login asks for the PIN and then waits for your touch **without saying so**. Touch the YubiKey right after you enter the PIN. If you miss it, you get this:

```console
C_Sign failed: 257
...
WARNING: UNPROTECTED PRIVATE KEY FILE!
```

The warning about file permissions is only a side effect. The `.pub` files are fine as they are, so just try again and touch the YubiKey.

Removing the old key needs no touch. `~/.ssh/config` gets one `IdentityFile` line per key and a `PKCS11Provider` line, so `ssh` can use whichever YubiKey is plugged in. The script unloads the YubiKey from the agent when it stops. If it stops after the old key has been renamed, running it again doesn't need a YubiKey.

## When something goes wrong

| Problem | What the script does |
|---|---|
| A server is offline | Stops before removing anything. Turn the server on and run the command again. |
| A server in `~/.ssh/config` uses the old key but isn't in your list | Refuses to start, because you would lose access to that server. |
| A server still accepts the old key after removal | Tells you, and keeps the old key on your machine. |
| A server doesn't accept one of the new keys | Tests the other servers too, then stops. The old key stays everywhere. |
| You don't have the second YubiKey at hand | Press Ctrl+C. The old key stays everywhere, so run the command again later. |
| A new key is missing on a server when the old one is about to be removed | Leaves the old key on that server. |
| A server has a copy of the old key stored on it | Warns you before you confirm. If that server uses the copy to log in elsewhere, give it its own key first. |

## Before you run it

- The script can't warn you about a server that is neither in your list nor in `~/.ssh/config`. Check your list, because the old key is gone afterwards.
- It changes `authorized_keys` only for your own user. Root and other users are left alone, and so are all other keys in the file.
- Keys you use for GitHub or other services aren't rotated.
- Once your current key is on a YubiKey, the script can't rotate it again. If you lose a YubiKey, remove its line from `authorized_keys` on each server yourself, and its `IdentityFile` line from `~/.ssh/config`.
- New keys are ECDSA P-384. If you want another type, create the key yourself and pass it with `-key`.
- Besides the local tests, the script has done one real rotation so far, to a YubiKey 4 and a YubiKey 5. Keep one SSH session open the first time.

## Tests

```bash
./test.sh
```

This starts three temporary SSH servers on `127.0.0.1` to `127.0.0.3` with a temporary home directory and runs full rotations against them. It also tests offline servers, interrupted runs and bad input. YubiKeys are simulated with test keys, so you don't need one. Your real `~/.ssh` isn't touched. You need `sshd` from OpenSSH 9.8 or newer, and the tests take a few seconds.

## Credits

The order of the steps (add, verify, switch, retire) follows [niyantrak-keys](https://github.com/vigyanbytes/niyantrak-keys). No code was taken from it. The graphics use [Fira Sans](https://github.com/mozilla/Fira) and are built by `assets/build.py`.

[MIT](LICENSE)
