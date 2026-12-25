const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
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

test("reads the release kind from the merged PRs' labels", () => {
  assert.equal(release.kindForLabels([]), "auto");
  assert.equal(release.kindForLabels(["ignore-for-release", "release-stable"]), "stable");
  assert.equal(release.kindForLabels(["release-prerelease"]), "prerelease");
  assert.throws(() => release.kindForLabels(["release-stable", "release-prerelease"]));
});

test("release.yml runs after the workflows a release waits for", () => {
  const workflows = path.join(__dirname, "..", "workflows");
  const names = release.CI_WORKFLOWS.map((file) => /^name: (.+)$/m.exec(fs.readFileSync(path.join(workflows, file), "utf8"))[1]);
  const releaseYml = fs.readFileSync(path.join(workflows, "release.yml"), "utf8");
  assert.equal(/workflows: \[ (.+) \]/.exec(releaseYml)[1], names.join(", "));
});

// ---- release, against a scratch git repository and a stubbed GitHub API ----

// Returns a repository released as `tag`, and a stubbed GitHub that knows the PRs merged into it.
function released(tag) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bugger-release-"));
  const git = (...args) => execFileSync("git", args, { cwd: dir, encoding: "utf8" }).trim();
  git("init", "--quiet", "--initial-branch=main");
  git("config", "user.email", "test@example.com");
  git("config", "user.name", "Test");
  git("commit", "--quiet", "--allow-empty", "--message", "Start");
  git("tag", tag);

  const pullsBySha = {};
  const passed = {}; // The CI workflows that passed, by commit.
  const mergers = {}; // Who merged each PR.
  const releases = [];
  const notices = [];
  let number = 0;

  // Commits a change to `file` as a PR merged with a merge commit, or squashed. CI passes on it unless ci says otherwise.
  // rebasedWith makes it another commit of that merge's PR.
  const merge = (file, { labels = [], squash = false, pullRequest = true, base = "main", mergedBy = "owner", rebasedWith, ci = release.CI_WORKFLOWS } = {}) => {
    number += 1;
    if (!squash) git("switch", "--quiet", "-c", `pr-${number}`);
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), `${number}`);
    git("add", "--all");
    git("commit", "--quiet", "--message", `Change ${number}`);
    if (!squash) {
      git("switch", "--quiet", "main");
      git("merge", "--quiet", "--no-ff", "--message", `Merge ${number}`, `pr-${number}`);
    }
    const sha = git("rev-parse", "HEAD");
    if (rebasedWith) pullsBySha[sha] = rebasedWith.pull;
    else if (pullRequest) pullsBySha[sha] = { number, merged_at: "2026-12-25T00:00:00Z", base: { ref: base }, labels: labels.map((name) => ({ name })) };
    if (!rebasedWith) mergers[number] = mergedBy && { login: mergedBy };
    passed[sha] = ci;
    return { sha, pull: pullsBySha[sha] };
  };

  const github = {
    rest: {
      actions: {
        listWorkflowRuns: async ({ workflow_id, head_sha, event, branch, status }) => {
          assert.deepEqual([event, branch, status], ["push", "main", "success"]);
          return { data: { total_count: passed[head_sha]?.includes(workflow_id) ? 1 : 0 } };
        },
      },
      repos: {
        listPullRequestsAssociatedWithCommit: async ({ commit_sha }) => ({ data: pullsBySha[commit_sha] ? [pullsBySha[commit_sha]] : [] }),
        getCollaboratorPermissionLevel: async ({ username }) => {
          if (username.endsWith("[bot]")) throw Object.assign(new Error("Not Found"), { status: 404 });
          return { data: { permission: username === "owner" ? "admin" : "write" } };
        },
        createRelease: async (args) => {
          git("tag", args.tag_name, args.target_commitish);
          releases.push(args);
          return { data: { html_url: "https://example.com/release" } };
        },
      },
      pulls: { get: async ({ pull_number }) => ({ data: { merged_by: mergers[pull_number] } }) },
      issues: { createLabel: async () => {} },
    },
  };

  const run = async (kind, eventName = "workflow_run") => {
    const cwd = process.cwd();
    process.chdir(dir);
    try {
      const exec = { getExecOutput: async (command, args) => ({ stdout: execFileSync(command, args, { encoding: "utf8" }) }) };
      const context = { eventName, repo: { owner: "ky1ejs", repo: "Bugger" }, payload: { repository: { default_branch: "main" } } };
      await release.release({ github, context, core: { notice: (text) => notices.push(text) }, exec }, kind);
    } finally {
      process.chdir(cwd);
    }
  };
  const byHand = (kind) => run(kind, "workflow_dispatch");
  const tags = () => releases.map((args) => args.tag_name);
  return { git, github, merge, passed, run, byHand, releases, tags, notices };
}

