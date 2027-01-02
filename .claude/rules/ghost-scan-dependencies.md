---
paths:
  - "skills/ghost-scan/**"
  - "tests/structure/ghost-scan-lists.test.js"
  - "tests/structure/test-ghost-scan-dependencies.sh"
  - "tests/structure/test-ghost-scan-test-detection.sh"
---

# Ghost Scan Dependencies (`skills/ghost-scan/scripts/ghost-scan-lists.js`)

**What the user confirms is what the apply takes.** `zensu ghost apply` takes everything that is
approved when it runs, also what somebody approved in the web app after the list was shown. So the
skill reads both lists again, shows every waiting row, waits for the yes, and passes the ids of that
shown list as `--expect-candidate-ids` and `--expect-dependency-ids`. The server compares both sets
under the lock of the scan and applies nothing when they differ (`scan_changed`). No other step may
describe an apply of its own: the backfill of Phase 4 step 7 and rule 8 of `agents/zensu-plm.md` send
the reader through the same review, and `G4` fails on a bare apply there.

**Why a script holds the ids.** `show` prints the list and writes `candidate-ids.json` and
`dependency-ids.json` into the directory it read; the apply passes those two files. A scan holds
up to 200 candidates and 1000 dependencies, and a model that retypes that many UUIDs spends
tokens and makes mistakes. It also removes the tempting shortcut: a model that lost the ids would
read the lists again after the yes, which waves through what the user never saw. `show` refuses a
directory that holds a shown list already, so a new read needs a new directory and a new question.

**Nothing in the list may be hidden.** The host cuts a command's output at about 30,000 characters,
which 40 features with about 120 dependencies reach. So `show` also writes the list to `shown.md` and
says so in its first line, and `check` prints its `ERROR` and `WARNING` lines before the table. Every
text it shortens says how many characters it left out, and a description shows as its length. It
escapes Markdown, because a title such as `<!-- x -->` would vanish from the rendered message, and
prints a run of invisible characters as U+FFFD, because Unicode tag characters can carry text nobody
sees. The model puts up to 200 rows into its message; a longer list stays in `shown.md`, and the user
reads it there.

**The list says what the apply does to a feature.** For a slug the product has, the apply links the
files and leaves title, component, classification, priority and description as they are, and it still
creates a component the product lacks. So `show` reads `features.json`, marks the row `exists` or
`new`, prints the title the product has and `unchanged` for the rest, and marks a component `(new)`.
It matches as the server does: without letter case, and not against archived and removed features.
Those still hold their slug, `zensu features list` leaves them out, and the apply then answers
`conflict`.

**The list and the question stand in one message.** A question dialog can cover the message above
it, so the reference asks for plain text here, unlike the confirmations of `/zensu:change`.

**Without the comparison** (a server before v0.138.0 answers `unsupported`, a CLI before 0.29.0 has no
such flags) the skill needs a second yes, and `compare` reads both lists once more in the same call as
the apply and stops it on any difference, and also when the shown list had read the dependencies and
this read has not. A repeat runs the whole block again. That narrows the window; it does not close it.

**A CLI before 0.29.0 applies only a scan this run sent itself.** It cannot show the dependencies of a
scan, but its apply takes the approved ones too. Only the creation of a scan stores dependencies, so a
scan this run sent without them holds none; any other scan, a resumed one or the newer one after
`scan_superseded`, may hold some that nobody here has seen. A server before v0.136.0 stores none, and
`zensu ghost dependencies` answers `unsupported` there, the same code an older server gives the
comparing apply, so the reference tells the two apart by the command. `show` and `compare` say when
the dependencies were not read, and never print a count of 0 for them.

**The check before the scan** (`check`) exists because one bad entry makes the server refuse the whole
scan, candidates included, and because a model is bad at finding cycles by eye. It repeats server
rules as a hand copy: a slug resolves to a candidate first, then to a feature that is neither archived
nor removed, each exact or as the only one that differs in letter case; a pair is given once, whatever
its kind; at most 1000 entries, 2000 characters of evidence and 1 MiB for the request. It walks
`requires` entries by falling confidence, as the apply does, so it blames the entry the apply would
skip. Three rules are the plugin's own: every entry has a confidence, its evidence starts with
`<file>:<line>` of a file that exists in the repository, and the script prints that line, so an
invented reference is seen. Evidence that starts with an absolute path is refused, and one that names
a home directory further on is a warning, because the evidence becomes a note in Zensu and would carry
the user's name. The pattern is case-sensitive and leaves `~/` alone: `/users/42` is a route, and `~/`
an import alias. The hub warning starts at five dependents and more than half of the features of the
scan, or of the product when the scan holds no candidates. It warns and never refuses, because a real
hub such as billing can exist. The size check counts what its directory holds, and `candidates.json`
holds slugs only, so a request can still pass it and be too large; the server then answers a bare
`invalid request body`, which the skill and the reference explain.

**No single dependency write in this skill.** Its window declares no `add_feature_dependency`. A
skipped dependency goes through `/zensu:change`, which has the duplicate check and its own window,
and the reads `zensu ghost dependencies` and `zensu dependencies list` need no declaration: `C3` of
`tests/structure/test-skill-workflow-markers.sh` refuses a read in a window.

**Never suggest a rollback.** It reopens the scan and permanently deletes what the apply created.

**What a newer scan replaces.** The server replaces an open scan only by a newer one of the same
product, repository URL and branch. The scan of dependencies alone is sent without both, because it
can span repositories, so nothing replaces it and it replaces nothing; the reference says to finish
its review before the next one. Sent with both, it replaces an older scan of dependencies alone and
never one that holds candidates.

**Flags above the floor.** The dependency and comparison flags came with zensu-cli 0.29.0, above
the floor of `.claude/rules/zensu-cli-floor.md`. The skill probes `zensu ghost scan --help` once and
names what an older CLI cannot do; `FT8` holds the five flags in an exact list.

**Coupled sites.** `SKILL.md` §"When to Use", Phase 1 step 5 and 6, Phase 2c, 3, 4, 5b and 6 and its
command table; the references `dependency-detection.md`, `review-and-apply.md` and
`analysis-lenses.md`; the script and its unit file; `G1` to `G12` of
`tests/structure/test-ghost-scan-dependencies.sh`, where `G7` to `G9` and `G11` run the command blocks
of the references against a stub `zensu`; the Dependencies and Ghost Scan catalog of
`agents/zensu-plm.md`; the ghost-scan row of the README's Data & privacy table.

**Facts read from the sources, which nothing here checks again:** the answers and codes of the apply
from `internal/cmd/ghost.go` of zensu-cli v0.29.0, and the whole path, `scan_changed`, a missing
component, an existing, an archived and a deprecated feature included, run on 2027-01-02 with that CLI
against a local Zensu backend v0.138.0. `bad_request` and `conflict` each have several causes, so the
reference tells them apart by their message. Re-read both when a release changes the scan contract.

**Version: `patch` on its own.** Skill text, one script and tests. The write-gate part of the same
change is `minor`: `.claude/rules/cli-command-classification.md`.

**Known gaps:**

- The detection itself is the model's work. The check proves that a named line exists, not that it
  shows the claimed reference; the printed line makes that visible to whoever reads it.
- `compare` and the fallback apply are two requests, so an approval between them still gets through.
- Nothing proves that the model pasted the whole list into its message, or that the user read a list
  of more than 200 rows in its file.
- No port (`zensu-codex`, `zensu-kiro`, `zensu-antigravity`, `zensu-copilot`) was changed.
