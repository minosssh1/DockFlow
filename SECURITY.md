# Security Policy

## Supported Versions

Only the latest release in the `3.x` series receives security and stability fixes:

| Version | Supported |
| ------- | --------- |
| 3.x     | ✅ Yes    |
| < 3.0   | ❌ No     |

## Integrity Verification

Every official release on [GitHub Releases](https://github.com/minosssh1/DockFlow/releases) ships with a `DockFlow-Installer.dmg.sha256` checksum file. Built-in auto-updates verify the SHA-256 digest, the pinned code-signing leaf certificate (`DockFlow Release 2026`), Hardened Runtime, safe entitlements, and signed `Info.plist` metadata before applying any update.

## Key Rotation & History Remediation

Legacy pre-3.0.0 code-signing keys were rotated to `DockFlow Release 2026` (pinned via SHA-256 in `TrustVerification.swift`) and permanently purged from the repository's Git history across all branches and tags. Users running any version earlier than `3.0.0` should upgrade manually from the official [GitHub Releases](https://github.com/minosssh1/DockFlow/releases) page.

## Reporting a Vulnerability

If you discover a security or privacy issue in **DockFlow**, please do **not** open a public issue with exploit details. Instead:

1. Use GitHub's **Private Vulnerability Reporting** under the **Security** tab of this repository, or
2. Contact [@minosssh1](https://github.com/minosssh1) via GitHub with a clear description and reproduction steps.

We aim to acknowledge reports within 72 hours and ship a fix as soon as possible.
