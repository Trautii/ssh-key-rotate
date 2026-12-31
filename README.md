<img src="assets/hero.svg" width="100%" alt="ssh-key-rotate: put a new SSH key on every server, retire the old one, and never lock yourself out.">

One command replaces your SSH key on all your servers at once. It adds the new key everywhere, proves that it works, and only then removes the old one. It is a single Bash script that runs on your machine and talks to nothing but your own servers. Only public keys are sent.

```bash
ssh-key-rotate -key ~/.ssh/servers-2027.pub -server ~/server.csv
```

## Why you stay logged in

<img src="assets/overlap.svg" width="100%" alt="Timeline with five steps: add, test, you confirm, switch, remove. From add to remove, both keys open every server. If something fails before you confirm, the old key still works everywhere. After that, the new key already works everywhere.">

| Step | What happens |
|---|---|
| Add | The new public key is appended to `~/.ssh/authorized_keys` on every server, in parallel. |
| Test | The script logs in to each server with the new key and nothing else. |
| You confirm | If a single server failed, the script has already stopped. Otherwise it waits for your `j` (yes). |
| Switch | `~/.ssh/config` now points to the new key. The old one is kept as `<new key>.old`. |
| Remove | The old key is taken off every server. The script checks that each one now rejects it, then deletes the old files on your machine. |

If it stops at any point, fix the cause and run the same command again. It continues where it left off.

## Setup

You need Linux, Bash and OpenSSH on your machine, and Bash on the servers. Tested on CachyOS (Arch) with OpenSSH 10.6.

```bash
git clone https://github.com/Trautii/ssh-key-rotate.git
ln -s "$PWD/ssh-key-rotate/ssh-key-rotate" ~/.local/bin/
systemctl --user enable --now ssh-agent.socket
```

The key being replaced is the default one in `~/.ssh/config`, so you need a block like this:

```
Host *
    IdentityFile ~/.ssh/servers
    IdentitiesOnly yes
    AddKeysToAgent yes
    IdentityAgent ${XDG_RUNTIME_DIR}/ssh-agent.socket
```

With it, you type the passphrase once after logging in and the agent remembers it until you log out or reboot. If you use a separate key for GitHub, write `Host * !github.com` and give `github.com` its own block.

Some distributions put the agent socket somewhere else. In that case, change `IdentityAgent` here and `SSH_AUTH_SOCK` near the top of the script.

## Usage

| Option | Value |
|---|---|
| `-key` | Path to the new key, with or without `.pub`. If it doesn't exist, the script offers to create it. |
| `-server` | A CSV file, or addresses separated by commas: `192.0.2.10,192.0.2.11`. Leave it out to use every server in `~/.ssh/config` that has the current key. |

Only the first column of the CSV file counts. The others are for your own notes:

```csv
ip,name
192.0.2.10,web-1
192.0.2.11,web-2
admin@192.0.2.20,nas
```

Every server has to accept your current key already, and you must have connected to it once so that its host key is known.

### What it looks like

Script messages are in German. This run used four local test servers:

```console
$ ssh-key-rotate -key ~/.ssh/servers-2027.pub -server ~/server.csv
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
| `Den Key gibt es noch nicht. Jetzt erzeugen? [j/N]` | The key doesn't exist yet. Create it now? |
| `Alten Key … überall austragen und löschen? [j/N]` | Remove the old key everywhere and delete it? |
| `FEHLER` | This server failed. The reason is on the next line. |
| `Nicht fertig. …` | Not finished. Everything so far stays valid, just run it again. |
| `Fertig. Jetzt gilt nur noch:` | Done. Only this key is valid now. |

## When something is off

| Situation | What the script does |
|---|---|
| A server is offline | Stops before removing anything. Turn it on and run the command again. |
| Your list misses a server from `~/.ssh/config` that uses the old key | Refuses to start, because you would lose access to it. |
| A server still accepts the old key after removal | Reports it and keeps the old key on your machine. |
| A copy of the old key is stored on a server | Warns you before you confirm. If that server uses the copy to log in elsewhere, give it its own key first. |

## Good to know

- A server that is neither in your list nor in `~/.ssh/config` can't be noticed. Check your list, because the old key is gone afterwards.
- Only your own user's `authorized_keys` is changed. Root and other users are left alone, and so are all other keys in the file.
- Keys at GitHub or other services are not rotated.
- New keys are created as ECDSA P-384. If you prefer another type, create the key yourself and pass it with `-key`.
- The script is tested against local throwaway servers, but hasn't done a rotation on production servers yet. Keep one SSH session open the first time.

## Tests

```bash
./test.sh
```

This starts three temporary SSH servers on `127.0.0.1` to `127.0.0.3` in a temporary home directory and runs full rotations, including offline servers, interruptions and bad input. Your real `~/.ssh` isn't touched. It needs `sshd` from OpenSSH 9.8 or newer and takes a few seconds.

## Credits

The add, verify, switch, retire procedure follows [niyantrak-keys](https://github.com/vigyanbytes/niyantrak-keys). No code was taken from it. The graphics are set in [Fira Sans](https://github.com/mozilla/Fira) and built by `assets/build.py`.

[MIT](LICENSE)
