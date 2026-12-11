const test = require("node:test");
const assert = require("node:assert/strict");
const release = require("./release.cjs");

const v = (text) => release.parseVersion(text);
const next = (latest, bump, kind) => release.formatVersion(release.nextVersion(v(latest), bump, kind));

test("parses and formats versions", () => {
  assert.equal(release.formatVersion(v("2.0.0-beta.3")), "2.0.0-beta.3");
  assert.equal(release.formatVersion(v("1.0.0")), "1.0.0");
  assert.equal(v("1.0"), null);
  assert.equal(v("v1.0.0"), null);
  assert.equal(v("1.0.0-"), null);
});

test("orders versions by Semantic Versioning precedence", () => {
  const ordered = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.0.1", "1.1.0", "2.0.0-beta.1", "2.0.0"];
  for (let i = 1; i < ordered.length; i++) {
    assert.ok(release.compareVersions(v(ordered[i - 1]), v(ordered[i])) < 0, `${ordered[i - 1]} < ${ordered[i]}`);
    assert.ok(release.compareVersions(v(ordered[i]), v(ordered[i - 1])) > 0, `${ordered[i]} > ${ordered[i - 1]}`);
  }
  assert.equal(release.compareVersions(v("2.0.0-beta.3"), v("2.0.0-beta.3")), 0);
});

test("finds the latest v<semver> tag, ignoring other tags", () => {
  const tags = ["v0.1.0", "v0.2.0", "v1.0.0", "v2.0.0-beta.1", "v2.0.0-beta.2", "v2.0.0-beta.10", "nightly", "2.5.0"];
  assert.equal(release.formatVersion(release.latestTaggedVersion(tags)), "2.0.0-beta.10");
  assert.equal(release.formatVersion(release.latestTaggedVersion(tags, { stableOnly: true })), "1.0.0");
  assert.equal(release.latestTaggedVersion([]), null);
});

test("reads the bump from a merged PR's labels", () => {
  assert.equal(release.bumpForLabels([]), "patch");
  assert.equal(release.bumpForLabels(["bug"]), "patch");
  assert.equal(release.bumpForLabels(["enhancement"]), "minor");
  assert.equal(release.bumpForLabels(["Semver-Minor"]), "minor");
  assert.equal(release.bumpForLabels(["enhancement", "breaking-change"]), "major");
  assert.equal(release.bumpForLabels(["Semver-Major"]), "major");
  assert.equal(release.largestBump([]), "patch");
  assert.equal(release.largestBump(["patch", "major", "minor"]), "major");
});

test("continues a pre-release line by default", () => {
  assert.equal(next("2.0.0-beta.3", "patch", "auto"), "2.0.0-beta.4");
  assert.equal(next("2.0.0-beta.3", "major", "auto"), "2.0.0-beta.4");
  assert.equal(next("2.0.0-rc", "patch", "auto"), "2.0.0-rc.1");
  assert.equal(next("2.0.0-beta.3", "patch", "prerelease"), "2.0.0-beta.4");
});

test("leaves a pre-release line when a change outgrows it", () => {
  assert.equal(next("2.1.0-beta.2", "major", "auto"), "3.0.0-beta.1");
  assert.equal(next("2.1.1-beta.2", "minor", "auto"), "2.2.0-beta.1");
  assert.equal(next("2.1.0-beta.2", "minor", "auto"), "2.1.0-beta.3");
  assert.equal(next("2.1.0-beta.2", "major", "stable"), "3.0.0");
  assert.equal(next("2.1.0-1", "major", "auto"), "3.0.0-beta.1");
});

test("promotes a pre-release to stable", () => {
  assert.equal(next("2.0.0-beta.3", "patch", "stable"), "2.0.0");
  assert.equal(next("2.0.0-beta.3", "major", "stable"), "2.0.0");
});

test("bumps a stable version", () => {
  assert.equal(next("2.0.0", "patch", "auto"), "2.0.1");
  assert.equal(next("2.0.1", "minor", "auto"), "2.1.0");
  assert.equal(next("2.1.3", "major", "stable"), "3.0.0");
  assert.equal(next("2.1.3", "minor", "prerelease"), "2.2.0-beta.1");
});

