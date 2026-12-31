#!/bin/bash
# tests/claude-role-json.probe.sh — claude-role --json reads every role file in one pass.
#   1. Its output, stderr and exit code on a directory of awkward role files match the text recorded
#      from the per-file version it replaced (syncedAt left out).
#   2. The number of processes it starts does not depend on the number of files, marked or not.
#      A failing awk or jq, or a read that fails part-way, never passes for a whole document; a NUL byte is dropped.
#   3. --size --all prints the per-file size line for every role --list names, one line each, from a
#      fixed number of processes; the hook's output measures the same N; its refusals name the clash.
CR_TMP_NAME=claude-role-json
# shellcheck source=tests/claude-role-fixture.sh
source "$(dirname "$0")/claude-role-fixture.sh"

# --- 1. Same output as the per-file version ---------------------------------------------------------
printf -- '---\r\nmetadata:\r\n  role: "Crlf role"\r\n  syg_role: true\r\n  status: "one\\ntwo"\r\n  updated: 2026-12-01 10:00\r\n---\r\n\r\n## Next\r\n\r\n- first\r\n- second\r\n\r\n## Needs Owner\r\n- Read it — unblocks the merge (added 2026-12-01)\r\n' > "$roles/a-crlf.md"
cat > "$roles/b-fence.md" <<'EOF'
---
role: Fence role
syg_role: true
---
## Next
```text
## Needs Owner
- not an item
```
- after the fence
~~~
## Next
~~~
## Next steps
- another section
## Needs Owner  
- real need (due 2026-12-05) (added 2026-12-02)
```
- fenced need
```
- (none)
## Next
- a second Next section
## In Person
- Plug it in
## Needs Owner
- need from the second section
EOF
cat > "$roles/c-quotes.md" <<'EOF'
---
role: 'It''s quoted'
role: "a later role line loses"
syg_role: true
syg_role: false
status: "tab\there, quote \", slash \/, backslash \\n, other \q\n\n"
holds:
holds: "a later value loses to the first empty one"
privacy: "one\ntwo\tthree"
route: "r\n"
status_at: 2026-12-02 11:00
updated: "2026-12-02 11:01"
---
## Needs Owner
- — unblocks only
- Bare
- Ask Dana —
- unblocks unblocks — unblocks unblocks the thing (added 2026-12-01) (added 2026-12-03)
- Bad date (added 2026-13-01)
- C:\path "quoted"	tab
- nothing open
* star bullet
  - indented bullet
## In Person
- Reboot — unblocks the update (due 2026-12-09)
EOF
printf -- '---\nrole: "Bytes"\nsyg_role: true\nstatus: "caf\303\251 \342\200\224 \033[0m \177"\nholds: bare \377 byte\n---\n## Next\n\n- raw \377 byte \001 end\n\n\n' > "$roles/d-bytes.md"
printf -- '---\nrole: "No items"\nsyg_role: true\n---' > "$roles/e-noitems.md"
printf -- '---\nrole: "Never closed"\nsyg_role: true\nstatus: "read to the end"\n## Needs Owner\n- not a section\nholds: "in the body"\n' > "$roles/f-unclosed.md"
printf -- '---\nrole: "Unmarked"\n---\n## Next\n- x\n' > "$roles/g-unmarked.md"
printf -- '---\nrole: "Quoted marker"\nsyg_role: "true"\n---\n' > "$roles/h-quoted-marker.md"
printf -- '---\nrole: ""\nsyg_role: true\n---\n## Next\n- x\n' > "$roles/i-empty-role.md"
: > "$roles/j-empty-file.md"
printf -- '# Notes\n## Next\n- x\n' > "$roles/k-no-frontmatter.md"
ln -s "$home/no-such-target" "$roles/l-dangling.md"
mkdir "$roles/m-folder.md"
printf -- '---\nrole: "Copy"\nsyg_role: true\n---\n' > "$roles/n-handoff-archive-2026-01-01.md"
printf -- '---\nrole: "Equals"\nsyg_role: true\n---\n## Next\n- last file\n' > "$roles/o=equals.md"

