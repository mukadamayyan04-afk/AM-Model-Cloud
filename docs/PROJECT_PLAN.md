# AM Model Cloud — Implementation Plan

## Phase 1: Redmi-hosted server foundation
- [x] Python standard-library API server for Termux
- [x] Bearer-token authentication with first-run random token
- [x] Local health endpoint and server-side storage directory
- [x] SQLite catalog and safe model-name handling
- [x] Android app client connection fields stored in Android secure storage
- [ ] Install Termux/Python and start the server on the Redmi
- [ ] Connect the Android app to http://127.0.0.1:8765 and verify on-device

## Phase 2: On-device model vault
- [x] Import supported model files through Android system picker
- [x] Copy files into app-private persistent storage
- [x] Persist metadata across app restarts
- [x] Calculate and display SHA-256 integrity checksums
- [x] Display model count and on-device storage usage
- [x] Remove stored copies with confirmation

## Phase 3: Self-hosted model storage and versioning
- [x] Upload model files from app to the Redmi Termux server
- [x] Store files on Redmi local storage, not Cloudflare R2
- [x] Calculate SHA-256 while receiving each upload
- [x] Preserve immutable versions when the same filename is uploaded again
- [x] List latest model versions and version counts in the app
- [x] Download the latest version and delete all versions
- [x] Add Android cleartext allowance for localhost/private-LAN HTTP in CI-generated manifest
- [ ] Add in-app version-history selection and individual-version deletion
- [ ] Verify real upload/download using a test model on the Redmi

## Important limitations and security
- The Redmi is both server and storage; Termux must remain running while the app uses it.
- Android battery management may stop background work. This is not guaranteed 24/7 hosting.
- Default server binding is 127.0.0.1 (same phone only). LAN mode is optional and should be used only on a trusted private Wi-Fi.
- Do not expose the plain-HTTP server directly to the public internet. Remote access requires a properly authenticated HTTPS/VPN layer.
- Phone storage is finite; large model files may fill it. Keep independent backups.
- This is model storage/versioning, not GPU compute or inference.
- GitHub Actions runners are temporary CI machines, not persistent GPU hosting.
- Never commit server tokens, passwords, private model files, or signing keys.