test("reads the release kind from the release PR's labels", () => {
  assert.equal(release.kindForLabels([]), "auto");
  assert.equal(release.kindForLabels(["ignore-for-release", "release-stable"]), "stable");
  assert.equal(release.kindForLabels(["release-prerelease"]), "prerelease");
  assert.throws(() => release.kindForLabels(["release-stable", "release-prerelease"]));
});

test("reads and replaces the README's pinned version", () => {
  const readme = 'Add it:\n\n```swift\n.package(url: "https://github.com/ky1ejs/Bugger", exact: "2.0.0-beta.3")\n```\n\nVersions 0.x and 1.0.0 are older.\n';
  assert.equal(release.readmePin(readme), "2.0.0-beta.3");
  const updated = release.withReadmePin(readme, "2.0.0");
  assert.equal(release.readmePin(updated), "2.0.0");
  assert.equal(updated, readme.replace("2.0.0-beta.3", "2.0.0"));
  assert.throws(() => release.readmePin("no snippet"));
});

test("the repository README has a pin the release workflow can read", () => {
  const fs = require("node:fs");
  const path = require("node:path");
  const pinned = release.readmePin(fs.readFileSync(path.join(__dirname, "..", "..", "README.md"), "utf8"));
  assert.ok(release.parseVersion(pinned), `README pins ${pinned}`);
});

test("describes the release PR", () => {
  const body = release.releasePRBody({
    version: v("2.0.0-beta.4"),
    latestTag: "v2.0.0-beta.3",
    kind: "auto",
    pulls: [{ number: 26, title: "Automate releases", bump: "patch" }],
    directCommits: [],
  });
  assert.match(body, /tags `v2\.0\.0-beta\.4`/);
  assert.match(body, /pre-release/);
  assert.match(body, /- #26 Automate releases \(patch\)/);

  const promotion = release.releasePRBody({ version: v("2.0.0"), latestTag: "v2.0.0-beta.3", kind: "stable", pulls: [], directCommits: [] });
  assert.match(promotion, /promotes it to a stable release/);
  assert.match(promotion, /`release-stable` is set/);
});

// ---- publish and the release PR, against a scratch git repository and a stubbed GitHub API ----

const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const pinLine = (version) => `.package(url: "https://github.com/ky1ejs/Bugger", exact: "${version}")\n`;

function scratchRepo() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bugger-release-"));
  const git = (...args) => execFileSync("git", args, { cwd: dir, encoding: "utf8" }).trim();
  git("init", "--quiet", "--initial-branch=main");
  git("config", "user.email", "test@example.com");
  git("config", "user.name", "Test");
  const write = (file, text) => {
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), text);
  };
  const commit = (message, readmeVersion, file) => {
    if (readmeVersion) write("README.md", pinLine(readmeVersion));
    if (file) write(file, message);
    git("add", "--all");
    git("commit", "--quiet", "--allow-empty", "--message", message);
    return git("rev-parse", "HEAD");
  };
  // Merges a branch holding one commit into main, as GitHub's merge button does.
  // Unless it sets the README's pin, the commit changes `file`, a file in the package by default.
  const merge = (message, readmeVersion, file = readmeVersion ? undefined : `Sources/${message.replace(/\W/g, "-")}.swift`) => {
    git("switch", "--quiet", "-c", `branch-${message.replace(/\W/g, "-")}`);
    const head = commit(`${message} (branch)`, readmeVersion, file);
    git("switch", "--quiet", "main");
    git("merge", "--quiet", "--no-ff", "--message", message, head);
    return git("rev-parse", "HEAD");
  };
  return { dir, git, commit, merge };
}