want_out=$(cat <<'EOF'
{
  "roles": [
    {
      "role": "Crlf role",
      "file": "a-crlf.md",
      "status": "one\ntwo",
      "holds": "",
      "updated": "2026-12-01 10:00",
      "status_at": "",
      "privacy": "",
      "route": "",
      "next": "- first\n- second",
      "deck": [],
      "needs": [
        {
          "what": "Read it",
          "unblocks": "unblocks the merge",
          "added": "2026-12-01",
          "due": ""
        }
      ]
    },
    {
      "role": "Fence role",
      "file": "b-fence.md",
      "status": "",
      "holds": "",
      "updated": "",
      "status_at": "",
      "privacy": "",
      "route": "",
      "next": "```text\n## Needs Owner\n- not an item\n```\n- after the fence\n~~~\n## Next\n~~~\n- a second Next section",
      "deck": [
        {
          "what": "Plug it in",
          "unblocks": "",
          "added": ""
        }
      ],
      "needs": [
        {
          "what": "real need",
          "unblocks": "",
          "added": "2026-12-02",
          "due": "2026-12-05"
        },
        {
          "what": "need from the second section",
          "unblocks": "",
          "added": "",
          "due": ""
        }
      ]
    },
    {
      "role": "It's quoted",
      "file": "c-quotes.md",
      "status": "tab\there, quote \", slash /, backslash \\n, other \\q",
      "holds": "",
      "updated": "2026-12-02 11:01",
      "status_at": "2026-12-02 11:00",
      "privacy": "one two three",
      "route": "r",
      "next": "",
      "deck": [
        {
          "what": "Reboot",
          "unblocks": "unblocks the update",
          "added": "",
          "due": "2026-12-09"
        }
      ],
      "needs": [
        {
          "what": "",
          "unblocks": "unblocks only",
          "added": "",
          "due": ""
        },
        {
          "what": "Bare",
          "unblocks": "",
          "added": "",
          "due": ""
        },
        {
          "what": "Ask Dana",
          "unblocks": "",
          "added": "",
          "due": ""
        },
        {
          "what": "unblocks unblocks",
          "unblocks": "unblocks the thing",
          "added": "2026-12-03",
          "due": ""
        },
        {
          "what": "Bad date (added 2026-13-01)",
          "unblocks": "",
          "added": "",
          "due": ""
        },
        {
          "what": "C:\\path \"quoted\"\ttab",
          "unblocks": "",
          "added": "",
          "due": ""
        }
      ]
    },
    {
      "role": "Bytes",
      "file": "d-bytes.md",
      "status": "café — \u001b[0m \u007f",
      "holds": "bare � byte",
      "updated": "",
      "status_at": "",
      "privacy": "",
      "route": "",
      "next": "- raw � byte \u0001 end",
      "deck": [],
      "needs": []
    },
    {
      "role": "No items",
      "file": "e-noitems.md",
      "status": "",
      "holds": "",
      "updated": "",
      "status_at": "",
      "privacy": "",
      "route": "",
      "next": "",
      "deck": [],
      "needs": []
    },
    {
      "role": "Never closed",
      "file": "f-unclosed.md",
      "status": "read to the end",
      "holds": "in the body",
      "updated": "",
      "status_at": "",
      "privacy": "",
      "route": "",
      "next": "",
      "deck": [],
      "needs": []
    },
    {
      "role": "Equals",
      "file": "o=equals.md",
      "status": "",
      "holds": "",
      "updated": "",
      "status_at": "",
      "privacy": "",
      "route": "",
      "next": "- last file",
      "deck": [],
      "needs": []
    }
  ]
}
EOF
)
want_err="claude-role: skipping $roles/l-dangling.md: not a readable file
claude-role: skipping $roles/m-folder.md: not a readable file
claude-role: 4 files skipped: no syg_role marker (claude-role --migrate --dry-run)"
# gawk in a UTF-8 locale warns about the invalid byte; how often is not part of the contract.
# LANGUAGE=C keeps that warning in English for the filter below and leaves the character set alone.
got_out=$(LANGUAGE=C "$CR" --json 2>"$home/err"); rc=$?
got_err=$(grep -v "warning: Invalid multibyte data" "$home/err")
[ "$(grep -c '^  "syncedAt": "[0-9-]* [0-9:]*",$' <<< "$got_out")" = 1 ] \
  && ok "--json: one syncedAt line" || bad "--json syncedAt: $(sed -n 1,3p <<< "$got_out")"
