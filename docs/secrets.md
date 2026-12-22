# Secret Management with sops-nix

This project uses [sops-nix](https://github.com/Mic92/sops-nix) to keep secrets (API tokens, SSH
host data, passwords) encrypted in the git repository and decrypted **only on machines that hold a
matching private key**. Encrypted files are safe to commit and push to GitHub; the cleartext never
persists to disk. It only lives in `/run/secrets/` (tmpfs) at runtime.

---

## Architecture at a glance

```text
                              ┌──────────────────────────┐
                              │     .sops.yaml           │
                              │  (key aliases + rules)   │
                              └────────────┬─────────────┘
                                           │ tells sops which
                                           │ recipients each file
                                           │ should be encrypted for
                                           ▼
        ┌───────────────────────────────────────────────────────────┐
        │   secrets/common.yaml                                     │
        │   - sshHost                                               │
        │   - encrypted to: user_{ninja,mac}_pq, host_ninja_pq      │
        └───────────────────────────────────────────────────────────┘
        ┌───────────────────────────────────────────────────────────┐
        │   secrets/ninja.yaml   (per-host slot, create on demand)  │
        │   secrets/plex.yaml    (per-host slot, create on demand)  │
        │   secrets/rclone.yaml  (per-host slot, create on demand)  │
        └───────────────────────────────────────────────────────────┘

                    Decryption requires a PRIVATE key matching
                    one of the recipients listed in the file header.

   ┌─────────────────────────┐      ┌─────────────────────────┐
   │   Boot path (NixOS)     │      │   Editor path (any)     │
   │                         │      │                         │
   │   root reads            │      │   user reads            │
   │   /var/lib/             │      │   ~/.config/sops/age/   │
   │     sops-nix/key.txt    │      │     keys.txt            │
   │     (host PQ age)       │      │   (user age key,        │
   │       │                 │      │    derived from         │
   │       ▼                 │      │    ~/.ssh/id_ed25519)   │
   │   sops-nix reads        │      │       │                 │
   │   the PQ identity       │      │       │                 │
   │       │                 │      │   sops CLI uses it      │
   │       ▼                 │      │   to decrypt for edit   │
   │   decrypts secret →     │      │                         │
   │   /run/secrets/*        │      │                         │
   └─────────────────────────┘      └─────────────────────────┘
```

---

## Recipients (private keys ↔ machines)

`.sops.yaml` defines named recipients via YAML aliases:

| Alias            | What it is                       | Lives on                      | Used for                   |
| ---------------- | -------------------------------- | ----------------------------- | -------------------------- |
| `&host_ninja_pq` | PQ age key (ML-KEM-768 + X25519) | `/var/lib/sops-nix/key.txt`   | Boot-time decryption       |
| `&user_ninja_pq` | PQ age key (ML-KEM-768 + X25519) | `~/.config/sops/age/keys.txt` | Editing secrets from ninja |
| `&user_mac_pq`   | PQ age key (ML-KEM-768 + X25519) | `~/.config/sops/age/keys.txt` | Editing secrets from Mac   |

**Property to preserve:** every secrets file MUST list at least one editor recipient (e.g.
`*user_mac_pq`) so a human can always rekey. Without that you'd need a host to be online to recover,
which defeats the point.

---

## Files

| Path                    | Purpose                                                           |
| ----------------------- | ----------------------------------------------------------------- |
| `.sops.yaml`            | Master config: recipient aliases + `path_regex` → recipient rules |
| `secrets/common.yaml`   | Shared secrets, readable by every host                            |
| `secrets/ninja.yaml`    | (Optional) ninja-only secrets, create when needed                 |
| `secrets/plex.yaml`     | (Optional) plex-only secrets, create when needed                  |
| `secrets/rclone.yaml`   | Shared-drive credentials for snail (pre-wired slot)               |
| `modules/core/sops.nix` | sops-nix integration; declares which secrets to expose at runtime |

The encrypted files commit as gibberish; only the YAML structure leaks. The cleartext only ever
exists in:

- **An editor session** (`sops secrets/...` runs `$EDITOR` on a tmpfile)
- **`/run/secrets/`** on each host at runtime (tmpfs, root-owned by default)

---

## Boot flow: how a NixOS host decrypts at activation

