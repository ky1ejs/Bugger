// Release automation for Bugger, run by .github/workflows/release.yml through actions/github-script.
//
// The version pinned in the README's install snippet is the version to release:
// - After each merge to main, `prepareReleasePR` opens or updates the release PR, which bumps that pin.
// - When the release PR merges, `publish` sees an untagged pin, tags it and publishes a GitHub release.
//
// The pure functions at the top are tested by release.test.cjs (`node --test .github/scripts/release.test.cjs`).

const fs = require("node:fs");

const RELEASE_BRANCH = "release/next";
// Workflows run on the release branch after each update, so the release PR gets the same checks as any other.
const CI_WORKFLOWS = ["build.yml", "test.yml"];
const README_PATH = "README.md";
const DEFAULT_PRERELEASE_ID = "beta";

// Labels on merged PRs that raise the bump above patch. They match the categories in .github/release.yml.
const MAJOR_LABELS = ["Semver-Major", "breaking-change"];
const MINOR_LABELS = ["Semver-Minor", "enhancement"];
// A merged PR with this label is left out of the release, as it is left out of the release notes.
const IGNORE_LABEL = "ignore-for-release";
// Labels on the release PR that choose a stable release or a pre-release.
const STABLE_LABEL = "release-stable";
const PRERELEASE_LABEL = "release-prerelease";

const BUMP_RANK = { patch: 0, minor: 1, major: 2 };

const VERSION_PATTERN = /^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/;
const README_PIN_PATTERN = /(\.package\(url: "https:\/\/github\.com\/ky1ejs\/Bugger", exact: ")([^"]+)("\))/;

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
    throw new Error(`The release PR has both ${STABLE_LABEL} and ${PRERELEASE_LABEL}. Remove one of them.`);
  }
  if (stable) return "stable";
  if (prerelease) return "prerelease";
  return "auto";
}

function readmePin(readme) {
  const match = README_PIN_PATTERN.exec(readme);
  if (!match) throw new Error(`${README_PATH} has no install snippet pinned with exact: "<version>".`);
  return match[2];
}

function withReadmePin(readme, version) {
  readmePin(readme);
  return readme.replace(README_PIN_PATTERN, (_, start, __, end) => `${start}${version}${end}`);
}

