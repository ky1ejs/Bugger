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
