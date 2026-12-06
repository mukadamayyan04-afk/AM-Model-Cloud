# AM Model Cloud — Implementation Plan

## Phase 1: Android foundation
- Flutter application shell and dashboard
- Model library, worker and settings navigation
- Android debug APK workflow

## Phase 2: On-device model vault
- Import model files through Android's system file picker
- Copy files into app-private persistent storage
- Persist model metadata across app restarts
- Calculate and display SHA-256 integrity checksums
- Display model count and on-device storage usage
- Remove stored copies with confirmation
- Drop stale metadata when a stored file is missing

## Phase 3: Cloud backend (not yet implemented)
- Authentication and authorization
- Model metadata, versions, checksums, and cloud storage references
- Upload/download APIs with resumable transfer support
- Audit events and usage limits
- Secure provider credentials; never commit secrets

## Phase 4: Worker control plane (not yet implemented)
- Worker registration and revocable credentials
- Heartbeat, health, capacity, and availability
- Job queue, cancellation, retries, and logs
- Distinguish configured workers from actually available GPU compute

## Phase 5: Build and release
- Android debug APK workflow
- Release signing through GitHub Actions secrets
- Durable release asset links

## Constraints
- Phase 2 storage is local to Android; it is not cloud backup or sync.
- GitHub Actions runners are temporary CI machines, not persistent GPU hosting.
- Real GPU inference requires a separately provisioned machine or cloud GPU provider.
- Never commit API keys, signing keys, passwords, or private model files.
