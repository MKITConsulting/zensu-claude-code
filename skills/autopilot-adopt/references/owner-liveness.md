# Owner liveness of `/zensu:autopilot-adopt`

It does **not** take a run from a session that is still working. While the previous owner's
pointer still designates the run and its workflow document is newer than the configured
owner-activity window (`hooks.autopilotOwnerActivityTtlHours`, default 1 hour), the verb
refuses with exit `7`. A document dated in the FUTURE refuses too, because its age cannot
show that the owner has stopped. That key governs adoption only: `/zensu:autopilot-release`
reads its own, `hooks.autopilotReleaseOwnerActivityTtlHours` (default 6 hours), because a
cancel taken too early cannot be undone. State the bound honestly when you report it: this
is a guard against an accidental takeover, **not** an authorization boundary — the owner id
is an unauthenticated field in a directory any session in the project can write, and the age
check has THREE ways to stand down, each of which says so on stderr as
`owner liveness unchecked`: the previous owner's active pointer no longer designates the
run, there is NO workflow document for the recorded owner, or the window is `0`. The first
two are files any session in the project can create or delete, so one such write takes a
live owner's run with no refusal at all. A BACKDATED document leaves no line whatsoever —
it simply reads as stale — so the absence of that line is not proof that the clock was
consulted and passed. Relay every `owner liveness unchecked` line to the user, from the
Step 1 report and from the `--confirm` run alike.
