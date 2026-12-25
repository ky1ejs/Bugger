# 0001: Releases publish on merge

- **Date:** 2026-12-25
- **Status:** accepted

## Context

The kylejs-bot app opened a release PR that bumped the version pinned in the README, and merging it tagged and published. An app can't approve its own PR, so the owner had to approve each release PR and then merge it. The owner wanted neither step. The release PR also needed the app's client ID and key, and no release PR opened between 2026-12-12 and 2026-12-25 because the client ID was missing.

## Decision

There is no release PR. The Release workflow tags and publishes the newest commit on `main` that passed Build and Test, if the package changed since the latest tag. Labels on the merged PRs choose the version, start and end pre-releases, and hold a release back. The README's install snippet uses `from:`, so a release changes no file.

## Reason

- **Letting the release PR through unapproved needs a weaker rule somewhere.** Its approval would have to come from GitHub Actions' own token, which means letting any workflow approve PRs, or from a second app with its own key, or the ruleset would ask for no approval on any PR. A release that changes no file needs none of these.
- **Publishing no longer depends on the kylejs-bot app.** The Release workflow doesn't hold its key, so a missing key can't stop a release. Nothing is published after a merge by the app until someone runs the workflow by hand.
- **A release PR that merges itself decides nothing.** The PR that changed the package was already gated.

The cost: nobody sees the version before it is published, so a breaking change merged without its label goes out as a patch, and a published version stays. And labels, which the app's key and the triage role can change, now decide the version with no approval after them. `RELEASING.md` lists what a leaked key can still do, and the rulesets it requires matter more than before.

## Would reopen it

A wrong version reaching apps that depend on Bugger more than once, or contributors who aren't admins getting write access.
