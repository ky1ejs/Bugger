# Releasing Bugger

Releases are tagged and published by the Release workflow (`.github/workflows/release.yml`). Nobody tags by hand.

The version pinned in the README's install snippet, `.package(url: "https://github.com/ky1ejs/Bugger", exact: "<version>")`, is the version being released. It is the only place the version is written, so a release changes only that line.

## How a release happens

1. Merge PRs into `main` as usual.
2. After a merge that changes the package, the workflow opens or updates a PR titled "Release <version>" from the `release/next` branch. It changes only the README's pinned version, and its description lists the PRs going into the release.
3. Approve and merge the release PR when you want to release. The workflow tags the merge commit `v<version>` and publishes a GitHub release with generated notes. A pre-release is published as one and isn't marked as the latest release.

A merge that leaves the README's pin on a version that is already tagged publishes nothing.

## How the version is chosen

Only PRs that change what an app depending on Bugger gets count: `Package.swift`, `Package.resolved` or anything in `Sources/`. A PR that changes only docs, tests, the demo app or CI releases nothing.

Each counted PR's labels set its bump:

- `Semver-Major` or `breaking-change`: major.
- `Semver-Minor` or `enhancement`: minor.
- Anything else: patch.
- `ignore-for-release`: left out of the release and its notes. The release PR carries this label.

The largest bump among the merged PRs is applied to the latest `v<semver>` tag:

- After a stable release, the next is stable: 2.0.0 with a minor change becomes 2.1.0.
- On a pre-release line, the next is the next pre-release: 2.0.0-beta.3 becomes 2.0.0-beta.4. A change bigger than the line covers starts a new one: 2.1.0-beta.2 with a major change becomes 3.0.0-beta.1.

To change that, label the release PR:

- `release-stable` releases a stable version, for example 2.0.0 after 2.0.0-beta.3.
- `release-prerelease` releases a pre-release, for example 2.1.0-beta.1 after 2.0.0.

The release PR updates when either label is added or removed. The labels stay on it as later merges update it.

To promote a pre-release to stable with nothing new merged, run the Release workflow from the Actions tab with kind `stable`. It opens the release PR with `release-stable`.

## Approvals and checks

`main` needs one approving review, given after the PR's most recent push by someone other than the person who pushed it, and the checks `build-bugger`, `build-demo-app`, `test-demo` and `test-release-scripts`. Auto-merge waits only for those required checks, so without them an approved PR merges before CI finishes.

`auto-approve.yml` approves a PR into `main` when a repository admin opened it from a branch of this repository, and admins made every push to that branch since it was created, the creating push included. The repository's activity log shows who pushed. An admin who pushes commits vouches for them, whoever wrote them. A push by anyone else, or a PR from a fork, needs an admin's review, and so does a branch older than the log reaches.

The kylejs-bot app opens the release PR and pushes its commits, so its checks run as on any other PR. A PR opened with GitHub Actions' own token runs its workflows only once a maintainer approves them, and its pushes start none. An app can't approve a PR it opened, so an admin approves the release PR. That approval is the decision to release, so check first that the PR changes only the README's pin. A merge that doesn't change what the release PR proposes, such as a docs change, leaves the PR and its approval as they are. One that does pushes a new commit, which dismisses the approval, and so does one after someone edits the release PR's description.

To rebuild the release PR from `main`, for example when it conflicts with a README change, run the Release workflow from the Actions tab with kind `auto`. A manual run always pushes a fresh release commit.

### The kylejs-bot app

kylejs-bot is one GitHub App shared by the owner's personal repositories, installed only on the repositories that use it. It has read and write access to contents and to pull requests, and no access to workflows, so it can't change a workflow file or the token permissions one asks for:

- Its approvals count toward the required review only with write access to contents. With pull requests alone, GitHub shows the approval but still asks for one.
- Contents lets the Release workflow push the release branch.

Each run asks for a token for this repository alone. Its ID and private key are the `KYLEJS_BOT_APP_ID` and `KYLEJS_BOT_APP_PRIVATE_KEY` secrets of this repository's `kylejs-bot` environment. That environment must be limited to the `main` branch, so no workflow on another branch can use the app, for example to approve its own PR. Create the environment and limit it before adding the secrets: GitHub creates a missing environment, with no branch limit, the first time a workflow names it. Without the secrets, or without the contents access, nothing is approved, and the Release workflow fails whenever it has a release PR to open or update.

The key is shared, so anyone who reads it from one repository could approve PRs, push to any branch a ruleset doesn't protect, and run a PR's checks, in every repository kylejs-bot is installed on. So install it only on repositories that have all of these:

- A `main` that needs a reviewed PR that only admins can bypass, with the approval required after the most recent push. Without that, a leaked key could push to any open PR and approve it itself.
- A tag ruleset on all tags that blocks creating, updating and deleting them, with a bypass only for admins and the GitHub Actions app. SwiftPM reads a tag with or without the `v` as a version, so `v*` alone isn't enough. The Release workflow creates release tags with GitHub Actions' own token.
- Read-only default workflow permissions, and every workflow that runs a PR's code asking for no write access, so a PR's checks can't use the GitHub Actions bypass to create a tag.

With all three, a leaked key can't create or move a tag, or approve its own push. It can still approve and merge a PR from a fork, because the fork's owner made that PR's push. So treat the key like the password of a collaborator with write access.

Keep the key only in environments limited to `main`. If it leaks, delete it in the app's settings and set a new one everywhere.

The Release workflow uses the `kylejs-bot` environment, so a manual run must be started on `main`.

## Requirements

- The `main` ruleset requires the four checks above, and approval of the most recent reviewable push.
- kylejs-bot has read and write access to contents and pull requests, no access to workflows, and is installed on this repository.
- Default workflow permissions are read-only.
- A tag ruleset blocks creating, updating and deleting all tags, with a bypass for admins and the GitHub Actions app.
- The repository setting "Allow GitHub Actions to create and approve pull requests" is off. Nothing here needs it, and with it on, any workflow could approve a PR with GitHub Actions' own token.
- If a release PR merges before the workflow has updated it for the newest merge, and its version is now wrong, the workflow tags nothing and opens a new release PR with the right version.
