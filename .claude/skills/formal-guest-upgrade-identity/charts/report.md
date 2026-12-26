# GuestUpgradeIdentity

TLC reached 704 states, more than the chart budget of 500, so the chart draws only the bug paths: 12 states and 15 arrows.

## LostNameIsRemembered breaks
The shortest path has 5 steps:
0. Guest
1. you open the upgrade form: Guest
2. you tap Create account: Guest, saving the username
3. the name is saved: Guest, name saved, linking the email
4. the email links, but the app gets an error: Account, letting the name go
5. the name is let go: Account (upgraded): the upgraded account has no username

## FinishedUpgradeHasItsName breaks
The shortest path has 7 steps:
0. Guest
1. you open the upgrade form: Guest
2. you tap Create account: Guest, saving the username
3. the name is saved: Guest, name saved, linking the email
4. the app sleeps over 10 minutes; someone else takes the name: Guest, name saved, linking the email (name taken by someone else)
5. the email links: Account, finishing the upgrade (name taken by someone else)
6. the sign-in token refreshes: Account, finishing the upgrade (name taken by someone else)
7. confirming the name fails: Account (upgraded): the upgraded account has no username

## HeldNameIsShown breaks
The shortest path has 9 steps:
0. Guest
1. you open the upgrade form: Guest
2. you tap Create account: Guest, saving the username
3. the name is saved, but the app gets an error: Guest, letting the name go
4. letting the name go fails: Guest: the Guest kept the name
5. you tap Create account: Guest, saving the username
6. the name is saved: Guest, name saved, linking the email
7. the email links: Account, finishing the upgrade
8. the app is closed: Account (upgraded)
9. the give-back of an earlier name arrives late: Account (upgraded): the account holds a name its profile does not show

## Rules that hold
TypeOK, NameStaysWithItsHolder, NoOrphanAfterUpgrade, NoOrphanAfterSignUp, ShownNameIsHeld, FailedUpgradeLeavesNoName, LinkOnlyAGuest, OneAccountPerForm, FormCanBeLeft, NoDeadlock