```text
   1.  systemd boots
       │
       ▼
   2.  sops-nix activation script runs as root
       │
       ▼
   3.  Reads modules/core/sops.nix
       sops.defaultSopsFile     = secrets/common.yaml
       sops.age.keyFile         = "/var/lib/sops-nix/key.txt"   (host PQ identity)
       sops.age.sshKeyPaths     = []                            (auto-import off)
       │
       ▼
   4.  For each declared sops.secrets.<name>:
       ├──> Open secrets/common.yaml
       ├──> Read encrypted-data-key header (one entry per recipient)
       ├──> Try the host PQ identity:
       │    └── /var/lib/sops-nix/key.txt  (age1pq1, ML-KEM-768 + X25519)
       │
       ├──> One match → decrypt data key → decrypt the secret payload
       │
       └──> Write cleartext to /run/secrets/<name>
            (tmpfs, mode 0400, owner from sops.secrets.<name>.owner)
       │
       ▼
   5.  Services that reference config.sops.secrets.<name>.path
       see the cleartext file appear before they start.
```

**Why the host PQ key matters:** boot decryption uses a dedicated post-quantum age identity at
`/var/lib/sops-nix/key.txt` (root-only, outside the Nix store, on the neededForBoot root
filesystem). `age.sshKeyPaths` and `gnupg.sshKeyPaths` are both emptied so sops-nix does not
auto-import the classical host SSH keys. The key is provisioned out of band, once:

```text
sudo install -m 600 <host-ninja-pq.key> /var/lib/sops-nix/key.txt
```

Decryption becomes a function of system state only, with no user-space prerequisite.

If neither key path can decrypt, activation **fails the rebuild** with a clear error. Better to fail
loud than boot with missing secrets.

---

## Editor flow: when you run `sops secrets/common.yaml`

```text
   1.  sops CLI starts
       │
       ▼
   2.  Reads .sops.yaml → finds matching creation_rule by path_regex
       │
       ▼
   3.  Reads secrets/common.yaml header → list of recipient encrypted data keys
       │
       ▼
   4.  Walks the age key search path:
       Linux:  ~/.config/sops/age/keys.txt
       macOS:  ~/Library/Application Support/sops/age/keys.txt
               (this project symlinks → ~/.config/sops/age/keys.txt)
       │
       ▼
   5.  First private key that matches a recipient → decrypts data key
       │
       ▼
   6.  Decrypted YAML opens in $EDITOR
       │
       ▼
   7.  On save, sops re-encrypts the data key for ALL recipients
       listed in the matching creation_rule of .sops.yaml
```

> **macOS gotcha:** sops on macOS looks in `~/Library/Application Support/sops/age/keys.txt`, not
> the Linux `~/.config` path. This repo's setup symlinks the macOS path to the Linux path so the
> same key serves both. If decryption suddenly fails on Mac with "no identity matched any of the
> recipients", check the symlink.

---

## Common operations

### Edit common secrets

```bash
sops secrets/common.yaml
```

### Add a host-specific secret

```bash
sops secrets/ninja.yaml      # creates file on first save
                              # automatically encrypted for the recipients
                              # listed in the matching .sops.yaml rule
```

### Add a new secret to the Nix module

In `modules/core/sops.nix`:

```nix
sops.secrets.my_new_thing = {
  sopsFile = ../../secrets/common.yaml;  # or secrets/ninja.yaml etc.
  owner = userConfig.username;            # who can read /run/secrets/my_new_thing
  # Optional:
  # group = "users";
  # mode  = "0440";
};
```

Reference it from a service:

```nix
systemd.user.services.example = {
  script = ''
    TOKEN=$(cat ${config.sops.secrets.my_new_thing.path})
    do-stuff --token "$TOKEN"
  '';
};
```

### Add a new host or user as a recipient

1. Get the age recipient:

   ```bash
   # For an editor key (run on the workstation; prints the age1pq1 recipient):
   age-keygen -pq

   # For a host boot key (install at /var/lib/sops-nix/key.txt):
   age-keygen -pq
   ```

2. Add it to `.sops.yaml` as a new alias and include in the relevant `creation_rules`.

3. Re-encrypt every affected file (run from a machine that can already decrypt):

   ```bash
   for file in secrets/*.yaml; do
     sops updatekeys "$file"
   done
   ```

