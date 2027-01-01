---
title: "walk applies a child group's assignments in the single entry world when a redirection or list suffix shifts the span"
state: "To Do"
priority: "high"
assigned: ""
tags: ["hooks", "walk", "worlds"]
created_date: '2027-01-01T16:40:00Z'
updated_date: '2027-01-01T16:40:00Z'
---

The rebind scan correctly identifies these shapes (its `rebinds` contains the name, so the loop-entry bind lands — pinned by the walk probe's for-view rows), but the walk then applies the group's assignment straight-line in the single entry world, overwriting the entry-null before the use is judged:

```sh
V=log; for i in 1 2; do { V=status; } >/dev/null | cat; git $V --hard; V=reset; done
V=log; for i in 1 2; do { V=status; } 2>&1 & git $V --hard; V=reset; done
```

Bash runs the redirected piped group in the pipeline's child and the `2>&1 &` group in a background child, so `V=status` never reaches the parent shell: iteration 1 must judge the use at the entry value (unknown → ask). Today the walk collapses to one world and judges `status` — silent pass. Runtime capture on the fixed scan (post TASK-662 round 3): all records `[('V=log','log'), ('for',{'V':None,'i':None}), ('V=status','status'), ('>/dev/null'|'2>&1','status'), ('cat'?,'status'), ('git','status'), ('V=reset','reset'), ('done',None), ('done','reset')]` — the for-record holds the landed bind, the git record the shadow. The forked control (`{ V=status; } | cat`, no redirect) visits cat and git twice (entry world then post-assignment world); these shapes visit once.

This is the sibling of TASK-672 (a braced and-or arm: `{ V=status; } && : &` has the same collapse there); that card covers the arm shape, this one the redirection- and list-suffixed child groups. Fix shape: the walk must fork worlds at a child-marked group the same way it does for an unmarked piped group — the span/world boundary the redirection word (a record of its own) or the intervening `&&` arm creates is what collapses the pair today.

The end-to-end ask rows for these shapes are withheld until this lands (pinning today's silent allow as ok is forbidden); the walk probe's two-view rows for these shapes carry flip markers and their git-view wants flip when this is fixed.
