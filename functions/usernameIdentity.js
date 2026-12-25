const { HttpsError } = require("firebase-functions/v2/https");

async function usernameIdentityFromAuth({ uid, token, getAuthUser, getStoredEmail }) {
  if (typeof uid !== "string" || !uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }

  const signedToken = memberIdentity(token?.email);
  let record;
  try {
    record = await getAuthUser(uid);
  } catch (error) {
    if (error?.code === "auth/user-not-found") {
      throw new HttpsError("unauthenticated", "This account no longer exists.");
    }
  }

  const member = memberIdentity(record?.email);
  if (member && Array.isArray(record.providerData) && record.providerData.length > 0) {
    return member;
  }
  // Auth could not be read, or its record is behind a sign-up or upgrade. Firebase signed the
  // token, so its e-mail was proven, and the app deletes a new account when this call fails. A
  // token can be an hour old, so it must not replace a different e-mail the profile already has.
  if (signedToken && await storedEmailAllows(signedToken.email, uid, getStoredEmail)) {
    return signedToken;
  }
  const provider = token?.firebase?.sign_in_provider;
  const isGuestToken = !provider || provider === "anonymous";
  if (!member && isGuestToken && Array.isArray(record?.providerData) && record.providerData.length === 0) {
    return { email: "", isAnonymous: true };
  }
  throw new HttpsError("unavailable", "Could not verify this account. Try again.");
}

async function storedEmailAllows(tokenEmail, uid, getStoredEmail) {
  try {
    const stored = memberIdentity(await getStoredEmail(uid));
    return !stored || stored.email.toLowerCase() === tokenEmail.toLowerCase();
  } catch {
    return false;
  }
}

function memberIdentity(value) {
  const email = typeof value === "string" ? value.trim() : "";
  return email ? { email, isAnonymous: false } : null;
}

module.exports = { usernameIdentityFromAuth };
