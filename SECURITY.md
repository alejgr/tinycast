# Security Policy

## Reporting a Vulnerability

Report privately through GitHub: **Security** tab → **Report a vulnerability**.

Include your macOS version, the commit hash or build version, the steps to reproduce the issue and
its impact. Please keep reports private while the issue is being investigated.

## Scope

Of particular interest:

- **Accessibility (TCC)** — anything that widens what the paste grant enables.
- **Clipboard history** — text and images cached on disk; unintended exposure or capture.
- **Network** — Tinycast is offline by default and every networked feature is consent-gated. A path
  that reaches the network without consent, or survives consent being withdrawn, is high severity.
- **Hotkeys** — the in-house hotkey stack and the Input Monitoring grant.
- **Local signing** — the app bundle, its entitlements and the embedded clipboard helper.

Out of scope: anything needing existing code execution or admin rights on the machine.
