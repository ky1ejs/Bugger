// Release automation for Bugger, run by .github/workflows/release.yml through actions/github-script.
//
// Once CI passes on a commit on main, `release` tags it and publishes a GitHub release, if the package changed since
// the latest tag. The latest tag and the labels of the PRs merged since decide the version. See RELEASING.md.
//
// Tested by release.test.cjs (`node --test .github/scripts/release.test.cjs`).

// The workflows that must pass on a commit on main before it is released. release.yml runs when either completes.
const CI_WORKFLOWS = ["build.yml", "test.yml"];
// What an app that depends on Bugger gets. A commit that changes none of these, such as docs, tests, the demo app
// or CI, releases nothing.
const PACKAGE_PATHS = ["Package.swift", "Package@swift-*.swift", "Package.resolved", "Sources"];
const DEFAULT_PRERELEASE_ID = "beta";

// Labels on merged PRs that raise the bump above patch. They match the categories in .github/release.yml.
const MAJOR_LABELS = ["Semver-Major", "breaking-change"];
const MINOR_LABELS = ["Semver-Minor", "enhancement"];
// A merged PR with this label causes no release and is left out of the release notes. Its code ships in the next one.
const IGNORE_LABEL = "ignore-for-release";
// While any merged PR with this label is unreleased, nothing is published until someone runs the workflow by hand.
const HOLD_LABEL = "hold-release";
// Labels on a merged PR that make its release a stable one or a pre-release.
const STABLE_LABEL = "release-stable";
const PRERELEASE_LABEL = "release-prerelease";

const BUMP_RANK = { patch: 0, minor: 1, major: 2 };

const VERSION_PATTERN = /^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/;

function parseVersion(text) {
  const match = VERSION_PATTERN.exec(text);
  if (!match) return null;
  return {
    major: Number(match[1]),
    minor: Number(match[2]),
    patch: Number(match[3]),
    prerelease: match[4] ? match[4].split(".") : [],
  };
}

function formatVersion(version) {
  const core = `${version.major}.${version.minor}.${version.patch}`;
  return version.prerelease.length ? `${core}-${version.prerelease.join(".")}` : core;
}

function isNumericIdentifier(identifier) {
  return /^\d+$/.test(identifier);
}

// Semantic Versioning 2.0.0 precedence: negative when a < b.
function compareVersions(a, b) {
  for (const key of ["major", "minor", "patch"]) {
    if (a[key] !== b[key]) return a[key] - b[key];
  }
  if (!a.prerelease.length || !b.prerelease.length) {
    // A pre-release ranks below the same version without one.
    return b.prerelease.length - a.prerelease.length;
  }
  const length = Math.min(a.prerelease.length, b.prerelease.length);
  for (let i = 0; i < length; i++) {
    const x = a.prerelease[i];
    const y = b.prerelease[i];
    if (x === y) continue;
    const xNumeric = isNumericIdentifier(x);
    const yNumeric = isNumericIdentifier(y);
    if (xNumeric && yNumeric) return Number(x) - Number(y);
    if (xNumeric) return -1;
    if (yNumeric) return 1;
    return x < y ? -1 : 1;
  }
  return a.prerelease.length - b.prerelease.length;
}

// The highest version among tags named v<semver>. Other tags are ignored.
function latestTaggedVersion(tags, { stableOnly = false } = {}) {
  let latest = null;
  for (const tag of tags) {
    if (!tag.startsWith("v")) continue;
    const version = parseVersion(tag.slice(1));
    if (!version) continue;
    if (stableOnly && version.prerelease.length) continue;
    if (!latest || compareVersions(version, latest) > 0) latest = version;
  }
  return latest;
}

function bumpForLabels(labels) {
  if (labels.some((label) => MAJOR_LABELS.includes(label))) return "major";
  if (labels.some((label) => MINOR_LABELS.includes(label))) return "minor";
  return "patch";
}

function largestBump(bumps) {
  return bumps.reduce((largest, bump) => (BUMP_RANK[bump] > BUMP_RANK[largest] ? bump : largest), "patch");
}

function incrementStable(version, bump) {
  if (bump === "major") return { major: version.major + 1, minor: 0, patch: 0, prerelease: [] };
  if (bump === "minor") return { major: version.major, minor: version.minor + 1, patch: 0, prerelease: [] };
  return { major: version.major, minor: version.minor, patch: version.patch + 1, prerelease: [] };
}

// The bump a pre-release line already makes over the stable version before it:
// 2.0.0-beta.1 is a major bump, 2.1.0-beta.1 a minor one, 2.1.1-beta.1 a patch.
function bumpImpliedBy(version) {
  if (version.patch !== 0) return "patch";
  if (version.minor !== 0) return "minor";
  return "major";
}

