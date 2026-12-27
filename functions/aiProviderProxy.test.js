const test = require("node:test");
const assert = require("node:assert/strict");

const {
  askAIQuestion,
  generateQuestionPrompt,
  generateQuestionVariations,
  generateTrioQuestionSuggestions,
  parseTrioQuestionSuggestions,
  suggestAIAnswers,
  suggestQuickAnswers,
} = require("./aiProviderProxy");

function successFetch(content, assertions = () => {}) {
  return async (url, options) => {
    assertions(url, options);
    return {
      ok: true,
      status: 200,
      json: async () => ({
        choices: [{ message: { content } }],
      }),
    };
  };
}

function failureFetch(status, payload = { error: { message: "provider failed" } }) {
  return async () => ({
    ok: false,
    status,
    json: async () => payload,
  });
}

const baseOptions = {
  user: { uid: "user-1" },
  provider: "openrouter",
  model: "test-model",
  openRouterApiKey: "or-key",
  groqApiKey: "groq-key",
};

test("askAIQuestion rejects unauthenticated requests", async () => {
  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      user: null,
      data: { question: "Question?", category: "Life" },
      fetchImpl: successFetch("1. A\n2. B\n3. C"),
    }),
    /Authentication is required/
  );
});

test("missing provider secret returns configuration error", async () => {
  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      openRouterApiKey: "",
      data: { question: "Question?", category: "Life" },
      fetchImpl: successFetch("1. A\n2. B\n3. C"),
    }),
    /OPENROUTER_API_KEY is not configured/
  );
});

test("OpenRouter success response normalizes exactly 3 answers", async () => {
  const result = await askAIQuestion({
    ...baseOptions,
    data: { question: "Question?", category: "Life", languageName: "English" },
    fetchImpl: successFetch("1. First answer\n2. Second answer\n3. Third answer", (url, options) => {
      assert.equal(url, "https://openrouter.ai/api/v1/chat/completions");
      assert.equal(options.headers.Authorization, "Bearer or-key");
      assert.equal(JSON.parse(options.body).model, "test-model");
    }),
  });

  assert.deepEqual(result.responses, ["First answer", "Second answer", "Third answer"]);
});

test("Groq success response normalizes answer suggestions", async () => {
  const result = await suggestAIAnswers({
    ...baseOptions,
    provider: "groq",
    data: { question: "Question?", languageName: "English" },
    fetchImpl: successFetch("1. One\n2. Two\n3. Three", (url, options) => {
      assert.equal(url, "https://api.groq.com/openai/v1/chat/completions");
      assert.equal(options.headers.Authorization, "Bearer groq-key");
    }),
  });

  assert.deepEqual(result.responses, ["One", "Two", "Three"]);
});

test("Groq default model is a live model with low reasoning effort", async () => {
  // llama-3.3-70b-versatile was decommissioned by Groq on 2026-08-16 and now returns 404.
  await suggestAIAnswers({
    ...baseOptions,
    provider: "groq",
    model: undefined,
    data: { question: "Question?", languageName: "English" },
    fetchImpl: successFetch("1. One\n2. Two\n3. Three", (url, options) => {
      const body = JSON.parse(options.body);
      assert.equal(body.model, "openai/gpt-oss-120b");
      assert.equal(body.reasoning_effort, "low");
    }),
  });
});

test("non gpt-oss models do not get a reasoning effort", async () => {
  await suggestAIAnswers({
    ...baseOptions,
    data: { question: "Question?", languageName: "English" },
    fetchImpl: successFetch("1. One\n2. Two\n3. Three", (url, options) => {
      assert.equal(JSON.parse(options.body).reasoning_effort, undefined);
    }),
  });
});

test("malformed provider responses return parsing or invalid response errors", async () => {
  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: async () => ({
        ok: true,
        status: 200,
        json: async () => ({ choices: [] }),
      }),
    }),
    /Provider response did not include content/
  );

  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: async () => ({
        ok: true,
        status: 200,
        json: async () => {
          throw new Error("bad json");
        },
      }),
    }),
    /Provider response could not be parsed/
  );
});

test("provider 401, 403, 429, and 5xx errors map correctly", async () => {
  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: failureFetch(401),
    }),
    /AI provider key is invalid/
  );

  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: failureFetch(403, { error: { message: "forbidden: org-123 model gpt-x" } }),
    }),
    (error) => {
      assert.equal(error.code, "permission-denied");
      assert.equal(error.message, "AI provider request failed.");
      return true;
    }
  );

  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: failureFetch(429),
    }),
    /rate limit/
  );

  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: failureFetch(500),
    }),
    /server error/
  );
});

