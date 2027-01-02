# Analysis Lenses

Read this before you write the first agent prompt of Phase 2b. Phase 2b decides how many lenses run; the core lenses domain-boundary, test-mapper, journey-analyst and docs-coverage always do.

| Lens | Looks for |
|------|-----------|
| domain-boundary | user-facing domains from READMEs + package structure |
| test-mapper | behaviors from test names/structure → feature clusters; fills `detectedTestFiles` gaps |
| cross-module capability | features spanning multiple directories |
| API/entry-point surface | routes, controllers, CLI commands, events, public exports |
| data-model | schemas, migrations, domain entities |
| journey-analyst | entry points + personas → ordered user paths → draft journeys |
| security-surface | auth/crypto/PII → `securityClassification` |
| config/integration | external integrations, webhooks, env contracts |
| docs-coverage | README / `docs/**` near each candidate → `detectedDocFiles` + gap flags |
| perf/runtime | background jobs, caches, queues → infra features |
| error-handling/observability | logging, metrics, error paths |
| persona-split | refine journeys per persona (admin vs end-user vs API consumer) |

Each agent returns:

- missed features, merge and split suggestions, and refined boundaries
- per candidate, additions to `detectedSourceFiles`, `detectedTestFiles` and `detectedDocFiles`, and doc gaps
- **draft journeys**: a persona and ordered steps that name candidate slugs. They stay abstract until the apply, because `zensu journeys step` needs feature IDs that exist only after Phase 4
- references it passes from one module into another, as `<file>:<line>` and the target: raw material for Phase 2c, which maps them to features once the candidates are consolidated
