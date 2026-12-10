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

## Requirements

- `main` needs one approval, and repository admins can bypass that on a PR. An admin merges a release PR, which GitHub Actions opens, without waiting for a review.
- The repository setting "Allow GitHub Actions to create and approve pull requests" must be on, or the workflow can't open the release PR.
- If a release PR merges before the workflow has updated it for the newest merge, and its version is now wrong, the workflow tags nothing and opens a new release PR with the right version.
- The release PR is pushed by GitHub Actions, so the Build and Test workflows don't run on it. It changes only the README.
