<img src="assets/hero.svg" width="100%" alt="ssh-key-rotate: put a new SSH key on every server, retire the old one, and never lock yourself out.">

Replace your SSH key on all your servers with one command. The script adds the new key everywhere and checks that you can log in with it before it removes the old one. It's a single Bash file that runs on your machine and connects only to your own servers. The only keys it sends are public ones.

```bash
ssh-key-rotate.sh -key ~/.ssh/servers-2027.pub -server ~/server.csv
```

## Why you don't get locked out

<img src="assets/overlap.svg" width="100%" alt="Timeline with five steps: add, test, you confirm, switch, remove. Both keys open every server from add to remove. If something fails before you confirm, the old key still works everywhere. If something fails later, the new key already works everywhere.">

| Step | What happens |
|---|---|
| Add | Your new public key is added to `~/.ssh/authorized_keys` on all servers in parallel. |
| Test | The script logs in to each server using only the new key. |
| You confirm | If any server failed, the script has already stopped by now. Otherwise it asks before going on, and you answer `j` (yes). |
| Switch | `~/.ssh/config` is changed to use the new key. The old key is renamed to `<new key>.old`. |
| Remove | The old key is removed from every server, and the script checks that each one now rejects it. Then it deletes the old key files on your machine. |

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

- **`-key`** is the path to the new key, with or without `.pub`. If there's no key there yet, the script offers to create one.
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

Neuen Key eintragen und testen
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
| `Den Key gibt es noch nicht. Jetzt erzeugen? [j/N]` | That key doesn't exist yet. Create it now? |
| `Alten Key … überall austragen und löschen? [j/N]` | Remove the old key everywhere and delete it? |
| `FEHLER` | This server failed. The next line tells you why. |
| `Nicht fertig. …` | Not finished. Everything so far is still valid, so just run the same command again. |
| `Fertig. Jetzt gilt nur noch:` | Done. Only this key works now. |

## When something goes wrong

| Problem | What the script does |
|---|---|
| A server is offline | Stops before removing anything. Turn the server on and run the command again. |
| A server in `~/.ssh/config` uses the old key but isn't in your list | Refuses to start, because you would lose access to that server. |
| A server still accepts the old key after removal | Tells you, and keeps the old key on your machine. |
| A server has a copy of the old key stored on it | Warns you before you confirm. If that server uses the copy to log in elsewhere, give it its own key first. |

## Before you run it

- The script can't warn you about a server that is neither in your list nor in `~/.ssh/config`. Check your list, because the old key is gone afterwards.
- It changes `authorized_keys` only for your own user. Root and other users are left alone, and so are all other keys in the file.
- Keys you use for GitHub or other services aren't rotated.
- New keys are ECDSA P-384. If you want another type, create the key yourself and pass it with `-key`.
- So far the script has only been tested on local throwaway servers. It hasn't done a rotation on production servers yet, so keep one SSH session open the first time.

## Tests

```bash
./test.sh
```

This starts three temporary SSH servers on `127.0.0.1` to `127.0.0.3` with a temporary home directory and runs full rotations against them. It also tests offline servers, interrupted runs and bad input. Your real `~/.ssh` isn't touched. You need `sshd` from OpenSSH 9.8 or newer, and the tests take a few seconds.

## Credits

The order of the steps (add, verify, switch, retire) follows [niyantrak-keys](https://github.com/vigyanbytes/niyantrak-keys). No code was taken from it. The graphics use [Fira Sans](https://github.com/mozilla/Fira) and are built by `assets/build.py`.

[MIT](LICENSE)