function firstPrerelease(core, identifier) {
  return { ...core, prerelease: [identifier, "1"] };
}

function nextPrerelease(version) {
  const prerelease = [...version.prerelease];
  const last = prerelease.length - 1;
  if (isNumericIdentifier(prerelease[last])) {
    prerelease[last] = String(Number(prerelease[last]) + 1);
  } else {
    prerelease.push("1");
  }
  return { ...version, prerelease };
}

// The version after `latest`, given the largest bump among the merged PRs.
// kind is "stable", "prerelease" or "auto"; auto stays on a pre-release line, and stays stable after a stable release.
function nextVersion(latest, bump, kind = "auto") {
  if (!latest.prerelease.length) {
    const core = incrementStable(latest, bump);
    return kind === "prerelease" ? firstPrerelease(core, DEFAULT_PRERELEASE_ID) : core;
  }

  const latestCore = { ...latest, prerelease: [] };
  // A bump the pre-release line doesn't cover moves to a new version, as 2.1.0-beta.2 with a major change moves to 3.0.0.
  const outgrown = BUMP_RANK[bump] > BUMP_RANK[bumpImpliedBy(latest)];
  const core = outgrown ? incrementStable(latestCore, bump) : latestCore;

  if (kind === "stable") return core;
  if (outgrown) {
    const identifier = isNumericIdentifier(latest.prerelease[0]) ? DEFAULT_PRERELEASE_ID : latest.prerelease[0];
    return firstPrerelease(core, identifier);
  }
  return nextPrerelease(latest);
}

function kindForLabels(labels) {
  const stable = labels.includes(STABLE_LABEL);
  const prerelease = labels.includes(PRERELEASE_LABEL);
  if (stable && prerelease) {
    throw new Error(`The PRs in this release have both ${STABLE_LABEL} and ${PRERELEASE_LABEL}. Remove one, then run the Release workflow.`);
  }
  if (stable) return "stable";
  if (prerelease) return "prerelease";
  return "auto";
}

// ---- GitHub side ----

async function gitOutput(exec, args) {
  const { stdout } = await exec.getExecOutput("git", args, { silent: true });
  return stdout.trim();
}

async function gitLines(exec, args) {
  const output = await gitOutput(exec, args);
  return output ? output.split("\n") : [];
}

function tagFor(version) {
  return `v${formatVersion(version)}`;
}

async function passedCI({ github, context }, sha) {
  for (const workflow_id of CI_WORKFLOWS) {
    const { data } = await github.rest.actions.listWorkflowRuns({
      ...context.repo,
      workflow_id,
      head_sha: sha,
      // The run for the merge itself. A PR's run on the same commit doesn't count.
      event: "push",
      branch: context.payload.repository.default_branch,
      status: "success",
      per_page: 1,
    });
    if (!data.total_count) return false;
  }
  return true;
}

// The newest commit on main that passed CI, or the released commit if none has since. Looking at main as it is now,
// rather than at the commit whose CI just finished, means a run can be skipped or repeated without missing a release.
async function newestReleasable({ github, context, exec }, latestTag) {
  for (const sha of await gitLines(exec, ["rev-list", "--first-parent", `${latestTag}..HEAD`])) {
    if (await passedCI({ github, context }, sha)) return sha;
  }
  return gitOutput(exec, ["rev-list", "-1", latestTag]);
}

// The PRs merged into main after `fromTag` up to `head`, read from main's first-parent history, and the commits
// pushed to main without a PR that change the package.
async function changesSince({ github, context, exec }, fromTag, head) {
  const pulls = new Map();
  const directCommits = [];
  for (const sha of await gitLines(exec, ["rev-list", "--first-parent", `${fromTag}..${head}`])) {
    // Against its first parent, a merge commit shows everything its PR changed on main.
    const changesPackage = (await gitOutput(exec, ["diff", "--name-only", `${sha}^1`, sha, "--", ...PACKAGE_PATHS])) !== "";
    const { data } = await github.rest.repos.listPullRequestsAssociatedWithCommit({ ...context.repo, commit_sha: sha });
    const merged = data.filter((pull) => pull.merged_at && pull.base.ref === context.payload.repository.default_branch);
    if (!merged.length && changesPackage) directCommits.push(sha);
    for (const { number, labels } of merged) {
      // A PR merged by rebase has several commits on main, and any of them can change the package.
      const before = pulls.get(number)?.changesPackage ?? false;
      pulls.set(number, { number, labels: labels.map((label) => label.name), changesPackage: before || changesPackage });
    }
  }
  return { pulls: [...pulls.values()], directCommits };
}

