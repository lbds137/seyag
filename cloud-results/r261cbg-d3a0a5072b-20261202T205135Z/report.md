# r261cbg-d3a0a5072b-20261202T205135Z — context-block-gate isolated re-run
Verdict: FLAKE (probe race), not a regression. No code changed.
Gates: placement vm/4cpu OK; cloud-gate go week=66% (rc 0); cloud-guard allow (rc 0); setup_rc=0.
Setup: bwrap/pasta/ip/column MISSING then installed; sandbox as cloudtest: bwrap=ok pasta=ok; tun crw-rw-rw-. Probe ran as cloudtest (unprivileged).
Spec path error: tests/context-block-gate.probe.sh does not exist (rc 127); real probe is plugins/seyag/hooks/context-block-gate.probe.sh.
Step 1 (real path): rc=0, 84 ok, 0 FAIL -> cbg.out/cbg.rc.
Extra: 40-run loop: 38 rc=0, 2 rc=1 (runs 2,33), both the same assertion "done marker newer than armed: gate lifted" (loop.txt, loop-fail-2.out).
Cause: Case 9 (probe ~L289) runs arm cleared2 && touch done back to back; ext4 mtime uses coarse kernel clock, same tick -> equal mtimes -> gate's [ DONE -nt ARMED ] (context-block-gate.sh:113) false -> exit 2. Gate header L51-53 already documents this bound; the probe does not guard it.
Unfinished: probe fix (e.g. touch -d '+1 second' or backdate armed in Case 9) is implementation-class, not done here. Full-suite stamp rerun still needed for the release; it can flake ~5% on this case until fixed.