// pullsBySha maps a main commit to the PR GitHub would report for it.
function stubGitHub(pullsBySha = {}, openPulls = []) {
  const calls = [];
  const github = {
    rest: {
      repos: {
        listPullRequestsAssociatedWithCommit: async ({ commit_sha }) => ({ data: pullsBySha[commit_sha] ? [pullsBySha[commit_sha]] : [] }),
        createRelease: async (args) => (calls.push(["createRelease", args]), { data: { html_url: "https://example.com/release" } }),
      },
      issues: {
        createLabel: async () => {
          const error = new Error("exists");
          error.status = 422;
          throw error;
        },
        addLabels: async (args) => calls.push(["addLabels", args.issue_number, args.labels]),
        removeLabel: async (args) => calls.push(["removeLabel", args.issue_number, args.name]),
        createComment: async (args) => calls.push(["createComment", args.issue_number]),
      },
      pulls: {
        list: async (args) => (assert.equal(args.base, "main"), { data: openPulls }),
        create: async (args) => (calls.push(["createPull", args.title]), { data: { number: 99, labels: [], html_url: "https://example.com/pull/99" } }),
        update: async (args) => (calls.push(["updatePull", args.pull_number, args.title ?? args.state]), { data: { number: args.pull_number, labels: [], html_url: "https://example.com/pull" } }),
      },
    },
  };
  return { github, calls };
}

const pullFor = (number, { labels = [], head = `feature-${number}` } = {}) => ({
  number,
  title: `PR ${number}`,
  merged_at: "2026-12-10T00:00:00Z",
  base: { ref: "main" },
  head: { ref: head },
  labels: labels.map((name) => ({ name })),
});

const context = { repo: { owner: "ky1ejs", repo: "Bugger" }, sha: "unused", payload: { repository: { default_branch: "main" } } };
const core = { info() {}, notice() {} };

async function inRepo(repo, work) {
  const cwd = process.cwd();
  process.chdir(repo.dir);
  try {
    const exec = { getExecOutput: async (command, args) => ({ stdout: execFileSync(command, args, { encoding: "utf8" }) }) };
    return await work(exec);
  } finally {
    process.chdir(cwd);
  }
}

test("publish tags the commit that set the pin, with notes from the previous stable tag", async () => {
  const repo = scratchRepo();
  repo.commit("1.0.0", "1.0.0");
  repo.git("tag", "v1.0.0");
  repo.commit("beta", "2.0.0-beta.1");
  repo.git("tag", "v2.0.0-beta.1");
  const releaseMerge = repo.merge("Release 2.0.0", "2.0.0");
  repo.merge("A later change");

  const { github, calls } = stubGitHub({ [releaseMerge]: pullFor(5, { head: "release/next", labels: ["release-stable"] }) });
  await inRepo(repo, (exec) => release.publish({ github, context, core, exec }));

  assert.equal(calls.length, 1);
  const [, args] = calls[0];
  assert.equal(args.tag_name, "v2.0.0");
  assert.equal(args.target_commitish, releaseMerge);
  assert.equal(args.previous_tag_name, "v1.0.0");
  assert.equal(args.prerelease, false);
});

test("publish gives a pre-release notes from the tag before it", async () => {
  const repo = scratchRepo();
  repo.commit("1.0.0", "1.0.0");
  repo.git("tag", "v1.0.0");
  repo.commit("beta", "2.0.0-beta.1");
  repo.git("tag", "v2.0.0-beta.1");
  const fix = repo.merge("A fix");
  const releaseMerge = repo.merge("Release 2.0.0-beta.2", "2.0.0-beta.2");

  const { github, calls } = stubGitHub({ [fix]: pullFor(4), [releaseMerge]: pullFor(5, { head: "release/next" }) });
  await inRepo(repo, (exec) => release.publish({ github, context, core, exec }));

  const [, args] = calls[0];
  assert.equal(args.tag_name, "v2.0.0-beta.2");
  assert.equal(args.previous_tag_name, "v2.0.0-beta.1");
  assert.equal(args.prerelease, true);
  assert.equal(args.make_latest, "false");
});