function escapeRegExp(text) {
  return text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// ---- GitHub side ----

async function gitOutput(exec, args) {
  const { stdout } = await exec.getExecOutput("git", args, { silent: true });
  return stdout.trim();
}

async function gitTags(exec) {
  const output = await gitOutput(exec, ["tag", "--list"]);
  return output ? output.split("\n") : [];
}

function tagFor(version) {
  return `v${formatVersion(version)}`;
}

// A release PR merged before the workflow updated it for the newest merge could carry too small a version,
// such as a patch for a release that holds a breaking change. Refuse it, so the release-pr job proposes the right one.
// A pin changed by any other PR is taken as written.
async function refuseStaleReleasePR({ github, context, exec }, sha, version) {
  const { data } = await github.rest.repos.listPullRequestsAssociatedWithCommit({
    owner: context.repo.owner,
    repo: context.repo.repo,
    commit_sha: sha,
  });
  const releasePR = data.find((pull) => pull.merged_at && pull.head.ref === RELEASE_BRANCH);
  if (!releasePR) return;

  const kind = kindForLabels(releasePR.labels.map((label) => label.name));
  const { version: expected } = await plannedVersion({ github, context, exec }, { head: `${sha}^1`, kind });
  if (expected && formatVersion(expected) !== formatVersion(version)) {
    throw new Error(
      `Release PR #${releasePR.number} pins ${formatVersion(version)}, but what was merged before it makes ${formatVersion(expected)}. ` +
        "It merged before the workflow updated it. Nothing was tagged, and the release-pr job opens a new release PR with the right version.",
    );
  }
}

// On a push to main: tags and publishes the version in the README's pin if it isn't tagged yet.
async function publish({ github, context, core, exec }) {
  const pinned = readmePin(fs.readFileSync(README_PATH, "utf8"));
  const version = parseVersion(pinned);
  if (!version) throw new Error(`The README pins "${pinned}", which isn't a semantic version.`);

  const tag = tagFor(version);
  const tags = await gitTags(exec);
  if (tags.includes(tag)) {
    core.info(`${tag} is already tagged. Nothing to publish.`);
    return;
  }

  const latest = latestTaggedVersion(tags);
  if (latest && compareVersions(version, latest) <= 0) {
    throw new Error(`The README pins ${pinned}, which isn't above the latest tag ${tagFor(latest)}. Fix the pin.`);
  }

  // Tag the main commit that set the pin to this version, which is the release PR's merge commit.
  // A later commit in the same push, or a queued run, doesn't end up in the release.
  const pinPattern = `exact: "${escapeRegExp(pinned)}"`;
  const sha =
    (await gitOutput(exec, ["log", "-1", "--first-parent", "--format=%H", "-G", pinPattern, "HEAD", "--", README_PATH])) ||
    context.sha;

  await refuseStaleReleasePR({ github, context, exec }, sha, version);

  const prerelease = version.prerelease.length > 0;
  // A pre-release's notes cover what changed since the tag before it.
  // A stable release's notes cover everything since the previous stable release, its pre-releases included.
  const previous = latestTaggedVersion(tags, { stableOnly: !prerelease });

  const { data: release } = await github.rest.repos.createRelease({
    owner: context.repo.owner,
    repo: context.repo.repo,
    tag_name: tag,
    target_commitish: sha,
    name: formatVersion(version),
    prerelease,
    make_latest: prerelease ? "false" : "true",
    generate_release_notes: true,
    ...(previous ? { previous_tag_name: tagFor(previous) } : {}),
  });
  core.notice(`Published ${tag} at ${sha.slice(0, 7)}: ${release.html_url}`);
}

async function openReleasePR({ github, context }) {
  const { data } = await github.rest.pulls.list({
    owner: context.repo.owner,
    repo: context.repo.repo,
    state: "open",
    head: `${context.repo.owner}:${RELEASE_BRANCH}`,
  });
  return data[0] ?? null;
}

// The PRs merged into main after `fromTag` up to `head`, read from main's first-parent history.
// A commit pushed to main without a PR counts as a patch.
async function changesSince({ github, context, exec }, fromTag, head = "HEAD") {
  const range = `${fromTag}..${head}`;
  const output = await gitOutput(exec, ["rev-list", "--first-parent", range]);
  const shas = output ? output.split("\n") : [];

  const pulls = new Map();
  const directCommits = [];
  for (const sha of shas) {
    const { data } = await github.rest.repos.listPullRequestsAssociatedWithCommit({
      owner: context.repo.owner,
      repo: context.repo.repo,
      commit_sha: sha,
    });
    const merged = data.filter((pull) => pull.merged_at && pull.base.ref === context.payload.repository.default_branch);
    if (!merged.length) {
      directCommits.push({ sha, subject: await gitOutput(exec, ["log", "-1", "--format=%s", sha]) });
      continue;
    }
    for (const pull of merged) pulls.set(pull.number, pull);
  }

  const included = [...pulls.values()]
    .filter((pull) => pull.head.ref !== RELEASE_BRANCH)
    .filter((pull) => !pull.labels.some((label) => label.name === IGNORE_LABEL))
    .map((pull) => ({
      number: pull.number,
      title: pull.title,
      bump: bumpForLabels(pull.labels.map((label) => label.name)),
    }))
    .sort((a, b) => a.number - b.number);

  return { pulls: included, directCommits };
}

function releasePRBody({ version, latestTag, kind, pulls, directCommits }) {
  const tag = tagFor(version);
  const prerelease = version.prerelease.length > 0;
  const lines = [
    `Merging this tags \`${tag}\` on the merge commit and publishes it as a GitHub ${prerelease ? "pre-release" : "release"} with generated notes. It changes only the version in the README's install snippet.`,
    "",
    `The latest tag is \`${latestTag}\`.`,
  ];

  if (pulls.length || directCommits.length) {
    lines.push("", "## Changes", "");
    for (const pull of pulls) lines.push(`- #${pull.number} ${pull.title} (${pull.bump})`);
    for (const commit of directCommits) lines.push(`- ${commit.sha.slice(0, 7)} ${commit.subject} (patch, pushed without a PR)`);
  } else {
    lines.push("", "No changes since the latest tag: this promotes it to a stable release.");
  }

  lines.push(
    "",
    "## Choosing the version",
    "",
    `- Add the \`${STABLE_LABEL}\` label to this PR to release a stable version, or \`${PRERELEASE_LABEL}\` for a pre-release. ${kind === "auto" ? "Neither is set, so a pre-release line continues and a stable line stays stable." : `\`${kind === "stable" ? STABLE_LABEL : PRERELEASE_LABEL}\` is set.`}`,
    `- A merged PR labelled \`${MAJOR_LABELS.join("` or `")}\` makes a major bump, and \`${MINOR_LABELS.join("` or `")}\` a minor one. Any other PR is a patch.`,
    `- A merged PR labelled \`${IGNORE_LABEL}\` is left out.`,
    "",
    "This PR is updated after every merge to main. See RELEASING.md.",
  );
  return lines.join("\n");
}

