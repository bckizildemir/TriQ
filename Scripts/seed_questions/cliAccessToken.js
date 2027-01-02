const { execFileSync } = require('child_process');

/**
 * A short-lived access token of the signed-in Google Cloud CLI account (`gcloud auth login`).
 * Nothing is stored here: no service account key, no OAuth client secret, no refresh token.
 */
function getAccessToken(run = execFileSync) {
  let token = '';
  try {
    token = String(run('gcloud', ['auth', 'print-access-token'], { stdio: ['ignore', 'pipe', 'pipe'] })).trim();
  } catch {
    // The message below is enough: the CLI's own output can name the account.
  }
  if (!token) {
    throw new Error('No access token from the Google Cloud CLI. Install it, then run: gcloud auth login');
  }
  return token;
}

module.exports = { getAccessToken };
