# 001 — Calm the variant 4 card-stack motion and make the 3-card flow

- **Status**: DONE (applied in the round 2 commit; stagger is reset to 0 ms for clicks within 800 ms of the last one so rapid clicks retarget at once; feel check still needs a human eye)
- **Commit**: 4624c69
- **Severity**: HIGH (the main interaction of the landing page feels rushed)
- **Category**: Easing & duration, Interruptibility, Purpose
- **Estimated scope**: 1 file (`web-prototype/index.html`), CSS block "V4" + the "variant 4" script block

## Problem

The "Another question" fling in variant 4 is fast and abrupt and the owner asked for calmer, slower, softer motion that is
identical on desktop and at 390 px. All paths are in `web-prototype/index.html`.

```css
/* index.html:242-257 — current */
.v4 .qc { ... transition: transform .35s var(--ease-out), opacity .3s var(--ease-out), box-shadow .3s ease-out; }
.v4 .qc.gone { transform: translate(var(--fx, -60%), -28px) rotate(var(--fr, -14deg)); opacity: 0; z-index: 4; pointer-events: none; transition: transform .28s var(--ease-out), opacity .24s ease-out; }
.v4 .qc > * { transition: opacity .3s var(--ease-out); }
```
```js
/* index.html:621 — current */
setTimeout(() => top.remove(), 360);
```

Also the flow is wrong: one Save on any card opens the rest of the page (`openAfter4()` at index.html:630).

## Target

Tokens (add to `:root` next to `--ease-out`):

```css
--ease-soft: cubic-bezier(.25, .8, .25, 1);   /* gentle ease-out: fast start is softened, long settle */
--stack-move: 720ms;                          /* a card moving one place in the stack */
--stack-fling: 640ms;                         /* the front card leaving */
--stack-fade: 480ms;                          /* opacity of the leaving card and of the contents */
--stack-stagger: 70ms;                        /* delay step per place */
```

Per-position stagger (the delay is read from the DESTINATION state, so it must live on the `[data-p]` rules). Front card
leaves at 0 ms; the card coming forward starts +70 ms; the next +140 ms; the fresh back card +210 ms:

```css
.v4 .qc { transition: transform var(--stack-move) var(--ease-soft), opacity var(--stack-fade) var(--ease-soft), box-shadow var(--stack-fade) ease-out; }
.v4 .qc[data-p="0"] { transition-delay: calc(var(--stack-stagger) * 1); }
.v4 .qc[data-p="1"] { transition-delay: calc(var(--stack-stagger) * 2); }
.v4 .qc[data-p="2"] { transition-delay: calc(var(--stack-stagger) * 3); }
.v4 .qc[data-p="3"] { transition-delay: 0ms; }
.v4 .qc.gone { transform: translate(var(--fx, -45%), -36px) rotate(var(--fr, -9deg)); opacity: 0; transition: transform var(--stack-fling) var(--ease-soft), opacity var(--stack-fade) ease-out; transition-delay: 0ms; }
.v4 .qc > * { transition: opacity var(--stack-fade) var(--ease-soft); }
```

JS: `top.remove()` timeout becomes `900` ms (longest transition 640 ms + nothing waits on it; remove after it has faded).

Saved state: `.qc.saved` scale(.985) over 480 ms, then (cards 1 and 2 of 3) the card leaves with the same `.gone` motion
after 520 ms; the last (third) saved card stays and the page scrolls after 700 ms.

Scroll to the next section: one JS rAF scroll, 1000 ms, easing `cubic-bezier(.22, .6, .2, 1)`-like (use `easeOutCubic`
`1 - (1 - t) ** 3`), cancelled on `wheel`/`touchstart`/`keydown`. `html { scroll-behavior: smooth }` must be bypassed per
frame with `scrollTo({ top, behavior: "instant" })`.

Identical on desktop and 390 px: no `@media` rule may change a duration, delay, easing or the `--fx`/`--fr` values. Only
transform and opacity animate (compositor properties). No `transition: all`.

Reduced motion (`@media (prefers-reduced-motion: reduce)`): all `.v4 .qc` transitions become opacity-only, 200 ms,
`ease-out`, delay 0; no translate/rotate on `.gone`; scroll jumps with `behavior: "auto"`.

## Repo conventions to follow

- Tokens live in `:root` at index.html:28-33 (`--ease-out`, `--ease-in-out`): extend there, do not invent parallel ones.
- Reduced-motion overrides are collected in one block at the end of the `<style>` (index.html:282-291): add the v4 lines there.
- Variants 1 to 3 must not change: every selector you touch starts with `.v4`.

## Steps

1. Add the five tokens to `:root`.
2. Replace the `.v4 .qc` transition, add the four `[data-p]` delay rules, replace `.qc.gone` and `.qc > *` as above.
3. Change `top.remove()` timeout to 900.
4. Replace the Save branch in the stack click handler with the 3-card flow (save marks done, third save scrolls).
5. Add the rAF scroll helper and use it in `openAfter4()`.
6. Update the reduced-motion block.

## Boundaries

- Do NOT touch variants 1 to 3, the `Website/` folder, or push/deploy.
- Do NOT add dependencies.
- If a step does not match the code (drift since 4624c69), STOP and report.

## Verification

- **Mechanical**: open `web-prototype/index.html?v=4` in headless Chrome at 390 px and 1280 px; no console errors; `document.documentElement.scrollWidth <= innerWidth` at 390.
- **Feel check** (needs a human eye): click "Another question" once: the front card drifts away over about 0.6 s, the middle card follows a beat later, then the back card, then the new back card fades in. Click it 4 times fast: cards retarget smoothly, nothing snaps back. DevTools Animations panel at 10%: three transforms start 70 ms apart. Toggle `prefers-reduced-motion`: cards only fade. Compare 390 px with 1280 px: same timing.
- **Done when**: the above holds and a single Save never opens the page; three saves do.
