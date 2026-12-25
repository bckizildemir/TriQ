#!/usr/bin/env node

// Dry-run is the default and prints counts only. Pass --write to copy the favorites, or --check to
// fail while the two places disagree. This process refuses to start unless the Firestore emulator
// is set or --project names the target: a real project needs the owner's yes.

const admin = require("firebase-admin");
const { parseArgs } = require("node:util");
const { backfillFavorites, checkFavorites } = require("./favoritesBackfill");

async function main() {
  const { values } = parseArgs({
    options: {
      write: { type: "boolean", default: false },
      check: { type: "boolean", default: false },
      project: { type: "string" },
    },
  });
  if (values.write && values.check) {
    throw new Error("Pass only one of --write or --check.");
  }
  if (!process.env.FIRESTORE_EMULATOR_HOST && !values.project) {
    throw new Error("Refusing to start: set FIRESTORE_EMULATOR_HOST or pass --project. A real project needs the owner's yes.");
  }

  admin.initializeApp(values.project ? { projectId: values.project } : undefined);
  const db = admin.firestore();
  const report = values.check
    ? await checkFavorites({ db })
    : await backfillFavorites({ db, write: values.write });
  for (const [key, value] of Object.entries(report)) {
    console.log(`${key}: ${value}`);
  }
  process.exitCode = report.ok === false ? 1 : 0;
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
