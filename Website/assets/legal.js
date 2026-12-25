// Shows one language of a legal or support page. #tr or #en in the address wins, then the browser language.
(() => {
  const articles = [...document.querySelectorAll("main > article")];
  const links = [...document.querySelectorAll(".languages a")];

  const show = () => {
    const wanted = location.hash.slice(1);
    const isTurkish = (navigator.language || "").toLowerCase().startsWith("tr");
    const lang = articles.some((article) => article.id === wanted) ? wanted : isTurkish ? "tr" : "en";

    document.documentElement.lang = lang;
    for (const article of articles) {
      article.hidden = article.id !== lang;
      if (!article.hidden) document.title = article.dataset.title;
    }
    for (const link of links) {
      if (link.hash.slice(1) === lang) link.setAttribute("aria-current", "true");
      else link.removeAttribute("aria-current");
    }
  };

  addEventListener("hashchange", () => {
    show();
    scrollTo(0, 0);
  });
  show();
})();