test("publishes a merge that changes the package, once", async () => {
  const repo = released("v2.1.0");
  const { sha } = repo.merge("Sources/Feature.swift", { labels: ["enhancement"] });
  await repo.run();
  assert.equal(repo.releases.length, 1);
  const { tag_name, name, target_commitish, prerelease, make_latest, previous_tag_name, generate_release_notes } = repo.releases[0];
  assert.deepEqual(
    { tag_name, name, target_commitish, prerelease, make_latest, previous_tag_name, generate_release_notes },
    { tag_name: "v2.2.0", name: "2.2.0", target_commitish: sha, prerelease: false, make_latest: "true", previous_tag_name: "v2.1.0", generate_release_notes: true },
  );

  // The other CI workflow's completion, or a repeated run, finds nothing left.
  await repo.run();
  await repo.byHand("auto");
  assert.deepEqual(repo.tags(), ["v2.2.0"]);
  assert.match(repo.notices.at(-1), /hasn't changed since v2\.2\.0/);
});

test("publishes nothing for changes outside the package or labelled ignore-for-release", async () => {
  const repo = released("v2.1.0");
  repo.merge(".github/workflows/build.yml", { labels: ["breaking-change"] });
  repo.merge("README.md");
  repo.merge("Tests/BuggerTests/ATest.swift", { squash: true });
  repo.merge("Sources/Comment.swift", { labels: ["ignore-for-release"] });
  await repo.run();
  assert.deepEqual(repo.tags(), []);

  repo.merge("Package.swift");
  await repo.run();
  assert.deepEqual(repo.tags(), ["v2.1.1"]);
});

test("an ignored PR's bump counts once something else causes a release", async () => {
  const repo = released("v2.1.0");
  repo.merge("Sources/Break.swift", { labels: ["breaking-change", "ignore-for-release"] });
  repo.merge("Demo/App.swift", { labels: ["enhancement"] });
  await repo.run();
  assert.deepEqual(repo.tags(), []);
  repo.merge("Sources/Fix.swift");
  await repo.run();
  assert.deepEqual(repo.tags(), ["v3.0.0"]);
});

test("a package commit with no PR into main is held, and counts as a patch in a run by hand", async () => {
  for (const options of [{ pullRequest: false }, { base: "feature", labels: ["breaking-change"] }]) {
    const repo = released("v2.1.0");
    repo.merge("Sources/Direct.swift", { squash: true, ...options });
    await repo.run();
    assert.deepEqual(repo.tags(), []);
    assert.match(repo.notices.at(-1), /changes the package and has no PR/);
    await repo.byHand("auto");
    assert.deepEqual(repo.tags(), ["v2.1.1"]);
  }
});

test("counts squashed PRs", async () => {
  const repo = released("v2.1.0");
  repo.merge("Sources/Squashed.swift", { squash: true, labels: ["breaking-change"] });
  await repo.run();
  assert.deepEqual(repo.tags(), ["v3.0.0"]);
});

test("waits until every CI workflow has passed on the commit", async () => {
  const repo = released("v2.1.0");
  const { sha } = repo.merge("Sources/Fix.swift", { ci: ["build.yml"] });
  await repo.run();
  await repo.byHand("auto");
  assert.deepEqual(repo.tags(), []);

  repo.passed[sha] = release.CI_WORKFLOWS;
  await repo.run();
  assert.deepEqual(repo.tags(), ["v2.1.1"]);
});

test("merges close together each release once their own CI passes", async () => {
  const repo = released("v2.1.0");
  const first = repo.merge("Sources/Fix.swift");
  const second = repo.merge("Sources/Feature.swift", { labels: ["enhancement"], ci: [] });
  await repo.run();
  repo.passed[second.sha] = release.CI_WORKFLOWS;
  await repo.run();
  assert.deepEqual(repo.releases.map((args) => [args.tag_name, args.target_commitish]), [["v2.1.1", first.sha], ["v2.2.0", second.sha]]);
});

test("a merge whose CI failed or finished late goes out with the next one that passes, under the larger bump", async () => {
  const repo = released("v2.1.0");
  const failed = repo.merge("Sources/Feature.swift", { labels: ["enhancement"], ci: [] });
  const fix = repo.merge("Sources/Fix.swift");
  await repo.run();
  // Its CI passing afterwards releases nothing more.
  repo.passed[failed.sha] = release.CI_WORKFLOWS;
  await repo.run();
  assert.deepEqual(repo.releases.map((args) => [args.tag_name, args.target_commitish]), [["v2.2.0", fix.sha]]);
});

test("hold-release holds back every later merge until a run by hand", async () => {
  const repo = released("v2.1.0");
  repo.merge("Sources/Feature.swift", { labels: ["enhancement", "hold-release"] });
  await repo.run();
  repo.merge("Sources/Fix.swift");
  await repo.run();
  assert.deepEqual(repo.tags(), []);
  assert.match(repo.notices.at(-1), /#1 has hold-release/);

  await repo.byHand("auto");
  assert.deepEqual(repo.tags(), ["v2.2.0"]);

  // The held PR is released, so its label no longer holds anything.
  repo.merge("Sources/Fix.swift");
  await repo.run();
  assert.deepEqual(repo.tags(), ["v2.2.0", "v2.2.1"]);
});

test("hold-release works on a PR that would cause no release itself", async () => {
  for (const [file, labels] of [["Sources/Half.swift", ["ignore-for-release", "hold-release"]], ["Demo/App.swift", ["hold-release"]]]) {
    const repo = released("v2.1.0");
    repo.merge(file, { labels });
    repo.merge("Sources/Fix.swift");
    await repo.run();
    assert.deepEqual(repo.tags(), []);
  }
});

test("a rebased PR changes the package if any of its commits does", async () => {
  for (const files of [["README.md", "Sources/A.swift"], ["Sources/A.swift", "README.md"]]) {
    for (const [mergedBy, expected] of [["owner", ["v2.2.0"]], ["kylejs-bot[bot]", []]]) {
      const repo = released("v2.1.0");
      const first = repo.merge(files[0], { squash: true, labels: ["enhancement"], mergedBy, ci: [] });
      repo.merge(files[1], { squash: true, rebasedWith: first });
      await repo.run();
      assert.deepEqual(repo.tags(), expected);
      await repo.byHand("auto");
      assert.deepEqual(repo.tags(), ["v2.2.0"]);
    }
  }
});

test("a version-specific manifest is part of the package", async () => {
  const repo = released("v2.1.0");
  repo.merge("Package@swift-6.2.swift");
  await repo.run();
  assert.deepEqual(repo.tags(), ["v2.1.1"]);
});

test("a PR that no admin merged is held until a run by hand", async () => {
  for (const mergedBy of ["kylejs-bot[bot]", "collaborator", null]) {
    const repo = released("v2.1.0");
    repo.merge("Sources/Feature.swift", { labels: ["enhancement"], mergedBy });
    repo.merge("Sources/Fix.swift");
    await repo.run();
    assert.deepEqual(repo.tags(), []);
    assert.match(repo.notices.at(-1), /#1 wasn't merged by an admin/);
    await repo.byHand("auto");
    assert.deepEqual(repo.tags(), ["v2.2.0"]);
  }
});

test("a docs PR that the app merged neither ends a pre-release line nor sets off a release", async () => {
  const beta = released("v2.2.0-beta.2");
  beta.merge("README.md", { labels: ["release-stable"], mergedBy: "kylejs-bot[bot]" });
  await beta.run();
  assert.deepEqual(beta.tags(), []);

  const repo = released("v2.1.0");
  repo.merge("Sources/Feature.swift");
  repo.merge("README.md", { mergedBy: "kylejs-bot[bot]" });
  await repo.run();
  assert.deepEqual(repo.tags(), []);
});

test("a merge holds releases back before its own CI has passed", async () => {
  const labelled = released("v2.1.0");
  labelled.merge("Sources/Fix.swift");
  labelled.merge("Sources/Half.swift", { labels: ["hold-release"], ci: [] });
  await labelled.run();
  assert.deepEqual(labelled.tags(), []);

  // hold-release is lifted from a merged PR, and then the app merges, with only one of the CI workflows done.
  const lifted = released("v2.1.0");
  const { pull } = lifted.merge("Sources/Feature.swift", { labels: ["hold-release"] });
  await lifted.run();
  pull.labels = [];
  lifted.merge("README.md", { mergedBy: "kylejs-bot[bot]", ci: ["build.yml"] });
  await lifted.run();
  assert.deepEqual(lifted.tags(), []);
});

test("release-stable on a docs PR promotes a pre-release", async () => {
  const repo = released("v2.2.0-beta.2");
  repo.merge("README.md", { labels: ["release-stable"] });
  await repo.run();
  assert.deepEqual(repo.tags(), ["v2.2.0"]);
});

test("a PR's label starts a pre-release line, later merges continue it, and a label or a run by hand ends it", async () => {
  const repo = released("v2.1.0");
  repo.merge("Sources/Feature.swift", { labels: ["enhancement", "release-prerelease"] });
  await repo.run();
  repo.merge("Sources/Fix.swift");
  await repo.run();
  assert.deepEqual(repo.tags(), ["v2.2.0-beta.1", "v2.2.0-beta.2"]);
  assert.deepEqual(repo.releases.map((args) => [args.prerelease, args.make_latest, args.previous_tag_name]), [
    [true, "false", "v2.1.0"],
    [true, "false", "v2.2.0-beta.1"],
  ]);

  // Promoted with only docs merged since.
  const docs = repo.merge("README.md");
  await repo.byHand("stable");
  assert.equal(repo.releases.at(-1).tag_name, "v2.2.0");
  assert.equal(repo.releases.at(-1).target_commitish, docs.sha);
  assert.equal(repo.releases.at(-1).previous_tag_name, "v2.1.0");
  assert.equal(repo.releases.at(-1).make_latest, "true");

  await repo.byHand("stable");
  repo.merge("Sources/Next.swift", { labels: ["release-prerelease"] });
  await repo.run();
  repo.merge("Sources/Last.swift", { labels: ["release-stable"] });
  await repo.run();
  assert.deepEqual(repo.tags().slice(3), ["v2.2.1-beta.1", "v2.2.1"]);
});

test("promotes the released commit when nothing newer passed CI", async () => {
  const repo = released("v2.2.0-beta.1");
  const beta = repo.git("rev-parse", "HEAD");
  repo.merge("README.md", { ci: [] });
  await repo.byHand("stable");
  assert.deepEqual([repo.tags(), repo.releases[0].target_commitish], [["v2.2.0"], beta]);
});

test("PRs with both kind labels stop the release, and a run by hand settles it", async () => {
  const repo = released("v2.1.0");
  repo.merge("Sources/One.swift", { labels: ["release-stable"], ci: [] });
  repo.merge("Sources/Two.swift", { labels: ["release-prerelease"] });
  await assert.rejects(repo.run(), /both release-stable and release-prerelease/);
  assert.deepEqual(repo.tags(), []);
  await repo.byHand("prerelease");
  assert.deepEqual(repo.tags(), ["v2.1.1-beta.1"]);
});

test("updates a label that exists, and fails on any other error", async () => {
  const repo = released("v2.1.0");
  const updated = [];
  const failWith = (status) => async () => { throw Object.assign(new Error(`${status}`), { status }); };
  repo.github.rest.issues = { createLabel: failWith(422), updateLabel: async ({ name }) => updated.push(name) };
  await repo.run();
  assert.deepEqual(updated, ["hold-release", "release-stable", "release-prerelease", "ignore-for-release"]);
  repo.github.rest.issues.createLabel = failWith(403);
  await assert.rejects(repo.run(), /403/);
});
