async function usernameIdentityFromAuth({ uid, token, getAuthUser }) {
  if (typeof getAuthUser === "function" && typeof uid === "string" && uid.length > 0) {
    try {
      const record = await getAuthUser(uid);
      const providers = Array.isArray(record?.providerData) ? record.providerData : [];
      return {
        email: typeof record?.email === "string" ? record.email.trim() : "",
        isAnonymous: providers.length === 0,
      };
    } catch {
    }
  }

  return {
    email: typeof token?.email === "string" ? token.email.trim() : "",
    isAnonymous: token?.firebase?.sign_in_provider === "anonymous",
  };
}

module.exports = {
  usernameIdentityFromAuth,
};