got_out=$(grep -v '^  "syncedAt": ' <<< "$got_out")
if [ "$rc" = 0 ] && [ "$got_out" = "$want_out" ]; then
    ok "--json: awkward role files print the recorded document"
else
    bad "--json document (rc $rc): $(diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out"))"
fi
[ "$got_err" = "$want_err" ] && ok "--json: unreadable files are named in order, then the skip count" \
  || bad "--json stderr: $(diff <(printf '%s\n' "$want_err") <(printf '%s\n' "$got_err"))"

# The two section settings may name one heading, or Next itself: each list is read on its own.
one="$home/one-heading"; mkdir -p "$one"
printf -- '---\nrole: "Shared"\nsyg_role: true\n---\n## Next\n- both (added 2026-12-01)\n' > "$one/s.md"
got=$(SYG_ROLE_DIR="$one" SYG_NEEDS_OWNER_SECTION=Next SYG_IN_PERSON_SECTION=Next "$CR" --json | jq -c '.roles[0] | [.next, .deck[0].what, .needs[0].what]')
[ "$got" = '["- both (added 2026-12-01)","both","both"]' ] \
  && ok "--json: one heading can serve next, deck and needs at once" || bad "--json shared heading: $got"

# --- 2. The process count does not grow with the files ----------------------------------------------
# A shim first on PATH logs each start of the tools the per-file version ran.
shim="$home/shim-bin"; mkdir -p "$shim"
log="$home/exec.log"
for tool in awk cat sed jq date basename dirname grep tr python3; do
    real=$(command -v "$tool")
    printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$tool" "$log" "$real" > "$shim/$tool"
    chmod +x "$shim/$tool"
done
grow="$home/grow"; mkdir -p "$grow"
add_files() {   # FROM TO: marked files with a Next section and items, and as many unmarked ones
    local i
    for i in $(seq "$1" "$2"); do
        printf -- '---\nrole: "Role %s"\nsyg_role: true\n---\n## Next\n- n\n## Needs Owner\n- a — b (added 2026-12-01)\n## In Person\n- c\n' "$i" > "$grow/m$i.md"
        printf -- '# Notes %s\n' "$i" > "$grow/u$i.md"
    done
}
count_run() {   # VERB... -- COUNT_CMD...: sets n_roles (COUNT_CMD's count of the verb's stdout) and n_procs
    local -a verb=() counter=()
    while [ "$1" != -- ]; do verb+=("$1"); shift; done
    shift; counter=("$@")
    : > "$log"
    n_roles=$(SYG_ROLE_DIR="$grow" PATH="$shim:$PATH" "$CR" "${verb[@]}" 2>/dev/null | "${counter[@]}")
    n_procs=$(sort "$log" | uniq -c | awk '{ printf "%s%s=%s", (NR > 1 ? " " : ""), $2, $1 }')
}
add_files 1 2; count_run --json -- "$(command -v jq)" '.roles | length'; roles1=$n_roles; procs1=$n_procs
add_files 3 9; count_run --json -- "$(command -v jq)" '.roles | length'; roles2=$n_roles; procs2=$n_procs
[ "$roles1" = 2 ] && [ "$roles2" = 9 ] && [ -n "$procs1" ] && [ "$procs1" = "$procs2" ] \
  && ok "--json: 2 and 9 roles start the same processes" \
  || bad "--json processes: $roles1 roles: $procs1; $roles2 roles: $procs2"

