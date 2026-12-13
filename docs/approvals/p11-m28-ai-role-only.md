# P11 M28: AI assistant switched on per role only (v6.1 §22)

Recorded when Ibrahim merges this approval-only pull request. His merge is the approval.

TC-P11M28-01 · Approved · 13 Dec 2026 · Ibrahim, by merging this pull request (asked on 13 Dec 2026: "the tenant doesn't need a master switch ... he'll manually go to the roles and turn off AI assistant") · database: the company-wide AI switch removed with its function and triggers, the AI gate checks the plan, the role and the person's own switch, each person's own switch Off by default, the plan lock moved to the role setting ("ai_assistant" plan module), existing settings changed so nobody gains access (PR for branch claude/ai-role-only)
TC-P11M28-02 · Approved · 13 Dec 2026 · Ibrahim, by merging this pull request · permissions: one "AI assistant (MCP)" setting per role in Role Master (always on for the Super Admin), the keys ai_assistant.view and ai_assistant.manage removed, Rule Settings, AI Assistant for the Super Admin only (PR for branch claude/ai-role-only)
