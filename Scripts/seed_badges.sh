#!/bin/bash

# Seeds the badge definitions (TTB/Configuration/BadgeDefinitions.json) into Firestore.
#
# usage: Scripts/seed_badges.sh staging      (prod only after the owner's explicit yes)
#
# Needs `npm install` in Scripts/seed_questions and TRIQ_SERVICE_ACCOUNT_FILE set to the
# project's service account key file.
set -euo pipefail

PROJECT="${1:-}"
case "$PROJECT" in
  staging|prod) ;;
  *) echo "Name the Firebase project: Scripts/seed_badges.sh staging" >&2; exit 2 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
node "$SCRIPT_DIR/seed_questions/seed_badges.js" "$PROJECT"
echo "✨ Badge seeding complete!"
