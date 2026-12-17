# otp-run — answer one-time-password prompts for publish commands

```bash
otp-run -- mix hex.publish
otp-run -- npm publish --access public
otp-run --test-dialog          # check that the macOS dialog appears
```

`otp-run` runs the command under a pseudo-terminal, so the command behaves
exactly as if you typed it: every other prompt passes through to your
terminal. That includes Hex's "Proceed? [Yn]", the first-publish key password,
and npm's browser login. When the command's last output line is an OTP prompt,
`otp-run` gets a code and types it in.

The code is never printed: the terminal's echo of it is replaced with
`******`. The exit status is the command's own.

## Where the code comes from

The first source that yields 6–8 digits wins:

1. `--otp-cmd CMD` (repeatable), then `$OTP_RUN_CMD`.
2. A tool-specific command: `$OTP_RUN_CMD_NPM` (argv0 `npm`, `npx`, `pnpm` or
   `yarn`) or `$OTP_RUN_CMD_HEX` (argv0 `mix`).
3. **Phase 1 (default):** a macOS dialog asks you for the code. It gives up
   after `--timeout` seconds (default 120) and re-asks if the input isn't 6–8
   digits.
4. If you cancel the dialog, type the code in the terminal yourself. Without
   a terminal (CI, agents), `otp-run` interrupts the command instead of
   hanging.

Code commands are only used for the first prompt. If the registry rejects a
code, the retry always goes to the dialog. `otp-run` stops after 3 codes.

Prompt detection: the unterminated last output line must match one of the
following (case-insensitive). Override them with `--prompt REGEX` (repeatable).
- `enter otp:` (npm)
- `one-time password|passcode|code …:` (npm, generic)
- `two-factor [authentication] code …:` (Hex)
- `authentication|verification|2fa|totp|otp code …:`

## Phase 2 — automatic codes (researched 2026-12-17)

**Best option: remove the prompt rather than answer it.**

| Registry | Unattended publish | OTP needed? |
|---|---|---|
| Hex | `HEX_API_KEY=<publish-scoped key> mix hex.publish --yes` (hex.pm/docs/publish); CI: Workload Identity (OIDC) | No. API keys carry no second factor. Creating one needs account 2FA. |
| npm | Granular token with **Bypass 2FA** checked, 7–90-day expiry (GitHub changelog 2025-11-05); CI: trusted publishing (npm ≥ 11.5.1) | No. Trusted publishing can't do a package's **first** publish (npm/cli#8544). |

npm closed new TOTP enrolment on 2025-09-29 in favour of WebAuthn/passkeys
and is phasing out existing TOTP. So the npm prompt `otp-run` answers is
going away, and phase-2 effort belongs in tokens and OIDC, not in fetching
codes.

If you still want codes fetched automatically, plug a source into the hooks
above. Ranked by how much of a second factor survives:

| Source | Hook | Second factor? |
|---|---|---|
| YubiKey | `OTP_RUN_CMD_HEX='ykman oath accounts code -s hex.pm'` | **Yes.** The seed is in hardware and each code needs a physical touch. |
| 1Password CLI | `OTP_RUN_CMD_NPM='op item get npmjs --otp'` | Mostly. Gated by Touch ID, but any process can read codes while the vault is unlocked. |
| Bitwarden / KeePassXC | `bw get totp <id>` / `keepassxc-cli show --totp …` | Weak. A session key or database password unlocks codes. |
| Keychain seed + `oathtool` | `oathtool --totp -b "$(security find-generic-password -w -s …)"` | **No.** The seed sits on the same machine as the credential, so 2FA collapses to one factor. |
| Apple Passwords, Authy | — | Not possible: no CLI, Shortcut or API exposes the codes. |
| Google Authenticator | — | Only by manually extracting the seed from the export QR, which then collapses to the Keychain case. |

`HEX_OTP=<code>` is also accepted by Hex 2.6+ (hexpm/hex#1326). It's useful
when a code is already in hand and no pty is wanted.

## Tests

`bash tests/test_otp_run.sh`. Fake npm and Hex prompters live in
`tests/fixtures/`. The tests use `--no-dialog` plus code commands, so no
dialog appears.
