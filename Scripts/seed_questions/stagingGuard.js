// The checks reset_staging.js runs before it touches anything (docs/adr/0014). Pure, so they are tested
// without Firebase: node --test stagingGuard.test.js

const PRODUCTION_PROJECT_ID = 'ttbp-9d652';

// Collections the app's users write. The reset deletes these and every subcollection under them
// (users/*/aiQueries, users/*/aiUsage, questionListShares/*/recipients, ...). Content the owner seeds
// stays: categories, badges, contentReleases, aiConfig. Questions are deleted and re-seeded, which also
// clears the user-created ones and every questions/*/userAnswers.
const USER_DATA_COLLECTIONS = [
  'users',
  'usernames',
  'questionLists',
  'questionListShares',
  'aiUsageDaily',
  'aiUsageProjectDaily',
  'questions',
];

/**
 * Returns the reason the reset must not run, or null.
 * @param {{expectedProjectId?: string, serviceAccountProjectId?: string}} target
 */
function refusalReason({ expectedProjectId, serviceAccountProjectId }) {
  if (!expectedProjectId) {
    return 'Name the staging project: --project <staging-project-id>.';
  }
  if (expectedProjectId === PRODUCTION_PROJECT_ID || serviceAccountProjectId === PRODUCTION_PROJECT_ID) {
    return `Refused: ${PRODUCTION_PROJECT_ID} is production. This script only resets staging.`;
  }
  if (!serviceAccountProjectId) {
    return 'The service account file has no project_id.';
  }
  if (serviceAccountProjectId !== expectedProjectId) {
    return `The service account is for ${serviceAccountProjectId}, not ${expectedProjectId}.`;
  }
  return null;
}

function parseArgs(argv) {
  const args = { projectId: undefined, commit: false };
  for (let index = 0; index < argv.length; index += 1) {
    if (argv[index] === '--project') {
      args.projectId = argv[index + 1];
      index += 1;
    } else if (argv[index] === '--commit') {
      args.commit = true;
    }
  }
  return args;
}

module.exports = { PRODUCTION_PROJECT_ID, USER_DATA_COLLECTIONS, parseArgs, refusalReason };
