# Release signing keys

`ryvo-release-pub.pem` is the PUBLIC half of Ryvo's release signing key
(RSA-3072, Secure Boot V2). It is safe to commit: it can only verify
signatures, never create them.

The PRIVATE half (`ryvo-release-key.pem`) lives **outside this repo** —
on the owner's machine under `D:\Development\Ryvo-signing\` today, later
in a protected CI secret. It must never be committed, pasted, or emailed.

## Why sign?

Only firmware compiled with `signed_ota_verification` (the public build)
checks signatures. Integrity for the private Room 1 build is the manifest
MD5, same protection level as native OTA today. See
`docs/setup-update-plan.md` for the full trust-chain analysis.

## Backup (do this once)

Losing the private key means: no more signed updates for any public
board already flashed with this public key — each one needs a USB
reflash. Compromise means: reflash every board with a new key.

1. Copy `ryvo-release-key.pem` to an encrypted archive
   (`7z a -p ryvo-key-backup.7z D:\Development\Ryvo-signing\`).
2. Print the key (it is text) and store the paper copy somewhere safe.
3. If CI will sign releases, add the key as the `RYVO_SIGNING_KEY`
   repository secret and delete the local copy.

## Regenerating (only if the key is lost/compromised)

A new key pair means already-fielded public boards reject updates signed
with it (their embedded public key is the old one). They must be USB
reflashed with a build embedding the new public key. Private Room 1
boards are unaffected (MD5-only).

## Chip revision caveat

RSA-3072 requires ESP32 chip revision 3.0+ (`esp32/__init__.py`
enforces this). If the target board turns out to be older, regenerate
with `--version 1 --scheme ecdsa_v1` and re-embed the new public key —
no fielded boards exist yet, so switching schemes is free until the
first public flash.
