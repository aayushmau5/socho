# Load Testing

## Overview

A load test answers one question: how many participants can take a study at the same time before Socho gets slow or starts failing?

We answer it by simulating participants. A program on one machine pretends to be hundreds of browsers, each opening a study, waiting while the participant "takes" it, and posting the results. While it runs, it times every request. At the end it tells us how slow the slowest requests got and whether anything failed.

We use [Stampede](https://hex.pm/packages/stampede), an Elixir load testing library, to run the simulation.

We recommend reading [`loadtest/README.md`](../../loadtest/README.md) to setup and run a load test.

## Stampede 101

The [Stampede README](https://hexdocs.pm/stampede/readme.html) covers the basics well. This section is the short version, plus things you should know.

### The Words

- **Scenario**: a module with `use Stampede.Scenario`. Ours is `Socho.Load.Participant` in `participant.exs`.
- **VU** (virtual user): one simulated user. Each VU calls the scenario's `run/1` in a loop.
- **Iteration**: one call of `run/1`. For example: one participant's visit to a study.
- **Stages**: how the number of VUs changes over time. Ours ramps from 0 to 500 VUs over 60s, holds 500 for 2 minutes, then ramps to 0 over 10s.
- **Metric**: a number Stampede records. A **timing** is how long something took, such as `study.page`. A **counter** counts things, such as `iteration.errors`.
- **Check**: a pass/fail assertion, such as `"study page is 200"`. A failed check is recorded but does not stop the visit.
- **Threshold**: a rule the whole run must meet to pass, such as `{"study.page", p95: 500}`. If any threshold fails, `mix stampede.run` exits with status 1.

### The Callbacks

- `options/0` returns the stages, thresholds and other run options.
- `setup/1` runs once, before any VU starts. Whatever it returns reaches every VU as `vu.data`.
- `run/1` is one visit. If it raises, Stampede counts it under `iteration.errors`, prints the message in the summary, and starts the VU's next visit.

### The Functions

Requests, from `Stampede.HTTP`:

- `HTTP.get(url, cookies: true, metric: "study.page")` loads a page and times it under `study.page`.
- `HTTP.post(url, json: %{data: rows}, metric: "study.submit")` posts JSON. Use `form: %{...}` to post a form instead.
- `HTTP.csrf_token(html)` reads the CSRF token from a page, to send back as `x-csrf-token` or `_csrf_token`.
- `HTTP.clear_cookies()` forgets the VU's cookies, so its next request is a new visitor.

LiveView pages, from `Stampede.LiveView`:

- `LiveView.connect(url, cookies: true)` loads a LiveView page and joins it over a WebSocket.
- `LiveView.submit(view, "submit_password", %{"user" => params})` sends a form's `phx-submit` event.
- `LiveView.click(view, "event", %{})` sends a `phx-click` event.
- `LiveView.close(view)` closes the page's WebSocket.

Checks and metrics, from `Stampede`:

- `Stampede.check("study page is 200", page.status == 200)` records a pass or a fail, and returns the boolean.
- `Stampede.measure("name", fn -> ... end)` times a block of code.
- `Stampede.increment("name")` adds 1 to a counter.

Every request and LiveView call records its own timing, so most metrics need no extra code. Pass `metric:` to give a request your own name.

### Things to know

**Stampede is not a browser.** It runs no JavaScript and loads nothing on its own, so to simulate what a browser would do:

- Download the page's JS and CSS itself, by scanning the HTML for local `.js` and `.css` links.
- Read the CSRF token from the page's `<meta>` tag and sends it with the submit.
- For login, the LiveView form doesn't log you in. It tells the browser to POST a regular form to `/users/log-in`. Send that POST yourself.

**Responses are not gunzipped.** You can request for `accept-encoding: gzip`, as browsers do, so the server does the same compression work as in production. Stampede hands back the compressed body, so you need to unzip it before reading it.

**Cookies are per VU and opt-in.** Pass `cookies: true` on a request to send and keep cookies. `HTTP.clear_cookies()` at the start of each visit clears the cookie for that VU.

**One machine has limits.** Stampede and the server compete for CPU when they run on the same laptop. The progress line shows `load test busy: N%`. Above 90%, Stampede adds a warning to the summary, because its own delays are then part of the timings.

## Reading the Report

The summary prints when the run ends. It has up to four parts: a table of metrics, the checks, the thresholds, and the most frequent errors. `--html report.html` saves the same results with charts over time.

Here are some examples.

### The Metrics Table

```
  metric        count  rate/s     mean     p50     p90     p95     p99      max
  study.page     5120   27.10  210.4ms  150.2ms 402.1ms 955.9ms  1.40s    2.10s
```

- **count**: how many times it happened. **rate/s**: count per second over the run.
- **mean**: the average. Slow outliers pull it up, so it hides what most users saw.
- **p50, p90, p95, p99**: percentiles. p95 = 955.9ms means 95% of requests took 955.9ms or less, and the slowest 5% took longer. Our speed thresholds use p95.
- **max**: the single slowest one.

Stampede records some metrics on its own: `iteration` (one whole call of `run/1`), `iteration.errors`, and a timing for each call its clients make, such as `http.request`, `live.page`, `live.join` and `ws.connect`. A scenario names its own requests with `metric:`. The [load test README](../../loadtest/README.md#metrics) lists the metrics our scenario records.

A metric ending in `.errors`, such as `study.page.errors`, counts requests that failed or got a status of 400 or more.

### Checks

```
  checks
    100.0%  study page is 200 (5120 of 5120)
     98.2%  submit saved (4810 of 4898)
```

Each line is the share of times the check passed. Our thresholds allow no failed checks (`failed_rate: 0`), so anything under 100% fails the run.

### Thresholds

```
  thresholds
    FAIL  study.page p95 <= 500.00ms (955.90ms)
    FAIL  study.submit p95 <= 300.00ms (no samples)
    pass  iteration.errors count <= 0 (0)
```

Each line is a rule, then the actual value in brackets.

### Errors

```
  errors
    148x check "submit saved" failed with status 200
```

The messages come from `failure_message/1` in `participant.exs`. Stampede groups errors by exception type and shows one sample message, so one line can hide several different failures. If the count looks too high for its message, rerun with fewer VUs and watch the server logs.

## What to Do When Something Fails

### A timing shows "no samples"

No request of that kind finished during the run. Stampede fails a timing threshold with no samples, because it can't prove the rule held.

Reasons:

- **Short run**: the run ended before any VU finished its task.
- **Every visit failed earlier**: look at `iteration.errors` and the errors list. A failed page or asset raises before the submit.

### A p95 is over its threshold

Socho was too slow for at least 5% of requests. First rule out the test setup:

1. **Is it a dev server?** Dev reloads code, logs more, and doesn't gzip static files. Run against a deployed instance for real numbers.
2. **Is Stampede on the same machine?** Look for the "load test busy" warning. Run Stampede on another machine to measure the server alone.
3. **Did it get slow at one point?** Open the `--html` report or `--dashboard` and see when the timing climbed. If it climbs with the VU count, that is the server's real limit.

If it is still slow on a deployed instance, the cause is in the app.

### `iteration.errors` is above 0

Read the errors list. Each line is an exception that `run/1` raised, with how many times it happened. A scenario can turn its failures into readable messages before raising, as ours does in `failure_message/1`. The [load test README](../../loadtest/README.md#errors) lists our messages and how to fix each one.

A raw exception, such as a `MatchError`, means `run/1` hit a case the scenario doesn't handle. Fix the scenario before trusting the run's numbers.

## Further Reading

- [Stampede on HexDocs](https://hexdocs.pm/stampede): the full option list, in the `Stampede` module docs