test("publish does nothing when the pin is tagged, and refuses a pin below the latest tag", async () => {
  const repo = scratchRepo();
  repo.commit("beta", "2.0.0-beta.3");
  repo.git("tag", "v2.0.0-beta.3");
  repo.merge("A change");

  const { github, calls } = stubGitHub();
  await inRepo(repo, (exec) => release.publish({ github, context, core, exec }));
  assert.equal(calls.length, 0);

  repo.merge("Lower the pin", "1.5.0");
  await assert.rejects(inRepo(repo, (exec) => release.publish({ github, context, core, exec })), /isn't above the latest tag v2\.0\.0-beta\.3/);
  assert.equal(calls.length, 0);
});

test("publish refuses a release PR that merged before it was updated", async () => {
  const repo = scratchRepo();
  repo.commit("stable", "2.0.0");
  repo.git("tag", "v2.0.0");
  const fix = repo.merge("A fix");
  const breaking = repo.merge("A breaking change");
  const releaseMerge = repo.merge("Release 2.0.1", "2.0.1");

  const { github, calls } = stubGitHub({
    [fix]: pullFor(4),
    [breaking]: pullFor(5, { labels: ["breaking-change"] }),
    [releaseMerge]: pullFor(6, { head: "release/next" }),
  });
  await assert.rejects(inRepo(repo, (exec) => release.publish({ github, context, core, exec })), /pins 2\.0\.1, but what was merged before it makes 3\.0\.0/);
  assert.equal(calls.length, 0);
});

test("the release PR proposes the next version and bumps the README", async () => {
  const repo = scratchRepo();
  repo.commit("beta", "2.0.0-beta.3");
  repo.git("tag", "v2.0.0-beta.3");
  const change = repo.merge("A change");

  const { github } = stubGitHub({ [change]: pullFor(26) });
  const plan = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec }));
  assert.equal(plan.version, "2.0.0-beta.4");
  assert.equal(plan.pullNumber, null);
  assert.equal(release.readmePin(fs.readFileSync(path.join(repo.dir, "README.md"), "utf8")), "2.0.0-beta.4");

  const stable = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec }, "stable"));
  assert.equal(stable.version, "2.0.0");
});

test("the release PR leaves out ignored PRs and closes when nothing is left", async () => {
  const repo = scratchRepo();
  repo.commit("stable", "2.0.0");
  repo.git("tag", "v2.0.0");
  const docs = repo.merge("Docs");

  const open = pullFor(7, { head: "release/next" });
  delete open.merged_at;
  const { github, calls } = stubGitHub({ [docs]: pullFor(8, { labels: ["ignore-for-release"] }) }, [open]);
  const plan = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec }));
  assert.equal(plan, null);
  assert.deepEqual(calls, [["createComment", 7], ["updatePull", 7, "closed"]]);
});

test("the release PR step stops when main already pins the untagged next version", async () => {
  const repo = scratchRepo();
  repo.commit("beta", "2.0.0-beta.3");
  repo.git("tag", "v2.0.0-beta.3");
  const fix = repo.merge("A fix");
  const releaseMerge = repo.merge("Release 2.0.0-beta.4", "2.0.0-beta.4");

  const { github } = stubGitHub({ [fix]: pullFor(8), [releaseMerge]: pullFor(9, { head: "release/next" }) });
  await assert.rejects(inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec })), /main already pins 2\.0\.0-beta\.4/);
});

