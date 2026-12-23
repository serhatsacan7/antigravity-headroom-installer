## Headroom MCP Usage Rules

Headroom offers MCP tools that run only when you call them: `headroom_compress`, `headroom_retrieve` and `headroom_stats`. Nothing is compressed automatically, and your model traffic does not pass through Headroom.

### Before compressing

- Ask for less data first: filter, search, select fields or limit lines at the source. This usually saves more than compression.
- Compression has a cost. You must send the full content as an argument, and content already in this conversation stays there.

### When to call `headroom_compress`

Call it only when both are true:

- The content is large and repetitive: JSON arrays, structured logs, tables or long command output.
- The compressed version will be used in place of the original from then on, for example in a handoff, a notes file or a later step of a long task.

### When not to call it

- Small content, or content you need only once.
- Source code you will edit or quote, diffs, error messages and stack traces.
- User instructions, requirements and decisions.
- Secrets, credentials or personal data. Headroom stores the original on disk.
- Content that was already compressed, or a type that showed no savings before.

### Keeping content intact

- Treat compressed text as a summary. Lines and values can be missing.
- Keep the `hash` field of the result together with the compressed text and its source (file path or command).
- Before you quote, edit, count or draw a conclusion that depends on details, call `headroom_retrieve` with that hash or read the source again.
- Stored originals expire, after about an hour by default. If retrieval fails, read the file or run the command again. Never reconstruct missing content from memory.
- Never write compressed text back to a file as if it were the original.

### Reporting

- Check the result for an `error` field. If a tool fails or is unavailable, say so and continue with the original content.
- Report savings only from `original_tokens` and `compressed_tokens` in the result. They describe that content, not the whole conversation or the bill.
- Do not change the Headroom MCP or proxy configuration unless the user asks.
