# API — `loki:time`

Calendar dates, wall times, timezones (UTC, local, IANA names, fixed offsets), durations, ISO 8601 / RFC 3339 parsing, custom format tokens, and native OS locale display formatting. Zero extra DLLs, thread-safe. Source of truth: [`loki/time/time.odin`](../../../loki/time/time.odin).

```c
import "loki:time";

void! main() {
    time.DateTime now = try time.now();
    print(now.to_iso());
    print(now.format("DDDD, MMMM D, YYYY HH:mm zzz"));
    print(now.format_locale(.Long, .Short, "fr-FR"));
}
```

## Enums

- `time.Weekday`: `Sunday`, `Monday`, `Tuesday`, `Wednesday`, `Thursday`, `Friday`, `Saturday`
- `time.Month`: `January = 1` .. `December = 12`
- `time.DateStyle`: `Short`, `Medium`, `Long`, `Full`
- `time.TimeStyle`: `Short`, `Medium`, `Long`

## `time.TimeSpan`

Signed nanosecond duration (`int nanos`).

| Constructor / Method | Notes |
|---|---|
| `from_nanos(int n)`, `from_millis(int ms)` | exact integer constructors |
| `from_seconds(float s)`, `from_minutes(float m)`, `from_hours(float h)`, `from_days(float d)` | floating-point constructors |
| `total_seconds()`, `total_millis()`, `total_minutes()`, `total_hours()`, `total_days()` | `float` accessors |
| `add(TimeSpan)`, `sub(TimeSpan)`, `neg()`, `abs()`, `to_string()` | arithmetic & compact formatting (e.g. `"1h45m"`) |

## `time.Date`

Fields: `int year, month, day`.

| Constructor / Method | Notes |
|---|---|
| `Date! date(int year, int month, int day)` | validates calendar date (`.Invalid` on out-of-range dates like Feb 29 on non-leap years) |
| `Date! parse_date(string iso)` | parses `"YYYY-MM-DD"` |
| `Date! today(string tz = "local")` | today's date in `tz` |
| `weekday()`, `day_of_year()`, `is_leap()`, `days_in_month()` | calendar queries |
| `add_days(int n)`, `diff_days(Date other)`, `compare(Date other)` | arithmetic & ordering |
| `to_iso()`, `format(string pat, string locale = "")`, `format_locale(DateStyle style = .Medium, string locale = "")` | formatting |

## `time.Time`

Fields: `int hour, minute, second, nano`.

| Constructor / Method | Notes |
|---|---|
| `Time! of_time(int hour, int minute, int second = 0, int nano = 0)` | validates wall time |
| `Time! parse_time(string iso)` | parses `"HH:MM"`, `"HH:MM:SS"`, or `"HH:MM:SS.fff"` |
| `compare(Time other)`, `to_iso()`, `format(string pat, string locale = "")`, `format_locale(TimeStyle style = .Short, string locale = "")` | comparison & formatting |

## `time.DateTime` & `time.TimeZone`

`DateTime` fields: `year`, `month`, `day`, `hour`, `minute`, `second`, `nano`, `offset_seconds`, `tz_name`, `tz_abbr`, `is_dst`.

Timezone names accept `"UTC"`, `"local"`, IANA names (e.g. `"America/New_York"`, `"Asia/Tokyo"`, `"Europe/London"`), or fixed offsets (`"+08:00"`, `"-05:00"`). Unknown timezones return `.NotFound`.

| Constructor / Method | Notes |
|---|---|
| `TimeZone utc()`, `TimeZone local()`, `TimeZone! zone(string name)` | timezone helpers |
| `DateTime! now(string tz = "local")`, `DateTime now_utc()` | current wall/UTC time |
| `DateTime! from_unix(int seconds, int nano = 0, string tz = "UTC")` | from Unix epoch seconds |
| `DateTime! from_unix_ms(int ms, string tz = "UTC")` | from Unix epoch milliseconds |
| `DateTime! datetime(int y, int mo, int d, int h = 0, int mi = 0, int s = 0, int nano = 0, string tz = "UTC")` | validated constructor |
| `DateTime! parse_iso(string text)` | parses ISO 8601 / RFC 3339 timestamps (`Z` or `±HH:MM`) |
| `date()`, `time()`, `weekday()`, `unix()`, `unix_ms()` | component & epoch accessors |
| `to_utc()`, `DateTime! in_zone(string tz)` | timezone conversion |
| `add(TimeSpan)`, `sub(TimeSpan)`, `diff(DateTime) -> TimeSpan`, `compare(DateTime)` | arithmetic & ordering |
| `to_iso()`, `format(string pat, string locale = "")`, `format_locale(DateStyle d = .Medium, TimeStyle t = .Short, string locale = "")` | formatting |

### Format Tokens (`format(pattern, locale)`)

`YYYY`, `YY`, `MMMM` (full month), `MMM` (short month), `MM`, `M`, `DDDD` (full weekday), `DDD` (short weekday), `DD`, `D`, `HH` (24h), `H`, `hh` (12h), `h`, `mm`, `m`, `ss`, `s`, `SSS` (ms), `A`/`a` (AM/PM), `Z` (`Z` or `+08:00`), `ZZ` (`+0800`), `zzz` (tz abbreviation). Single-quoted text (`'at'`) is emitted verbatim.

## Locale Information

| Signature | Notes |
|---|---|
| `string system_locale()` | OS user locale tag (e.g. `"en-US"`) |
| `string[] month_names(string locale = "", bool abbrev = false)` | 12 localized month names (January..December) |
| `string[] weekday_names(string locale = "", bool abbrev = false)` | 7 localized weekday names (Sunday..Saturday) |
| `bool uses_24h_clock(string locale = "")` | whether the locale prefers 24-hour time |

Pass `""` for the OS user default locale, or a BCP-47 tag such as `"en-US"`, `"en-GB"`, `"fr-FR"`, `"de-DE"`, `"ja-JP"`. Keep parsing and wire serialization in ISO 8601 (`to_iso` / `parse_iso`).