test("the release PR counts only changes to the package", async () => {
  const repo = scratchRepo();
  repo.commit("beta", "2.0.0-beta.3");
  repo.git("tag", "v2.0.0-beta.3");
  const ci = repo.merge("CI", undefined, ".github/workflows/build.yml");
  const docs = repo.merge("Docs", undefined, "RELEASING.md");
  const tests = repo.merge("Tests", undefined, "Tests/BuggerTests/ATest.swift");

  const open = pullFor(27, { head: "release/next" });
  delete open.merged_at;
  const pulls = { [ci]: pullFor(26, { labels: ["breaking-change"] }), [docs]: pullFor(28), [tests]: pullFor(29) };
  const { github, calls } = stubGitHub(pulls, [open]);
  assert.equal(await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec })), null);
  assert.deepEqual(calls, [["createComment", 27], ["updatePull", 27, "closed"]]);

  // With release-stable, the same history promotes the pre-release.
  open.labels = [{ name: "release-stable" }];
  const promotion = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec }));
  assert.equal(promotion.version, "2.0.0");
  assert.match(promotion.body, /No package changes since the latest tag/);
  repo.git("checkout", "--quiet", "README.md");

  const manifest = repo.merge("Manifest", undefined, "Package.swift");
  pulls[manifest] = pullFor(30);
  // Single-parent commits, as a squash merge or a push straight to main makes.
  pulls[repo.commit("Squashed fix", undefined, "Sources/Fix.swift")] = pullFor(31);
  pulls[repo.commit("Squashed docs", undefined, "docs/Guide.md")] = pullFor(32);
  const direct = repo.commit("Direct fix", undefined, "Sources/Direct.swift");
  repo.commit("Direct test", undefined, "Tests/BuggerTests/Direct.swift");
  open.labels = [];
  const plan = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec }));
  assert.equal(plan.version, "2.0.0-beta.4");
  assert.match(plan.body, /#30 PR 30 \(patch\)/);
  assert.match(plan.body, /#31 PR 31 \(patch\)/);
  assert.match(plan.body, new RegExp(`${direct.slice(0, 7)} Direct fix \\(patch, pushed without a PR\\)`));
  assert.doesNotMatch(plan.body, /#26|#28|#29|#32|Direct test/);
});

test("the release PR is left alone when it already proposes the same release", async () => {
  const repo = scratchRepo();
  repo.commit("beta", "2.0.0-beta.3");
  repo.git("tag", "v2.0.0-beta.3");
  const fix = repo.merge("A fix");

  const open = pullFor(27, { head: "release/next" });
  delete open.merged_at;
  const { github, calls } = stubGitHub({ [fix]: pullFor(26) }, [open]);
  const plan = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context, core, exec }));
  assert.equal(plan.pullNumber, 27);

  // The PR now shows that plan. A docs merge changes nothing released, so nothing is pushed or edited.
  Object.assign(open, { title: plan.title, body: plan.body });
  repo.git("checkout", "--quiet", "README.md");
  repo.merge("Docs", undefined, "RELEASING.md");
  const onPush = { ...context, eventName: "push" };
  assert.equal(await inRepo(repo, (exec) => release.prepareReleasePR({ github, context: onPush, core, exec })), null);
  assert.equal(release.readmePin(fs.readFileSync(path.join(repo.dir, "README.md"), "utf8")), "2.0.0-beta.3");
  assert.deepEqual(calls, []);

  // A merge that adds to the release changes the description, so it pushes.
  const fix2 = repo.merge("Another fix");
  const pullsFix2 = pullFor(33);
  github.rest.repos.listPullRequestsAssociatedWithCommit = async ({ commit_sha }) => ({
    data: commit_sha === fix ? [pullFor(26)] : commit_sha === fix2 ? [pullsFix2] : [],
  });
  const grown = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context: onPush, core, exec }));
  assert.equal(grown.version, "2.0.0-beta.4");
  assert.match(grown.body, /#33 PR 33/);
  repo.git("checkout", "--quiet", "README.md");

  // A manual run rebuilds the release branch all the same.
  const manual = await inRepo(repo, (exec) => release.prepareReleasePR({ github, context: { ...context, eventName: "workflow_dispatch" }, core, exec }));
  assert.equal(manual.version, "2.0.0-beta.4");
});

test("the app opens the release PR, and the job's own token labels it", async () => {
  const { github, calls } = stubGitHub();
  // Only the app's client opens or edits PRs here. The job's client only labels.
  const app = { rest: { pulls: github.rest.pulls } };
  github.rest.pulls = {};
  const plan = { pullNumber: null, version: "2.0.0", kind: "stable", dispatchedKind: "stable", title: "Release 2.0.0", body: "" };
  const pull = await release.upsertReleasePR({ github, context }, app, plan);
  assert.deepEqual(pull, { number: 99, url: "https://example.com/pull/99" });
  assert.deepEqual(calls, [["createPull", "Release 2.0.0"], ["addLabels", 99, ["ignore-for-release"]], ["addLabels", 99, ["release-stable"]]]);

  calls.length = 0;
  await release.upsertReleasePR({ github, context }, app, { ...plan, pullNumber: 27, dispatchedKind: "auto" });
  assert.deepEqual(calls, [["updatePull", 27, "Release 2.0.0"]]);
});

