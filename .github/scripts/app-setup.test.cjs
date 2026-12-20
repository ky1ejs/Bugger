const test = require("node:test");
const assert = require("node:assert/strict");
const { checkAppSetup } = require("./app-setup.cjs");

const context = { repo: { owner: "ky1ejs", repo: "Bugger" } };

function run(settings) {
  const core = { notices: [], failures: [] };
  core.notice = (message) => core.notices.push(message);
  core.setFailed = (message) => core.failures.push(message);
  const ready = checkAppSetup({ core, context }, settings);
  return { ready, core };
}

test("a fully set up app is ready", () => {
  for (const required of [true, false]) {
    const { ready, core } = run({ clientId: "Iv23abc", hasKey: true, required });
    assert.equal(ready, true);
    assert.deepEqual(core.notices, []);
    assert.deepEqual(core.failures, []);
  }
});

test("a required app with no client ID fails and says how to set it", () => {
  const { ready, core } = run({ clientId: "", hasKey: true, required: true });
  assert.equal(ready, false);
  assert.equal(core.failures.length, 1);
  assert.match(core.failures[0], /gh variable set KYLEJS_BOT_CLIENT_ID --repo ky1ejs\/Bugger --body <client id>/);
  assert.doesNotMatch(core.failures[0], /KYLEJS_BOT_APP_PRIVATE_KEY/);
});

test("a required app with no key fails and says how to set it", () => {
  const { ready, core } = run({ clientId: "Iv23abc", hasKey: false, required: true });
  assert.equal(ready, false);
  assert.match(core.failures[0], /gh secret set KYLEJS_BOT_APP_PRIVATE_KEY --env kylejs-bot --repo ky1ejs\/Bugger/);
  assert.match(core.failures[0], /limited to the main branch/);
  assert.doesNotMatch(core.failures[0], /KYLEJS_BOT_CLIENT_ID/);
});

test("a required app with nothing set fails and names both settings", () => {
  const { ready, core } = run({ clientId: "", hasKey: false, required: true });
  assert.equal(ready, false);
  assert.match(core.failures[0], /KYLEJS_BOT_CLIENT_ID/);
  assert.match(core.failures[0], /KYLEJS_BOT_APP_PRIVATE_KEY/);
  assert.deepEqual(core.notices, []);
});

test("an optional app with nothing set is skipped with a notice", () => {
  const { ready, core } = run({ clientId: "", hasKey: false, required: false });
  assert.equal(ready, false);
  assert.deepEqual(core.failures, []);
  assert.equal(core.notices.length, 1);
});

test("an optional app that is half set up fails", () => {
  for (const settings of [{ clientId: "", hasKey: true }, { clientId: "Iv23abc", hasKey: false }]) {
    const { ready, core } = run({ ...settings, required: false });
    assert.equal(ready, false);
    assert.equal(core.failures.length, 1);
    assert.deepEqual(core.notices, []);
  }
});
