# Review and Apply

Read this when Phase 4 starts. An apply takes everything that is approved at that moment and closes the scan, also what somebody else approved in the Zensu web app a second earlier. So the user sees exactly what the apply takes, says yes, and the command carries the IDs of that shown list. If anything changed since, the server applies nothing.

## 1. Decide every row

A shell cuts a long output, and a cut list hides rows. So write a long `--json` list into a file, and read that file to its end.

Show the dependencies below the candidates, strongest first:

```
### Dependencies: 3
 # | Dependent | Kind     | Prerequisite   | Confidence | Evidence
D1 | billing   | requires | authentication | 0.90       | src/billing/invoice.ts:14 loads the signed-in customer
```

- Offer "approve all dependencies", "approve all `requires`", "reject D2" and "tell me more about D3" beside the operations for candidates.
- A dependency needs both of its features. When the user rejects a candidate, its dependencies cannot be created unless the product already has a feature with that slug: propose to reject them too, and name them.
- Ask about every row that is still open. What nobody decided is lost with the apply, because it closes the scan.

Send all decisions in one call, always with all four lists, `'[]'` for none:

```bash
zensu ghost batch <scan-id> --product <product-id> --json \
  --approve-ids '["<uuid>"]' --reject-ids '[]' \
  --approve-dependency-ids '["<uuid>"]' --reject-dependency-ids '[]'
```

One call takes at most 200 candidate IDs and 1000 dependency IDs, and its one `--reject-reason` goes to everything it rejects, so different reasons need several calls. The answer holds `candidates` and `dependencies`, each with the numbers `approved` and `rejected`, or `null` when you named no ID of that kind. Compare the numbers with what you sent: the server skips an ID of another scan and a dependency that is applied already without an error. The command reviews candidates and dependencies in two requests. When only the second fails, the error says that the candidate review is saved: repeat the call with the dependency IDs alone. When a request got no answer, repeat it; that is harmless. A refusal carries a code of section 4: `scan_not_in_review` also means that a resumed scan is closed.

## 2. Show what the apply takes

Read both lists again into a new directory and let the script list what waits:

```bash
s="$(mktemp -d)" || exit 1
zensu ghost candidates <scan-id> --product <product-id> --json >| "$s/candidates.json" || exit 1
zensu ghost dependencies <scan-id> --product <product-id> --json >| "$s/dependencies.json" || exit 1
zensu features list --product <product-id> --json >| "$s/features.json" || exit 1
node "{plugin_root}/skills/ghost-scan/scripts/ghost-scan-lists.js" show --dir "$s"
```

It prints every feature and every dependency that is approved and not applied yet, what the apply does with a feature that exists already, what is still undecided, and what the apply would skip. It stores the IDs of exactly this list in the directory its `SHOWN` line names, and the list itself in `shown.md` there. Your shell may cut a long output: then read `shown.md` to its end before you go on. The list marks every text it shortens and gives only the length of a description; both are whole in the files beside it, for a user who asks. A `�` stands for an invisible character.

Put the whole list into your message, no row left out or summed up, and ask in the same message whether to apply exactly this. Count its rows first: they must match the two numbers of the `SHOWN` line. Only a list of more than 200 rows may stay in the file. Then give the user the full path of `shown.md`, and ask them to read it before they answer. Do not use a question dialog for it, because a dialog can hide the list. Then wait for the answer. Anything but a clear yes means no apply.

## 3. Apply exactly that list

After the yes, run one command, with the directory the `SHOWN` line named:

```bash
s="<shown-directory>"
c="$s/candidate-ids.json"
d="$s/dependency-ids.json"
zensu ghost apply <scan-id> --product <product-id> --enrich-existing --json \
  --expect-candidate-ids-file "$c" --expect-dependency-ids-file "$d"
```

**Never read a list between the yes and the apply, and never take an ID from a later read.** A fresh ID would wave through exactly what the user did not see. Both flags always go together. A list that was not confirmed has no apply. Only the very first scan of an empty product may go without `--enrich-existing`.

## 4. Read the answer

With `--json` the last line of stderr is `{"error":{"status":…,"code":"…","message":"…"}}`. Branch on `code`. `bad_request` and `conflict` have several causes, so read their message as well, and read it alone where there is no code.

