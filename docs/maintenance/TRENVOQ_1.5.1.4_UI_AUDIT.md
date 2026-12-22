# TRENVOQ AI 1.5.1.4 — UI maintenance audit

Scope: owner-requested maintenance, no model/weights/response logic, no update transport/security, no Android release or model changes. Baseline exact released source `b90093b4a0d9baf1948f8118933c06842e2ff5ea`; owner PC manually installed 1.5.1.3 and its normal update check logged current=remote 1.5.1.3. PC screen-control inventory timed out repeatedly, so no visual inspection of that PC is claimed. Independent synthetic local Godot 4.8 scene probes, no model invoked.

| Finding | Measured baseline | Candidate change |
|---|---|---|
| Narrow settings page overflows | at 420×340: Voice +62px, Autonomy +177px, Updates +125px, Developer +133px beyond the right edge; horizontal scroll disabled | narrow nav 112px, wrap long labels/buttons, flow rows where needed, real horizontal-scroll fallback; tested all eight pages fit at 420×340 |
| Settings search fails for actual controls | Громкость, Скорость речи, Перенаправлений, Ссылок в одном сообщении -> no match | index actual captions; expose only deliberately folded groups; open selected containing fold and highlight original visible label |
| Errors unavailable in compact view | status hidden at width 599 and 420 even after setting error text | compact status line shows same text, tooltip and semantic color, one visible representation |
| Legacy update dialog old product name | old AuroraFox and technical helper text on Windows update surface | visible strings only, no identity/security or update code altered |
| Stale interface test | older dot-cycle and copy-only/footer/icon expectations differ from current accepted UI | test 1–2–3 cycle starting from real request state, current owner PNG, hover footer with Copy/Edit and existing assistant actions |

Local candidate exact same synthetic regression checks: new owner UI regression, message actions, responsive window/caption, composer stop, search, embedded settings back, hover actions. All eight exit 0 (headless, no native screenshots). Windows compile and rendered before/after are separate gates. No publish until reviewed.

Rendered review (first candidate c0cb30a): 38 screenshots from Actions 51159831324 compared at 420×340 and 1440×900. The four overflowing narrow pages and lost status were visibly corrected; search result appeared. Two new candidate regressions were caught by visual review, despite passing automated geometry: narrow nav titles split a word by one letter; wide Files and Projects row buttons became very tall thin strips. Candidate rejected for release. Refine narrow nav icons only when required, keep wide icons, restrict wrapping to checkboxes/full-width buttons, and add explicit wide file-button geometry gate. Also replace two remaining visible AuroraFox labels in account without altering device identity, API routes or stored data. Render additional selected search/fold screenshots.


## Second pass — chat and local storage

Exact visually accepted candidate b19842b7cdc1b5b049be2bfcef6395aee0bc6df6 still had four reproduced defects in a fresh synthetic profile:
- Chat search returned the same conversation ID twice when an attachment and a subsequent message matched.
- Selecting a different saved conversation transferred unsent text and attached files; creating a new chat likewise did not isolate the composer.
- Selecting Delete in the menu deleted immediately and switched to the newest chat even when deleting an inactive conversation.
- Interrupted history replacement (valid temporary JSON, missing committed file) reloaded zero chats. The old save routine deleted the committed file before renaming and ignored failure.

Repairs: one result per chat; in-memory conversation-scoped draft text and attachments, also on new chat, without automatic sending; explicit delete/cancel and retain active nondeleted conversation; no explicit removal before replacement, check write and rename results, recover valid temp when the committed file is missing/unreadable, protect unreadable original if no valid recovery, visible storage error. Forwarding into a destination with an unsent draft is blocked rather than overwriting it. Draft text and attachment state are local to the running session (not new persistent storage). Existing model/inference, update protocol, and user profile identity are unchanged.

Fresh Godot 4.8 second-pass regression reproduces search/switch/delete and interruption and checks restoration, safe write failure and corrupt-file preservation. Existing chat-store no-op, desktop message actions, responsive, composer stop, embedded settings back and prior audit gates remain green. Actual Windows compilation and rendered dialog test are still required before release.


## Third pass — persistent history filter, scroll and narrow help

On the second-pass repair in an isolated profile, additional concrete defects were reproduced: after rename the query field still said "target" but visible search result count changed from one to two; renaming another chat moved the active conversation from scroll offset 250 to 5735; on 420×340 the shortcut help requested 557×247, so overflowed the window. Repair: use the current visible history filter for list refreshes (new chat explicitly clears it), update active title only when necessary instead of repainting history on rename, leave current scroll unchanged on nonactive deletion, and use a wrapping vertically scrollable responsive shortcut help pane with full original text. Third-pass synthetic GUI regression passes. New captures and Windows source gates are required.

Additional test observation: older desktop_violet_smoke aborts on the same welcome-composer resource/focus assertion and Nil draw_center access on both the visually accepted refined candidate and third-pass candidate. It is not accepted as a green test or evidence of a new regression; the narrower current rendered/UI contract gates verify the approved welcome and docked surfaces separately. Nine targeted final headless regressions passed, including both new pass-specific suites; native GUI evidence remains pending.
