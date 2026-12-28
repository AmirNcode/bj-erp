# User feedback (FR-106): live steps

**Every numbered step needs the owner's separate approval.** The form and the admin tab work without steps 2–5.
Order matters: step 1 first, because the release brings the export script and the database functions.
`VM#` = root on the Liara VM (`ssh liara-bj-vm`), `mint$` = the owner's account on the home server.
Nobody but the owner types a password.

## 0. Look first (reads only)

```
mint$ python3 --version                                   # 3.8 or newer
mint$ findmnt -T "$HOME" -o TARGET,SOURCE,FSTYPE          # an encrypted source, not the bare disk
mint$ loginctl show-user "$USER" -p Linger                # yes = timers run when nobody is signed in
VM#   sshd -T | grep -Ei '^(allowusers|allowgroups|denyusers|pubkeyauthentication|usepam|authorizedkeysfile|strictmodes)'
VM#   command -v sudo bash; id bjfeedback                 # both under /usr/bin; "no such user"
```

If the home folder locks when nobody is signed in, or after a restart, the pull simply waits (exit code 3) until the
owner signs in. If that is not acceptable, choose another encrypted place first: `BJ_FEEDBACK_DIR` sets it.
If `allowusers` or `allowgroups` prints anything, `bjfeedback` must be added there; that is a change to the SSH
server and needs its own approval. Keep a second root session open while doing it.

## 1. Merge and deploy

Push to `main` as usual. **Check:** `bjeng.app/admin/feedback` opens for the admin and is empty. Send one test item
with a screenshot; it shows up. After the next daily backup:

```
VM#   f=$(ls -t /var/backups/bj-erp/daily-*.dump | head -1); cd /opt/bj-erp && . ./lib/common.sh && bj_compose_init "$PWD" liara && set -a && . ./.env && set +a
VM#   bj_compose exec -T db pg_restore -l < "$f" | grep user_feedback      # TABLE lines, no TABLE DATA lines
```

**Undo:** as for any release, `docs/DEPLOY-LIARA.md`. The new tables may stay.

## 2. Key on the home server

```
mint$ ssh-keygen -t ed25519 -N '' -C bj-feedback -f ~/.ssh/bj-feedback
mint$ cat ~/.ssh/bj-feedback.pub                          # the public half, for step 3
```

Add to `~/.ssh/config` on the home server:

```
Host bj-feedback
  HostName 62.60.191.132
  Port 32222
  User bjfeedback
  IdentityFile ~/.ssh/bj-feedback
  IdentitiesOnly yes
```

The key has no passphrase because the job runs unattended; it can only fetch and confirm feedback.
**Undo:** delete both key files and the block.

## 3. User, gate and sudo rule on the VM

Check that nobody but root can change the script that will run as root. Every line must say `root` and must not
have a `w` for group or others:

```
VM#   namei -l /opt/bj-erp/liara/feedback-export.sh /opt/bj-erp/lib/common.sh /opt/bj-erp/.env /opt/bj-erp/docker-compose.yml /opt/bj-erp/docker-compose.liara.yml
```

Stop here if one does not. Otherwise:

```
VM#   useradd --system --create-home --shell /bin/sh bjfeedback && usermod -p '*' bjfeedback
VM#   install -o root -g root -m 755 /opt/bj-erp/liara/feedback-gate.sh /usr/local/bin/bj-feedback-gate
VM#   install -d -o root -g root -m 755 /home/bjfeedback/.ssh
```

`/etc/sudoers.d/bj-feedback` (write it as `/root/bj-feedback.sudo` first, then check and install it):

```
bjfeedback ALL=(root) NOPASSWD: /usr/bin/bash /opt/bj-erp/liara/feedback-export.sh export, /usr/bin/bash /opt/bj-erp/liara/feedback-export.sh ack
```

```
VM#   visudo -cf /root/bj-feedback.sudo && install -o root -g root -m 440 /root/bj-feedback.sudo /etc/sudoers.d/bj-feedback && visudo -c
```

`/home/bjfeedback/.ssh/authorized_keys`, owner root, mode 644, one line:

```
restrict,command="/usr/local/bin/bj-feedback-gate" ssh-ed25519 <public key from step 2> bj-feedback
```

**Check:**

```
VM#   sudo -l -U bjfeedback                               # exactly the two commands
mint$ ssh bj-feedback export | wc -c                      # works
mint$ ssh bj-feedback id; echo $?                         # refused, 64
mint$ ssh bj-feedback; echo $?                            # refused, 64
mint$ scp bj-feedback:/etc/hostname /tmp/; echo $?        # refused
mint$ ssh -N -L 9999:127.0.0.1:5432 bj-feedback           # then, in another terminal: nc 127.0.0.1 9999 gets nothing
```

**A release does not update the gate.** If `feedback-gate.sh` changes, install it again by hand.
**Undo:** `rm /etc/sudoers.d/bj-feedback /usr/local/bin/bj-feedback-gate /root/bj-feedback.sudo; userdel -r bjfeedback`

## 4. Script on the home server

With the home folder unlocked. The files come from `scripts/feedback/` of the merged version, copied from the Mac:

```
mac$  scp scripts/feedback/{pull.py,README.md,bj-feedback.service,bj-feedback.timer} mint:/tmp/
mint$ install -d -m 700 ~/bj-feedback ~/.local/bin ~/.config/systemd/user
mint$ install -m 700 /tmp/pull.py ~/bj-feedback/ && install -m 600 /tmp/README.md ~/bj-feedback/
mint$ ln -s ~/bj-feedback/pull.py ~/.local/bin/bj-feedback
mint$ touch ~/bj-feedback/.ready                          # once, only while the home is unlocked
mint$ bj-feedback pull; echo $?                           # 0
```

**Check:** the test item from step 1 is in `~/bj-feedback/open`, its screenshot opens, and `feedback.md` holds no name.
Time a pull with a few MB. **Undo:** delete `~/bj-feedback` and the link. That deletes the copies.

## 5. Timer

```
mint$ install -m 644 /tmp/bj-feedback.{service,timer} ~/.config/systemd/user/
mint$ systemctl --user daemon-reload && systemctl --user enable --now bj-feedback.timer
mint$ systemctl --user list-timers bj-feedback
```

If step 0 said `Linger=no`, the timer only runs while the owner is signed in. `sudo loginctl enable-linger "$USER"`
changes that; the owner decides. **Check** a day later, after signing out: `cat ~/bj-feedback/.last-pull`.
**Undo:** `systemctl --user disable --now bj-feedback.timer` and delete the two files.

## 6. The whole way once

1. In the app, clear the unsaved test item. 2. `bj-feedback pull`. 3. Its folder is now in `cleared/`.
4. The day after, the daily backup on the VM has no feedback data (step 1's check).