async function setKindLabel({ github, context }, pull, kind) {
  const wanted = kind === "stable" ? STABLE_LABEL : PRERELEASE_LABEL;
  const unwanted = kind === "stable" ? PRERELEASE_LABEL : STABLE_LABEL;
  const names = pull.labels.map((label) => label.name);
  if (names.includes(unwanted)) {
    await github.rest.issues.removeLabel({
      owner: context.repo.owner,
      repo: context.repo.repo,
      issue_number: pull.number,
      name: unwanted,
    });
  }
  if (!names.includes(wanted)) {
    await github.rest.issues.addLabels({
      owner: context.repo.owner,
      repo: context.repo.repo,
      issue_number: pull.number,
      labels: [wanted],
    });
  }
}

async function ensureLabels({ github, context }) {
  const labels = [
    [STABLE_LABEL, "0e8a16", "On the release PR: release a stable version"],
    [PRERELEASE_LABEL, "fbca04", "On the release PR: release a pre-release"],
    [IGNORE_LABEL, "ededed", "Leave this PR out of the next release and its notes"],
  ];
  for (const [name, color, description] of labels) {
    try {
      await github.rest.issues.createLabel({ owner: context.repo.owner, repo: context.repo.repo, name, color, description });
    } catch (error) {
      if (error.status !== 422) throw error; // 422: the label exists already.
    }
  }
}

// The version the release PR proposes for main at `head`: the latest tag, the changes since, and the next version,
// or no version when there is nothing to release.
async function plannedVersion({ github, context, exec }, { head, kind }) {
  const latest = latestTaggedVersion(await gitTags(exec));
  if (!latest) throw new Error("No v<semver> tag exists to release after.");
  const latestTag = tagFor(latest);

  const { pulls, directCommits } = await changesSince({ github, context, exec }, latestTag, head);
  const promoting = kind === "stable" && latest.prerelease.length > 0;
  if (!pulls.length && !directCommits.length && !promoting) return { latestTag, pulls, directCommits, version: null };

  const bump = largestBump([...pulls.map((p) => p.bump), ...directCommits.map(() => "patch")]);
  return { latestTag, pulls, directCommits, version: nextVersion(latest, bump, kind) };
}

