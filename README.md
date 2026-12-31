<img src="assets/hero.svg" width="100%" alt="ssh-key-rotate: put a new SSH key on every server, retire the old one, and never lock yourself out.">

Replace your SSH key on all your servers with one command. The script adds the new key everywhere and logs in with it on each server before it removes the old one. It also works with keys on YubiKeys, and if you set up two, losing one won't lock you out. It's a single Bash file that runs on your machine and connects only to your own servers. It never sends a private key.

```bash
ssh-key-rotate.sh -key ~/.ssh/servers-2027.pub -server ~/server.csv
```

## Why you don't get locked out

<img src="assets/overlap.svg" width="100%" alt="Timeline with five steps: add, test, you confirm, switch, remove. Both keys open every server from add to remove. If something fails before you confirm, the old key still works everywhere. If something fails later, the new key already works everywhere.">

| Step | What happens |
|---|---|
| Add | The script adds your new public keys to `~/.ssh/authorized_keys` on all servers at once. |
| Test | It logs in to every server with each new key on its own. With a YubiKey it goes one server at a time, because you touch it for each login. |
| You confirm | If any server failed, the script has already stopped. Otherwise it asks before going on, and you answer `j` (yes). |
| Switch | It changes `~/.ssh/config` to the new keys and renames the old key to `<first new key>.old`. |
| Remove | It logs in to each server with the old key and removes it there, as long as all the new keys are in the file. After checking that every server now rejects the old key, it deletes the old key files on your machine. |

If the script stops along the way, fix the cause and run the same command again. It picks up where it left off.

## Setup

Your machine needs Linux, Bash and OpenSSH. The servers only need Bash. I tested it on CachyOS (Arch) with OpenSSH 10.6.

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

Some distributions put the agent socket somewhere else. If yours does, change `IdentityAgent` here and `SSH_AUTH_SOCK` near the top of the script.

## Usage

- **`-key`** is the path to the new key, with or without `.pub`. Separate several keys with commas. If there's no key there yet, the script offers to create one. If only the `.pub` exists, the script assumes the key is on a [YubiKey](#yubikeys).
- **`-server`** takes a CSV file or a comma-separated list of addresses, such as `192.0.2.10,192.0.2.11`. If you leave it out, the script uses every server in `~/.ssh/config` that has the current key.

The script reads only the first column of the CSV file, so you can use the others for notes:

```csv
ip,name
192.0.2.10,web-1
192.0.2.11,web-2
admin@192.0.2.20,nas
```

Each server has to accept your current key already. You also need to have connected to it before, so your machine knows its host key.

### Example run

The script's messages are in German. A run with four servers looks like this:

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
| `… und … enthalten denselben Key.` | Two of your `.pub` files hold the same key. Maybe you read the same YubiKey twice. |
| `… enthält nicht genau einen öffentlichen Schlüssel.` | A `.pub` file is empty, broken or has several lines. |
| `Zu … fehlt der private Key …` | Only the `.pub` is there, and the YubiKey library isn't installed. |
| `Der bisherige Key … liegt auf einem YubiKey. …` | The script can't replace a key that lives on a YubiKey. |
| `Alten Key … überall austragen und löschen? [j/N]` | Remove the old key everywhere and delete it? |
| `FEHLER` | This server failed. The next line tells you why. |
| `Nicht fertig. …` | Not finished. Everything done so far still counts, so run the same command again. |
| `Fertig. Jetzt gilt nur noch:` | Done. The old key is gone and these are the new ones. |

## YubiKeys

When a key lives on a YubiKey, there's no private key file on your machine. Set up two YubiKeys, and you can still log in if one gets lost or stolen:

```bash
ssh-key-rotate.sh -key ~/.ssh/yubi1.pub,~/.ssh/yubi2.pub -server ~/server.csv
```

