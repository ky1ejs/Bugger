# Releasing Bugger

Releases publish themselves. When a merge to `main` changes the package and the Build and Test workflows pass on it, the Release workflow (`.github/workflows/release.yml`) tags that commit `v<version>` and publishes a GitHub release with notes generated from the merged PRs. Nobody approves or merges a release, and nobody tags by hand.

So an admin merging a PR that changes the package is the decision to release it, and its labels must be right before it merges. `docs/decisions/0001-releases-publish-on-merge.md` has the reason.

## What releases

Only changes to what an app depending on Bugger gets count: `Package.swift` or a `Package@swift-*.swift`, `Package.resolved`, or anything in `Sources/`. A merge that changes only docs, tests, the demo app or CI releases nothing.

Each run looks at `main` as it is then, and releases the newest commit that passed both workflows:

- Merges far enough apart each get their own version, once their own CI passes.
- Merges close together can share one. If the later merge passes CI first, one version covers both, with the larger bump.
- A merge whose CI fails isn't released. It goes out with the next merge that passes, or once a re-run of its failed jobs passes.
- A release that GitHub refuses, which can happen when a later merge changed a workflow file before it ran, goes out with the next commit that passes.

## How the version is chosen

Each PR's labels set its bump:

- `Semver-Major` or `breaking-change`: major.
- `Semver-Minor` or `enhancement`: minor.
- Anything else: patch.
- `ignore-for-release`: the PR causes no release and is left out of the notes. Its code still ships in the next one, and its bump label still counts.

The largest bump among the PRs merged since the latest `v<semver>` tag is applied to that tag:

- After a stable release, the next is stable: 2.0.0 with a minor change becomes 2.1.0.
- On a pre-release line, the next is the next pre-release: 2.1.0-beta.1 becomes 2.1.0-beta.2. A change bigger than the line covers starts a new one: 2.1.0-beta.2 with a major change becomes 3.0.0-beta.1.

The labels are read when CI finishes on `main`, a few minutes after the merge. A label added later changes nothing that is already published. A published version stays: fix a wrong one with a new release.

A PR with a breaking change also updates the README's install snippet to the new major version. The snippet uses `from:`, so no other release changes it.

## Pre-releases

- To start a pre-release line, label the PR that changes the package `release-prerelease` before merging it. 2.1.0 with a minor change becomes 2.2.0-beta.1, and later merges continue with 2.2.0-beta.2.
- To end one, label a PR `release-stable`, whatever it changes, or, with nothing left to merge, run the workflow by hand with kind `stable`. Either makes 2.2.0-beta.2 into 2.2.0.

## Holding a release back

Label a PR `hold-release` before merging it, whatever it changes. Nothing is published while it is unreleased, so later merges wait too, and so do earlier ones whose CI hasn't finished. To release them all, run the workflow by hand. The hold ends when a release that includes the PR is published. A run by hand before the PR's own CI passes, or with nothing in the package to release, leaves it in place. Removing the label also ends it.

A PR that no admin merged, such as one merged with the kylejs-bot app's token, is held back the same way, and so is a commit that changes the package and belongs to no PR. That commit counts as a patch. With auto-merge, the person who turned it on counts as the one who merged.

To stop every release, disable the Release workflow in the Actions tab. Enabling it again and running it by hand releases what has merged since.

## Running it by hand

Run the Release workflow on `main`, from the Actions tab or with:

```
gh workflow run release.yml --repo ky1ejs/Bugger -f kind=auto
```

It does what an automatic run does, except that it also releases what is held back, and a kind of `stable` or `prerelease` overrides the PRs' labels. It still releases only a commit that passed CI. Runs queue, so an automatic run already waiting goes first: to be sure of a pre-release, use the label.

## Approvals and checks

`main` needs one approving review, given after the PR's most recent push by someone other than the person who pushed it, and the checks `build-bugger`, `build-demo-app`, `test-demo`, `test-release-scripts` and `review-gate`. Auto-merge waits only for those required checks, so without them an approved PR merges before CI finishes.

Merging publishes, so these rules also decide who can release. A PR that only admins pushed to is approved by kylejs-bot, so with auto-merge on it can be merged and released with nobody reading it. That includes a PR an agent pushes with an admin's token.

### The review gate

`review-gate` is a commit status that the Review gate workflow (`review-gate.yml`) sets on each PR's latest commit. It passes when either:

- A repository admin opened the PR from a branch of this repository, and admins made every push to that branch since it was created, the creating push included. The repository's activity log shows who pushed. An admin who pushes commits vouches for them, whoever wrote them. The kylejs-bot app then approves the PR, so it can auto-merge once its checks pass.
- An admin's latest review approves the PR's latest commit. Anyone else's PR, a PR from a fork and a branch older than the log reaches need this. A new push sets the status back to pending until an admin approves again.

