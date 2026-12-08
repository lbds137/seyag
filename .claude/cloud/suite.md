Run this repo's full probe suite once on this VM and return its complete output through git. This is a test run: change no repo code. The only files you add are under `@RESULTS@/` (that placeholder is replaced with the run's results directory when this spec is dispatched; if you are reading this file from inside the repo rather than a dispatched prompt, stop and ask the dispatcher for the interpolated copy).

The suite is `bash tests/run-probes.sh -j 0`: every `hooks/*.probe.sh` and `tests/*.probe.sh`, run as the unprivileged user from the setup output, with `SYG_PROBE_REQUIRE_SANDBOX=1` from the env file, so a sandbox probe that can't run, or a Turkish-locale row on a host with no usable `tr_TR`, fails instead of skipping. It takes about 30 minutes serially on a reference host, so it runs in the background and you poll for it.

1. After Step 0, start the suite in one Bash call. Take the `suite as <user>:` line from the setup output and paste its command — the `runuser -u <user> -- bash -c ...` part after the colon — verbatim into this single-quoted heredoc:

   ```bash
   rm -f /tmp/suite.rc /tmp/suite.out
   nohup bash >/dev/null 2>&1 <<'EOF' &
   <runuser command> </dev/null > /tmp/suite.out 2>&1
   rc=$?; echo "rc=$rc" > /tmp/suite.rc.tmp && mv -f /tmp/suite.rc.tmp /tmp/suite.rc
   EOF
   ```

   The `rc=$?` capture and atomic `/tmp/suite.rc` write must run inside the backgrounded shell, so it records the suite's exit code (outside `&` it would record the exit code of `&`, which is always 0), and `</dev/null` keeps the child from reading the heredoc stdin. Because the heredoc delimiter is single-quoted (`<<'EOF'`), the setup's shell-quoted command pastes verbatim with zero quote-nesting hazards. Without a `suite as` line, run as the current user (`id -un`) in the same heredoc shape with `. /tmp/cloud-env.sh && bash tests/run-probes.sh -j 0 </dev/null > /tmp/suite.out 2>&1`, and say in the report which user it ran as.
2. Poll with `timeout 580 bash -c 'until [ -f /tmp/suite.rc ]; do sleep 30; done'; cat /tmp/suite.rc 2>/dev/null`. Make at most 12 such calls. If `/tmp/suite.rc` still does not exist, check liveness with `pgrep -a -f '[r]un-probes.sh'`. The bracket form is required: a pattern without it matches the wrapper shell running the check, so the check would always report the suite as alive. If nothing matched and `/tmp/suite.rc` is absent, the run died: report that, and still do step 4 with whatever exists.
3. Failing probes need no re-run. `run-probes` prints a `FAIL` line per failing probe and shows that probe's output inline, so the output is already in `/tmp/suite.out`. Do not analyse the failures.
4. In ONE Bash call, copy the results: `mkdir -p @RESULTS@; git rev-parse HEAD > @RESULTS@/head.txt; for f in cloud-setup.out suite.out suite.rc; do if [ -f "/tmp/$f" ]; then cp "/tmp/$f" @RESULTS@/; else echo "MISSING: /tmp/$f (that step never ran)" | tee -a @RESULTS@/missing.txt; fi; done; { nproc; free -g; uname -a; } > @RESULTS@/host.txt`. `head.txt` is the tree the suite ran on: the test user's copy is the same commit, because setup copied the checkout.
5. `git add @RESULTS@ && git commit -m "cloud run: suite output"`, then push the scratch branch the run was started on to origin. Push that branch only, never main, and open no PR. The pushed files are the deliverable: the driver reads them from git, not from your report.
6. In the report give: the suite's rc, the user it ran as, the last 5 lines of `/tmp/suite.out` verbatim, the names of the failing probes (the `FAIL` lines), any `SKIP` line from `/tmp/suite.out` verbatim, and the setup lines named in Step 0 item 3. Do not analyse failures.