# An awk that fails is an error, never a document with no roles (a reader would take that for "no roles").
mkdir -p "$home/badawk"; printf '#!/bin/sh\nexit 2\n' > "$home/badawk/awk"; chmod +x "$home/badawk/awk"
bad_out=$(SYG_ROLE_DIR="$roles" PATH="$home/badawk:$PATH" "$CR" --json 2>/dev/null); bad_rc=$?
[ "$bad_rc" = 1 ] && [ -z "$bad_out" ] \
  && ok "--json: a failing awk exits 1 and prints no document" \
  || bad "--json failing awk: rc=$bad_rc out=[$bad_out]"

# The shell's own skip lines (for unreadable entries) would precede the message, so these rows use a directory
# with one readable role: the exact stderr is the message alone.
badawk_roles="$home/badawk-roles"; mkdir -p "$badawk_roles"
printf -- '---\nrole: "One"\nsyg_role: true\n---\n## Next\n- x\n' > "$badawk_roles/one.md"
bad_all_out=$(SYG_ROLE_DIR="$badawk_roles" PATH="$home/badawk:$PATH" "$CR" --size --all 2>"$home/bad-all.err"); bad_all_rc=$?
bad_all_err=$(cat "$home/bad-all.err")
[ "$bad_all_rc" = 1 ] && [ -z "$bad_all_out" ] && [ "$bad_all_err" = 'claude-role --size --all: awk failed, so the list is not complete' ] \
  && ok "--size --all: a failing awk exits 1 with a message" \
  || bad "--size --all failing awk: rc=$bad_all_rc out=[$bad_all_out] err=[$bad_all_err]"

bad_list_out=$(SYG_ROLE_DIR="$badawk_roles" PATH="$home/badawk:$PATH" "$CR" --list 2>"$home/bad-list.err"); bad_list_rc=$?
bad_list_err=$(cat "$home/bad-list.err")
[ "$bad_list_rc" = 1 ] && [ -z "$bad_list_out" ] && [ "$bad_list_err" = 'claude-role --list: awk failed, so the list is not complete' ] \
  && ok "--list: a failing awk exits 1 with a message" \
  || bad "--list failing awk: rc=$bad_list_rc out=[$bad_list_out] err=[$bad_list_err]"

# A jq that fails is an error too: exit 1 with a message, never an empty document with exit 0.
mkdir -p "$home/badjq"; printf '#!/bin/sh\nexit 5\n' > "$home/badjq/jq"; chmod +x "$home/badjq/jq"
jq_out=$(SYG_ROLE_DIR="$badawk_roles" PATH="$home/badjq:$PATH" "$CR" --json 2>"$home/bad-jq.err"); jq_rc=$?
jq_err=$(cat "$home/bad-jq.err")
[ "$jq_rc" = 1 ] && [ -z "$jq_out" ] && [ "$jq_err" = 'claude-role --json: jq failed, so no document is printed' ] \
  && ok "--json: a failing jq exits 1 with a message" \
  || bad "--json failing jq: rc=$jq_rc out=[$jq_out] err=[$jq_err]"

# A jq that prints part of its document and then fails: none of that part reaches stdout.
mkdir -p "$home/partjq"; cat > "$home/partjq/jq" <<'EOF_PJ'
#!/bin/sh
printf '{"partial":'
exit 5
EOF_PJ
chmod +x "$home/partjq/jq"
partjq_out=$(SYG_ROLE_DIR="$badawk_roles" PATH="$home/partjq:$PATH" "$CR" --json 2>"$home/partjq.err"); partjq_rc=$?
partjq_err=$(cat "$home/partjq.err")
[ "$partjq_rc" = 1 ] && [ -z "$partjq_out" ] && [ "$partjq_err" = 'claude-role --json: jq failed, so no document is printed' ] \
  && ok "--json: a jq that fails after printing part of a document prints none of it" \
  || bad "--json partial jq: rc=$partjq_rc out=[$partjq_out] err=[$partjq_err]"