test("exact-count contract is preserved for 3-answer flows", async () => {
  await assert.rejects(
    () => askAIQuestion({
      ...baseOptions,
      data: { question: "Question?", category: "Life" },
      fetchImpl: successFetch("1. Only one\n2. Only two"),
    }),
    /expected number/
  );
});

test("the AI hears the app's real name in both languages", async () => {
  const sent = [];
  const capture = (content) => successFetch(content, (url, options) => sent.push(options.body + options.headers["X-Title"]));

  for (const languageName of ["English", "Turkish"]) {
    await generateQuestionPrompt({
      ...baseOptions,
      data: { idea: "movies", category: "Entertainment", languageName },
      fetchImpl: capture("What are your top 3 comfort movies?"),
    });
    await generateTrioQuestionSuggestions({
      ...baseOptions,
      data: { topic: "movies", count: 1, availableCategoryIds: ["Daily"], excluding: [], languageName },
      fetchImpl: capture(JSON.stringify({ suggestions: ["Which 3 films?"], suggestedCategoryId: "Daily" })),
    });
  }

  assert.equal(sent.length, 4);
  for (const request of sent) {
    assert.match(request, /TriQ/);
    assert.doesNotMatch(request, /TTB/);
  }
});

test("quick answers, prompt generation, and variations normalize payloads", async () => {
  const quick = await suggestQuickAnswers({
    ...baseOptions,
    data: { question: "Question?", category: "Life", excluding: ["Coffee"], limit: 2, languageName: "English" },
    fetchImpl: successFetch("1. Tea\n2. Walk"),
  });
  assert.deepEqual(quick.responses, ["Tea", "Walk"]);

  const prompt = await generateQuestionPrompt({
    ...baseOptions,
    data: { idea: "movies", category: "Entertainment", languageName: "English" },
    fetchImpl: successFetch('"What are your top 3 comfort movies?"'),
  });
  assert.equal(prompt.question, "What are your top 3 comfort movies?");

  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "movies", count: 2, languageName: "English" },
    fetchImpl: successFetch("1. What are your top 3 comfort movies?\n2. Which 3 movie scenes do you replay most?"),
  });
  assert.deepEqual(variations.variations, [
    "What are your top 3 comfort movies?",
    "Which 3 movie scenes do you replay most?",
  ]);
});

test("question variations tolerate Markdown, quotes, bullets, and colon numbering", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "selam", count: 3, languageName: "Turkish" },
    fetchImpl: successFetch([
      '- 1: **"Selam verirken en çok kullandığın 3 ifade neler?"**',
      "* 2) 'Yeni tanıştığın birine soracağın 3 sıcak soru ne?'",
      "• 3- `Gün içinde seni gülümseten 3 selamlaşma anı hangileri?`.",
    ].join("\n")),
  });

  assert.deepEqual(variations.variations, [
    "Selam verirken en çok kullandığın 3 ifade neler?",
    "Yeni tanıştığın birine soracağın 3 sıcak soru ne?",
    "Gün içinde seni gülümseten 3 selamlaşma anı hangileri?",
  ]);
});

test("question variations tolerate single-line numbered output", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "travel", count: 3, languageName: "English" },
    fetchImpl: successFetch(
      "1. What are your top 3 city breaks? 2. Which 3 trips changed your perspective? 3. What 3 travel moments do you still talk about?"
    ),
  });

  assert.deepEqual(variations.variations, [
    "What are your top 3 city breaks?",
    "Which 3 trips changed your perspective?",
    "What 3 travel moments do you still talk about?",
  ]);
});

test("question variations ignore intro text before numbered output", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "coffee", count: 3, languageName: "English" },
    fetchImpl: successFetch(
      "Here are three options:\n1. What are your top 3 coffee orders? 2. Which 3 cafes feel like home? 3. What 3 coffee moments do you remember most?"
    ),
  });

  assert.deepEqual(variations.variations, [
    "What are your top 3 coffee orders?",
    "Which 3 cafes feel like home?",
    "What 3 coffee moments do you remember most?",
  ]);
});

