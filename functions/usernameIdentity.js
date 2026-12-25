const { HttpsError } = require("firebase-functions/v2/https");

async function usernameIdentityFromAuth({ uid, token, getAuthUser }) {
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
  // token can be an hour old: usernameRegistry refuses it when the profile has another e-mail.
  if (signedToken) {
    return { ...signedToken, emailIsFromToken: true };
  }
  const provider = token?.firebase?.sign_in_provider;
  const isGuestToken = !provider || provider === "anonymous";
  if (!member && isGuestToken && Array.isArray(record?.providerData) && record.providerData.length === 0) {
    return { email: "", isAnonymous: true };
  }
  throw new HttpsError("unavailable", "Could not verify this account. Try again.");
}

function memberIdentity(value) {
  const email = typeof value === "string" ? value.trim() : "";
  return email ? { email, isAnonymous: false } : null;
}

module.exports = { usernameIdentityFromAuth };
