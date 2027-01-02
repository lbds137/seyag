---
id: TASK-674
title: "walk applies a child group's assignments in the single entry world when a redirection or list suffix shifts the span"
status: Done
assignee:
  - seyag-b
created_date: '2027-01-01T16:40:00Z'
updated_date: '2027-01-02T04:54:03Z'
labels:
  - hooks
  - walk
  - worlds
dependencies: []
priority: high
ordinal: 674000
---

The rebind scan correctly identifies these shapes (its `rebinds` contains the name, so the loop-entry bind lands — pinned by the walk probe's for-view rows), but the walk then applies the group's assignment straight-line in the single entry world, overwriting the entry-null before the use is judged:

```sh
V=log; for i in 1 2; do { V=status; } >/dev/null | cat; git $V --hard; V=reset; done
V=log; for i in 1 2; do { V=status; } 2>&1 & git $V --hard; V=reset; done
V=log; for i in 1 2; do { V=status; } > /dev/null | cat; git $V --hard; V=reset; done
V=log; for i in 1 2; do { V=status; } &>/dev/null & git $V --hard; V=reset; done
V=log; for i in 1 2; do V=status && { :; } & git $V --hard; V=reset; done
V=log; for i in 1 2; do V=status && if :; then :; fi & git $V --hard; V=reset; done
V=log; for i in 1 2; do V=status && case : in x) : ;; esac & git $V --hard; V=reset; done
V=log; for i in 1 2; do V=status && for j in a; do :; done & git $V --hard; V=reset; done
V=log; for i in 1 2; do V=status && ( : ) & git $V --hard; V=reset; done
```

Bash runs the redirected piped group in the pipeline's child and the `2>&1 &` group in a background child, so `V=status` never reaches the parent shell: iteration 1 must judge the use at the entry value (unknown → ask). Today the walk collapses to one world and judges `status` — silent pass. Runtime capture on the fixed scan (post TASK-662 round 3): all records `[('V=log','log'), ('for',{'V':None,'i':None}), ('V=status','status'), ('>/dev/null'|'2>&1','status'), ('cat'?,'status'), ('git','status'), ('V=reset','reset'), ('done',None), ('done','reset')]` — the for-record holds the landed bind, the git record the shadow. The forked control (`{ V=status; } | cat`, no redirect) visits cat and git twice (entry world then post-assignment world); these shapes visit once.

This is the sibling of TASK-672 (a braced and-or arm: `{ V=status; } && : &` has the same collapse there); that card covers the arm shape, this one the redirection- and list-suffixed child groups. Fix shape: the walk must fork worlds at a child-marked group the same way it does for an unmarked piped group — the span/world boundary the redirection word (a record of its own) or the intervening `&&` arm creates is what collapses the pair today.

Runtime capture (live bash with the use swapped to `printf`, walk records, scan spy): the compound-and-or arms — `V=status && <compound> &` where the compound is `{ :; }`, `if :; then :; fi`, `case : in x) : ;; esac`, a nested `for`, or `( : )` — all judge `git $V` as a single `status` record with no None-world fork, while bash truth is `log` then `reset` (the `&` backgrounds the whole and-or list, chain head included, so `V=status` never reaches the parent). The control without a compound (`V=status && : &`) forks and produces the None world, so the compound is what shifts the span. Their scan-side half (the compound's frame push dropped the chain-head record from the classifier's and-or list, so `rebinds` came out empty and the entry-null never landed) is TASK-662 round 4's fix; the walk-side collapse is this card's. The spaced-redirect and `&>` variants were captured the same way: judged `status`, bash truth `log`/`reset`, for-view holds the landed bind — the walk collapses them exactly like the glued forms, so the fix must cover all four redirection spellings.

The end-to-end ask rows for these shapes are withheld until this lands (pinning today's silent allow as ok is forbidden); the walk probe's two-view rows for these shapes carry flip markers and their git-view wants flip when this is fixed.

## Implementation Notes

- Fixed in PR #1082: added `_next_after_redirs` in `plugins/seyag/hooks/lib/shell_state.py` (skipping glued, spaced, and spaced fd-dup redirects after `}`), carried enclosing `list_entry` on compound frame 3-tuples, and restored `list_entry` with `_dedup(saved_list + worlds)` so `&` still forks while `||` arms never drop post-compound assignments or loop rebinds.
- Flipped the 10 TASK-674 rows in `tests/shell-state.probe.sh` (leaving TASK-672 `_t662_n8` untouched) and added positive, negative, `||`, `&& &`, and nested-closer probe rows in both `tests/shell-state.probe.sh` and `plugins/seyag/hooks/discard-guard.probe.sh`.
- Model & review metadata: driver `gemini-pro-orchestrator-neon` (resumed on `gemini-helium-high`), worker `gemini-4-neon-high`; review rounds `2` (Round 1 BLOCK on `fb3c4db8` for fail-open `||` arm after closed compound, fixed via union restore).
- Carried lows: shared redirect-skip helper blocked by `shell_quotes.py` line ceiling (3,349/3,350); split `shell_state.py` before next walk growth (near 1,500-line ceiling).
