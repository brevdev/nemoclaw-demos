# Toolbelt Shared-Brain Demo

A multi-agent team that collaborates through a **persistent shared brain** on NemoClaw and OpenShell.
No GPU required.

A `main` coordinator delegates to specialist subagents with `sessions_spawn` (the OpenClaw multi-agent
pattern). What makes it different from the usual multi-agent demo: the specialists don't pass results
only by spawning and returning. They read and write a **shared brain** that outlives the run, a
[Toolbelt](https://toolbelt.ai) namespace holding SQL tables, documents, a knowledge graph, and a
timeline. One agent records a finding; another picks it up on its next turn. Stop the team and restart
it, and the earlier findings are still on the timeline, with no agent-to-agent wiring. OpenShell
enforces deny-by-default egress, so the only outbound path the agents have is the single allowlisted
endpoint to the Toolbelt brain.

It runs on a standard Linux host with Docker.

---

## What this demo shows

- A `main` coordinator that delegates to specialists via `sessions_spawn`.
- Three specialists (`watch`, `exposure`, `comms`), each with its own workspace and a restricted tool
  set, collaborating over **one shared Toolbelt namespace** instead of a synthetic data script:
  - **watch** queries active severe-weather alerts and records them to the shared timeline.
  - **exposure** reads those alerts and runs a geo join against real population, building, and
    infrastructure data (GPU-accelerated in Kinetica) to compute what sits in the path.
  - **comms** reads the exposure findings, pulls the affected entities, and drafts the briefing.
- **Real, grounded data, not a synthetic CLI.** The agents query live public datasets adopted into the
  namespace (NWS active alerts, US Census blocks, US building footprints) through Toolbelt's tools
  (`toolbelt_sql`, `toolbelt_search`, `toolbelt_entity`, `toolbelt_timeline`, `toolbelt_record`).
- **A deny-by-default egress check, live.** Every outbound call is governed by OpenShell policy; the
  only allowed external hosts are the Toolbelt endpoint and your chosen inference provider. Ask an
  agent to reach anything else and it comes back with a policy-controlled `403`, not a silent success.
- **A persistent shared brain.** Stop and restart the team and the prior findings are still on the
  timeline. Coordination survives the process, unlike spawn-and-return.

The datasets are public: NWS is public domain, plus Census and building footprints. No synthetic
evidence script.

---

## Why a shared brain (vs. the usual multi-agent demo)

Most multi-agent demos coordinate by a coordinator spawning subagents that return results up the call
tree, over data faked by a local script. That works for a single run, but the coordination is
ephemeral and the data isn't real. Toolbelt gives the same `sessions_spawn` team a real,
GPU-accelerated brain they collaborate through:

- **Real data.** Query actual SQL, geo, and graph at scale, not a synthetic CLI.
- **Durable shared memory.** The timeline persists; an agent's finding is available to any other
  agent, this run or the next.
- **No wiring.** Agents coordinate through the namespace, not point-to-point. That's also why it stays
  inside the sandbox: one allowlisted egress endpoint, no inter-agent network paths.

---

## Architecture

```text
Linux host
  ├── NemoClaw CLI          (nemoclaw, openshell, openclaw)
  ├── OpenShell gateway     (deny-by-default egress; Toolbelt + your provider only)
  └── Sandbox: toolbelt-shared-brain
       ├── openclaw.json                 (agents + tools + the Toolbelt MCP server)
       ├── policy/policy.yaml            (egress allowlist: Toolbelt + inference provider)
       ├── workspace-main/               (coordinator)
       ├── workspace-watch/              (alerts)
       ├── workspace-exposure/           (geo join, the Kinetica-at-scale step)
       └── workspace-comms/              (briefing)
                         │
                         │ MCP (one allowlisted endpoint)
                         ▼
        Toolbelt namespace = THE SHARED BRAIN
        NWS alerts · Census blocks · building footprints · KG · timeline
```

Subagent flow:
```text
main
  ├── sessions_spawn → watch     → toolbelt_sql (active severe alerts) → toolbelt_record
  ├── sessions_spawn → exposure  → toolbelt_sql (alerts × population/buildings, geo) → toolbelt_record
  └── sessions_spawn → comms     → toolbelt_timeline + toolbelt_entity → drafts the briefing
  (each reads the shared timeline; no agent talks to another directly)
```

---

## Prerequisites

- A Linux host with Docker (the NemoClaw quickstart target). No GPU needed.
- NemoClaw installed via the [official quickstart](https://github.com/NVIDIA/NemoClaw).
- An **inference API key** for any OpenClaw-supported provider. The workload needs a **non-reasoning
  model that does tool-calling** (terse structured tool calls plus a short synthesis turn). Set the
  provider, model, and key in `.env`; see `.env.example` for the contract and two worked examples.
- A Toolbelt account token (free; anonymous onboarding also works). The setup script adopts the public
  datasets into a fresh namespace for you.

## Setup

```bash
cp .env.example .env          # set NEMOCLAW_PROVIDER / NEMOCLAW_MODEL / NEMOCLAW_PROVIDER_KEY + (optional) TOOLBELT_TOKEN
./scripts/setup.sh            # onboard NemoClaw, adopt the datasets, install the Toolbelt skill, apply policy
```
`setup.sh`:
1. Onboards NemoClaw non-interactively (provider from `.env`).
2. Creates a Toolbelt namespace and **adopts the public datasets** (NWS alerts, Census blocks,
   building footprints). This is the shared brain.
3. Installs the Toolbelt skill **inside the sandbox** (`toolbelt install --client openclaw`), writing
   the `mcp.servers.toolbelt` entry and the skill.
4. Applies `policy/policy.yaml` (egress allowlist) and recovers the gateway.

By default the shared brain is the token's default namespace. To target a specific one, set
`TOOLBELT_NAMESPACE` in `.env` to a namespace id (used as-is) or a name (resolved, and created if it
doesn't exist yet). The agents pass this id explicitly on every tool call, so it fully determines which
namespace they read and write.

## Run

Interactive, with `main` spawning the specialists:

```bash
nemoclaw toolbelt-shared-brain connect   # then: openclaw tui
# Ask main:  "Give me the current severe-weather situation brief."
```
Watch `main` spawn `watch` → `exposure` → `comms`, each reading and writing the shared timeline, then
synthesize the brief. Prove the policy afterward: ask an agent to fetch a non-allowlisted host and
watch the `403`.

Headless or scheduled (captures the brief text deterministically):

```bash
./scripts/run-brief.sh          # drives watch → exposure → comms as sequential host turns
./scripts/install-cron.sh       # optional: run every 30 minutes, saving a dated brief to the namespace
```
`run-brief.sh` exists because a one-shot `nemoclaw ... agent --agent main` returns as soon as `main`
yields to its children, before `main` resumes to write the final brief. For cron and headless runs it
drives the three specialists as sequential turns instead; they still coordinate only through the shared
timeline, never with each other.

## Known limitations

- **Free-tier inference reliability.** On a free or shared inference tier, turns can be slow and
  occasionally hang for many minutes. Re-run, or point at a paced or paid endpoint.
- **Namespace worker saturation.** Overlapping runs against one namespace can exhaust the backing
  Kinetica instance's worker request slots, which surfaces as `watch` recording zero alerts. Avoid
  concurrent runs against the same namespace; run one at a time.
- **Reasoning models.** A reasoning model tends to leak chain-of-thought into the synthesis turn and
  garble the brief. Use a non-reasoning tool-calling model (see `.env.example`).

## Files

- `openclaw.json`: agents (`main` + `watch`/`exposure`/`comms`), tool permissions, the Toolbelt MCP server.
- `agents.yaml`: the agent topology baked at onboard time (`nemoclaw onboard --agents`).
- `policy/policy.yaml`: deny-by-default egress; allows the Toolbelt endpoint and your inference provider only.
- `TOOLS.md`: the tools each agent uses.
- `scripts/setup.sh`: provision, adopt datasets, install the skill, apply policy.
- `scripts/run-brief.sh`, `scripts/cron-brief.sh`, `scripts/install-cron.sh`: the headless/scheduled path.
- `workspaces/*.md`: the persona for each agent.

> The agents provide decision support for a demonstration workflow. Severe-weather data is from NWS
> (public domain); always defer to official NWS guidance for real decisions.
