# Releasing Bugger

Releases are tagged and published by the Release workflow (`.github/workflows/release.yml`). Nobody tags by hand.

The version pinned in the README's install snippet is the version being released:

```swift
.package(url: "https://github.com/ky1ejs/Bugger", exact: "2.0.0-beta.3")
```

## How a release happens

1. Merge PRs into `main` as usual.
2. After each merge, the workflow opens or updates a PR titled "Release <version>" from the `release/next` branch. It changes only the README's pinned version, and its description lists the PRs going into the release.
3. Merge the release PR when you want to release. The workflow tags the merge commit `v<version>` and publishes a GitHub release with generated notes. A pre-release is published as one and isn't marked as the latest release.

A merge that leaves the README's pin on a version that is already tagged publishes nothing.

## How the version is chosen

Each merged PR's labels set its bump:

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

`main` needs one approving review. The kbot app approves the PRs that don't need a person's review:

- `auto-approve.yml` approves a PR into `main` when a repository admin opened it from a branch of this repository, and admins made every push to that branch since it was created, the creating push included. The repository's activity log shows who pushed. An admin who pushes commits vouches for them, whoever wrote them. A push by anyone else, or a PR from a fork, needs an admin's review, and so does a branch older than the log reaches.
- The Release workflow approves each commit it pushes to the release PR. GitHub Actions opens that PR, and can't approve a PR it opened.

Auto-merge waits only for the checks the `main` ruleset requires. Without required checks, an approved PR merges straight away, before CI finishes. So the ruleset must require `build-bugger`, `build-demo-app`, `test-demo` and `test-release-scripts`.

The release PR is pushed with GitHub Actions' token, which starts no workflows. So the Release workflow runs Build and Test on the release branch itself, and the release PR gets the same checks as any other.

### The kbot app

The approvals come from kbot, one GitHub App shared by the owner's personal repositories. It has read and write access to pull requests and nothing else, and is installed only on the repositories that use it. Each run asks for a token for this repository alone, so a run here can't approve a PR in another repository. The workflows use that token only to approve, and read with GitHub Actions' own token, so the app needs no other access in a private repository either.

Its ID and private key are the `KBOT_APP_ID` and `KBOT_APP_PRIVATE_KEY` secrets of this repository's `kbot` environment. That environment must be limited to the `main` branch, so no workflow on another branch can use the app to approve its own PR. Create the environment and limit it before adding the secrets: GitHub creates a missing environment, with no branch limit, the first time a workflow names it. Without the secrets, nothing is approved, and an admin can still merge by bypassing the ruleset.

The key is shared, so anyone who reads it from one repository could approve PRs in every repository kbot is installed on. So install kbot only on repositories where nobody but an admin can change what runs on `main`: their `main` must need a reviewed PR that only admins can bypass. Keep the key only in environments limited to `main`, and if it leaks, delete it in the app's settings and set a new one everywhere.

The Release workflow uses the `kbot` environment, so a manual run must be started on `main`.

## Requirements

- An admin adds the `build-bugger`, `build-demo-app`, `test-demo` and `test-release-scripts` checks to the `main` ruleset's required status checks once this is set up. Until then, an approved PR set to auto-merge merges before CI finishes.
- The repository setting "Allow GitHub Actions to create and approve pull requests" must be on, or the workflow can't open the release PR. It also lets a workflow approve PRs with GitHub Actions' token, which matters only if someone other than an admin gets write access.
- If a release PR merges before the workflow has updated it for the newest merge, and its version is now wrong, the workflow tags nothing and opens a new release PR with the right version.
