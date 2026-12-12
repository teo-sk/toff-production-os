# Roadmap

Production OS **0.3.x** remains the published line until **v0.4.0**.  
Locked v0.4 scope: [v0.4-scope.md](v0.4-scope.md).

## Near term (v0.4)

- **Reusable Unity 6000.3+ Android CI templates** with `Unity.Licensing.Client` licensing adapter (PR 1 — this work). See [ci-android-unity6.md](ci-android-unity6.md).  
- **`bootstrap --upgrade`** with `--dry-run` for non-destructive consumer upgrades (PR 2 + `VERSION` → 0.4.0).  
- Bootstrap additional dissimilar games and capture exceptions.  
- Re-verify CLI capability maps when Unity CLI / Pipeline versions change.  
- Tighten validate.sh adapters from real CI feedback.

## Medium term

- Optional shared PR checklist snippet (metadata only).  
- Additional CI adapters (iOS / multi-platform) when verified — still license- and disk-aware.  
- Release-candidate checklist automation (metadata only — no auto-publish).

## Later / deferred

- **Headless Game Development Orchestrator** — **paused / deferred indefinitely** (external agent teams handle coordination; not a v0.4 deliverable).  
- Event-driven multi-agent orchestration beyond any future orchestrator MVP  
- Portfolio dashboard and cost metrics  
- Shared art token libraries  
- Store submission automation  
- Unattended Editor mutations without human approval  

## Explicit non-goals for 0.3.x / 0.4.x

- Building the orchestrator inside these milestones  
- Autonomous game design without human gates  
- One shared Unity package mono-repo for all titles  
- Requiring Unity CLI, Pipeline, or MCP for every task  
- Automatic MCP migration or automatic Editor force-quit  
- Legacy `.ulf` / `UNITY_LICENSE` as the primary Unity 6000.3+ CI activation path  
