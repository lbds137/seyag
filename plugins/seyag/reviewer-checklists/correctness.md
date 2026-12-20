# Correctness review checklist

For each finding give, in the Evidence field:
- Path: the numbered steps through the code, each with path:line.
- Trigger and wrong result: what a person or a second request does, and what goes wrong.

Ask of the code:
1. What happens when two requests run at once on the same row, key or file?
2. What happens on restart, in the middle of each multi-step operation?
3. What happens on retry: is the step safe to run twice?
4. What is recorded as done before it is done, and what failure is swallowed without a trace?
5. What is read back differently from how it was written?
6. Which limits, timeouts and sizes are assumed and not enforced?

Where the owner could measure the damage, include the query or command, ready to run.
List separately: "Already tracked (not counted)" and "Smaller observations (not counted)".
