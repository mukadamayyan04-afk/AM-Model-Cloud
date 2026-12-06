# AM Model Cloud — Implementation Plan

## Product goals
Build an Android-first application for managing AI model files and remote compute workers.

## Phase 1: Android foundation
- Flutter application shell
- Dashboard and navigation
- Model library list and model details
- Upload/download UI with progress and error states
- Local preferences and secure handling of user-provided credentials

## Phase 2: Backend integration
- Authentication and authorization
- Model metadata, versions, checksums, and storage references
- Upload/download APIs with resumable transfer support
- Audit events and usage limits

## Phase 3: Worker control plane
- Worker registration and revocable credentials
- Heartbeat, health, capacity, and availability
- Job queue, cancellation, retries, and logs
- Explicit distinction between configured workers and actually available GPU compute

## Phase 4: Build and release
- Android debug APK workflow
- Release signing through GitHub Actions secrets
- Artifact retention and verified release links

## Constraints
- GitHub Actions runners are temporary CI machines, not persistent GPU hosting.
- A real GPU inference service requires a separately provisioned machine or cloud GPU provider.
- Never commit API keys, signing keys, passwords, or private model files.