The approval alone isn't enough, because kylejs-bot can give it: anyone with its key could approve a fork's PR. The gate can't be passed that way. It reads reviews and pushes from GitHub itself, only admins count, and kylejs-bot has no access to commit statuses or workflows.

The status belongs to a commit, not a PR. A commit passes if any open PR into `main` at that commit passes, so a second PR at the same commit, such as a fork's copy of an admin's branch, can't set it back to pending.

The ruleset can only require that the status comes from GitHub Actions, not from this workflow. A workflow on a branch of this repository can ask for write access to statuses and set it, so only admins may have write access to this repository. A fork's runs can't: they always get a read-only token.

The PR events workflow (`pr-events.yml`) runs when a PR into `main` changes or is reviewed, and does nothing else. Its completion starts the Review gate workflow through `workflow_run`, which runs it as it is on `main`, with `main`'s secrets, never a PR's copy. `pull_request_target` would run main's copy too, but it has no event for a review, and a review's own run on a fork's PR gets a read-only token.

If a fork's PR deletes or breaks the PR events workflow, the gate never runs for it and the PR can't merge.

### The Release workflow

It needs no app and no secret. It tags with GitHub Actions' own token, which only its one job can write contents with, and it runs `main`'s copy of itself and its script. It starts only after a push to this repository's `main`, or by hand from someone with write access. A PR's run can't start a release, whatever its branch is called.

### The kylejs-bot app

kylejs-bot is one GitHub App shared by the owner's personal repositories, installed only on the repositories that use it. It has read and write access to contents and to pull requests, and no other access, so it can't change a workflow file, the token permissions one asks for, or a commit status. Its approvals count toward the required review only with write access to contents. With pull requests alone, GitHub shows the approval but still asks for one.

Each run asks for a token for this repository alone. The app's client ID is the repository variable `KYLEJS_BOT_CLIENT_ID`, and its private key is the `KYLEJS_BOT_APP_PRIVATE_KEY` secret of this repository's `kylejs-bot` environment. That environment must be limited to the `main` branch, so no workflow on another branch can use the key. Create the environment and limit it before adding the secret: GitHub creates a missing environment, with no branch limit, the first time a workflow names it. Without the variable and the key, nothing is approved. The review gate and the Release workflow work without them.

The key is shared, so anyone who reads it from one repository could approve PRs, push to any branch a ruleset doesn't protect, and run a PR's checks, in every repository kylejs-bot is installed on. So install it only on repositories that have all of these:

- A `main` that needs a reviewed PR that only admins can bypass, with the approval required after the most recent push, and a gate like `review-gate` that its approvals can't pass.
- A tag ruleset on all tags that blocks creating, updating and deleting them, with a bypass only for admins and the GitHub Actions app. SwiftPM reads a tag with or without the `v` as a version, so `v*` alone isn't enough. The Release workflow creates release tags with GitHub Actions' own token.
- Read-only default workflow permissions, and every workflow that runs a PR's code asking for no write access, so a PR's checks can't use the GitHub Actions bypass to create a tag or set the `review-gate` status.

With all three, and only admins with write access, a leaked key can't create or move a tag, or get code merged that no admin pushed or approved. It can still:

- Merge an open PR that passes the review gate, which is any that only admins pushed to or that an admin approved. Nothing is published after such a merge until someone runs the workflow by hand.
- Change labels, on merged PRs too. So it can lift `hold-release` from a PR an admin merged, which the next automatic run then releases, change the version a release gets, or, with `release-stable` added or `ignore-for-release` removed, make the next automatic run publish. Only code an admin merged goes out this way. Disabling the Release workflow is the one hold it can't lift. Anyone with the triage role can do the same.
- Edit a release's title and notes, or delete the release. With immutable releases on, it can't add files to one.

Without the rulesets it can also merge a fork's PR and create any tag.

Keep the key only in environments limited to `main`. If it leaks, delete it in the app's settings and set a new one everywhere.

## Requirements

- The `main` ruleset requires the five checks above, with `review-gate` from the GitHub Actions app, and approval of the most recent reviewable push.
- kylejs-bot has read and write access to contents and pull requests, no other access, and is installed on this repository.
- Only admins have write access to the repository, as a workflow on any branch could set the `review-gate` status.
- Default workflow permissions are read-only.
- A tag ruleset blocks creating, updating and deleting all tags, with a bypass for admins and the GitHub Actions app.
- The repository setting "Allow GitHub Actions to create and approve pull requests" is off. Nothing here needs it, and with it on, any workflow could approve a PR with GitHub Actions' own token.
- The repository setting "Require actions to be pinned to a full-length commit SHA" is on, so GitHub refuses to run an action named by a tag, which could be moved to other code. Dependabot (`.github/dependabot.yml`) proposes updates to the pins, and each one needs an admin's approval.
- Immutable releases are on, and nobody has the triage role who shouldn't choose versions.
- The workflows a release waits for are listed twice: in `release.yml`'s trigger and in `CI_WORKFLOWS` in `release.cjs`. Add a new CI workflow to both.