// Works out the next release. Writes the README for the release branch and returns the PR's details,
// or closes the release PR and returns null when there is nothing to release.
async function prepareReleasePR({ github, context, core, exec }, dispatchedKind = "auto") {
  await ensureLabels({ github, context });
  const pull = await openReleasePR({ github, context });

  let kind = kindForLabels(pull ? pull.labels.map((label) => label.name) : []);
  if (dispatchedKind !== "auto") kind = dispatchedKind;

  const plan = await plannedVersion({ github, context, exec }, { head: "HEAD", kind });
  const { latestTag, pulls, directCommits, version } = plan;
  if (!version) {
    core.info(`Nothing to release since ${latestTag}.`);
    if (pull) {
      await github.rest.issues.createComment({
        owner: context.repo.owner,
        repo: context.repo.repo,
        issue_number: pull.number,
        body: `Closing: nothing has changed since \`${latestTag}\`.`,
      });
      await github.rest.pulls.update({ owner: context.repo.owner, repo: context.repo.repo, pull_number: pull.number, state: "closed" });
    }
    return null;
  }

  const readme = fs.readFileSync(README_PATH, "utf8");
  if (readmePin(readme) === formatVersion(version)) {
    // Happens when publishing this version failed. A release PR would have nothing to change.
    throw new Error(`main already pins ${formatVersion(version)}, but it isn't tagged. Re-run the failed publish job to release it.`);
  }
  fs.writeFileSync(README_PATH, withReadmePin(readme, formatVersion(version)));

  return {
    pullNumber: pull ? pull.number : null,
    version: formatVersion(version),
    kind,
    dispatchedKind,
    title: `Release ${formatVersion(version)}`,
    body: releasePRBody({ version, latestTag, kind, pulls, directCommits }),
  };
}

// After the release branch is pushed: opens the release PR, or updates its title and description.
async function upsertReleasePR({ github, context }, plan) {
  const owner = context.repo.owner;
  const repo = context.repo.repo;
  let pull;
  if (plan.pullNumber) {
    ({ data: pull } = await github.rest.pulls.update({ owner, repo, pull_number: plan.pullNumber, title: plan.title, body: plan.body }));
  } else {
    ({ data: pull } = await github.rest.pulls.create({
      owner,
      repo,
      head: RELEASE_BRANCH,
      base: context.payload.repository.default_branch,
      title: plan.title,
      body: plan.body,
    }));
    await github.rest.issues.addLabels({ owner, repo, issue_number: pull.number, labels: [IGNORE_LABEL] });
  }
  if (plan.dispatchedKind !== "auto") await setKindLabel({ github, context }, pull, plan.dispatchedKind);

  // A push made with GitHub Actions' token starts no workflows, so run Build and Test on the release branch
  // by hand. Their checks land on the release PR's commit, where the required status checks look for them.
  for (const workflow of CI_WORKFLOWS) {
    await github.rest.actions.createWorkflowDispatch({ owner, repo, workflow_id: workflow, ref: RELEASE_BRANCH });
  }
  return { number: pull.number, url: pull.html_url };
}

// Run with a GitHub App's token: GitHub Actions opened the release PR, and can't approve its own PR.
// main dismisses approvals on push, so this approves each commit the Release workflow pushes, and only that commit.
async function approveReleasePR({ github, context, core }, { pullNumber, sha, appLogin, attempts = 10, delayMs = 3000 }) {
  let pull;
  for (let attempt = 1; ; attempt++) {
    ({ data: pull } = await github.rest.pulls.get({ ...context.repo, pull_number: pullNumber }));
    if (pull.head.ref !== RELEASE_BRANCH || pull.head.repo.full_name !== `${context.repo.owner}/${context.repo.repo}`) {
      throw new Error(`#${pullNumber} isn't the release PR.`);
    }
    if (pull.head.sha === sha) break;
    // GitHub can take a moment to move the PR to a force-pushed commit.
    if (attempt === attempts) {
      core.warning(`The release PR is at ${pull.head.sha.slice(0, 7)}, not ${sha.slice(0, 7)}, which this run pushed. Not approving it.`);
      return;
    }
    await new Promise((resolve) => setTimeout(resolve, delayMs));
  }

  const reviews = await github.paginate(github.rest.pulls.listReviews, { ...context.repo, pull_number: pullNumber });
  if (reviews.some((review) => review.state === "APPROVED" && review.commit_id === sha && review.user.login === appLogin)) {
    core.info("The release PR is already approved at this commit.");
    return;
  }
  await github.rest.pulls.createReview({ ...context.repo, pull_number: pullNumber, commit_id: sha, event: "APPROVE" });
  core.notice(`Approved release PR #${pullNumber} at ${sha.slice(0, 7)}.`);
}

async function isAdmin(github, context, login) {
  if (!login) return false;
  try {
    const { data } = await github.rest.repos.getCollaboratorPermissionLevel({ ...context.repo, username: login });
    return data.permission === "admin";
  } catch (error) {
    if (error.status === 404) return false;
    throw error;
  }
}

