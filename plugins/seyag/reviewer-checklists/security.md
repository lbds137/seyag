# Security review checklist

Ask of the code:
1. Who can reach this, signed in or not, and with what role?
2. For each entry point: where is the access check, and does every sibling entry point have the
   same one? Name the one that does not.
3. Where does text or a file from one person reach another person, a prompt, a page, a log or
   a URL?
4. What fails open: when a lookup errors, a setting is unset or a store is down, is the answer
   "allow"?
5. Where do secrets live, travel and get printed? What breaks when one is rotated?
6. What can one person make another person pay for or lose?
7. What do the safe settings for a public deployment depend on, and does anything check them
   at start?

Mark each finding: EXPLOITABLE, EXPLOITABLE WHEN <condition>, or BY DESIGN.
For a public repository, give each finding a neutral title that is safe to file in public.
State plainly that nothing was run, unless something was.
