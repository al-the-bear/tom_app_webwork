# Agent tools

Webwork can let an AI agent work on your open documents. You ask it to do
something; it reads, searches and changes documents through a fixed set of
document tools; and you see what it changed before anything is kept.

## Asking the agent

Open the AI menu of a section and choose **Ask the agent**. Describe what you
want and press **Run**.

- While the agent works, **Cancel** stops it. Everything it changed so far is
  undone.
- When it has finished, its changes are shown in place. **Keep changes** keeps
  them as one undo step per document it changed. **Discard** undoes all of
  them.
- If any of its calls is refused, nothing it did is kept, and the result says
  which step was refused and why.
- Before you decide, the dialog also says how a **dry run** sees the calls:
  each one checked again from the documents as they were before the agent
  started. A call the dry run would refuse is marked. A call that ran a script
  is marked as not checked, because a dry run does not run code — and a call
  that only worked because a script ran before it is one the dry run refuses.

The action is offered only when the AI provider can use tools and agent tools
are switched on (see below).

## What the agent can reach

- Only open documents whose AI is switched on. A document that has AI switched
  off — in settings, for its folder, or in the document itself — is not listed
  to the agent and not searched. If the agent names one anyway, it is told that
  AI is switched off for it.
- Never a password section. The agent's tools do not list, find or return one;
  where a password section sits among other sections, the agent sees only that
  the position is taken. It cannot move or delete a section that contains one.
- No shell, no files, no processes through its tools. It works on document
  sections and nothing else.

Every call the agent makes — kept, refused or undone — is written to the audit
trail. **Settings → Agent tools → View the audit trail** shows it, filtered by
action, document or outcome. The trail records which operation touched which
section, never the content.

## Letting the agent run scripts

An agent can write a script section, which you can read and edit like any
other section. Running it is a separate permission, asked for each time: tick
**Let it run scripts for this action** when you start the run, and confirm in
the dialog that follows. Nothing remembers the answer, and there is no setting
that grants it.

This is what you are agreeing to. The dialog shows it, the settings panel
shows it, and it is quoted here word for word:

<!-- residual-risk:start -->
> Residual risk. With script execution enabled for this action, an
> agent-authored script is unsandboxed code running with your full
> privileges. It can read and write any file your account can, including
> this document's container. The exclusion of password sections from the
> agent's view is an authorization boundary that is not backed by
> containment: it governs what the agent's documented tools can reach, and
> it is deliberately not a guarantee about what executed code can reach.
> Enable this only for scripts you are willing to run yourself, and review
> the script before enabling it.
<!-- residual-risk:end -->

A script's changes to the document are undone with the rest of the run if you
discard it. Anything else it does — files it writes, connections it opens —
is not undone.

## Settings

**Settings → Agent tools**:

| Setting | Default | What it does |
| --- | --- | --- |
| Let an agent work on documents | on | Off, the agent action is not offered and no AI request carries document tools. |
| Agents may change documents | on | Off, an agent can read and search, and every change it asks for is refused. |
| Most changes per run | 1000 | A script the agent runs is stopped and undone once it makes more changes than this. Shown when scripts can run. |
| Longest run, in seconds | 30 | A script the agent runs is stopped and undone once it runs longer than this. Shown when scripts can run. |
| Keep the audit trail for (days) | 90 | Older days of the trail are deleted. |