test("admins' PRs are approved only when admins made every push since the branch was created", async () => {
  const permissions = { kyle: "admin", sam: "write" };
  let activity = [];
  const reviews = [];
  const created = [];
  const refs = [];
  const warnings = [];
  const pull = { number: 7, user: { login: "kyle" }, head: { ref: "feature", sha: "c", repo: { full_name: "ky1ejs/Bugger" } } };
  let currentSha = "c";
  const github = {
    paginate: Object.assign(async () => reviews, {
      iterator: async function* (route, { ref }) {
        refs.push(ref);
        // Two pages, to check the walk goes on past the first.
        yield { data: activity.slice(0, 1) };
        yield { data: activity.slice(1) };
      },
    }),
    rest: {
      repos: {
        getCollaboratorPermissionLevel: async ({ username }) => {
          if (!permissions[username]) throw Object.assign(new Error("Not Found"), { status: 404 });
          return { data: { permission: permissions[username] } };
        },
      },
      pulls: { get: async () => ({ data: { head: { sha: currentSha } } }) },
    },
  };
  const approver = { rest: { pulls: { createReview: async (args) => created.push([args.pull_number, args.commit_id]) } } };
  const payload = { pull_request: pull, repository: { default_branch: "main" } };
  const approve = () =>
    release.approveAdminPR(
      { github, context: { ...context, payload }, core: { ...core, warning: (message) => warnings.push(message) } },
      { approver, appLogin: "kylejs-bot[bot]", attempts: 2, delayMs: 1 },
    );
  const push = (after, login, activity_type = "push") => ({ after, activity_type, actor: login ? { login } : null });

  // The log doesn't show the newest push yet.
  activity = [push("b", "kyle"), push("a", "kyle", "branch_creation")];
  await approve();
  assert.equal(created.length, 0);
  assert.deepEqual(new Set(refs), new Set(["refs/heads/feature"]));

  // A collaborator pushed before the admin's latest push.
  activity = [push("c", "kyle"), push("b", "sam"), push("a", "kyle", "branch_creation")];
  await approve();
  assert.equal(created.length, 0);

  // A collaborator created the branch, even though an admin pushed after.
  activity = [push("c", "kyle"), push("a", "sam", "branch_creation")];
  await approve();
  assert.equal(created.length, 0);

  // The log doesn't reach back to the branch's creation.
  activity = [push("c", "kyle"), push("b", "kyle")];
  await approve();
  assert.equal(created.length, 0);

  // Admins made every push since the branch was created, the creating push carrying new commits as usual.
  // Pushes before an earlier deletion don't matter.
  activity = [push("c", "kyle"), push("b", "kyle", "branch_creation"), push("z", "sam")];
  await approve();
  assert.deepEqual(created, [[7, "c"]]);

  reviews.push({ state: "APPROVED", commit_id: "c", user: { login: "kylejs-bot[bot]" } });
  await approve();
  assert.equal(created.length, 1);
  reviews.length = 0;

  // The PR moved on while this ran.
  currentSha = "d";
  await approve();
  assert.equal(created.length, 1);
  currentSha = "c";

  // A push by an account with no access, a fork, or a non-admin author.
  activity = [push("c", null), push("a", "kyle", "branch_creation")];
  await approve();
  activity = [push("c", "kyle"), push("a", "kyle", "branch_creation")];
  pull.head.repo.full_name = "sam/Bugger";
  await approve();
  pull.head.repo.full_name = "ky1ejs/Bugger";
  pull.user.login = "sam";
  await approve();
  assert.equal(created.length, 1);

  // A failed read leaves the PR for a review, with a warning, rather than failing the job.
  pull.user.login = "kyle";
  github.rest.pulls.get = async () => {
    throw new Error("Resource not accessible");
  };
  await approve();
  assert.equal(created.length, 1);
  assert.match(warnings.at(-1), /Resource not accessible/);
});
