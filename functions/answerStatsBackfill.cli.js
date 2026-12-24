#!/usr/bin/env node

// Dry-run is the default and prints counts only. Pass --write to move questions, or --check
// to fail when a public count below three is left. This process refuses to start unless the
// Firestore emulator is set or --project names the target: a real project needs the owner's yes.

const admin = require("firebase-admin");
const {
  backfillAnswerStats,
  checkPublishedAnswerStats,
  formatCounts,
} = require("./answerStatsBackfill");

const args = process.argv.slice(2);
const write = args.includes("--write");
const check = args.includes("--check");
const projectFlagIndex = args.indexOf("--project");
const projectId = projectFlagIndex >= 0 ? args[projectFlagIndex + 1] : "";

function refuse(message) {
  console.error(message);
  process.exit(1);
}

if (write && check) {
  refuse("Pass only one of --write or --check.");
}

if (!process.env.FIRESTORE_EMULATOR_HOST && !projectId) {
  refuse("Refusing to start: set FIRESTORE_EMULATOR_HOST or pass --project. A real project needs the owner's yes.");
}

if (projectId && projectId.startsWith("-")) {
  refuse("--project needs a project id.");
}

async function main() {
  const app = admin.initializeApp(
    projectId ? { projectId } : undefined
  );
  const db = admin.firestore();
  const resolvedProject = app.options.projectId || process.env.GCLOUD_PROJECT || process.env.GOOGLE_CLOUD_PROJECT || "";
  console.log(`project: ${resolvedProject || "(emulator)"}`);
  console.log(process.env.FIRESTORE_EMULATOR_HOST ? "target: emulator" : "target: named project");

  if (check) {
    const report = await checkPublishedAnswerStats({ db });
    console.log("check");
    console.log(formatCounts(report));
    process.exitCode = report.ok ? 0 : 1;
    return;
  }

  const report = await backfillAnswerStats({ db, write });
  console.log(write ? "write" : "dry-run");
  console.log(formatCounts(report));
  if (!write) {
    console.log("Dry run only. Re-run with --write to move questions.");
  }
}

main().catch((error) => {
  console.error(error && error.message ? error.message : "backfill failed");
  process.exit(1);
});