You need `libykcs11` (package `yubico-piv-tool`) and `pcscd` (`sudo systemctl enable --now pcscd.socket`). If the library isn't at `/usr/lib/libykcs11.so`, set `PKCS11_PROVIDER` to its path. `ssh-agent` only loads libraries from `/usr/lib*/` and `/usr/local/lib*/` unless you start it with `-P`.

Create the keys on the YubiKeys first, because the script doesn't do that. They have to be PIV keys. FIDO (`-sk`) keys don't work. Then save each public key in its own file with exactly one line, such as `~/.ssh/yubi1.pub`. `ssh-keygen -D /usr/lib/libykcs11.so` lists every key on the plugged-in YubiKey, so copy only the line you want. Whether a login needs a touch depends on the touch policy you set when you created the key, and the script can't check that.

The script asks you to plug in one YubiKey after the other, and `ssh-add` asks for each PIN. Then you touch the YubiKey once per server:

```console
YubiKey für /home/you/.ssh/yubi1.pub einstecken, dann Enter:

Login nur mit /home/you/.ssh/yubi1.pub testen
  berühren: web-1  ok
  berühren: web-2  ok
```

Removing the old key doesn't need a touch. When the script stops, it unloads the YubiKey from the agent. If it stops after renaming the old key, you can run it again without a YubiKey.

`~/.ssh/config` gets one `IdentityFile` line per key and a `PKCS11Provider` line, so `ssh` can use whichever YubiKey is plugged in. From then on, `ssh` asks for the PIN and then waits for your touch without telling you. Touch the YubiKey right after you enter the PIN, or you'll see this:

```console
C_Sign failed: 257
...
WARNING: UNPROTECTED PRIVATE KEY FILE!
```

You can ignore the warning about file permissions. It only shows up because the signature failed, and the `.pub` files are fine as they are. Run `ssh` again and touch the YubiKey this time.

## When something goes wrong

| Problem | What happens |
|---|---|
| A server is offline | The script stops before removing anything. Turn the server on and run the command again. |
| A server in `~/.ssh/config` uses the old key but isn't in your list | The script refuses to start, because you would lose access to that server. |
| A server still accepts the old key after removal | The script tells you and keeps the old key on your machine. |
| A server doesn't accept one of the new keys | The script still tests the other servers, then stops. The old key stays everywhere. |
| You don't have the second YubiKey at hand | Press Ctrl+C and run the command again later. The old key stays everywhere until then. |
| A new key is missing on a server when the old one is about to be removed | The old key stays on that server. |
| A server has a copy of the old key stored on it | The script warns you before you confirm. If that server uses the copy to log in elsewhere, give it its own key first. |

## Before you run it

- The script can't warn you about a server that's missing from both your list and `~/.ssh/config`. Check your list first, because the old key is gone afterwards.
- It only changes `authorized_keys` for your own user and leaves the other keys in that file alone. It doesn't touch root or other users.
- It doesn't rotate the keys you use for GitHub or other services.
- Once your current key is on a YubiKey, the script can't rotate it again. If you lose a YubiKey, remove its line from `authorized_keys` on each server yourself, and its `IdentityFile` line from `~/.ssh/config`.
- If the script creates the key, it's ECDSA P-384. For another type, create the key yourself and pass it with `-key`.
- Apart from the local tests, I've done one real rotation with it so far, to a YubiKey 4 and a YubiKey 5. Keep an SSH session open the first time you use it.

## Tests

```bash
./test.sh
```

This starts three temporary SSH servers on `127.0.0.1` to `127.0.0.3` with a temporary home directory and runs full rotations against them. It also tests offline servers, interrupted runs and bad input. Test keys stand in for the YubiKeys, so you don't need one, and your real `~/.ssh` isn't touched. The tests take a few seconds and need `sshd` from OpenSSH 9.8 or newer.

## Credits

The order of the steps (add, verify, switch, retire) follows [niyantrak-keys](https://github.com/vigyanbytes/niyantrak-keys). I didn't copy any code from it. The graphics use [Fira Sans](https://github.com/mozilla/Fira) and are built by `assets/build.py`.

[MIT](LICENSE)
