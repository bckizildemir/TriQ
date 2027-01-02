// Home page: language switch, the App Store link, and the try-it card stack.
(() => {
  // When the app is on the App Store, put its address here. Every "soon" label becomes the Apple badge.
  const APP_STORE_URL = "";

  const root = document.documentElement;
  const $ = (selector, scope = document) => scope.querySelector(selector);
  const $$ = (selector, scope = document) => [...scope.querySelectorAll(selector)];
  const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");

  const lang = () => (root.dataset.lang === "en" ? 1 : 0); // index into [tr, en]
  const both = (tr, en) => `<span lang="tr">${tr}</span><span lang="en">${en}</span>`;

  const QUESTIONS = [
    {
      q: ["Dışarı çıkmayı keyifli yapan 3 şey nedir?", "What are 3 things that make going out enjoyable?"],
      c: [["iyi bir arkadaş", "temiz hava", "değişebilen bir plan", "geç bir yemek", "müzik", "rahat ayakkabı"], ["good company", "fresh air", "a plan that can change", "a late dinner", "music", "comfy shoes"]],
    },
    {
      q: ["Bugün planının dışına çıkan sürprizler nelerdi?", "What were the surprises that went beyond your plans today?"],
      c: [["kahve", "güneşli bir saat", "güzel bir mesaj", "boş bir saat", "güzel bir şarkı", "boş bir tramvay"], ["coffee", "a sunny hour", "a friendly message", "free time", "a good song", "an empty tram"]],
    },
    {
      q: ["Hatırlamak istediğin 3 şey nedir?", "What are 3 things you want to remember?"],
      c: [["eve yürüyüş", "uzun bir telefon", "yağmur kokusu", "bir fıkra", "manzara", "ilk kahve"], ["the walk home", "a long phone call", "the smell of rain", "a joke", "the view", "the first coffee"]],
    },
    {
      q: ["Bu hafta seni gülümseten 3 şey nedir?", "What are 3 things that made you smile this week?"],
      c: [["komik bir mesaj", "güneşli balkon", "taze ekmek", "güzel bir uyku", "kardeşimin araması", "yeni bir şarkı"], ["a funny text", "a sunny balcony", "fresh bread", "a good nap", "my sibling's call", "a new song"]],
    },
    {
      q: ["Bugünün 3 küçük başarısı nedir?", "What are 3 small wins from today?"],
      c: [["raporu bitirdim", "kısa bir yürüyüş", "nazikçe hayır dedim", "evde yemek yaptım", "o e-postayı yanıtladım", "erken yattım"], ["finished the report", "a short walk", "said no politely", "cooked at home", "answered that email", "went to bed early"]],
    },
    {
      q: ["Geri dönmek isteyeceğin 3 yer neresi?", "What are 3 places you would go back to?"],
      c: [["göl evi", "o küçük kitapçı", "Lizbon", "eski sokağım", "gece pazarı", "dağ yolu"], ["the lake house", "that small bookshop", "Lisbon", "my old street", "the night market", "the mountain trail"]],
    },
    {
      q: ["Gençliğine söyleyeceğin 3 şey nedir?", "What are 3 things you would tell your younger self?"],
      c: [["kendine daha nazik ol", "daha erken başla", "büyükanneni ara", "geçer", "daha çok su iç", "mektuplarını sakla"], ["be kinder to yourself", "start sooner", "call your grandma", "it passes", "drink more water", "keep your letters"]],
    },
  ];
  const PLACEHOLDERS = [["ilk cevabın…", "ikinci seçimin…", "son cevabın…"], ["your first answer…", "your second choice…", "your final answer…"]];
  const ANSWER_LABEL = ["Cevap", "Answer"];

  // --- the card stack: three cards, three saves, then the page opens ---

  const stack = $("#stack");
  const live = $("#live");
  const progress = $("#progress");
  const after = $("#after");
  const savedQuestions = new Set();
  let flip = 1;
  let lastSwap = -1e9;

  const inputs = (card) => $$("input", card);

  // Suggestion i counts as used when an answer says it, in either language.
  const isTaken = (question, i, values) => question.c.some((list, l) => {
    const locale = ["tr", "en"][l];
    const wanted = list[i].toLocaleLowerCase(locale);
    return values.some((value) => value.toLocaleLowerCase(locale) === wanted);
  });

  function syncCard(card) {
    const values = inputs(card).map((input) => input.value.trim());
    const saved = card.dataset.saved === "1";
    const filled = values.filter(Boolean).length;
    $$(".fr", card).forEach((row, i) => row.classList.toggle("full", Boolean(values[i])));
    $(".count", card).textContent = `${filled} / 3`;
    const save = $(".save", card);
    save.disabled = filled < 3 || saved;
    save.innerHTML = saved ? both("Kaydedildi", "Saved") : both("Kaydet", "Save");
    $$(".chips button", card).forEach((chip, i) => {
      chip.disabled = saved || filled === 3 || isTaken(QUESTIONS[card.dataset.qi], i, values);
    });
    $(".wand", card).disabled = saved || filled === 3;
  }

  // Texts that follow the language. Typed answers stay as they are.
  function fillCard(card) {
    const question = QUESTIONS[card.dataset.qi];
    $(".dq", card).textContent = question.q[lang()];
    $(".chips", card).innerHTML = question.c[lang()].map((text) => `<button type="button">${text}</button>`).join("");
    inputs(card).forEach((input, i) => {
      input.placeholder = PLACEHOLDERS[lang()][i];
      input.setAttribute("aria-label", `${ANSWER_LABEL[lang()]} ${i + 1}`);
    });
    syncCard(card);
  }

  function makeCard(qi, place) {
    const card = document.createElement("form");
    card.className = "qc";
    card.noValidate = true;
    card.tabIndex = -1;
    card.dataset.p = place;
    card.dataset.qi = qi;
    card.inert = place !== 0;
    const row = (n) =>
      `<label class="fr"><span class="num" aria-hidden="true">${n}</span><input type="text" name="answer${n}" maxlength="40" autocomplete="off" enterkeyhint="${n === 3 ? "done" : "next"}"></label>`;
    card.innerHTML = `
      <p class="tag">${both("Günün sorusu", "Today's question")}<button type="button" class="shuf">${both("Başka soru", "Another question")}</button></p>
      <h2 class="dq"></h2>
      ${row(1)}${row(2)}${row(3)}
      <div class="chips"></div>
      <div class="actions">
        <button type="button" class="wand"><span aria-hidden="true">✦</span> ${both("Hızlı cevaplar", "Quick answers")}</button>
        <span class="count"></span>
        <button type="submit" class="save"></button>
      </div>
      <p class="demo-note">${both("Bu bir demo: hiçbir şey kaydedilmez ya da gönderilmez. Öneriler hazır metinlerdir.", "This is a demo: nothing is saved or sent. The suggestions are canned text.")}</p>`;
    fillCard(card);
    return card;
  }

  // Not the question that is leaving, one on the stack or one already saved.
  function freshQuestion(leaving) {
    const onStack = $$(".qc:not(.gone)", stack).map((card) => Number(card.dataset.qi));
    const used = new Set([leaving, ...savedQuestions, ...onStack]);
    const start = Math.max(leaving, ...onStack) + 1;
    for (let k = 0; k < QUESTIONS.length; k += 1) {
      const i = (start + k) % QUESTIONS.length;
      if (!used.has(i)) return i;
    }
    return 0;
  }

  // The front card leaves and the others move one place forward. With swap, a new card joins at the back.
  function advance(swap) {
    const top = $('.qc[data-p="0"]', stack);
    if (!top) return;
    // The stagger is for a stack at rest. A second click within 800 ms retargets at once.
    const now = performance.now();
    stack.style.setProperty("--stack-stagger", now - lastSwap < 800 ? "0ms" : "70ms");
    lastSwap = now;
    const hadFocus = top.contains(document.activeElement);
    top.dataset.p = "x";
    top.inert = true;
    flip = -flip;
    top.style.setProperty("--fx", flip > 0 ? "45%" : "-45%");
    top.style.setProperty("--fr", flip > 0 ? "9deg" : "-9deg");
    top.classList.add("gone");
    $$(".qc[data-p]", stack).forEach((card) => {
      const place = Number(card.dataset.p);
      if (place > 0) {
        card.dataset.p = place - 1;
        card.inert = place - 1 !== 0;
      }
    });
    if (swap) {
      const count = $$(".qc:not(.gone)", stack).length;
      const card = makeCard(freshQuestion(Number(top.dataset.qi)), 3);
      stack.appendChild(card);
      void card.offsetWidth; // commit the hidden start state, then drift in at the back
      card.dataset.p = count;
      card.inert = count !== 0;
    }
    const front = $('.qc[data-p="0"]', stack);
    if (front) {
      live.textContent = QUESTIONS[front.dataset.qi].q[lang()];
      if (hadFocus) front.focus({ preventScroll: true });
    }
    setTimeout(() => top.remove(), 900);
  }

  function updateProgress() {
    const n = savedQuestions.size;
    $$(".dots i").forEach((dot, i) => dot.classList.toggle("on", i < n));
    progress.innerHTML = both(`${n} / 3 kaydedildi`, `${n} / 3 saved`);
  }

  let openTimer;

  function save(card) {
    // The Save button turns off and the fields lock, so the focus waits on the card.
    if (card.contains(document.activeElement)) card.focus({ preventScroll: true });
    card.dataset.saved = "1";
    card.classList.add("saved");
    inputs(card).forEach((input) => { input.readOnly = true; });
    savedQuestions.add(Number(card.dataset.qi));
    syncCard(card);
    updateProgress();
    const since = moves;
    if (savedQuestions.size < 3) {
      setTimeout(() => {
        if (card.dataset.p !== "0") return;
        advance(false);
        // On a short screen the next question can start above the window.
        const box = stack.getBoundingClientRect();
        if (box.top < 0 && box.bottom > 0) calmScroll(stack, since);
      }, 520); // a beat to see "Saved"
    } else {
      live.textContent = ["Üç kart da kaydedildi.", "All three cards saved."][lang()];
      openTimer = setTimeout(() => {
        const hadFocus = stack.contains(document.activeElement);
        openRest(since);
        if (hadFocus) $("#done-title").focus({ preventScroll: true });
      }, 700);
    }
  }

  // Counts what the visitor does, so a scroll planned before their last move is dropped.
  let moves = 0;
  // A double click or a second Enter on Save is the same wish, not a new move.
  const repeatsSave = (event) => event.type !== "wheel"
    && (event.type !== "keydown" || event.key === "Enter" || event.key === " ")
    && Boolean(event.target.matches?.(".qc[data-saved]") || event.target.closest?.(".qc[data-saved] .save"));
  ["wheel", "touchstart", "pointerdown", "keydown"].forEach((name) => addEventListener(name, (event) => {
    if (!repeatsSave(event)) moves += 1;
  }, { capture: true, passive: true }));

  // One calm scroll to a section. A newer scroll or any input from the visitor stops it.
  let scrollRun = 0;
  function calmScroll(target, since) {
    if (moves !== since) return;
    if (reduceMotion.matches) {
      target.scrollIntoView({ block: "start" });
      return;
    }
    const id = (scrollRun += 1);
    const from = scrollY;
    const startedAt = performance.now();
    const frame = (now) => {
      if (id !== scrollRun || moves !== since) return;
      const k = Math.min((now - startedAt) / 1000, 1);
      const to = target.getBoundingClientRect().top + scrollY - 8;
      scrollTo({ top: from + (to - from) * (1 - (1 - k) ** 3), behavior: "instant" });
      if (k < 1) requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);
  }

  function openRest(since) {
    after.classList.add("open");
    $("#skip").hidden = true;
    setTimeout(() => calmScroll(after, since), 200);
  }

  [0, 1, 2].forEach((i) => stack.appendChild(makeCard(i, i)));
  updateProgress();

  const frontCard = (node) => {
    const card = node.closest(".qc");
    return card && card.dataset.p === "0" && card.dataset.saved !== "1" ? card : null;
  };

  stack.addEventListener("click", (event) => {
    const button = event.target.closest("button[type='button']");
    const card = button && frontCard(button);
    if (!card) return;
    const hadFocus = button === document.activeElement;
    if (button.classList.contains("shuf")) {
      advance(true);
    } else if (button.closest(".chips")) {
      const empty = inputs(card).find((input) => !input.value.trim());
      if (empty) empty.value = button.textContent;
      syncCard(card);
    } else if (button.classList.contains("wand")) {
      const question = QUESTIONS[card.dataset.qi];
      const values = inputs(card).map((input) => input.value.trim());
      const pool = question.c[lang()].filter((_, i) => !isTaken(question, i, values));
      inputs(card).forEach((input) => { if (!input.value.trim()) input.value = pool.shift(); });
      syncCard(card);
    }
    // A suggestion button turns off once used; keep the focus on the card.
    if (hadFocus && button.disabled) {
      ($(".chips button:not(:disabled)", card) || $(".save:not(:disabled)", card) || card).focus({ preventScroll: true });
    }
  });

  // Save, or Enter in a field: save a full card, else go to the next empty line.
  stack.addEventListener("submit", (event) => {
    event.preventDefault();
    const card = frontCard(event.target);
    if (!card) return;
    const empty = inputs(card).find((input) => !input.value.trim());
    if (empty) empty.focus();
    else save(card);
  });

  // With three fields and a disabled submit button a form does not submit on Enter by itself.
  stack.addEventListener("keydown", (event) => {
    if (event.key !== "Enter" || event.isComposing) return;
    if (event.repeat) { event.preventDefault(); return; } // a held key does one thing
    if (!event.target.matches("input")) return;
    event.preventDefault();
    event.target.form.requestSubmit();
  });

  stack.addEventListener("input", (event) => syncCard(event.target.closest(".qc")));

  // The button goes away, so the focus moves to what it opened.
  $("#skip").addEventListener("click", () => {
    clearTimeout(openTimer); // a third save may be about to scroll here as well
    moves += 1; // also when a screen reader presses it: drop the scroll a save has planned
    openRest(moves);
    $("#done-title").focus({ preventScroll: true });
  });

  // A link to a section inside the closed part opens it.
  const openForHash = () => {
    const target = location.hash && document.getElementById(location.hash.slice(1));
    if (target && after.contains(target)) {
      after.classList.add("open");
      $("#skip").hidden = true;
      target.scrollIntoView();
    }
  };
  addEventListener("hashchange", openForHash);

  // --- the tiles under "That is TriQ" ---

  const toast = $("#toast");
  let toastTimer;
  function showToast(text) {
    toast.textContent = text;
    toast.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toast.classList.remove("show"), 2200);
  }

  const TILE_TOASTS = {
    image: ["Demo: görsel eklendi", "Demo: image added"],
    share: ["Demo: soru bağlantısı kopyalandı", "Demo: question link copied"],
  };
  $$(".tile").forEach((tile) => tile.addEventListener("click", () => {
    const pressed = tile.getAttribute("aria-pressed") !== "true";
    tile.setAttribute("aria-pressed", pressed);
    const text = TILE_TOASTS[tile.dataset.tile];
    if (pressed && text) showToast(text[lang()]);
  }));

  // --- language and store link ---

  function applyLanguage() {
    const code = root.dataset.lang;
    root.lang = code;
    const meta = $("#meta");
    document.title = meta.getAttribute(`data-title-${code}`);
    $('meta[name="description"]').content = meta.getAttribute(`data-description-${code}`);
    ["aria-label", "alt"].forEach((name) => {
      $$(`[data-${name}-tr]`).forEach((node) => node.setAttribute(name, node.getAttribute(`data-${name}-${code}`)));
    });
    $$("[data-legal]").forEach((link) => { link.hash = code === "en" ? "en" : "tr"; });
    $$(".langs button").forEach((button) => button.setAttribute("aria-pressed", button.value === code));
    $$(".qc:not(.gone)", stack).forEach(fillCard);
    if (APP_STORE_URL) {
      $$("[data-store]").forEach((node) => {
        const link = document.createElement("a");
        link.className = "store";
        link.href = APP_STORE_URL;
        link.dataset.store = "";
        const file = code === "tr" ? "tr" : "us";
        const badge = (tone) => `/assets/badges/app-store/app-store-${file}-${tone}.svg`;
        link.innerHTML = `<picture><source media="(prefers-color-scheme: dark)" srcset="${badge("white")}"><img src="${badge("black")}" alt="${["App Store'dan indir", "Download on the App Store"][lang()]}" height="44"></picture>`;
        node.replaceWith(link);
      });
    }
  }

  $$(".langs button").forEach((button) => button.addEventListener("click", () => {
    root.dataset.lang = button.value;
    // ?lang wins over the stored choice on reload, so an address that carries it has to follow the button.
    const url = new URL(location.href);
    if (url.searchParams.has("lang")) {
      url.searchParams.set("lang", button.value);
      history.replaceState(null, "", url);
    }
    try { localStorage.setItem("triq-lang", button.value); } catch { /* the choice lasts for this visit */ }
    applyLanguage();
  }));

  applyLanguage();
  openForHash();
})();