test("question variations tolerate JSON array output", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "selam", count: 3, languageName: "Turkish" },
    fetchImpl: successFetch(JSON.stringify([
      "Selam verirken en çok kullandığın 3 ifade neler?",
      "Yeni tanıştığın birine soracağın 3 sıcak soru ne?",
      "Gün içinde seni gülümseten 3 selamlaşma anı hangileri?",
    ])),
  });

  assert.deepEqual(variations.variations, [
    "Selam verirken en çok kullandığın 3 ifade neler?",
    "Yeni tanıştığın birine soracağın 3 sıcak soru ne?",
    "Gün içinde seni gülümseten 3 selamlaşma anı hangileri?",
  ]);
});

test("question variations tolerate fenced JSON object output", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "movies", count: 2, languageName: "English" },
    fetchImpl: successFetch([
      "```json",
      JSON.stringify({
        variations: [
          "What are your top 3 comfort movies?",
          "Which 3 movie scenes do you replay most?",
        ],
      }),
      "```",
    ].join("\n")),
  });

  assert.deepEqual(variations.variations, [
    "What are your top 3 comfort movies?",
    "Which 3 movie scenes do you replay most?",
  ]);
});

test("question variations lenient pass appends question mark when line omits it", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "lotr", count: 3, languageName: "English" },
    fetchImpl: successFetch(
      [
        "1. What are your top three friendships in Lord of the Rings?",
        "2. Which three locations from Middle-earth would you most want to visit",
        "3. What three scenes do you never skip on a rewatch?",
      ].join("\n")
    ),
  });

  assert.equal(variations.variations.length, 3);
  assert.ok(variations.variations.every((v) => v.endsWith("?")));
  assert.ok(variations.variations.some((v) => v.includes("Middle-earth")));
});

test("question variations lenient pass fills when no line contains a question mark", async () => {
  const variations = await generateQuestionVariations({
    ...baseOptions,
    data: { topic: "travel", count: 3, languageName: "English" },
    fetchImpl: successFetch(
      [
        "1. What are your top three city breaks for a long weekend",
        "2. Which three trips changed your perspective on travel completely",
        "3. What three travel moments do you still tell stories about today",
      ].join("\n")
    ),
  });

  assert.equal(variations.variations.length, 3);
  assert.ok(variations.variations.every((v) => v.endsWith("?")));
});

test("question variations rejects garbage with no usable questions", async () => {
  await assert.rejects(
    () =>
      generateQuestionVariations({
        ...baseOptions,
        data: { topic: "x", count: 3, languageName: "English" },
        fetchImpl: successFetch("nope"),
      }),
    /did not include enough variations/
  );
});

test("trio suggestions return normalized questions and valid category", async () => {
  const result = await generateTrioQuestionSuggestions({
    ...baseOptions,
    data: {
      topic: "comfort foods",
      count: 3,
      availableCategoryIds: ["Daily", "Personal", "Relationships"],
      excluding: ["What are your top 3 soups?"],
      languageName: "English",
    },
    fetchImpl: successFetch(
      JSON.stringify({
        suggestions: [
          "Which 3 comfort foods feel like home?",
          "What are your 3 favorite rainy-day meals?",
          "Which 3 snacks always improve your mood?",
        ],
        suggestedCategoryId: "Personal",
      }),
      (_url, options) => {
        const prompt = JSON.parse(options.body).messages[0].content;
        assert.match(prompt, /comfort foods/);
        assert.match(prompt, /Daily, Personal, Relationships/);
        assert.match(prompt, /What are your top 3 soups/);
      }
    ),
  });

  assert.deepEqual(result, {
    suggestions: [
      "Which 3 comfort foods feel like home?",
      "What are your 3 favorite rainy-day meals?",
      "Which 3 snacks always improve your mood?",
    ],
    suggestedCategoryId: "Personal",
  });
});

test("trio suggestions fall back to first category for unknown provider category", () => {
  const result = parseTrioQuestionSuggestions(
    JSON.stringify({
      suggestions: [
        "Which 3 places feel calmest to you?",
        "What are your 3 favorite quiet routines?",
        "Which 3 moments help you reset?",
      ],
      suggestedCategoryId: "Unknown",
    }),
    3,
    ["Daily", "Personal"]
  );

  assert.equal(result.suggestedCategoryId, "Daily");
});