// Whether an admin merged the PR, or set the auto-merge that did. The kylejs-bot app can merge a PR that passed the
// review gate, and merging is the decision to release, so its merges wait for a run by hand.
async function mergedByAdmin({ github, context }, number) {
  const { data: pull } = await github.rest.pulls.get({ ...context.repo, pull_number: number });
  if (!pull.merged_by) return false;
  try {
    const { data } = await github.rest.repos.getCollaboratorPermissionLevel({ ...context.repo, username: pull.merged_by.login });
    return data.permission === "admin";
  } catch (error) {
    if (error.status !== 404) throw error; // 404: not a user, such as an app.
    return false;
  }
}

// Why an automatic run must not publish, or null.
async function heldBack({ github, context }, { pulls, directCommits }) {
  for (const { number, labels } of pulls) {
    if (labels.includes(HOLD_LABEL)) return `#${number} has ${HOLD_LABEL}`;
    if (!(await mergedByAdmin({ github, context }, number))) return `#${number} wasn't merged by an admin`;
  }
  // GitHub shows no PR for it, so nothing says who merged it.
  if (directCommits.length) return `${directCommits[0].slice(0, 7)} changes the package and has no PR`;
  return null;
}

async function ensureLabels({ github, context }) {
  const labels = [
    [HOLD_LABEL, "d93f0b", "Merge this PR without releasing it until the Release workflow is run by hand"],
    [STABLE_LABEL, "0e8a16", "Release this PR as a stable version"],
    [PRERELEASE_LABEL, "fbca04", "Release this PR as a pre-release"],
    [IGNORE_LABEL, "ededed", "Leave this PR out of the next release and its notes"],
  ];
  for (const [name, color, description] of labels) {
    try {
      await github.rest.issues.createLabel({ ...context.repo, name, color, description });
    } catch (error) {
      if (error.status !== 422) throw error; // 422: the label exists already.
      await github.rest.issues.updateLabel({ ...context.repo, name, color, description });
    }
  }
}

// Tags and publishes the newest commit on main that passed CI, if the package changed since the latest tag.
// A run by hand also releases what is held back, and its kind overrides the PRs' labels.
async function release({ github, context, core, exec }, dispatchedKind = "auto") {
  await ensureLabels({ github, context });

  const tags = await gitLines(exec, ["tag", "--list"]);
  const latest = latestTaggedVersion(tags);
  if (!latest) throw new Error("No v<semver> tag exists to release after.");
  const latestTag = tagFor(latest);

  const sha = await newestReleasable({ github, context, exec }, latestTag);
  if (context.eventName !== "workflow_dispatch") {
    // Everything on main counts, not only what passed CI: Build and Test each start a run, so the first one for a
    // merge that holds releases back would otherwise release the commit before it.
    const held = await heldBack({ github, context }, await changesSince({ github, context, exec }, latestTag, "HEAD"));
    if (held) {
      core.notice(`Nothing published: ${held}. Run the Release workflow by hand to release.`);
      return;
    }
  }

  const { pulls, directCommits } = await changesSince({ github, context, exec }, latestTag, sha);
  const kind = dispatchedKind === "auto" ? kindForLabels(pulls.flatMap((pull) => pull.labels)) : dispatchedKind;
  const promoting = kind === "stable" && latest.prerelease.length > 0;
  const packagePulls = pulls.filter((pull) => pull.changesPackage);
  const causesRelease = packagePulls.some((pull) => !pull.labels.includes(IGNORE_LABEL)) || directCommits.length > 0;
  if (!causesRelease && !promoting) {
    core.notice(`Nothing published: the package hasn't changed since ${latestTag}, up to ${sha.slice(0, 7)}, the newest commit that passed CI.`);
    return;
  }

  // An ignored PR's code ships too, so its bump counts.
  const version = nextVersion(latest, largestBump(packagePulls.map((pull) => bumpForLabels(pull.labels))), kind);
  const tag = tagFor(version);
  const prerelease = version.prerelease.length > 0;
  // A pre-release's notes cover what changed since the tag before it.
  // A stable release's notes cover everything since the previous stable release, its pre-releases included.
  const previous = latestTaggedVersion(tags, { stableOnly: !prerelease });

  const { data: published } = await github.rest.repos.createRelease({
    ...context.repo,
    tag_name: tag,
    target_commitish: sha,
    name: formatVersion(version),
    prerelease,
    make_latest: prerelease ? "false" : "true",
    generate_release_notes: true,
    ...(previous ? { previous_tag_name: tagFor(previous) } : {}),
  });
  core.notice(`Published ${tag} at ${sha.slice(0, 7)}: ${published.html_url}`);
}

module.exports = {
  CI_WORKFLOWS,
  parseVersion,
  formatVersion,
  compareVersions,
  latestTaggedVersion,
  bumpForLabels,
  largestBump,
  nextVersion,
  kindForLabels,
  release,
};
