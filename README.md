# AM Model Cloud

Android-first model vault and self-hosted model storage/versioning for your own Redmi phone.

## Current setup
- Flutter Android app with local model vault and SHA-256 checksums
- Python standard-library storage API for Termux
- SQLite model catalog and immutable model versions
- Android app connects to the local server at `http://127.0.0.1:8765`
- Server access token stored in Android secure storage

## Start the self-hosted server
See [Termux server setup](server/README.md). The server stores model files under `~/AMModelCloud/data` on the phone. Termux must remain running while the app uses it.

## Important
This project provides model storage and versioning, not GPU compute or inference. A Redmi phone is not a dedicated GPU server. Keep independent backups and do not expose the plain-HTTP local server directly to the public internet.

The older `cloud/` Cloudflare Worker source is retained as legacy reference only; the Android app's current storage client talks to the self-hosted Termux API.
