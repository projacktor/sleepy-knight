# Locale contract for the oracle endpoints

`POST /api/oracle`, `POST /api/morning-oracle` and `POST /api/sleep-plan` accept
an optional top-level string field `locale`. A request without it keeps the
legacy English behaviour: the same prompts, the same reply parsing and no
`locale` field in the response.

## Accepted values

The server normalises every value to exactly `en`, `ru` or `zh-Hans`:

| Input | Effective locale |
|---|---|
| `en` (any case, surrounding spaces ignored) | `en` |
| `ru` (any case) | `ru` |
| `zh`, `zh-CN`, `zh-SG`, `zh-Hans`, `zh-Hans-*`, `zh_hans` (any case) | `zh-Hans` |
| missing, empty, unknown (`fr`, `zh-Hant`, `ru-RU`, …) | `en` |

## Response echo

When the request carried a `locale` field, the JSON response carries the
effective locale in a top-level `"locale"` string (`"en"`, `"ru"` or
`"zh-Hans"`). The field is omitted when the request did not carry one, so
legacy clients see byte-identical responses. The Godot client uses this echo
to key its 24-hour sleep-plan cache.

## What is localised

Luma's prose follows the requested language:

- onboarding oracle: `reply.message`, each `reply.suggestions` entry and
  `reply.recommendation.reason`;
- morning oracle: `reply.message` and `reply.suggestions`;
- sleep plan: `lumaMessage`, `plan.reason` and every `plan.ritualSteps` entry;
- canned fallbacks and the `no_data` message;
- validation and service error text when the request locale is known.

For `en` the personas keep today's exact sentence (`English only, printable
ASCII only`). For `ru` and `zh-Hans` that sentence is replaced with:

- ru: `Reply in Russian only, no emoji. …`
- zh-Hans: `Reply in Simplified Chinese (简体中文) only — never Traditional
  Chinese — and no emoji. …`

The sanitiser is UTF-8 safe: it normalises CRLF/CR to LF, drops control
characters, trims and caps by runes, and keeps Cyrillic and Chinese
punctuation. Model text is no longer reduced to ASCII. Output for an `en`
request is unchanged for ASCII prose; the only intentional differences are
those required by the UTF-8 sanitiser (non-ASCII prose and line breaks are now
preserved instead of deleted).

## Language-neutral parts

These stay identical in every locale and must not be translated:

- JSON keys and field names (`turns`, `message`, `suggestions`, `bedTime`,
  `wakeTime`, `reason`, `bedMin`, `wakeMin`, `lumaMessage`, `plan`,
  `ritualSteps`, `stats`, …);
- clock strings `bedTime` / `wakeTime` and `avgBedTime` / `avgWakeTime` in
  ASCII `HH:MM` 24-hour form, and numeric minute values;
- enum-like values `status` (`ok`, `no_data`), `outcome`
  (`PERFECT`, `GOOD`, `BAD`, `TERRIBLE`, `MISSED`), region ids and schema
  names;
- numbers in `stats` and HTTP status codes.

The rate-limit and malformed-JSON responses stay in English because the body
cannot be read or trusted before they are written; the React Native client maps
HTTP status to its own catalog strings and never renders those `error` values.

## Cache

The Go server has no sleep-plan cache: every request regenerates the plan.
The client-side cache in `src/state/mifitStore.ts` (24 h TTL, single
`sleepPlan` field) must be keyed by locale when it is ported to the Godot
`MifitState`; otherwise a Russian plan could be shown after switching to
Chinese.
