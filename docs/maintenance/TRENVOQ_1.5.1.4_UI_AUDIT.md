# TRENVOQ AI 1.5.1.4 — UI maintenance audit

Scope: owner-requested maintenance, no model/weights/response logic, no update transport/security, no Android functional changes. Baseline exact released source `b90093b4a0d9baf1948f8118933c06842e2ff5ea`; owner PC manually installed 1.5.1.3 and its normal update check logged current=remote 1.5.1.3. PC screen-control inventory timed out repeatedly, so no visual inspection of that PC is claimed. Independent synthetic local Godot 4.8 scene probes, no model invoked.

| Finding | Measured baseline | Candidate change |
|---|---|---|
| Narrow settings page overflows | at 420×340: Voice +62px, Autonomy +177px, Updates +125px, Developer +133px beyond the right edge; horizontal scroll disabled | narrow nav 112px, wrap long labels/buttons, flow rows where needed, real horizontal-scroll fallback; tested all eight pages fit at 420×340 |
| Settings search fails for actual controls | Громкость, Скорость речи, Перенаправлений, Ссылок в одном сообщении -> no match | index actual captions; expose only deliberately folded groups; open selected containing fold and highlight original visible label |
| Errors unavailable in compact view | status hidden at width 599 and 420 even after setting error text | compact status line shows same text, tooltip and semantic color, one visible representation |
| Legacy update dialog old product name | old AuroraFox and technical helper text on Windows update surface | visible strings only, no identity/security or update code altered |
| Stale interface test | older dot-cycle and copy-only/footer/icon expectations differ from current accepted UI | test 1–2–3 cycle starting from real request state, current owner PNG, hover footer with Copy/Edit and existing assistant actions |

Local candidate exact same synthetic regression checks: new owner UI regression, message actions, responsive window/caption, composer stop, search, embedded settings back, hover actions. All eight exit 0 (headless, no native screenshots). Windows compile and rendered before/after are separate gates. No publish until reviewed.

Rendered review (first candidate c0cb30a): 38 screenshots from Actions 51159831324 compared at 420×340 and 1440×900. The four overflowing narrow pages and lost status were visibly corrected; search result appeared. Two new candidate regressions were caught by visual review, despite passing automated geometry: narrow nav titles split a word by one letter; wide Files and Projects row buttons became very tall thin strips. Candidate rejected for release. Refine narrow nav icons only when required, keep wide icons, restrict wrapping to checkboxes/full-width buttons, and add explicit wide file-button geometry gate. Also replace two remaining visible AuroraFox labels in account without altering device identity, API routes or stored data. Render additional selected search/fold screenshots.
