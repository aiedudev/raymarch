# Security fixes — December 2026

This patch addresses the seven findings in the initial review and adds the requested password audit actions. It does not rotate or migrate any real vault automatically.

| Finding | Change |
| --- | --- |
| Same-user password socket | Kernel audit-token validation requires the exact server build. Credential reads and changes additionally require fresh macOS device-owner authentication. Launching the genuine native host from a shell does not bypass that prompt. Requests are bound to their original unlock session and fail after replacement/revocation. |
| Persistent unattended unlock | Legacy vault Keychain keys are removed; sessions are memory-only. Raymarch locks on screen/session lock, sleep, and vault inactivity (five minutes by default). Browser metadata and sync do not extend that deadline. Pending unlocks are cancelled, references revoked, listeners/connections stopped, owned secret clipboard cleared, and cached password views discarded. |
| HTTP fills | Non-local HTTP is rejected, including entries imported with an HTTP address. |
| Compromised-key recovery | CLI `recover NEW_DIRECTORY` creates a separate vault with a fresh data key and identity, preserving records/history/reviews. The old key cannot open it and old devices cannot sync to it. Existing vaults are never overwritten. |
| Clipboard restoration defeats expiry | Selection-copy fallback never restores concealed/transient contents. Raymarch's expiry checks its own ownership marker, so even a restored copy retains the original deadline. |
| Plaintext clipboard export leftovers | Protected clipboard contents cannot be exported through AirDrop/Taildrop helpers. Ordinary exports use unique 0700 directories and 0600 files, removed on cancel/close/completion after the last active transfer finishes. |
| Malformed header KDF | Iterations are bounded before UInt32 conversion/derivation; salt and sealed-key/check sizes are validated. Unlock/join derivation is off the UI thread. |

Additional hardening: exact-origin credential matching (scheme, full host, effective port); visit history cannot authorize fills, even history from an older version. Cross-origin permissions require an explicit authenticated link and sync as encrypted entry data. App bundles use hardened-runtime signing. New password entry is masked. Audit plaintext display defaults on after master-password authentication, so users can distinguish passwords when reviewing findings; explicit preferences remain effective.

Audit actions are in the per-password ⌘K menu and also on single-password findings: Dismiss from Audit (⌘⇧D), Set as Guaranteed Current (⌘⇧G), and Restore to Audit in password search. Dismissal is not deletion. “Guaranteed” is the user's assertion, not a website login test. Reviews invalidate on credential changes; confirming a newer password clears earlier confirmations in that login group. Confirmed passwords still receive weak/reused warnings.

## Validation and remaining limits

Tests cover a foreign same-user socket client, denied authentication, session replacement/expiry/revocation, malformed headers, HTTP, exact origins, legacy history, recovery key/identity separation, audit persistence/sync, actual app audit actions, pending-unlock cancellation, private pasteboard expiry/restoration, and staged-file lifetime/permissions. Tests use synthetic vaults and private pasteboards. No real credentials are read or rotated.

The real biometric/password prompt and a browser fill/navigation race need an interactive user test; automated tests inject authorization outcomes. Status/settings and exact-origin matching metadata do not require presence, so a program invoking the genuine native host can still query scoped metadata while the vault is unlocked. A fully compromised Raymarch process or pre-authorized Accessibility attacker remains outside this protection boundary. Swift/CryptoKit and UI frameworks do not guarantee zeroization of old memory copies.

Ordinary master-password changes still rewrap the existing key: use recovery, re-enroll trusted devices, retire verified old copies/backups, and change exposed site passwords after compromise. Recovery does not stop a revoked device reading its existing old copy. Upgrade all peers; older apps can retain old behavior and discard new optional permissions/reviews when editing an entry. No public release/notarization or signing-key migration is performed by this patch. Temporary files from a process crash may remain in the private temp directory; concealed clipboard contents are refused before staging. The change does not remove files left by older versions.