4. Commit. The cleartext didn't change; only the encrypted data-key header for the new recipient.

### Initial setup on a new editor machine

```bash
# 1. Generate an editor PQ age identity (appended next to any existing identity)
mkdir -p ~/.config/sops/age
age-keygen -pq >> ~/.config/sops/age/keys.txt
chmod 600 ~/.config/sops/age/keys.txt

# 2. macOS only: symlink to the macOS-native sops path
mkdir -p ~/Library/Application\ Support/sops/age
ln -sf ~/.config/sops/age/keys.txt \
  ~/Library/Application\ Support/sops/age/keys.txt

# 3. Verify
sops -d secrets/common.yaml | head -3
```

---

## Per-host secret layout

`secrets/common.yaml` is for things every host needs (user-scoped API tokens, shared connection
details). Host-specific data goes in `secrets/<host>.yaml` so that compromising one host doesn't
expose another host's secrets.

The `.sops.yaml` rules are **pre-wired** for `secrets/ninja.yaml`, `secrets/plex.yaml`, and
`secrets/rclone.yaml`. You don't need to edit `.sops.yaml` to start using them. Just run
`sops secrets/<host>.yaml` and the matching rule picks up automatically.

Today all three per-host rules list the same recipients as `secrets/common.yaml` (`*user_ninja_pq`,
`*user_mac_pq`, `*host_ninja_pq`; ninja, plex, and rclone share the ninja host key). When a host
gets its own host key, split the rule into a dedicated `*_pq` alias and narrow that per-host rule
accordingly.

---

## Troubleshooting

| Symptom                                                | Likely cause                                                  | Fix                                                                                   |
| ------------------------------------------------------ | ------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| `no identity matched any of the recipients`            | Your private key isn't in `.sops.yaml`, or sops can't find it | Verify `age-keygen -y ~/.config/sops/age/keys.txt` is listed as a recipient           |
| `no identity matched ...` on Mac only                  | Missing macOS symlink                                         | `ln -sf ~/.config/sops/age/keys.txt ~/Library/Application\ Support/sops/age/keys.txt` |
| sops-nix activation fails at rebuild                   | Host PQ key missing at `/var/lib/sops-nix/key.txt`            | Restore the host PQ key from backup to that path, `0600 root:root`                    |
| Edited a secret on host A, host B still sees old value | Host B hasn't rebuilt                                         | `just build` on host B; `/run/secrets/` regenerates at activation                     |
| Added new recipient but Mac still can't decrypt        | Forgot `sops updatekeys`                                      | Run `sops updatekeys secrets/<file>.yaml` from a machine that already decrypts        |
| Moved a file between rules and decryption broke        | File header still encrypted for old rule's recipients         | `sops updatekeys` re-syncs the header to match the matching rule                      |

---

## Secret rotation procedure

Rotate keys when a private key is compromised, an employee leaves, or on a scheduled cadence (e.g.
annually).

### 1. Generate new key on the affected machine

```bash
# Editor PQ age key (for editing):
mkdir -p ~/.config/sops/age
age-keygen -pq >> ~/.config/sops/age/keys.txt
chmod 600 ~/.config/sops/age/keys.txt

# The recipient is the age1pq1 public key age-keygen prints.
# Output: age1...
```

```bash
# Host PQ key (for boot decryption); run on the affected host:
age-keygen -pq
# Install the private half at /var/lib/sops-nix/key.txt (root:root, 0600)
# and add the printed age1pq1 recipient to `.sops.yaml`.
```

### 2. Add new recipient to `.sops.yaml`

Add a new alias under `keys` and include it in all `creation_rules`:

```yaml
keys:
  - &user_newhost_pq age1pq1newuserkey...
  - &host_newhost_pq age1pq1newhostkey...
creation_rules:
  - path_regex: secrets/common.yaml
    key_groups:
      - age:
          - *user_ninja_pq
          - *user_mac_pq
          - *host_ninja_pq
          - *user_newhost_pq # add new editor key
          - *host_newhost_pq # add new host key
```

### 3. Re-encrypt all secrets with `sops updatekeys`

Run from a machine that **currently decrypts** (has old key):

```bash
for file in secrets/*.yaml; do
  sops updatekeys "$file"
done
```

Commit and push. Verify both old and new keys can decrypt:

