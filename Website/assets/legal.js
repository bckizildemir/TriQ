// Shows one language of a legal or support page. #tr or #en in the address wins, then the choice made on the
// home page, then the browser language.
(() => {
  const articles = [...document.querySelectorAll("main > article")];
  const links = [...document.querySelectorAll(".languages a")];

  const brand = document.querySelector(".brand");

  // Returns the section the address points at, when it points inside one language.
  const show = () => {
    const target = document.getElementById(location.hash.slice(1));
    const wanted = target?.closest("main > article")?.id;
    const isTurkish = (navigator.language || "").toLowerCase().startsWith("tr");
    let stored = null;
    try { stored = localStorage.getItem("triq-lang"); } catch { /* no storage */ }
    const lang = [wanted, stored].find((id) => articles.some((article) => article.id === id)) || (isTurkish ? "tr" : "en");

    document.documentElement.lang = lang;
    brand.search = lang === "en" ? "?lang=en" : "?lang=tr";
    for (const article of articles) {
      article.hidden = article.id !== lang;
      if (!article.hidden) document.title = article.dataset.title;
    }
    for (const link of links) {
      if (link.hash.slice(1) === lang) link.setAttribute("aria-current", "true");
      else link.removeAttribute("aria-current");
    }
    return target && !articles.includes(target) ? target : null;
  };

  for (const link of links) {
    link.addEventListener("click", () => {
      try { localStorage.setItem("triq-lang", link.hash.slice(1)); } catch { /* no storage */ }
    });
  }

  addEventListener("hashchange", () => {
    const section = show();
    if (section) section.scrollIntoView();
    else scrollTo(0, 0);
  });
  show()?.scrollIntoView();
})();
