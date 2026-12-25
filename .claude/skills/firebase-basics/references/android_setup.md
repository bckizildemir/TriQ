# 🛠️ Firebase Android Setup Guide

---
## 📋 Prerequisites
Before running these commands, ensure you are authenticated:
`npx -y firebase-tools@latest login` (or `npx -y firebase-tools@latest login --no-localhost` on remote servers)
---

## 0. Create an Android application
if you haven't already created an android application, create one.

## 1. Use the Firebase Project
This repository uses two projects and no other: `staging`
(`triq-staging-20261217`, the default) and `prod` (`ttbp-9d652`, only after the
user's explicit yes; see `firebase-basics`). Both exist already. NEVER create a
Firebase project. If one is missing, stop and tell the user.
### 2. Register Your Android App
Link your Android app module (package name) to your project. Notice that the display name is passed as a positional argument at the end:
`npx -y firebase-tools@latest apps:create ANDROID '<APP_DISPLAY_NAME>' --package-name '<PACKAGE_NAME>' --project staging`
*Example:*
`npx -y firebase-tools@latest apps:create ANDROID 'MyApplication' --package-name 'com.example.myapplication' --project staging`
### 3. Download `google-services.json`
Fetch the configuration file using the App ID (which is printed in the output of the previous command):
`npx -y firebase-tools@latest apps:sdkconfig ANDROID <APP_ID> --project staging`
*Example output extraction to file:*
` # (Output must be saved as app/google-services.json)`
---
## ✅ Verification Plan
### Manual Verification
Validate that the project was created and registered successfully:
`npx -y firebase-tools@latest projects:list`
`npx -y firebase-tools@latest apps:list --project staging`

---