```bash
sops -d secrets/common.yaml | head -3
```

### 4. Deploy new PQ age keys to affected machines

Install each new host PQ identity at `/var/lib/sops-nix/key.txt` (`root:root`, `0600`) on the
matching NixOS host. Put the new editor PQ identity at `~/.config/sops/age/keys.txt` on each
workstation; on macOS also keep the symlink to `~/Library/Application Support/sops/age/keys.txt`.
Then rebuild to apply the `.sops.yaml` changes:

```bash
# On ninja:
just build

# On plex:
just build

# On Mac:
just darwin-build
```

`/etc/ssh/ssh_host_ed25519_key` is not a SOPS identity; boot decryption uses the PQ age identity at
`/var/lib/sops-nix/key.txt`.

### 5. Remove old recipient from `.sops.yaml`

After confirming all hosts rebuild successfully with the new keys:

```yaml
keys:
  - &user_ninja_new_pq age1pq1newuserkey...
  - &host_ninja_new_pq age1pq1newhostkey...
  # old keys removed
creation_rules:
  - path_regex: secrets/common.yaml
    key_groups:
      - age:
          - *user_mac_pq
          - *user_ninja_new_pq
          - *host_ninja_new_pq
```

### 6. Re-encrypt again to drop old key wrappers

Rerun the same all-file loop:

```bash
for file in secrets/*.yaml; do
  sops updatekeys "$file"
done
```

Commit. The old private keys can now be revoked/destroyed.

---

## Emergency: host PQ age key compromised, no valid decryptor

If a host PQ age key at `/var/lib/sops-nix/key.txt` is compromised, or no machine can decrypt
`secrets/common.yaml` with its local editor identity:

- Break-glass recovery uses an offline copy of one of the PQ age identities listed in `.sops.yaml`,
  kept with the offline backups. The YubiKey is not a SOPS recipient; it is used only for Git
  signing.

- Point `sops` at that offline copy once and verify decryption. Keep `SOPS_AGE_KEY_FILE` exported
  for the whole recovery, including every `updatekeys` command:

  ```bash
  export SOPS_AGE_KEY_FILE=<offline-pq-key>
  sops -d secrets/common.yaml > /dev/null
  ```

- Generate a replacement PQ age identity (`age-keygen -pq`), update the matching `*_pq` entry in
  `.sops.yaml`, then re-encrypt from a machine or offline identity that still decrypts:

  ```bash
  for file in secrets/*.yaml; do
    sops updatekeys "$file"
  done
  ```

- Install the new host identity at `/var/lib/sops-nix/key.txt` (`root:root`, `0600`) or update the
  editor identity at `~/.config/sops/age/keys.txt`, rebuild, and verify decryption again.

- Remove the compromised `*_pq` recipient from `.sops.yaml` and rerun the same all-file loop to drop
  its key wrapper:

  ```bash
  for file in secrets/*.yaml; do
    sops updatekeys "$file"
  done
  unset SOPS_AGE_KEY_FILE
  ```

  Keep `SOPS_AGE_KEY_FILE` set until all recovery `updatekeys` work is finished.

See the current status notes at the top of [SOPS Break-Glass](yubikey/sops-break-glass.md) for the
PQ age model; the PGP procedures below that header are historical.

> This is why every secrets file MUST keep at least one editor recipient (`*user_mac_pq` or
> `*user_ninja_pq`), and why an offline copy of a PQ age identity is kept with the offline backups.
> Together they provide a human recovery path.

---

## Security model: what protects what

- **At rest (the git repo + GitHub):** The secret payload is AES-GCM encrypted under a per-file data
  key. The data key is wrapped under each recipient's age public key. A stranger forking the repo
  sees only ciphertext.
- **In transit (push/pull):** Same as above. The encrypted file is what moves over the wire.
- **At runtime:** `/run/secrets/` lives on tmpfs (RAM only), mode 0400 by default. Reboot wipes it.
  File ownership is whatever each `sops.secrets.<name>.owner` says.
- **Compromise blast radius:** If a host's PQ age key leaks, every secret encrypted to that host's
  recipient is exposed. Per-host secret files (`secrets/<host>.yaml`) limit this: only that host's
  per-file secrets leak, not the shared `common.yaml`. Common secrets remain at risk by design
  because every host can read them, which is what "common" means.
