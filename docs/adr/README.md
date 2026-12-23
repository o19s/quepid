# Architecture Decision Records

One file per significant, hard-to-reverse decision: why we chose what we chose, what we rejected,
and what it costs us. ADRs are **append-only history** — when a decision changes, write a new ADR
that supersedes the old one rather than editing the old one into agreement with the present.

- Filename: `NNNN-short-kebab-title.md`, numbered in order of creation.
- Status: `Proposed` → `Accepted` → (`Superseded by NNNN` | `Deprecated`).
- Keep the *rule and the reasoning*; implementation detail belongs in `docs/todo/*.md` plans and
  in the code.

| ADR | Status | Subject |
|-----|--------|---------|
| [0001](./0001-llm-judge-provider-architecture.md) | Proposed | LLM-as-Judge provider architecture: the adapter seam, TypeSafe Jev, and OpenAI Batch |
| [0005](./0005-connections-for-external-services.md) | Proposed | Connections: one record for reaching and authenticating to an external service |
| [0008](./0008-judgement-confidence.md) | Proposed | Judgement confidence: storing how sure a judge was, for any judge |
| [0009](./0009-jev-document-images.md) | Proposed | Document images for AI judges: Jev support, URL or base64, and resizing |
| [0010](./0010-postgresql-search-backend.md) | Proposed | PostgreSQL as a search backend: Quepid connects to the database and runs the case's SQL |
