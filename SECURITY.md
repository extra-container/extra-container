# Security Policy

extra-container creates and manages systemd-nspawn containers on NixOS, which
use namespaces to isolate network, file system, UIDs, and processes. If you
think you've found a vulnerability, we want to know, and we investigate all
credible reports.

## Please report privately

**Do not open a public issue, discussion, or pull request for a suspected
vulnerability, and do not create a public repo with a reproducible test case.**
Public disclosure before a fix is available puts every user at risk.

Use GitHub private vulnerability reporting: go to the repository's **Security**
tab → **Report a vulnerability**. This opens an advisory that only you and the
maintainers can see.

A clear report with a reproducible test case gets investigated fastest. If you
can, check whether the issue also reproduces on a standard NixOS container
(requires `nixos-rebuild switch`), which tells us whether it is specific to
extra-container or an upstream issue. We may not take a report seriously if it
looks AI-generated or is long, verbose, or unclear.

Please include:

- the extra-container version or commit
- the NixOS version or commit
- OS platform and version
- a description of the issue and its impact
- reproduction steps or a proof of concept, ideally a link to a `flake.nix` with
  the container definition
- whether it reproduces on a standard NixOS container
- any suggested remediation
- your contact information

**Redact real secrets, keys, or tokens** from anything you attach.

## What to expect

There is **no bug bounty** and no formal SLA. That said:

- We aim to acknowledge a credible report within **3 business days**.
- We will keep you updated as we investigate and fix.
- We practice coordinated disclosure: we will agree on a disclosure timeline
  with you and, unless you prefer otherwise, credit you in the release notes and
  advisory.
