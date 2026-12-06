# AM Model Cloud — Implementation Plan

## Phase 1: Android foundation
- Flutter application shell and dashboard
- Model library, worker and settings navigation
- Android debug APK workflow

## Phase 2: On-device model vault (implemented)
- Import supported model files through Android's system file picker
- Copy files into app-private persistent storage
- Persist model metadata across app restarts
- Calculate and display SHA-256 integrity checksums
- Display model count and on-device storage usage
- Remove stored copies with confirmation

## Phase 3: Cloud object storage (client and Worker source committed; deployment required)
- Cloudflare R2 private bucket integration
- Worker gateway issues short-lived signed upload/download URLs
- R2 credentials stay in Worker secrets, never inside the APK
- Android app stores the app gateway token in secure storage
- List, upload, download, and delete cloud model objects
- First version supports single-request uploads up to 5 GB; multipart/resumable transfer is future work
- Cloud account, bucket, Worker deployment and secrets must be configured by the account owner

## Phase 4: Worker control plane (not yet implemented)
- Worker registration and revocable per-worker credentials
- Heartbeat, health, capacity, and availability
- Job queue, cancellation, retries, and logs
- Distinguish configured workers from actually available GPU compute

## Phase 5: Build and release
- Android debug APK workflow
- Release signing through GitHub Actions secrets
- Durable release asset links

## Constraints
- Local vault files remain on the device until explicitly uploaded.
- Cloud storage is not GPU compute or model inference.
- R2's free allowance is limited and usage beyond the included quota may cost money.
- GitHub Actions runners are temporary CI machines, not persistent GPU hosting.
- Never commit API keys, signing keys, passwords, R2 credentials, or private model files.
