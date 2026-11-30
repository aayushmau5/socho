# Load testing

Simulates participants taking an IAT study, using [Stampede](https://hex.pm/packages/stampede).

If you are new to load testing or Stampede, we recommend reading [the load testing dev guide](../docs/dev-guides/08-load-testing.md) first.

- `Socho.LoadTest.Seed` (in `lib/socho/load_test/`) creates a client, two IAT studies (one public, one for the client) and participant accounts. Both studies come from `priv/load_test/iat_study.json`. It ships in the release, so a deployed instance can seeds itself.
- `participant.exs` is the scenario. Each virtual user (VU) is one visitor: it opens a study, loads its JS and CSS, waits while the study runs, and submits the results. Half the visits log in first and take the client study instead of the public one.
- `iat_submission.json` is the results every VU posts: the rows jsPsych sends when a participant finishes the study in `iat_study.json`.

The seed refuses any database without `loadtest` in its name, because a reseed deletes the seeded studies' submissions and sessions.

## Run (against a deployed instance)

The target is an instance whose `DATABASE_URL` points at a `socho_loadtest` database. Prefer a second deployment of the same image, for example a `socho-loadtest` Deployment with the same resources as prod. Switching the main instance to `socho_loadtest` also works.

On the instance:

1. Create the database and run the migrations against it.

   ```bash
   createdb -h HOST -U USER socho_loadtest
   ```

   ```bash
   kubectl exec deploy/socho-loadtest -- bin/migrate
   ```

2. Seed. It prints three `export` lines. Reseed before every run: an account that already submitted fails with "account already submitted". The study IDs stay the same across reseeds, so the exports only change when `accounts` does.

   ```bash
   kubectl exec deploy/socho-loadtest -- bin/socho rpc "Socho.LoadTest.Seed.run()"
   ```

   For a long or large run, seed more accounts:

   ```bash
   kubectl exec deploy/socho-loadtest -- bin/socho rpc "Socho.LoadTest.Seed.run(accounts: 20_000)"
   ```

   On a plain server, run the same command over ssh:

   ```bash
   ssh HOST 'bin/socho rpc "Socho.LoadTest.Seed.run()"'
   ```

On the Stampede machine:

3. Set the env vars, then run the scenario. The scenario reads the study IDs and account count from env vars, so paste the three `export` lines the seed printed in step 2. Point `SOCHO_BASE_URL` at the instance, using `https`: the release redirects plain HTTP for any host but localhost. [Env vars](#env-vars) lists every var.

   ```bash
   export SOCHO_PUBLIC_STUDY_ID=...  # from the seed output
   export SOCHO_CLIENT_STUDY_ID=...  # from the seed output
   export SOCHO_ACCOUNTS=...         # from the seed output
   export SOCHO_BASE_URL=https://loadtest.socho.example.com
   mix stampede.run loadtest/participant.exs
   ```

The default run ramps up to 500 VUs over 60s, holds for 2 minutes, then ramps down. VUs still taking the study at the end finish their visit and submit, for up to 2 minutes more. It exits with status 1 when a threshold fails. The stages and thresholds are in `options/0` in `participant.exs`.

Useful flags:

- `--vus 10 --duration 30s`: a small, quick run. Pair it with `SOCHO_THINK_SECONDS=1-3`, or each VU spends 30-90s on the study and the run waits that long for its submission.
- `--dashboard`: live charts at http://127.0.0.1:4040
- `--find-limit`: adds VUs until a threshold breaks, and reports the most that held

## Run (local)

1. Create the database.

   ```bash
   SOCHO_DB=socho_loadtest mix ecto.create
   ```

   ```bash
   SOCHO_DB=socho_loadtest mix ecto.migrate
   ```

2. Seed it. Reseed before every run.

   ```bash
   SOCHO_DB=socho_loadtest mix run -e "Socho.LoadTest.Seed.run()"
   ```

3. Start the server on the same database.

   ```bash
   SOCHO_DB=socho_loadtest mix phx.server
   ```

4. In another terminal, set the env vars and run the scenario. Paste the three `export` lines the seed printed in step 2: without them the scenario stops with a missing env var error. [Env vars](#env-vars) lists every var.

   ```bash
   export SOCHO_PUBLIC_STUDY_ID=...  # from the seed output
   export SOCHO_CLIENT_STUDY_ID=...  # from the seed output
   export SOCHO_ACCOUNTS=...         # from the seed output
   export SOCHO_BASE_URL=http://localhost:4000
   mix stampede.run loadtest/participant.exs
   ```

## Metrics

The report shows a timing for each of these. The [load testing dev guide](../docs/dev-guides/08-load-testing.md#reading-the-report) explains how to read them.

| Metric | What it times |
|---|---|
| `study.page` | `GET /study/:id`, the study page |
| `study.asset` | Each JS and CSS file the page links |
| `study.submit` | `POST /study/:id/user-data`, saving the results |
| `login.post` | `POST /users/log-in` |
| `live.page`, `live.join`, `live.event`, `ws.connect` | Recorded by Stampede's LiveView client during login and the dashboard visit |
| `iteration` | A whole visit, including the 30-90s wait. Expect about a minute |

## Errors

A failed visit shows up under `iteration.errors`, with one of these messages in the report's errors list:

| Message | Cause | Fix |
|---|---|---|
| `used every seeded account` | Each signed-in visit uses a new account, and they ran out | Reseed with more `accounts:` and update `SOCHO_ACCOUNTS` |
| `account already submitted: reseed before each run` | An account submitted in an earlier run | Reseed before every run |
| `check "study page is 200" failed with status 404` | Wrong study ID | Paste the `export` lines from the latest seed |
| `check "logged in" failed with status ...` | Login didn't redirect to `/dashboard` | Check the seed ran on the same database the server uses |
| `check "..." failed with status 500` | The server crashed on that request | Read the server logs |
| `participant failed: ...` | Anything else, such as a timeout or a closed connection | Read the reason. Timeouts under load mean the server is overloaded |

## Env vars

| Var | Used by | Default | What it does |
| --- | --- | --- | --- |
| `SOCHO_DB` | app | `socho_dev` | Database name in dev |
| `SOCHO_PUBLIC_STUDY_ID`, `SOCHO_CLIENT_STUDY_ID` | scenario | none | Printed by the seed |
| `SOCHO_ACCOUNTS` | scenario | none | Accounts the seed created. Printed by the seed |
| `SOCHO_BASE_URL` | scenario | none | Server to test |
| `LOGGED_IN_SHARE` | scenario | `0.5` | Share of visits that log in |
| `SOCHO_THINK_SECONDS` | scenario | `30-90` | Time a VU spends taking the study |

## Notes

- The seed keeps existing studies. If you change `priv/load_test/iat_study.json`, run `Socho.LoadTest.Seed.clear()` before reseeding, and export the new IDs. It deletes the seeded studies, accounts and client, and refuses any database without `loadtest` in its name.

  ```bash
  kubectl exec deploy/socho-loadtest -- bin/socho rpc "Socho.LoadTest.Seed.clear()"
  ```
- If the IAT template changes, refresh both files so the study and its results still match:
  1. Build the IAT in the study builder. On the study's settings page, click "Export Template" and save the file as `priv/load_test/iat_study.json`.
  2. Clear and reseed, as above.
  3. Take the seeded public study once in a browser, then copy its trials out of the database:

     ```bash
     psql socho_loadtest -Atc "SELECT jsonb_pretty(data->'trials') FROM study_submissions ORDER BY inserted_at DESC LIMIT 1" > loadtest/iat_submission.json
     ```
- A dev server is slower than production: it reloads code, logs more, and doesn't gzip static files. For realistic numbers, run against a deployed instance.
- At 500 VUs on one laptop, Stampede and the server compete for CPU. Timings from such a run include its own delays. Run Stampede on another machine to measure the server alone.
- Stampede groups errors by exception type and shows one sample message, so "148x" under one message can be several different failures.
