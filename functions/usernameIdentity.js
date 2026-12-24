const { HttpsError } = require("firebase-functions/v2/https");

async function usernameIdentityFromAuth({ uid, token, getAuthUser }) {
  if (typeof uid !== "string" || !uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }

  const unavailable = () => new HttpsError("unavailable", "Could not verify this account. Try again.");
  let record;
  try {
    record = await getAuthUser(uid);
  } catch (error) {
    if (error?.code === "auth/user-not-found") {
      throw new HttpsError("unauthenticated", "This account no longer exists.");
    }
    throw unavailable();
  }

  const email = typeof record?.email === "string" ? record.email.trim() : "";
  const providers = record?.providerData;
  if (!Array.isArray(providers)) {
    throw unavailable();
  }
  const isAnonymous = providers.length === 0;
  const provider = token?.firebase?.sign_in_provider;
  const memberToken = token?.email || (provider && provider !== "anonymous");
  if (isAnonymous ? email || memberToken : !email) {
    throw unavailable();
  }

  return { email, isAnonymous };
}

module.exports = { usernameIdentityFromAuth };
