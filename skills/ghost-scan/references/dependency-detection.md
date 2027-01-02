# Dependencies Between Features

Read this when Phase 2c starts: the candidates are consolidated, and each one carries its final `detectedSourceFiles`. For Phase 5b, and for a product that was imported earlier, start with section 5. A dependency names two features, not two files, so a merge, a split or a moved file changes it. Never run this pass before the consolidation.

A dependency says that one feature, the **dependent**, depends on another, the **prerequisite**. Its kind is `requires` when the dependent does not work without the prerequisite, and `uses` when it also works without it. Only `requires` blocks: Zensu marks the dependent as blocked while the prerequisite is not released.

## 1. Map files to features

Invert `detectedSourceFiles`: each file belongs to the candidate that lists it. A file that several candidates list, or none, belongs to no feature here. Follow a reference through such a file (a barrel, a re-export, an interface with one implementation) to the file behind it, at most two steps. When the owner stays unclear, leave the reference out.

A feature the product already has, without a candidate in this scan, takes part with the files the product links to it: `sourceFiles` of `zensu doc gen-context <feature-id> --doc-type internal --json`. Read them only for a feature the code points to.

## 2. Find the references

Search the source files of every candidate for the four kinds below. With more than about eight candidates, hand slices of them to read-only `Explore` agents in one parallel batch, under the rules of Phase 2b: each agent gets the whole file map and returns only entries of section 3, and you consolidate.

| Kind | In the dependent's files | The prerequisite owns |
|---|---|---|
| Import | an import, an injection or a module registration | the imported file |
| API | an HTTP, RPC or GraphQL call, or a started command | the route, the procedure or the command |
| Data | a query, a foreign key or a read of a bucket, a cache key or a file | the table, the bucket or the key: its writes and its migration |
| Event | a subscription, a queue consumer or a webhook handler | the code that publishes it |

The dependent is the side that stops working or loses something: the importer, the caller, the reader, the subscriber. When a registration turns an import around, such as a plug-in that registers itself with its host, decide by what each side needs at run time. Tests, docs, generated code, type-only imports and comments are no reference.

## 3. Condense to one entry per pair

All references from one feature to another become one entry. Two features that need each other in both directions are usually one feature: propose the merge before you report both directions.

```json
{
  "dependentSlug": "billing",
  "prerequisiteSlug": "authentication",
  "kind": "requires",
  "confidenceScore": 0.9,
  "evidence": "src/billing/invoice.ts:14 loads the signed-in customer through src/auth/session.ts; 3 more references"
}
```

- **Kind.** `requires` needs a reference on the dependent's main path. A reference behind a feature flag, an optional setting or a fallback, or a message sent without waiting for an answer, is `uses`. In doubt, take `uses`, because only `requires` blocks.
- **Confidence.** From 0.8 on: an import or a call on the main path into a file with one clear owner. From 0.5 on: a route, a table or an event that carries the same name on both sides. Below 0.5: the name appears on one side only. Leave out what stays below 0.3.
- **Evidence.** It starts with `<file>:<line>` of the strongest reference, the file relative to the repository root and the line read in this session. Then say what the line does. Name further references or count them. It is plain text: Zensu does not render Markdown there, so do not use Markdown syntax. It becomes the note of the dependency, so never quote code or a secret, and never write an absolute path. The check warns about a path into a home directory.

Leave out:

- **Infrastructure hubs.** Logging, configuration, database access, HTTP clients, UI kits and the like are no features. A feature that almost everything touches gets the same treatment: keep a dependency on it only where the dependent calls its capability itself, such as billing that asks authentication to confirm a password again. Passing the shared login guard, middleware, base class or client is no dependency.
- **A feature and its own sub-feature.** Being part of something is no dependency.
- **A pair the product has already.** When its kind differs from what the code shows, tell the user; `/zensu:change` changes it.

## 4. Check before you send

Make one private directory for this scan and keep it until the scan is sent. Write the candidate slugs and the entries there, load what the product has, and run the check. Write the two files again after a change, and run the check again. `--repo` takes the root of a repository; repeat it for a product with several. Where two of them hold the same path, the check prints the line of each.

```bash
r="$(mktemp -d)" || exit 1
echo "$r"
cat >| "$r/candidates.json" <<'ZENSU_TEXT_<hex>'
["authentication", "billing"]
ZENSU_TEXT_<hex>
cat >| "$r/dependencies.json" <<'ZENSU_TEXT_<hex>'
<dependencies-json>
ZENSU_TEXT_<hex>
zensu features list --product <product-id> --json >| "$r/features.json" || exit 1
zensu dependencies list --product <product-id> --json >| "$r/known.json" || exit 1
node "{plugin_root}/skills/ghost-scan/scripts/ghost-scan-lists.js" check --dir "$r" --repo "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
```

When `zensu dependencies list` fails with `404 page not found`, the server stores no dependencies: tell the user that they need Zensu backend v0.136.0 or later, skip the rest of this pass, and go on with the candidates.

The check prints every entry with the source line its evidence names. Read each line against the claim: a line that does not show the reference means the entry is wrong, so correct it or leave it out. Then settle what it reports, counted from 0 as the server counts:

- **`ERROR`** stops the scan. The server refuses the whole scan, candidates included, for one entry with an unknown slug, a repeated pair, a dependency on itself, an unknown kind or evidence over 2000 characters. It takes at most 1000 dependencies, and 1 MiB for the whole request.
- **`ERROR … closes a cycle`** names the path. `requires` dependencies may not form a cycle, not even together with those the product has; the apply would skip the weakest one. Read the evidence of every link again. The one whose dependent also works without its prerequisite becomes `uses`. When none does, the candidates are cut wrong: propose a merge, or leave the least certain entry out and tell the user.
- **`WARNING … depend on`** names a probable hub. Keep only the entries that call the capability itself.
- **`WARNING … already`** names a pair the product has. Leave it out.
- **`WARNING … path of this computer`** names evidence that holds a home directory. Write that path relative to the repository root.

The check knows only the candidate slugs, so a request with long descriptions can still be too large; the server then answers `invalid request body`. In that case, and with more than 1000 dependencies, send the strongest with the candidates and the rest in a dependency-only scan once those features exist, and tell the user.

No dependency found is a result too. Say how many candidates you searched, and send the scan without `--dependencies-file`. A scan of dependencies alone has nothing to send then, so stop here.

## 5. Scan only dependencies

Use this for Phase 5b, and for a product whose features were imported before this pass existed. Every feature must exist, so every component is applied first.

1. Take every feature of the product that is not archived or removed as a candidate of this pass, with the file maps of the scans you made, or with `sourceFiles` as in section 1. Keep one file map per repository: the same path in two repositories is two files. For Phase 5b look for references that cross a component: calls from one component into the routes of another, shared tables, published and consumed events, and packages one component takes from another.
2. Go through sections 2 to 4 with `[]` in `candidates.json` and one `--repo` per repository. Say in the evidence which repository holds the file.
3. Send the scan without candidates: `d="<that-directory>/dependencies.json"`, then `zensu ghost scan --product <product-id> --dependencies-file "$d" --json`. The code `unsupported` means that the server is older than Zensu backend v0.136.0 and stored nothing: say so, and stop this pass.
4. Review and apply it as in Phase 4.

Sent without a repository and a branch, such a scan replaces no open scan, and no later scan replaces it. So finish its review before you send another one.
