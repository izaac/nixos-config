# Token Optimization Playbook

> Tier 2 doc: loaded on demand. Consolidated from community research and best practices.

---

## 1. Data Cleanup

| Technique           | Tool                              | When                                       |
| ------------------- | --------------------------------- | ------------------------------------------ |
| Markdown conversion | Firecrawl, Jina Reader            | Scraping websites, strip ads, nav, footers |
| PDF extraction      | Unstructured.io                   | Ingesting scanned/messy PDFs               |
| Strip boilerplate   | Manual or Firecrawl page selector | Remove headers/footers before prompting    |

**Rule:** Never feed raw HTML or unprocessed PDFs to the model. Clean first, prompt second.

---

## 2. Context Sizing

- **Stay under 200k tokens.** Long contexts cost more and degrade recall, so keep the working set
  small.
- **Truncate to top content**, first 5k words of long docs usually contain key info.
- **Tiered architecture:**
  - **Tier 1 (<800 tokens):** Always loaded, identity, rules, quick-start.
  - **Tier 2 (500-1500 tokens):** On-demand, component docs, API refs, deploy guides.
  - **Tier 3 (0 tokens):** Linked, never loaded, full specs, changelogs, generated docs.

---

## 3. Preprocessing

- **Cheap seat for dirty work:** pre-summarize raw data with `reader` or `lite-assistant` before
  sending it to a reasoning seat such as `architect` or `arbiter`.
- **Semantic chunking:** Use Llama-Index or similar to split docs, retrieve only matching
  paragraphs.
- **Semantic search before truncate:** Index first, search keywords, pull top matches, don't chop
  blindly.

---

## 4. Session Management

- **One session per task.** Don't mix feature work, debugging, and questions in one session.
- **Compact or close at ~50% context usage**, and start a fresh session between unrelated tasks.
- **Subagents for exploration.** They run in separate context, report back summaries.
- **Specific prompts.** Include file paths, line numbers, error messages. Vague = expensive.

---

## 5. Model Selection

| Task Type                                             | Seat                       | Why                       |
| ----------------------------------------------------- | -------------------------- | ------------------------- |
| File reads, syntax questions, bulk distillation       | `lite-assistant`, `reader` | Low-cost bulk text        |
| Routine search, bulk edits, test runs                 | `explore`, `general`       | Cheap general work        |
| First-pass review of an authored artifact             | `reviewer`                 | Focused artifact checks   |
| Disputes and the single foul-check                    | `arbiter`                  | Arbitration only          |
| Complex architecture, multi-file refactors, debugging | `architect`                | Deep reasoning            |
| Images and PDFs to claim cards                        | `evidence-vision`          | Vision, not text guessing |

Model names come from the active profile in `roles.toml` (`just opencode-switch status`), so this
table stays seat-based across provider switches. **Always set the seat deliberately.** Never rely on
defaults.

---

## 6. Prompt Caching

- **Consistent formatting** across requests, the same structure gives the provider a stable prefix
  to cache.
- **Place static content first**, tools, system, then messages (in that order).
- **Do not change tool definitions, thinking parameters, or citation settings mid-conversation**, it
  invalidates the cached prefix.
- **Cache rules vary by provider**, check the current pricing page before relying on a saving.

---

## 7. AGENTS.md Best Practices

- **Keep it short.** For each line ask: "Would removing this cause mistakes?" If not, cut it.
- **Only include what the agent can't infer** from reading code.
- **Use skills** for domain knowledge that's only sometimes relevant.
- **Prune regularly.** Treat instruction files like code, review when things go wrong.
- **Emphasis works.** "IMPORTANT" or "YOU MUST" improves adherence for critical rules.

---

## 8. File Exclusions

Keep vendored and generated trees out of the agent's search scope so it does not spend tokens
scanning them. These go in `.gitignore`; OpenCode honors it and already skips `node_modules`:

```text
node_modules/
build/
dist/
result/
.git/
*.log
```

Less scanning = fewer tokens.

---

## 9. Monitoring

- **`opencode run "..."`** starts a fresh headless session, which costs less than carrying a long
  interactive one.
- **Watch context growth** during long sessions and compact before it fills.
- **Review provider usage weekly** to catch a seat being used for the wrong kind of work.

---

## 10. Safety

- **Set hard spending limits** with your provider, and add alerts.
- **Budget per session**, don't let runaway loops drain the account.
- **Review token usage weekly**, catch inefficiencies early.
