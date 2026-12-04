# Pane: releasing, the reasoning

How Pane ships and why it's set up this way.

- The steps and the workflow: `AGENTS.md`, "Updates and releasing".
- This file: the decisions and the one-time setup.

## Drop is the reference

Pane copies Drop's route wherever it can:
- Sparkle 2.10.1 pinned `exact:`, behind the app's own surfaces.
- The same Info.plist keys.
- Signing inside out (never `--deep`), a signed and notarized DMG.
- `sign_update` with the key on stdin.
- A one-item `appcast.xml` on the latest GitHub release.
- Notes from `RELEASE_NOTES.md`. One `X.Y.Z` from the tag.
- GitHub-hosted `xcode-27` runners.

Where Pane differs, on purpose:

| Difference | Why |
|---|---|
| **A check the user starts always answers:** "up to date" and errors show for a check or download the user started. The daily check stays silent on "nothing new" and on failure, as Drop's does | |
| **Download progress** shows when the user is waiting, and a watched download can be cancelled | |
| **Ad hoc builds never update.** `build-app.sh` writes the Sparkle keys only into a Developer ID build, and the app starts Sparkle only when they're there. Drop doesn't have this rule yet | Jatin runs a local build daily and the takeover wrapper points at its path. A release must not replace it behind his back |
| **Secrets live in the `release` environment,** not as repo secrets | Only the job that names the environment can read them, and only `v*` tags can deploy to it |
| **Update settings** (check automatically, interval, download automatically) live in the Settings window | |

## Decided (2026-11-17)

| Decision | Why |
|---|---|
| **Feed: GitHub Releases** (`releases/latest/download/appcast.xml`), as Drop | Publishing is one step in the release job. A niduslabs.dev feed would need a second credential and deploy, and the zone's bot settings once blocked non-browser clients |
| The feed URL is baked into every installed copy. `latest` skips prereleases, so there's no beta channel | Leaving GitHub would take a last release there that points at a new feed |
| **Runner: GitHub-hosted, never the self-hosted Macs** | GitHub advises against self-hosted runners for public repos (a fork's pull request can run code on the machine). Standard hosted runners are free for public repos, and a fresh machine per release suits a signing job |
| **Automatic download** on by default | |
| **First public version** 1.0.0 | |
| **The app isn't notarized separately from the DMG** (Drop does the same) | Notarizing both would let an updated app open offline with its own stapled ticket, at twice the notary wait |

Not verified: that `xcode-27` is a standard (free) label. Check Settings › Billing after a run (check).

## Versioning

- One number: tag `vX.Y.Z` gives `CFBundleShortVersionString` and `CFBundleVersion` both `X.Y.Z`.
- Sparkle compares `CFBundleVersion` part by part, so `0.10.0` is newer than `0.9.0`.
- Local builds carry no feed.
- No build counter, no prereleases.
- A bad release is fixed by the next patch, never by re-tagging: installed copies only move up.

## One-time setup (done 2026-11-17)

- No agent touches the keychain, exports a certificate or sees a private key. Jatin runs these.
- Each secret goes straight into `gh secret set`, never through a file in the repo.

| Item | Setup |
|---|---|
| Environment | `release` on `niduslabs-dev/pane`. Deployments limited to `v*` tags, no required reviewer, so a pushed `v*` tag releases at once |
| `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD` | Only the Developer ID Application identity, exported in memory |
| `ASC_PRIVATE_KEY`, `ASC_KEY_ID`, `ASC_ISSUER_ID` | An App Store Connect API key with the Developer role |
| `SPARKLE_ED_PRIVATE_KEY` | Pane's own update key, not Drop's (below) |
| Backups | Copies of every secret outside git in the workspace's `creds/` folder (mode 600). Restore one by piping its file into `gh secret set --env release`. Check names only with `gh secret list --repo niduslabs-dev/pane --env release` |
| Repo defaults | The workspace's `scripts/repo-defaults.sh niduslabs-dev/pane` |

The update key:
- Made by `scripts/new-update-key.sh`: the Ed25519 key is made in memory, the private half stored as the secret, the public half printed and committed in `build-app.sh`.
- It refuses to run twice. Replacing the key after a release means every installed copy rejects later updates until reinstalled by hand.
- Needs Homebrew's `openssl` (macOS's LibreSSL can't make Ed25519 keys).

When the Developer ID certificate expires: export the new identity the same way and reset both `DEVELOPER_ID_P12` secrets, in Drop's repo too.