test("trio suggestions tolerate numbered output without category", async () => {
  const result = await generateTrioQuestionSuggestions({
    ...baseOptions,
    data: {
      topic: "travel memories",
      count: 3,
      availableCategoryIds: ["Daily", "Personal", "Goals"],
      languageName: "English",
    },
    fetchImpl: successFetch(
      "1. What are your top 3 travel memories?\n2. Which 3 trips changed your perspective?\n3. What 3 places would you revisit?"
    ),
  });

  assert.deepEqual(result.suggestions, [
    "What are your top 3 travel memories?",
    "Which 3 trips changed your perspective?",
    "What 3 places would you revisit?",
  ]);
  assert.equal(result.suggestedCategoryId, "Daily");
});

// The fake provider (docs/adr/0014): every AI call parses its text, with no network and no key.
const fakeOptions = {
  user: { uid: "user-1" },
  provider: "fake",
  projectId: "triq-staging-20261217",
  fetchImpl: async () => {
    throw new Error("the fake provider must not call the network");
  },
};

test("fake provider answers every AI call through the real parsers", async () => {
  const asked = await askAIQuestion({ ...fakeOptions, data: { question: "Question?", category: "Life" } });
  assert.equal(asked.responses.length, 3);

  const suggested = await suggestAIAnswers({ ...fakeOptions, data: { question: "Question?" } });
  assert.equal(suggested.responses.length, 3);

  const quick = await suggestQuickAnswers({
    ...fakeOptions,
    data: { question: "Question?", category: "Life", limit: 5 },
  });
  assert.equal(quick.responses.length, 5);

  const drafted = await generateQuestionPrompt({ ...fakeOptions, data: { idea: "travel", category: "Life" } });
  assert.match(drafted.question, /\?$/);

  const variations = await generateQuestionVariations({ ...fakeOptions, data: { topic: "travel", count: 4 } });
  assert.equal(variations.variations.length, 4);

  const trio = await generateTrioQuestionSuggestions({
    ...fakeOptions,
    data: { topic: "travel", count: 3, availableCategoryIds: ["Daily", "Goals"] },
  });
  assert.equal(trio.suggestions.length, 3);
  assert.equal(trio.suggestedCategoryId, "Daily");
});

test("fake provider gives the same text for the same input", async () => {
  const data = { question: "Same?", category: "Life" };
  const first = await askAIQuestion({ ...fakeOptions, data });
  const second = await askAIQuestion({ ...fakeOptions, data });
  assert.deepEqual(first, second);
});

test("fake provider refuses the production project", async () => {
  await assert.rejects(
    () => askAIQuestion({
      ...fakeOptions,
      projectId: "ttbp-9d652",
      data: { question: "Question?", category: "Life" },
    }),
    (error) => error.code === "failed-precondition" && error.details?.reason === "configuration"
  );
});

test("staging uses the provider configured in AI_PROVIDER", async (t) => {
  const previousProvider = process.env.AI_PROVIDER;
  t.after(() => {
    if (previousProvider === undefined) delete process.env.AI_PROVIDER;
    else process.env.AI_PROVIDER = previousProvider;
  });
  const data = { question: "Question?", category: "Life" };
  for (const [provider, url, authorization] of [
    ["groq", "https://api.groq.com/openai/v1/chat/completions", "Bearer groq-key"],
    ["openrouter", "https://openrouter.ai/api/v1/chat/completions", "Bearer or-key"],
  ]) {
    process.env.AI_PROVIDER = provider;
    let calls = 0;
    const result = await askAIQuestion({
      ...baseOptions,
      provider: undefined,
      projectId: "triq-staging-20261217",
      data,
      fetchImpl: successFetch("1. First\n2. Second\n3. Third", (actualUrl, options) => {
        calls += 1;
        assert.equal(actualUrl, url);
        assert.equal(options.headers.Authorization, authorization);
      }),
    });
    assert.equal(calls, 1);
    assert.deepEqual(result.responses, ["First", "Second", "Third"]);
  }
});

test("a missing provider key has the same configuration error on staging and production", async () => {
  for (const projectId of ["triq-staging-20261217", "ttbp-9d652"]) {
    await assert.rejects(
      () => askAIQuestion({
        ...baseOptions,
        projectId,
        openRouterApiKey: "",
        data: { question: "Question?", category: "Life" },
        fetchImpl: async () => assert.fail("missing key must prevent a fetch"),
      }),
      { code: "failed-precondition", message: "OPENROUTER_API_KEY is not configured.", details: { reason: "configuration" } }
    );
  }
});
