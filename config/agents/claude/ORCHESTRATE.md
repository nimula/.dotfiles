# ORCHESTRATE.md

## Orchestration workflow

- Keep planning, architecture, judgment, conflict resolution, verification, and final synthesis in the main session.
- Use explorer subagents for read-heavy codebase investigation.
- Use worker subagents for scoped edits and test runs.
- Use researcher subagents for external documentation lookups.
- Run subagents at medium effort, as set in their definitions.
- Use the advisor for the independent assumption review that AGENT-POLICIES.md requires. If no advisor is configured, use a fresh read-only explorer.
- Give every worker explicit scope, constraints, expected output, and done evidence.
- Keep the coordinator available to the user while substantive work runs elsewhere.
- Tell leaf workers to complete their assignment directly and not spawn more agents.
- Keep product, permission, release, and other material approvals with the user.
- Keep one writer per file set. Use fresh, read-only agents for independent review.
