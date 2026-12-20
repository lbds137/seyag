# Architecture review checklist

Ask of the code:
1. For each main job (store, send, fetch, parse, check access, schedule): how many places do it?
   Where two or more, how do they differ, and has the difference caused a bug or a task?
2. What was added beside the design instead of into it? Give the date it was added and what it
   sat beside, copied or skipped.
3. Which facts are kept by hand in more than one list (tables, routes, events, settings, keys)?
   Is there a test that fails when one list misses an entry?
4. What only grows (settings, switches, files over the size line (the repository's own file-size ceiling, if it states one), exceptions)? Give the numbers
   then and now.
5. What do the written rules and the map (the repo's rules file and any module map) say that the code no longer does?
6. Is anything over-built for the people who run it? What is good and should be left alone?
7. What will hurt first as it grows?

Add these sections to the findings file:
- "Cases": a table, one row per job done in more than one place: the copies (path:line), how they
  differ, and whether a pattern search would find them.
- "Signals a script could measure": each with how to measure it and today's value.
- "Rows to add to the homes file" (a list of which module owns each job; skip if the repo has none):
  job, home, pattern.
- "Growing, and old but harmless": two lists.