| Answer | What happened | What to do |
|---|---|---|
| exit 0 | applied, and the scan is closed | report the counts below |
| `scan_changed` | somebody approved or withdrew something since you showed the list; nothing was applied | repeat section 2 in a new directory; `ghost-scan-lists.js compare --shown <old-directory> --now <new-directory>` names what was added and what is gone; ask again |
| `unsupported` from the apply | the server cannot compare (it needs Zensu backend v0.138.0); nothing was applied | section 5 |
| `unsupported` from `zensu ghost dependencies` | the server is older than Zensu backend v0.136.0 and stores no dependencies | tell the user, and leave that command out as section 5 says |
| `scan_not_in_review`, from older servers `conflict` with `scan status is …` | the scan is closed already | do not repeat it; read both lists and tell the user what was applied |
| `scan_superseded` | a newer scan of the same repository and branch replaced this one; nothing was applied | tell the user, and go on with the newer scan. No command names it: its ID is the last part of the address of its page in the Zensu web app, so ask the user for it. Send no new scan instead, because that would replace the newer one and the decisions in it |
| `scan_retired` | an admin retired the scan; nothing was applied | tell the user, and start a new scan if they want one |
| `interactive_user_required` | the CLI uses an API key, and this is a person's decision | the user logs in with `zensu auth login`; then repeat section 2 |
| `bad_request`, `no approved candidates … to apply` | nothing approved waits | nothing to apply; say so |
| `bad_request`, `… no componentSlug …` | a candidate that would become a new feature has no component; nothing was applied | tell the user which one. No command changes a candidate: reject it and repeat section 2, or send a new scan in which every candidate has its `componentSlug` |
| `conflict`, `feature with slug … already exists`, without `--enrich-existing` | the product has that feature; nothing was applied | repeat section 2, and apply with `--enrich-existing` |
| the same with `--enrich-existing` | an archived or removed feature holds the slug; nothing was applied | tell the user. Reject that candidate and repeat section 2, or send a new scan with another slug for it |
| `conflict`, `… matches sub-feature …, which was removed …` | nothing was applied | tell the user, reject that candidate, and repeat section 2 |
| `resource_busy` | another change holds the scan | wait a moment, then repeat the same command |
| no code, `the check before the apply got no answer` | nothing was applied | repeat the same command |
| no code, `the apply got no answer` | it may have run or not | repeat the same command with the same files: `scan_not_in_review` then says that it ran |
| no code, `the apply took …` or `ran the apply without comparing` | it ran, but a server skipped the comparison, for example during its update; any result is on stdout | read both lists, and tell the user what was expected and what was applied |
| anything else | unknown | show the message, read both lists, and do not repeat it blindly |

On success count from the JSON: `featuresCreated`, `featuresEnriched`, `componentsCreated`, `testsLinked`, `docsLinked`, `sourceFilesLinked`, `dependenciesCreated`, `dependenciesExisting` and `dependenciesSkipped`. `testsSkipped` and `docsSkipped` count files that were linked already or, for a document, whose type the feature has already: name them when they are not 0. Never count the `warnings`, because not each of them is a skipped dependency. Tell the user every warning, and for each skipped dependency both features and the reason:

- `dependency_unresolved`: one of the two features does not exist, usually because its candidate was rejected.
- `dependency_cycle`: it would close a cycle of `requires` dependencies; the message names the path.
- `dependency_limit_reached`, `dependency_self`, `dependency_parent_child`: the feature has 500 dependencies in one direction, or the two are the same feature, or a feature and its own sub-feature.
- `dependency_kind_differs` is no skip: the product had the dependency already, with another kind, and keeps it. Name both kinds.

No second apply tries a skipped or undecided row again. Offer `/zensu:change` for a single dependency once this workflow is closed, or a new scan. **Never suggest a rollback:** it reopens the scan, but it permanently deletes the features and dependencies the apply created.

## 5. Without the comparison

An older server answers `unsupported`, and a CLI older than 0.29.0 does not have the two flags. Then no apply can be tied to the shown list, and it also takes whatever somebody approves until it runs. Tell the user this, name what needs the update, and ask whether to apply anyway. Only after a yes, compare once more and apply in the same call:

```bash
s="<shown-directory>"
n="$(mktemp -d)" || exit 1
zensu ghost candidates <scan-id> --product <product-id> --json >| "$n/candidates.json" || exit 1
zensu ghost dependencies <scan-id> --product <product-id> --json >| "$n/dependencies.json" || exit 1
node "{plugin_root}/skills/ghost-scan/scripts/ghost-scan-lists.js" compare --shown "$s" --now "$n" || exit 1
zensu ghost apply <scan-id> --product <product-id> --enrich-existing --json
```

When the comparison prints `CHANGED`, this call applied nothing: go back to section 2, whose list also says what was applied before. After `resource_busy` or a lost answer repeat the whole block, never the apply alone, because the lists must be compared again.

`zensu ghost dependencies` answers `unsupported` with a server older than v0.136.0, and a CLI older than 0.29.0 does not have it. Then leave its line out here and in section 2, and the two dependency flags out of `zensu ghost batch`; the list says that it names features only. Such a server stores no dependencies, and a scan this run sent without them holds none, so nothing is hidden there. **But with a CLI older than 0.29.0 never apply a scan that this run did not send itself**, such as a resumed one or the newer one after `scan_superseded`. It can hold approved dependencies that this CLI cannot show, and the apply would take them too. The user updates the CLI, or finishes that scan in the Zensu web app.
