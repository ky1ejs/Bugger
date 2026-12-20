// Checks that the kylejs-bot app is set up before a workflow asks for its token. See RELEASING.md.
//
// actions/create-github-app-token only says an input is empty, not which setting is missing or how to set it,
// and the review gate used to skip its approval without a word when the client ID was missing.
//
// Tested by app-setup.test.cjs (`node --test .github/scripts/app-setup.test.cjs`).

const CLIENT_ID_VARIABLE = "KYLEJS_BOT_CLIENT_ID";
const KEY_SECRET = "KYLEJS_BOT_APP_PRIVATE_KEY";
const ENVIRONMENT = "kylejs-bot";

// What is missing, each with the command that sets it.
function missingSettings(repository, { clientId, hasKey }) {
  const missing = [];
  if (!clientId) {
    missing.push(
      `the repository variable ${CLIENT_ID_VARIABLE}, the Client ID on kylejs-bot's settings page: ` +
        `gh variable set ${CLIENT_ID_VARIABLE} --repo ${repository} --body <client id>`,
    );
  }
  if (!hasKey) {
    missing.push(
      `the ${KEY_SECRET} secret of the ${ENVIRONMENT} environment, after checking in the repository's ` +
        `environment settings that ${ENVIRONMENT} is limited to the main branch: ` +
        `gh secret set ${KEY_SECRET} --env ${ENVIRONMENT} --repo ${repository} < <key file>`,
    );
  }
  return missing;
}

// Returns whether the app can be used. A required app that isn't set up fails the step. An optional one that
// isn't set up at all is skipped with a notice. Half set up, it fails either way, as that is a mistake.
function checkAppSetup({ core, context }, { clientId, hasKey, required }) {
  const missing = missingSettings(`${context.repo.owner}/${context.repo.repo}`, { clientId, hasKey });
  if (missing.length === 0) return true;
  if (!required && missing.length === 2) {
    core.notice("kylejs-bot isn't set up in this repository, so it doesn't approve. See RELEASING.md.");
    return false;
  }
  core.setFailed(`kylejs-bot isn't fully set up. Set ${missing.join("; and ")}. See RELEASING.md.`);
  return false;
}

module.exports = { checkAppSetup };