// Every push to a branch since it was last created, newest first, from the repository's activity log.
// Commit authors can be anyone, so the pushes show who changed the branch. Returns null if the log doesn't
// yet show the push that left the branch at sha, or doesn't reach back to the branch's creation.
async function pushesSinceCreation({ github, context }, { branch, sha, attempts, delayMs }) {
  for (let attempt = 1; attempt <= attempts; attempt++) {
    const entries = [];
    let created = false;
    const pages = github.paginate.iterator("GET /repos/{owner}/{repo}/activity", {
      ...context.repo,
      ref: `refs/heads/${branch}`,
      per_page: 100,
    });
    for await (const { data } of pages) {
      for (const entry of data) {
        entries.push(entry);
        if (entry.activity_type === "branch_creation") {
          created = true;
          break;
        }
      }
      if (created) break;
    }
    // GitHub can take a moment to log a push.
    if (entries[0]?.after === sha) return created ? entries : null;
    if (attempt < attempts) await new Promise((resolve) => setTimeout(resolve, delayMs));
  }
  return null;
}

// Approves a PR into main that a repository admin opened from this repository, when admins made every push to
// its branch since the branch was created from a commit already on main. Anyone else's change needs a review.
// github reads with the job's own token; approver is a client with the app's token and only approves.
async function approveAdminPR({ github, context, core }, { approver, appLogin, attempts = 5, delayMs = 3000 }) {
  const pull = context.payload.pull_request;
  const sha = pull.head.sha;
  const needsReview = (reason) => core.info(`${reason}, so this PR needs a review.`);
  try {
    if (pull.head.repo?.full_name !== `${context.repo.owner}/${context.repo.repo}`) return needsReview("This PR comes from a fork");
    if (!(await isAdmin(github, context, pull.user.login))) return needsReview(`${pull.user.login} isn't an admin`);

    const pushes = await pushesSinceCreation({ github, context }, { branch: pull.head.ref, sha, attempts, delayMs });
    if (!pushes) return needsReview(`The activity log doesn't show every push to ${pull.head.ref} up to ${sha.slice(0, 7)}`);
    for (const login of new Set(pushes.map((push) => push.actor?.login))) {
      if (!(await isAdmin(github, context, login))) return needsReview(`${login ?? "An unknown account"} pushed to ${pull.head.ref}`);
    }
    const start = pushes[pushes.length - 1].after;
    const { data: comparison } = await github.rest.repos.compareCommitsWithBasehead({
      ...context.repo,
      basehead: `${context.payload.repository.default_branch}...${start}`,
    });
    if (!["behind", "identical"].includes(comparison.status)) {
      return needsReview(`${pull.head.ref} was created from ${start.slice(0, 7)}, which isn't on the default branch`);
    }

    const { data: current } = await github.rest.pulls.get({ ...context.repo, pull_number: pull.number });
    if (current.head.sha !== sha) return needsReview(`The PR moved on to ${current.head.sha.slice(0, 7)} while this ran`);
    const reviews = await github.paginate(github.rest.pulls.listReviews, { ...context.repo, pull_number: pull.number });
    if (reviews.some((review) => review.state === "APPROVED" && review.commit_id === sha && review.user.login === appLogin)) {
      core.info("Already approved at this commit.");
      return;
    }
  } catch (error) {
    core.warning(`Couldn't check this PR (${error.message}), so it needs a review.`);
    return;
  }
  await approver.rest.pulls.createReview({ ...context.repo, pull_number: pull.number, commit_id: sha, event: "APPROVE" });
  core.notice(`Approved #${pull.number} at ${sha.slice(0, 7)}.`);
}

module.exports = {
  RELEASE_BRANCH,
  parseVersion,
  formatVersion,
  compareVersions,
  latestTaggedVersion,
  bumpForLabels,
  largestBump,
  nextVersion,
  kindForLabels,
  readmePin,
  withReadmePin,
  releasePRBody,
  publish,
  prepareReleasePR,
  upsertReleasePR,
  approveReleasePR,
  approveAdminPR,
};
