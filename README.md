# Oracle

**AI-powered open-source intelligence aggregation for Polymarket prediction markets.**

## Project summary

Oracle subscribes to active Polymarket prediction markets and runs a swarm of OTP-supervised agents that continuously ingest OSINT (news, GDELT, Hacker News, FRED economic data, Congress.gov), score each signal for relevance against every active market via embedding cosine similarity, and synthesizes the highest-scoring signals into per-market AI intelligence briefs delivered through a real-time Phoenix LiveView dashboard.

---

## Diagrams

### System architecture

![System architecture diagram](./docs/images/system.png)

### Data model (ERD)

![ERD](./docs/images/ERD.png)

| Table | Purpose |
|---|---|
| `markets` | Polymarket market metadata, current probability, question embedding |
| `signals` | Every ingested OSINT signal, normalized across sources, with embedding vector |
| `market_signals` | Join table — same signal scored independently against each market |
| `briefs` | LLM-generated intelligence briefs (JSONB `key_signals`) |
| `probability_history` | Time-series log of Polymarket probability for charting |
| `user_subscriptions` | Tracks which users are watching which markets, with alert thresholds |
| `users` | User accounts and authentication |

---

## Demo
### Subscribe to a market
![Demo Gif](/docs/images/demo-1.gif)

### Spawn Dynamic Agents
![Demo Gif](/docs/images/demo-2.gif)

### Classify Signals
![Demo Gif](/docs/images/demo-3.gif)

### Generate Update Briefs
![Demo Gif](/docs/images/demo-4.gif)

---

## What I learned

1. My main goal for this project was to learn Elixir. I avoided letting agents write the code, and wrote most of it by hand, until I had made the majority of the agents. I'm not a master yet, but I understand Elixir much more now. I have experience building in Laravel, and I found that Laravel + Livewire is a pretty close approximation to Phoenix + LiveView, so the learning curve wasn't crazy coming in. 
2. One of the other major concepts I learned was OTP principles like GenServers, agents, and supervision. My favorite part about the app is subscrbing to a question, and seeing a group of agents spin up automatically. OTP is such a cool feature of Erlang and Elixir and I was surpised how easy it is to build some pretty sophisticated supervision trees that would be a huge pain in node or python. 
3. I really liked following the data modeling end-to-end. Starting with designing the ERD, and then working with Ecto to make an application layer for the data was really helpful and interesting. I also learned a lot about using Postgres in production while tryig to figure out the database urls and SSL for the connections. 

---

## AI integration

Oracle integrates AI in two places:

- **Embeddings (OpenAI `text-embedding-3-small`)** — every market question and every ingested signal is embedded into a 1536-dim vector. Relevance scoring is cosine similarity against `markets.question_embedding`, stored in pgvector.
- **LLM synthesis** — I used `gpt-4o` to make a synthesis of the top signals over a relevance threshold and pass in the signals and the curent market probability. This is pretty cheap and stays grounded in the signals. 

---

## How I used AI to build this project

I used Claude in several ways:

#### Claude.ai project
I used the project feature in the claude web app to create a context aware base for desinging architechture. This was really helpful in keeping all my relevant documents in one place, since the project uses RAG to answer questions about your project.

One of the biggest issues I ran into was syncing context across the web project and my local claude.md context. They don't have a feature like this right now, but If I was going to build something else, it would be to sync context between projects and claude.md. I prefer the web interface for planning, and it helps think through things, while Claude Code just wants to start building. 

#### Claude Code
This was my primary driver for building the project. I primarily used claude as a tutor instead of having it write all of the code for me. I built the majority of the project by hand while asking claude code syntax and conceptual questions while trying to learn Elixir. When I got to the last couple agents I had claude right them however. 

---

## Why this project is interesting to me

I am not very into gambling, and I primarily started this project because I was interested in how oil prices were being impacted by the war in Iran. I thought Polymarket provides a good way to aggregate and access economic events, and it was a good starting place, and has a good API. 

Also I wanted to learn Elixir and tried to find a project where the fan out and horizontal concurrency of the langauge would be effective. Research agents fit that pretty well. I want to keep going with this project and ditch polymarket, and just let users put their own questions that spawn a research swarm. I also want to make the project more agentic by having agents make decisions based on what research is saying. And adding in things like websearch and integrations with Slack and BlueSky. 

---

## System design

### Concurrency

Each data source runs as an independent GenServer under OTP supervision. Agents fall into three tiers:

