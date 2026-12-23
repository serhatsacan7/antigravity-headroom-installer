# Headroom MCP — Verification Evidence

**Version:** v1.1.0  
**Verification Type:** MCP Integration and Data Integrity  
**Status:** Passed  
**Scope:** Tool availability, tool execution, content retrieval, and data integrity.

This document covers three separate things:

| Topic | Source | Status |
|---|---|---|
| Antigravity MCP integration (Sections 1, 3, 4 and 5) | Tools invoked manually inside Antigravity | Passed |
| Shared proxy statistics (Section 2) | Claude Code traffic through the local proxy | Informational; not Antigravity usage |
| Antigravity token efficiency (Section 7) | Controlled A/B benchmark | Pending |

## 1. Verification Summary

Headroom MCP tools were successfully invoked and verified within the Antigravity environment.

The verification confirmed that:

- `headroom_stats` returns usage and compression statistics.
- `headroom_compress` accepts content and returns a content hash.
- `headroom_retrieve` retrieves the original content using that hash.
- Retrieved content matches the original input byte-for-byte.
- No project files were modified during verification.

## 2. Shared Proxy Statistics Snapshot (Claude Code Traffic)

The `headroom_stats` response reported the following historical usage statistics:

| Metric | Reported Value |
|---|---:|
| Total API requests | 391 |
| Compression requests | 218 |
| Uncompressed requests | 174 |
| Average compression savings | 3.4% |
| Best reported compression savings | 13.2% |
| Tokens removed | 1,112,084 |
| Reported cost without Headroom | $60.71 |
| Reported cost with Headroom | $58.24 |
| Reported cost difference | $2.47 |
| Reported cost reduction | 4.1% |

These figures are reported by the Headroom statistics tool. They are not an independently controlled benchmark of total Antigravity token consumption.

These figures come from the shared local proxy. When checked, all of its recorded requests came from Claude Code, not Antigravity. They do not measure Antigravity usage. Request counts are shown as reported and do not add up exactly.

In particular, the 3.4% compression savings and the $2.47 cost difference must not be attributed to Antigravity.

## 3. Compression Test

A short structured JSON payload containing five service-status records was submitted to `headroom_compress`.

**Result:**

| Metric | Result |
|---|---:|
| Original tokens | 144 |
| Compressed tokens | 144 |
| Tokens saved | 0 |
| Savings | 0.0% |
| Transformation | `router:noop` |

The router selected a no-op transformation because the input was too small to benefit from compression.

The original content was stored and associated with the following hash:

`5e85f5837143d5b9ab2116e7`

A zero-savings result was expected for this short test payload and does not indicate a tool failure.

## 4. Retrieval and Integrity Verification

The stored content was retrieved using `headroom_retrieve` and the hash returned by the compression operation.

**Retrieval result:**

- Source: `local`
- Retrieval count: `1`
- Hash: `5e85f5837143d5b9ab2116e7`

The retrieved `original_content` was compared with the original submitted JSON payload.

**Result: Exact match — 100%.**

Character content, whitespace, line breaks, and punctuation were preserved.

## 5. Verification Results

| Verification | Status |
|---|---|
| MCP statistics tool | PASS |
| MCP compression tool | PASS |
| MCP retrieval tool | PASS |
| Hash-based retrieval | PASS |
| Content integrity | PASS |
| Project files unchanged | PASS |

## 6. Scope and Limitations

This verification establishes successful MCP tool execution and lossless retrieval for the tested payload.

It does not establish:

- That Antigravity's entire model traffic is routed through Headroom.
- That every agent task benefits from compression.
- That total Antigravity token consumption is reduced. The savings percentage in Section 2 comes from Claude Code traffic.
- That task quality remains unchanged under compression.

The statistics snapshot is operational telemetry from Claude Code traffic, not a controlled A/B benchmark.

## 7. Next Validation Stage

The next stage is a controlled A/B benchmark using identical tasks and model settings:

- **A:** Headroom tools not used.
- **B:** Headroom tools available and used when appropriate.
- At least five paired trials.
- Measure total input and output tokens, tool-call overhead, compression overhead, and task quality.

Net savings must be calculated from total measured token consumption, including the overhead introduced by Headroom operations.

## Conclusion

**MCP integration and content integrity verification: PASSED.**

**Controlled Antigravity token-efficiency benchmark: PENDING.**
