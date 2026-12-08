---
paths:
  - "Tests/**"
  - "TTBUITests/**"
---

# Testing

- `Tests/` mixes Swift Testing and XCTest (match the file you are editing); every UI test in `TTBUITests/` is XCTest. (enforced by `ttb_ui_tests_stay_xctest`) `Tests/Support/` holds shared fakes and mocks, not test cases.
- Name test files `*Tests.swift`. (enforced by `Scripts/guard.sh` check 3) Name XCTest methods `test...`; name Swift Testing functions with `@Test` and a descriptive camelCase name, no `test` prefix (`@Test func raisedFlagPresentsTheSheetOnce()`). (enforced by `ttb_swift_testing_no_test_prefix`)
- Add/extend tests for model serialization, Firestore mapping, async flows, and edge cases (auth state changes, empty data, invalid input).
