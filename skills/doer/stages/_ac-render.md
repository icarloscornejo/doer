# AC chat render (only when a person reads the chat)

Read by `01-ac.md` when `metadata.no_pr` is false.

**Chat render contract** (chat presentation only, never `metadata.json`): the `AC-N` label is always bold, even on a trivial cosmetic bullet (`- **AC-1:** <plain cosmetic criterion>`). For a Given/When/Then candidate, each clause is its own markdown sub-bullet (plain ASCII hyphen-space) under the label, never an indent built from a whitespace character (U+00A0 or otherwise): that depends on the model reliably emitting one specific invisible byte, which in practice comes out as the literal `&nbsp;` entity often enough that the contract silently breaks:

```
**AC-1 (O-1):**
- GIVEN el kill switch (P13NConfig.isP13NTrendingNBOEnabled) esta true Y el usuario esta logged out,
- WHEN la app pide contenido de NBC,
- THEN la app llama al endpoint p13n-content en vez de Akamai.
```

Never wrap an AC in a blockquote (renders in italics in at least one chat client) or a fenced code block (kills the bold label). This contract governs Given/When/Then only: Out of Scope and Open Questions keep their plain format. It applies to every presentation of ACs, a resumed Stage 1 included.