- **Global static** — always-on agents that fan out across every active market: `PolymarketAgent`, `NewsAgent` (RSS), `EconomicAgent` (FRED), `CongressAgent`.
- **Dynamic by category** — spawned when a market in that category is subscribed, terminated when the last subscriber leaves: `GdeltAgent`, `HackerNewsAgent`.
- **Dynamic per market** — one `SynthesisAgent` per subscribed market, registered via `{:via, Registry, {Oracle.AgentRegistry, {module, key}}}`.

Polling agents share the `Oracle.Agents.Base` behaviour (poll loop + fan-out scoring); each implements `fetch/1`, `relevance_context/1`, and `poll_interval/0`. There is no Broadway pipeline — each agent owns the full signal lifecycle (fetch → embed → score → upsert).

### Failover

- **Let-it-crash** — agents crash on unrecoverable errors; the supervisor restarts them. Crashes are isolated by the `:one_for_one` strategy, so a failing `GdeltAgent` does not take down `EconomicAgent`.
- **Restart intensity** — `max_restarts: 3, max_seconds: 5` prevents crash loops from masking real failures.
- **Transient HTTP failures** — `Oracle.HTTP` (Req-based) retries 4 times with exponential backoff (1s/2s/4s) on 429/5xx; non-retryable on 4xx auth errors.
- **Malformed data** — discarded silently (`{:ok, []}`) rather than crashing the agent.
- **Deduplication** — signals upsert by URL via `ON CONFLICT DO NOTHING`, so a restart-then-refetch never produces duplicates.

### Performance

- **Batch embeddings** — agents batch all signals from a poll cycle into a single OpenAI embeddings call.
- **pgvector IVFFlat index** on `signals.embedding` for fast similarity queries (deferred until sufficient data exists).
- **Redis cache** (Redix) for hot reads — latest brief and top signals per market — to keep LiveView responsive without hammering Postgres.
- **Threshold-gated synthesis** — `SynthesisAgent` runs on a 30-min timer but only generates a new brief when 5+ new signals have arrived since the last one, capping LLM cost.
- **PubSub push to LiveView** — no client polling; new signals/briefs broadcast on `Phoenix.PubSub` and rendered immediately.

### Scaling

- Horizontally scaling Phoenix nodes is straightforward (LiveView is stateless given external Postgres + Redis + PubSub backplane). Polling agents would need a singleton-per-cluster strategy (`:global` registration or a leader-elected supervisor) to avoid duplicate ingestion.
- Cost scales with **active markets × data sources**, not subscribers — adding a new subscriber to an already-watched market is free; adding a new market triggers one fan-out scoring pass per incoming signal.
- See [docs/cost_analysis.md](./docs/cost_analysis.md) for embeddings/LLM cost projections.

### Authentication

Phoenix-native auth (`phx.gen.auth`). Sessions are server-rendered; user identity drives `user_subscriptions` and per-user alert thresholds.

---

## Tech stack

| Layer | Technology |
|---|---|
| Application | Elixir / OTP |
| Web framework | Phoenix LiveView |
| Database | Postgres + pgvector |
| Cache | Redis (Redix) |
| HTTP client | Req |
| Embeddings | OpenAI `text-embedding-3-small` |
| LLM synthesis | OpenAI / Claude |

## Data sources

| Source | Agent | Poll interval |
|---|---|---|
| Polymarket API | `PolymarketAgent` | 2 min |
| News RSS (AP, BBC, NPR) | `NewsAgent` | 5 min |
| GDELT (per category) | `GdeltAgent` | 15 min |
| Hacker News (per category) | `HackerNewsAgent` | 10 min |
| FRED (Federal Reserve) | `EconomicAgent` | 1 hr |
| Congress.gov | `CongressAgent` | 30 min |

---

## Running locally

```bash
# Prerequisites: Elixir 1.17+, Postgres 16+ with pgvector, Redis

git clone https://github.com/ianjrobertson/cs-452-final-project.git
cd cs-452-final-project
mix setup

cp .env.example .env
# Add: OPENAI_API_KEY, FRED_API_KEY, CONGRESS_API_KEY

mix phx.server
# Visit http://localhost:4000
```

---

## Project documents

- [Implementation plan](./docs/implementation_plan.md)
- [Architectural decision log](./docs/PROGRESS.md)
- [Database setup](./docs/DATABASE.md)
- [Cost analysis at scale](./docs/cost_analysis.md)
- [Work log](./work_log.md)

---

## License

MIT