# A read that fails part-way through a body: the file is named and left out, never printed with its lists cut
# short. No plain file fails that way on demand, so an awk wrapper makes read_body's second getline return -1.
# The first role has no body to read (its frontmatter never closes), so it must still be printed.
cut_roles="$home/cut-roles"; mkdir -p "$cut_roles" "$home/cutawk"
printf -- '---\nrole: "Kept"\nsyg_role: true\n' > "$cut_roles/a.md"
printf -- '---\nrole: "Cut"\nsyg_role: true\n---\n## Next\n- one\n- two\n' > "$cut_roles/b.md"
cat > "$home/cutawk/awk" <<EOF_AWK
#!/bin/bash
args=(); hit=0; hitf=0
for a in "\$@"; do
    if [[ \$a == *'function read_body('*'(getline line < path)'* ]]; then
        head=\${a%%'function read_body('*}; tail=\${a#"\$head"}
        a=\$head\${tail/'(getline line < path)'/'(++cut_reads > 1 ? -1 : (getline line < path))'}; hit=1
    fi
    if [[ \$a == *'function read_front('*'(getline line < path)'* ]]; then
        head=\${a%%'function read_front('*}; tail=\${a#"\$head"}
        a=\$head\${tail/'(getline line < path)'/'(path ~ /b[.]md\$/ && ++cut_front == 2 ? -1 : (getline line < path))'}; hitf=1
    fi
    args+=("\$a")
done
[ "\$hit" = 0 ] || echo hit >> "$home/cutawk/hits"
[ "\$hitf" = 0 ] || echo hit >> "$home/cutawk/front-hits"
exec "$(command -v awk)" "\${args[@]}"
EOF_AWK
chmod +x "$home/cutawk/awk"
cut_out=$(SYG_ROLE_DIR="$cut_roles" PATH="$home/cutawk:$PATH" "$CR" --json 2>"$home/cut.err" | jq -c '[.roles[].role]')
cut_err=$(cat "$home/cut.err")
[ -s "$home/cutawk/hits" ] && [ "$cut_out" = '["Kept"]' ] && [ "$cut_err" = "claude-role: skipping $cut_roles/b.md: read failed part-way" ] \
  && ok "--json: a file whose read fails part-way is named and left out" \
  || bad "--json read failing part-way: out=[$cut_out] err=[$cut_err] wrapper hits=[$(cat "$home/cutawk/hits" 2>/dev/null)]"

# A read cut inside b.md's frontmatter (read_front's second read of b.md; the first role still reads whole).
# Each reader names b.md on stderr with "read failed part-way" and still prints the other role. The front
# hits file is reset per command, so a pass shows the wrapper hit in that command.
cut_skip="claude-role: skipping $cut_roles/b.md: read failed part-way"
rm -f "$home/cutawk/front-hits"
fm_json=$(SYG_ROLE_DIR="$cut_roles" PATH="$home/cutawk:$PATH" "$CR" --json 2>"$home/fm-json.err" | jq -c '[.roles[].role]')
if [ -s "$home/cutawk/front-hits" ] && [ "$fm_json" = '["Kept"]' ] && grep -qxF "$cut_skip" "$home/fm-json.err"; then
  ok "--json: a read cut inside the frontmatter names the file, skips it, and prints the other role"
else bad "--json frontmatter cut: out=[$fm_json] err=[$(cat "$home/fm-json.err")] hits=[$(cat "$home/cutawk/front-hits" 2>/dev/null)]"; fi
rm -f "$home/cutawk/front-hits"
fm_list=$(SYG_ROLE_DIR="$cut_roles" PATH="$home/cutawk:$PATH" "$CR" --list 2>"$home/fm-list.err")
if [ -s "$home/cutawk/front-hits" ] && grep -q 'Kept' <<< "$fm_list" && ! grep -q 'Cut' <<< "$fm_list" && grep -qxF "$cut_skip" "$home/fm-list.err"; then
  ok "--list: a read cut inside the frontmatter names the file, skips it, and lists the other role"
else bad "--list frontmatter cut: out=[$fm_list] err=[$(cat "$home/fm-list.err")] hits=[$(cat "$home/cutawk/front-hits" 2>/dev/null)]"; fi
rm -f "$home/cutawk/front-hits"
fm_size=$(SYG_ROLE_DIR="$cut_roles" PATH="$home/cutawk:$PATH" "$CR" --size --all 2>"$home/fm-size.err")
if [ -s "$home/cutawk/front-hits" ] && grep -q '^a[.]md:' <<< "$fm_size" && ! grep -q 'b[.]md' <<< "$fm_size" && grep -qxF "$cut_skip" "$home/fm-size.err"; then
  ok "--size --all: a read cut inside the frontmatter names the file, skips it, and prints the other role"
else bad "--size --all frontmatter cut: out=[$fm_size] err=[$(cat "$home/fm-size.err")] hits=[$(cat "$home/cutawk/front-hits" 2>/dev/null)]"; fi

# A NUL byte in a bullet is dropped and the text around it kept, under each awk this machine has.
nul_roles="$home/nul-roles"; mkdir -p "$nul_roles"
printf -- '---\nrole: "Nul"\nsyg_role: true\n---\n## Next\n- be\0fore\n## Needs Owner\n- ask\0ed — unblocks it\n' > "$nul_roles/n.md"
nul_ran=0
for nul_awk in gawk mawk; do
    nul_bin=$(command -v "$nul_awk") || { echo "note: $nul_awk is not installed, so its NUL row did not run"; continue; }
    nul_ran=$((nul_ran + 1))
    mkdir -p "$home/nul-$nul_awk"; ln -s "$nul_bin" "$home/nul-$nul_awk/awk"
    nul_out=$(SYG_ROLE_DIR="$nul_roles" PATH="$home/nul-$nul_awk:$PATH" "$CR" --json 2>/dev/null | jq -c '.roles[0] | [.next, .needs[0].what, .needs[0].unblocks]')
    [ "$nul_out" = '["- before","asked","unblocks it"]' ] \
      && ok "--json: a NUL byte in a bullet is dropped ($nul_awk)" \
      || bad "--json NUL byte under $nul_awk: [$nul_out]"
done
[ "$nul_ran" -gt 0 ] || bad "--json NUL byte: neither gawk nor mawk is installed"

# --- 3. --size --all: one line per role, the per-file line, from a fixed number of processes ---------
# o=equals.md gets a due item, so the due lines are measured too; the context line and the preamble
# template put text before the file.
printf -- '- due item (due 2026-12-01)\n' >> "$roles/o=equals.md"
size_now=$(date -d '2026-12-10 12:00' +%s)
size_tpl="$home/size-template.txt"
printf '[Template] {role} at {path}\n' > "$size_tpl"
size_env() {
    SYG_ROLE_NOW_EPOCH=$size_now SYG_ROLE_CONTEXT_LINE='Context line' SYG_ROLE_PREAMBLE_FILE=$size_tpl "$@"
}
all_out=$(size_env "$CR" --size --all 2>"$home/all.err"); all_rc=$?
want_all=""
while IFS=$'\t' read -r name _; do
    want_all+="$(size_env "$CR" --size --file "$roles/$name.md" 2>/dev/null)"$'\n'
done < <(size_env "$CR" --list 2>/dev/null)
[ "$all_rc" = 0 ] && [ "$all_out" = "${want_all%$'\n'}" ] && [ "$(grep -c '' <<< "$all_out")" = 7 ] \
  && ok "--size --all: every line equals the per-file form" \
  || bad "--size --all (rc $all_rc): got [$all_out] want [${want_all%$'\n'}]"

# stderr: the skipped files and their count (what --list prints for this directory), then each role's split line.
skip_err=$(size_env "$CR" --list 2>&1 >/dev/null)
want_err_all=""
[ -n "$skip_err" ] && want_err_all="$skip_err"$'\n'
while IFS=$'\t' read -r name _; do
    want_err_all+="$(size_env "$CR" --size --file "$roles/$name.md" 2>&1 >/dev/null)"$'\n'
done < <(size_env "$CR" --list 2>/dev/null)
all_err=$(cat "$home/all.err")
[ "$all_err" = "${want_err_all%$'\n'}" ] \
  && ok "--size --all: stderr names the skipped files, then each role's split line" \
  || bad "--size --all stderr: got [$all_err] want [${want_err_all%$'\n'}]"

# A bare role directory name, read from its parent, lists the same roles as the absolute path.
rel_out=$(cd "$(dirname "$roles")" && size_env env SYG_ROLE_DIR="$(basename "$roles")" "$CR" --size --all 2>/dev/null)
[ "$rel_out" = "$all_out" ] \
  && ok "--size --all: a relative role directory gives the same lines" \
  || bad "--size --all relative directory: got [$rel_out] want [$all_out]"

# The hook measures the same head and file: its output's UTF-16 length is the N --all prints for the role.
hook_proj="$home/hook/o=equals"; mkdir -p "$hook_proj"
hook_file="$home/hook.out"
printf '{"source":"startup","cwd":"%s"}' "$hook_proj" | size_env "$CR" > "$hook_file"
hook_len=$(python3 -I -B -c 'import sys; print(len(open(sys.argv[1], "rb").read().decode("utf-8", "replace").encode("utf-16-le")) // 2)' "$hook_file")
n_all=$(sed -n 's/^o=equals\.md: \([0-9]*\)\/.*/\1/p' <<< "$all_out")
[ -n "$n_all" ] && [ "$hook_len" = "$n_all" ] \
  && ok "--size: N equals the hook's output length" \
  || bad "--size N: --all says [$n_all], the hook's output is $hook_len units"

# The count does not grow with the roles: the same tools start for two roles and for nine.
grow="$home/grow-size"; mkdir -p "$grow"
add_files 1 2; count_run --size --all -- "$(command -v wc)" -l; roles1=$n_roles; procs1=$n_procs
add_files 3 9; count_run --size --all -- "$(command -v wc)" -l; roles2=$n_roles; procs2=$n_procs
[ "$roles1" = 2 ] && [ "$roles2" = 9 ] && [ -n "$procs1" ] && [ "$procs1" = "$procs2" ] \
  && ok "--size --all: 2 and 9 roles start the same processes" \
  || bad "--size --all processes: $roles1 roles: $procs1; $roles2 roles: $procs2"

# Refused: --all with --file (either order) and a second --all.
e1=$("$CR" --size --all --file "$roles/a-crlf.md" 2>&1 >/dev/null); r1=$?
e2=$("$CR" --size --file "$roles/a-crlf.md" --all 2>&1 >/dev/null); r2=$?
e3=$("$CR" --size --all --all 2>&1 >/dev/null); r3=$?
[ "$r1" = 2 ] && [ "$e1" = 'claude-role: --all and --file cannot be combined' ] \
  && [ "$r2" = 2 ] && [ "$e2" = 'claude-role: --all and --file cannot be combined' ] \
  && [ "$r3" = 2 ] && [ "$e3" = 'claude-role: --all given more than once' ] \
  && ok "--size --all: refuses --file, and a second --all" \
  || bad "--size --all refusals: [$r1 $e1] [$r2 $e2] [$r3 $e3]"

echo "claude-role-json probe: $pass passed, $fail failed"
[ "$fail" = 0 ]
