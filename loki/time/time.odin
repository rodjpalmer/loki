// loki:time — Date, Time, DateTime, TimeSpan, TimeZone, ISO 8601 / RFC 3339,
// custom format tokens, and OS locale formatting. Zero extra DLLs; thread-safe.
package loki_time

import "base:runtime"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"
import "core:time/datetime"
import "core:time/timezone"
import loki ".."

MODULE :: `
// loki:time — calendar dates, wall times, timezones, durations, and locale display.
//
//     import "loki:time";
//     time.DateTime now = try time.now();
//     print(now.to_iso(), now.format("YYYY-MM-DD HH:mm:ss zzz"));
//     print(now.format_locale(.Long, .Short, "en-US"));

enum Weekday { Sunday, Monday, Tuesday, Wednesday, Thursday, Friday, Saturday }
enum Month { January = 1, February, March, April, May, June, July, August, September, October, November, December }
enum DateStyle { Short, Medium, Long, Full }
enum TimeStyle { Short, Medium, Long }

struct TimeSpan {
    int nanos;

    float total_seconds() { return float(nanos) / 1000000000.0; }
    float total_millis()  { return float(nanos) / 1000000.0; }
    float total_minutes() { return float(nanos) / 60000000000.0; }
    float total_hours()   { return float(nanos) / 3600000000000.0; }
    float total_days()    { return float(nanos) / 86400000000000.0; }

    TimeSpan add(TimeSpan other) { return TimeSpan{ .nanos = nanos + other.nanos }; }
    TimeSpan sub(TimeSpan other) { return TimeSpan{ .nanos = nanos - other.nanos }; }
    TimeSpan neg()               { return TimeSpan{ .nanos = -nanos }; }
    TimeSpan abs()               { return TimeSpan{ .nanos = iabs(nanos) }; }
    string   to_string()         { return __span_str(nanos); }
}

struct TimeZone {
    string name;
}

struct Date {
    int year;
    int month;
    int day;

    Weekday weekday()     { return __date_weekday(year, month, day); }
    int     day_of_year() { return __date_doy(year, month, day); }
    bool    is_leap()     { return __is_leap_year(year); }
    int     days_in_month() { return __days_in_month(year, month); }
    Date    add_days(int n) { return __date_add_days(year, month, day, n); }
    int     diff_days(Date other) { return __date_diff_days(year, month, day, other.year, other.month, other.day); }
    int     compare(Date other) {
        if (year != other.year) return year < other.year ? -1 : 1;
        if (month != other.month) return month < other.month ? -1 : 1;
        if (day != other.day) return day < other.day ? -1 : 1;
        return 0;
    }
    string to_iso() { return __date_iso(year, month, day); }
    string format(string pattern, string locale = "") { return __format_parts(year, month, day, 0, 0, 0, 0, 0, "UTC", pattern, locale); }
    string format_locale(DateStyle style = .Medium, string locale = "") { return __date_locale(year, month, day, style, locale); }
}

struct Time {
    int hour;
    int minute;
    int second;
    int nano;

    int compare(Time other) {
        if (hour != other.hour) return hour < other.hour ? -1 : 1;
        if (minute != other.minute) return minute < other.minute ? -1 : 1;
        if (second != other.second) return second < other.second ? -1 : 1;
        if (nano != other.nano) return nano < other.nano ? -1 : 1;
        return 0;
    }
    string to_iso() { return __time_iso(hour, minute, second, nano); }
    string format(string pattern, string locale = "") { return __format_parts(2000, 1, 1, hour, minute, second, nano, 0, "UTC", pattern, locale); }
    string format_locale(TimeStyle style = .Short, string locale = "") { return __time_locale(hour, minute, second, nano, style, "", locale); }
}

struct DateTime {
    int year;
    int month;
    int day;
    int hour;
    int minute;
    int second;
    int nano;
    int offset_seconds;
    string tz_name;
    string tz_abbr;
    bool is_dst;

    Date      date()     { return Date{ .year = year, .month = month, .day = day }; }
    Time      time()     { return Time{ .hour = hour, .minute = minute, .second = second, .nano = nano }; }
    Weekday   weekday()  { return __date_weekday(year, month, day); }
    int       unix()     { return __dt_unix(this); }
    int       unix_ms()  { return __dt_unix_ms(this); }
    DateTime  to_utc()   { return __dt_to_utc(this); }
    DateTime! in_zone(string tz) { return __dt_in_zone(this, tz); }
    DateTime  add(TimeSpan span) { return __dt_add(this, span.nanos); }
    DateTime  sub(TimeSpan span) { return __dt_add(this, -span.nanos); }
    TimeSpan  diff(DateTime other) { return TimeSpan{ .nanos = __dt_diff(this, other) }; }
    int       compare(DateTime other) {
        int d = __dt_diff(this, other);
        return d < 0 ? -1 : (d > 0 ? 1 : 0);
    }
    string to_iso() { return __dt_iso(this); }
    string format(string pattern, string locale = "") {
        return __format_parts(year, month, day, hour, minute, second, nano, offset_seconds, tz_abbr, pattern, locale);
    }
    string format_locale(DateStyle dstyle = .Medium, TimeStyle tstyle = .Short, string locale = "") {
        return __dt_locale(this, dstyle, tstyle, locale);
    }
}

// TimeSpan constructors
extern TimeSpan from_nanos(int n);
extern TimeSpan from_millis(int ms);
extern TimeSpan from_seconds(float s);
extern TimeSpan from_minutes(float m);
extern TimeSpan from_hours(float h);
extern TimeSpan from_days(float d);

// TimeZone helpers
extern TimeZone  utc();
extern TimeZone  local();
extern TimeZone! zone(string name);

// Date & Time constructors / parsers
extern Date!     date(int year, int month, int day);
extern Date!     parse_date(string iso);
extern Date!     today(string tz = "local");
extern Time!     of_time(int hour, int minute, int second = 0, int nano = 0);
extern Time!     parse_time(string iso);

// DateTime constructors / parsers
extern DateTime! now(string tz = "local");
extern DateTime  now_utc();
extern DateTime! from_unix(int seconds, int nano = 0, string tz = "UTC");
extern DateTime! from_unix_ms(int ms, string tz = "UTC");
extern DateTime! datetime(int year, int month, int day, int hour = 0, int minute = 0, int second = 0, int nano = 0, string tz = "UTC");
extern DateTime! parse_iso(string text);

// Locale information
extern string   system_locale();
extern string[] month_names(string locale = "", bool abbrev = false);
extern string[] weekday_names(string locale = "", bool abbrev = false);
extern bool     uses_24h_clock(string locale = "");

// Internal bindings
extern string   __span_str(int nanos);
extern Weekday  __date_weekday(int y, int m, int d);
extern int      __date_doy(int y, int m, int d);
extern bool     __is_leap_year(int y);
extern int      __days_in_month(int y, int m);
extern Date     __date_add_days(int y, int m, int d, int delta);
extern int      __date_diff_days(int y1, int m1, int d1, int y2, int m2, int d2);
extern string   __date_iso(int y, int m, int d);
extern string   __date_locale(int y, int m, int d, DateStyle style, string locale);
extern string   __time_iso(int h, int m, int s, int nano);
extern string   __time_locale(int h, int m, int s, int nano, TimeStyle style, string tz_abbr, string locale);
extern int      __dt_unix(DateTime dt);
extern int      __dt_unix_ms(DateTime dt);
extern DateTime __dt_to_utc(DateTime dt);
extern DateTime! __dt_in_zone(DateTime dt, string tz);
extern DateTime __dt_add(DateTime dt, int nanos);
extern int      __dt_diff(DateTime a, DateTime b);
extern string   __dt_iso(DateTime dt);
extern string   __dt_locale(DateTime dt, DateStyle dstyle, TimeStyle tstyle, string locale);
extern string   __format_parts(int y, int mo, int d, int h, int mi, int s, int nano, int off_s, string abbr, string pat, string locale);
`

@(private) Date_Style :: enum i64 { Short, Medium, Long, Full }
@(private) Time_Style :: enum i64 { Short, Medium, Long }

@(private, rodata)
ENGLISH_MONTHS_LONG := [12]string{
	"January", "February", "March", "April", "May", "June",
	"July", "August", "September", "October", "November", "December",
}
@(private, rodata)
ENGLISH_MONTHS_SHORT := [12]string{
	"Jan", "Feb", "Mar", "Apr", "May", "Jun",
	"Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
}
@(private, rodata)
ENGLISH_WEEKDAYS_LONG := [7]string{
	"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
}
@(private, rodata)
ENGLISH_WEEKDAYS_SHORT := [7]string{
	"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat",
}

// --- Cached timezone regions -------------------------------------------------

@(private) tz_mu: sync.Mutex
@(private) tz_cache: map[string]^datetime.TZ_Region

@(private)
TZ_Spec :: struct {
	is_utc:        bool,
	is_fixed:      bool,
	fixed_seconds: i64,
	region:        ^datetime.TZ_Region,
	name:          string,
}

@(private)
parse_fixed_offset :: proc(s: string) -> (secs: i64, ok: bool) {
	// Accepts "+HH:MM", "-HH:MM", "+HHMM", "-HHMM"
	if len(s) != 5 && len(s) != 6 do return 0, false
	if s[0] != '+' && s[0] != '-' do return 0, false
	sign: i64 = -1 if s[0] == '-' else 1
	h, hok := strconv.parse_int(s[1:3])
	if !hok || h < 0 || h > 23 do return 0, false
	m_start := 4 if len(s) == 6 && s[3] == ':' else (3 if len(s) == 5 else -1)
	if m_start < 0 do return 0, false
	m, mok := strconv.parse_int(s[m_start:m_start + 2])
	if !mok || m < 0 || m > 59 do return 0, false
	return sign * (i64(h) * 3600 + i64(m) * 60), true
}

@(private)
resolve_tz :: proc(name: string) -> (spec: TZ_Spec, ok: bool) {
	if name == "" || name == "UTC" || name == "Z" || name == "Etc/UTC" || name == "GMT" {
		return TZ_Spec{is_utc = true, name = "UTC"}, true
	}
	if secs, fok := parse_fixed_offset(name); fok {
		return TZ_Spec{is_fixed = true, fixed_seconds = secs, name = format_offset(secs, true)}, true
	}
	sync.mutex_lock(&tz_mu)
	defer sync.mutex_unlock(&tz_mu)
	if tz_cache == nil {
		tz_cache = make(map[string]^datetime.TZ_Region, 16, runtime.heap_allocator())
	}
	if reg, found := tz_cache[name]; found {
		if reg == nil do return TZ_Spec{is_utc = true, name = "UTC"}, true
		return TZ_Spec{region = reg, name = reg.name}, true
	}
	reg, rok := timezone.region_load(name, runtime.heap_allocator())
	if !rok do return {}, false
	key := strings.clone(name, runtime.heap_allocator())
	tz_cache[key] = reg
	if reg == nil do return TZ_Spec{is_utc = true, name = "UTC"}, true
	return TZ_Spec{region = reg, name = reg.name}, true
}

@(private)
format_offset :: proc(offset_sec: i64, colon: bool) -> string {
	sign := '+' if offset_sec >= 0 else '-'
	a := offset_sec if offset_sec >= 0 else -offset_sec
	h := a / 3600
	m := (a % 3600) / 60
	if colon do return fmt.tprintf("%c%02d:%02d", sign, h, m)
	return fmt.tprintf("%c%02d%02d", sign, h, m)
}

@(private)
weekday_of :: proc(year, month, day: i64) -> int {
	if d, err := datetime.components_to_date(year, month, day); err == .None {
		if ord, oerr := datetime.date_to_ordinal(d); oerr == .None {
			return int(datetime.day_of_week(ord))
		}
	}
	return 0
}

// --- Value builders / readers ------------------------------------------------

@(private)
make_span :: proc(vm: ^loki.VM, nanos: i64) -> loki.Value {
	v := loki.vm_new_struct(vm, "time.TimeSpan")
	loki.struct_set_ptr(&v, "nanos", loki.int_value(nanos))
	return v
}

@(private)
make_date :: proc(vm: ^loki.VM, y, m, d: i64) -> loki.Value {
	v := loki.vm_new_struct(vm, "time.Date")
	loki.struct_set(v, "year", loki.int_value(y))
	loki.struct_set(v, "month", loki.int_value(m))
	loki.struct_set(v, "day", loki.int_value(d))
	return v
}

@(private)
make_time :: proc(vm: ^loki.VM, h, mi, s, nano: i64) -> loki.Value {
	v := loki.vm_new_struct(vm, "time.Time")
	loki.struct_set(v, "hour", loki.int_value(h))
	loki.struct_set(v, "minute", loki.int_value(mi))
	loki.struct_set(v, "second", loki.int_value(s))
	loki.struct_set(v, "nano", loki.int_value(nano))
	return v
}

@(private)
make_tz :: proc(vm: ^loki.VM, name: string) -> loki.Value {
	v := loki.vm_new_struct(vm, "time.TimeZone")
	loki.struct_set(v, "name", loki.vm_string(vm, name))
	return v
}

@(private)
make_datetime_from_instant :: proc(vm: ^loki.VM, instant: time.Time, spec: TZ_Spec) -> loki.Value {
	utc_dt, ok := time.time_to_datetime(instant)
	if !ok do return loki.vm_fail(vm, .Invalid, "time: instant out of range")

	out_dt := utc_dt
	off_secs: i64 = 0
	abbr := "UTC"
	tz_name := "UTC"
	is_dst := false

	if spec.is_fixed {
		off_secs = spec.fixed_seconds
		adj := time.time_add(instant, time.Duration(off_secs) * time.Second)
		if adt, aok := time.time_to_datetime(adj); aok do out_dt = adt
		tz_name = spec.name
		abbr = spec.name
	} else if !spec.is_utc && spec.region != nil {
		if ldt, lok := timezone.datetime_to_tz(utc_dt, spec.region); lok {
			out_dt = ldt
			if lt, ltok := time.datetime_to_time(datetime.DateTime{date = ldt.date, time = ldt.time}); ltok {
				off_secs = (lt._nsec - instant._nsec) / i64(time.Second)
			}
			if sn, sok := timezone.shortname(ldt); sok && sn != "" do abbr = sn
			if d, dok := timezone.dst(ldt); dok do is_dst = d
			tz_name = spec.region.name if spec.region.name != "" else spec.name
		}
	}

	v := loki.vm_new_struct(vm, "time.DateTime")
	loki.struct_set(v, "year", loki.int_value(out_dt.year))
	loki.struct_set(v, "month", loki.int_value(i64(out_dt.month)))
	loki.struct_set(v, "day", loki.int_value(i64(out_dt.day)))
	loki.struct_set(v, "hour", loki.int_value(i64(out_dt.hour)))
	loki.struct_set(v, "minute", loki.int_value(i64(out_dt.minute)))
	loki.struct_set(v, "second", loki.int_value(i64(out_dt.second)))
	loki.struct_set(v, "nano", loki.int_value(i64(out_dt.nano)))
	loki.struct_set(v, "offset_seconds", loki.int_value(off_secs))
	loki.struct_set(v, "tz_name", loki.vm_string(vm, tz_name))
	loki.struct_set(v, "tz_abbr", loki.vm_string(vm, abbr))
	loki.struct_set(v, "is_dst", loki.bool_value(is_dst))
	return v
}

@(private)
dt_field_i :: proc(v: loki.Value, name: string) -> i64 {
	f, _ := loki.struct_field(v, name)
	return loki.as_int(f)
}

@(private)
dt_field_s :: proc(v: loki.Value, name: string) -> string {
	f, _ := loki.struct_field(v, name)
	return loki.as_string(f)
}

@(private)
dt_to_instant :: proc(v: loki.Value) -> (time.Time, bool) {
	y := dt_field_i(v, "year")
	mo := dt_field_i(v, "month")
	d := dt_field_i(v, "day")
	h := dt_field_i(v, "hour")
	mi := dt_field_i(v, "minute")
	s := dt_field_i(v, "second")
	nano := dt_field_i(v, "nano")
	off := dt_field_i(v, "offset_seconds")
	local_t, ok := time.datetime_to_time(y, mo, d, h, mi, s, nano)
	if !ok do return {}, false
	return time.time_add(local_t, -time.Duration(off) * time.Second), true
}

// --- Custom token formatter --------------------------------------------------

@(private)
format_tokens :: proc(y, mo, d, h, mi, s, nano, off_s: i64, abbr, pat, locale: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	months_l := os_month_names(locale, false)
	months_s := os_month_names(locale, true)
	wds_l := os_weekday_names(locale, false)
	wds_s := os_weekday_names(locale, true)
	wd := weekday_of(y, mo, d)
	m_idx := clamp(mo, 1, 12) - 1
	h12 := h % 12
	if h12 == 0 do h12 = 12

	i := 0
	for i < len(pat) {
		// Single-quoted literal escape: 'text' ('' -> ')
		if pat[i] == '\'' {
			i += 1
			if i < len(pat) && pat[i] == '\'' {
				strings.write_byte(&b, '\'')
				i += 1
				continue
			}
			for i < len(pat) && pat[i] != '\'' {
				strings.write_byte(&b, pat[i])
				i += 1
			}
			if i < len(pat) do i += 1
			continue
		}
		rest := pat[i:]
		switch {
		case strings.has_prefix(rest, "YYYY"): fmt.sbprintf(&b, "%04d", y); i += 4
		case strings.has_prefix(rest, "YY"):   fmt.sbprintf(&b, "%02d", abs(y) % 100); i += 2
		case strings.has_prefix(rest, "MMMM"): strings.write_string(&b, months_l[m_idx]); i += 4
		case strings.has_prefix(rest, "MMM"):  strings.write_string(&b, months_s[m_idx]); i += 3
		case strings.has_prefix(rest, "MM"):   fmt.sbprintf(&b, "%02d", mo); i += 2
		case strings.has_prefix(rest, "M"):    fmt.sbprintf(&b, "%d", mo); i += 1
		case strings.has_prefix(rest, "DDDD"): strings.write_string(&b, wds_l[wd]); i += 4
		case strings.has_prefix(rest, "DDD"):  strings.write_string(&b, wds_s[wd]); i += 3
		case strings.has_prefix(rest, "DD"):   fmt.sbprintf(&b, "%02d", d); i += 2
		case strings.has_prefix(rest, "D"):    fmt.sbprintf(&b, "%d", d); i += 1
		case strings.has_prefix(rest, "HH"):   fmt.sbprintf(&b, "%02d", h); i += 2
		case strings.has_prefix(rest, "H"):    fmt.sbprintf(&b, "%d", h); i += 1
		case strings.has_prefix(rest, "hh"):   fmt.sbprintf(&b, "%02d", h12); i += 2
		case strings.has_prefix(rest, "h"):    fmt.sbprintf(&b, "%d", h12); i += 1
		case strings.has_prefix(rest, "mm"):   fmt.sbprintf(&b, "%02d", mi); i += 2
		case strings.has_prefix(rest, "m"):    fmt.sbprintf(&b, "%d", mi); i += 1
		case strings.has_prefix(rest, "ss"):   fmt.sbprintf(&b, "%02d", s); i += 2
		case strings.has_prefix(rest, "s"):    fmt.sbprintf(&b, "%d", s); i += 1
		case strings.has_prefix(rest, "SSS"):  fmt.sbprintf(&b, "%03d", nano / 1_000_000); i += 3
		case strings.has_prefix(rest, "zzz"):  strings.write_string(&b, abbr if abbr != "" else "UTC"); i += 3
		case strings.has_prefix(rest, "ZZ"):   strings.write_string(&b, format_offset(off_s, false)); i += 2
		case strings.has_prefix(rest, "Z"):    strings.write_string(&b, "Z" if off_s == 0 else format_offset(off_s, true)); i += 1
		case strings.has_prefix(rest, "A"):    strings.write_string(&b, "AM" if h < 12 else "PM"); i += 1
		case strings.has_prefix(rest, "a"):    strings.write_string(&b, "am" if h < 12 else "pm"); i += 1
		case:
			strings.write_byte(&b, pat[i])
			i += 1
		}
	}
	return strings.to_string(b)
}

// --- Registration ------------------------------------------------------------

register :: proc(vm: ^loki.VM) {
	loki.vm_add_module(vm, "loki:time", MODULE)

	// TimeSpan constructors
	loki.vm_bind(vm, "time.from_nanos",   proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_span(vm, a[0].i) })
	loki.vm_bind(vm, "time.from_millis",  proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_span(vm, a[0].i * 1_000_000) })
	loki.vm_bind(vm, "time.from_seconds", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_span(vm, i64(loki.as_float(a[0]) * 1e9)) })
	loki.vm_bind(vm, "time.from_minutes", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_span(vm, i64(loki.as_float(a[0]) * 60e9)) })
	loki.vm_bind(vm, "time.from_hours",   proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_span(vm, i64(loki.as_float(a[0]) * 3600e9)) })
	loki.vm_bind(vm, "time.from_days",    proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_span(vm, i64(loki.as_float(a[0]) * 86400e9)) })

	// TimeZone helpers
	loki.vm_bind(vm, "time.utc",   proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value { return make_tz(vm, "UTC") })
	loki.vm_bind(vm, "time.local", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if spec, ok := resolve_tz("local"); ok do return make_tz(vm, spec.name)
		return make_tz(vm, "local")
	})
	loki.vm_bind(vm, "time.zone", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		name := loki.as_string(a[0])
		spec, ok := resolve_tz(name)
		if !ok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", name)
		return make_tz(vm, spec.name)
	})

	// Date constructors
	loki.vm_bind(vm, "time.date", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		y, mo, d := a[0].i, a[1].i, a[2].i
		if err := datetime.validate(y, mo, d); err != .None {
			return loki.vm_fail(vm, .Invalid, "time: invalid date %d-%02d-%02d (%v)", y, mo, d, err)
		}
		return make_date(vm, y, mo, d)
	})
	loki.vm_bind(vm, "time.parse_date", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := strings.trim_space(loki.as_string(a[0]))
		parts := strings.split(s, "-", context.temp_allocator)
		if len(parts) != 3 do return loki.vm_fail(vm, .Invalid, "time: expected YYYY-MM-DD, got \"%s\"", s)
		y, yok := strconv.parse_i64_of_base(parts[0], 10)
		mo, mok := strconv.parse_i64_of_base(parts[1], 10)
		d, dok := strconv.parse_i64_of_base(parts[2], 10)
		if !yok || !mok || !dok || datetime.validate(y, mo, d) != .None {
			return loki.vm_fail(vm, .Invalid, "time: invalid ISO date \"%s\"", s)
		}
		return make_date(vm, y, mo, d)
	})
	loki.vm_bind(vm, "time.today", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tz := loki.as_string(a[0])
		spec, ok := resolve_tz(tz)
		if !ok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", tz)
		dt := make_datetime_from_instant(vm, time.now(), spec)
		if loki.is_error(dt) do return dt
		defer loki.vm_release(vm, dt)
		return make_date(vm, dt_field_i(dt, "year"), dt_field_i(dt, "month"), dt_field_i(dt, "day"))
	})

	// Time constructors
	loki.vm_bind(vm, "time.of_time", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		h, mi, s, nano := a[0].i, a[1].i, a[2].i, a[3].i
		if err := datetime.validate(h, mi, s, nano); err != .None {
			return loki.vm_fail(vm, .Invalid, "time: invalid time %02d:%02d:%02d (%v)", h, mi, s, err)
		}
		return make_time(vm, h, mi, s, nano)
	})
	loki.vm_bind(vm, "time.parse_time", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := strings.trim_space(loki.as_string(a[0]))
		main := s
		nano: i64 = 0
		if dot := strings.index_byte(s, '.'); dot >= 0 {
			main = s[:dot]
			frac := s[dot + 1:]
			if len(frac) == 0 do return loki.vm_fail(vm, .Invalid, "time: invalid ISO time \"%s\"", s)
			scale: i64 = 100_000_000
			for b in transmute([]u8)frac {
				if b < '0' || b > '9' do return loki.vm_fail(vm, .Invalid, "time: invalid ISO time \"%s\"", s)
				nano += i64(b - '0') * scale
				scale /= 10
				if scale == 0 do break
			}
		}
		parts := strings.split(main, ":", context.temp_allocator)
		if len(parts) < 2 || len(parts) > 3 do return loki.vm_fail(vm, .Invalid, "time: expected HH:MM[:SS], got \"%s\"", s)
		h, hok := strconv.parse_i64_of_base(parts[0], 10)
		mi, mok := strconv.parse_i64_of_base(parts[1], 10)
		sec: i64 = 0
		sok := true
		if len(parts) == 3 do sec, sok = strconv.parse_i64_of_base(parts[2], 10)
		if !hok || !mok || !sok || datetime.validate(h, mi, sec, nano) != .None {
			return loki.vm_fail(vm, .Invalid, "time: invalid ISO time \"%s\"", s)
		}
		return make_time(vm, h, mi, sec, nano)
	})

	// DateTime constructors
	loki.vm_bind(vm, "time.now", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		tz := loki.as_string(a[0])
		spec, ok := resolve_tz(tz)
		if !ok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", tz)
		return make_datetime_from_instant(vm, time.now(), spec)
	})
	loki.vm_bind(vm, "time.now_utc", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return make_datetime_from_instant(vm, time.now(), TZ_Spec{is_utc = true, name = "UTC"})
	})
	loki.vm_bind(vm, "time.from_unix", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		secs, nano, tz := a[0].i, a[1].i, loki.as_string(a[2])
		spec, ok := resolve_tz(tz)
		if !ok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", tz)
		return make_datetime_from_instant(vm, time.unix(secs, nano), spec)
	})
	loki.vm_bind(vm, "time.from_unix_ms", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		ms, tz := a[0].i, loki.as_string(a[1])
		spec, ok := resolve_tz(tz)
		if !ok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", tz)
		secs := ms / 1000
		rem := ms % 1000
		if rem < 0 { secs -= 1; rem += 1000 }
		return make_datetime_from_instant(vm, time.unix(secs, rem * 1_000_000), spec)
	})
	loki.vm_bind(vm, "time.datetime", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		y, mo, d := a[0].i, a[1].i, a[2].i
		h, mi, s, nano := a[3].i, a[4].i, a[5].i, a[6].i
		tz := loki.as_string(a[7])
		if err := datetime.validate(y, mo, d); err != .None {
			return loki.vm_fail(vm, .Invalid, "time: invalid date %d-%02d-%02d (%v)", y, mo, d, err)
		}
		if err := datetime.validate(h, mi, s, nano); err != .None {
			return loki.vm_fail(vm, .Invalid, "time: invalid time %02d:%02d:%02d (%v)", h, mi, s, err)
		}
		spec, ok := resolve_tz(tz)
		if !ok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", tz)
		wall, wok := time.datetime_to_time(y, mo, d, h, mi, s, nano)
		if !wok do return loki.vm_fail(vm, .Invalid, "time: datetime out of range")
		// Convert wall clock time in `spec` back to UTC instant
		instant := wall
		if spec.is_fixed {
			instant = time.time_add(wall, -time.Duration(spec.fixed_seconds) * time.Second)
		} else if !spec.is_utc && spec.region != nil {
			wall_dt := datetime.DateTime{
				date = {year = y, month = i8(mo), day = i8(d)},
				time = {hour = i8(h), minute = i8(mi), second = i8(s), nano = i32(nano)},
				tz   = spec.region,
			}
			if udt, uok := timezone.datetime_to_utc(wall_dt); uok {
				if ut, utok := time.datetime_to_time(udt); utok do instant = ut
			}
		}
		return make_datetime_from_instant(vm, instant, spec)
	})
	loki.vm_bind(vm, "time.parse_iso", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		raw := strings.trim_space(loki.as_string(a[0]))
		// Support RFC 3339 with arbitrary fractional digits (e.g. .123456Z or .123+08:00)
		// by parsing date, T/space, time, optional fractional seconds, and Z or +/-HH:MM.
		if len(raw) < 19 do return loki.vm_fail(vm, .Invalid, "time: invalid ISO 8601 datetime \"%s\"", raw)
		sep := raw[10]
		if raw[4] != '-' || raw[7] != '-' || (sep != 'T' && sep != 't' && sep != ' ') || raw[13] != ':' || raw[16] != ':' {
			return loki.vm_fail(vm, .Invalid, "time: invalid ISO 8601 datetime \"%s\"", raw)
		}
		y, yok := strconv.parse_i64_of_base(raw[0:4], 10)
		mo, mok := strconv.parse_i64_of_base(raw[5:7], 10)
		d, dok := strconv.parse_i64_of_base(raw[8:10], 10)
		h, hok := strconv.parse_i64_of_base(raw[11:13], 10)
		mi, miok := strconv.parse_i64_of_base(raw[14:16], 10)
		s, sok := strconv.parse_i64_of_base(raw[17:19], 10)
		if !yok || !mok || !dok || !hok || !miok || !sok {
			return loki.vm_fail(vm, .Invalid, "time: invalid ISO 8601 datetime \"%s\"", raw)
		}
		idx := 19
		nano: i64 = 0
		if idx < len(raw) && raw[idx] == '.' {
			idx += 1
			start := idx
			scale: i64 = 100_000_000
			for idx < len(raw) && raw[idx] >= '0' && raw[idx] <= '9' {
				if scale > 0 {
					nano += i64(raw[idx] - '0') * scale
					scale /= 10
				}
				idx += 1
			}
			if idx == start do return loki.vm_fail(vm, .Invalid, "time: invalid fractional seconds in \"%s\"", raw)
		}
		if datetime.validate(y, mo, d) != .None || datetime.validate(h, mi, s, nano) != .None {
			return loki.vm_fail(vm, .Invalid, "time: out-of-range components in \"%s\"", raw)
		}
		tz_part := raw[idx:]
		spec := TZ_Spec{is_utc = true, name = "UTC"}
		if tz_part == "" || tz_part == "Z" || tz_part == "z" {
			spec = TZ_Spec{is_utc = true, name = "UTC"}
		} else if off, fok := parse_fixed_offset(tz_part); fok {
			spec = TZ_Spec{is_fixed = true, fixed_seconds = off, name = format_offset(off, true)}
		} else {
			return loki.vm_fail(vm, .Invalid, "time: invalid timezone suffix \"%s\" in \"%s\"", tz_part, raw)
		}
		wall, wok := time.datetime_to_time(y, mo, d, h, mi, s, nano)
		if !wok do return loki.vm_fail(vm, .Invalid, "time: datetime out of range \"%s\"", raw)
		instant := time.time_add(wall, -time.Duration(spec.fixed_seconds) * time.Second) if spec.is_fixed else wall
		return make_datetime_from_instant(vm, instant, spec)
	})

	// Locale info
	loki.vm_bind(vm, "time.system_locale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, os_system_locale())
	})
	loki.vm_bind(vm, "time.month_names", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		names := os_month_names(loki.as_string(a[0]), loki.as_bool(a[1]))
		items: [12]loki.Value
		for n, i in names do items[i] = loki.vm_string(vm, n)
		return loki.vm_new_slice(vm, "string", items[:])
	})
	loki.vm_bind(vm, "time.weekday_names", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		names := os_weekday_names(loki.as_string(a[0]), loki.as_bool(a[1]))
		items: [7]loki.Value
		for n, i in names do items[i] = loki.vm_string(vm, n)
		return loki.vm_new_slice(vm, "string", items[:])
	})
	loki.vm_bind(vm, "time.uses_24h_clock", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(os_uses_24h(loki.as_string(a[0])))
	})

	// Internal helpers
	loki.vm_bind(vm, "time.__span_str", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		n := a[0].i
		if n == 0 do return loki.vm_string(vm, "0s")
		sign := "-" if n < 0 else ""
		u := -n if n < 0 else n
		days := u / 86_400_000_000_000; u %= 86_400_000_000_000
		hrs  := u / 3_600_000_000_000;  u %= 3_600_000_000_000
		mins := u / 60_000_000_000;     u %= 60_000_000_000
		secs := u / 1_000_000_000;      u %= 1_000_000_000
		ms   := u / 1_000_000
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, sign)
		if days > 0 do fmt.sbprintf(&b, "%dd", days)
		if hrs  > 0 do fmt.sbprintf(&b, "%dh", hrs)
		if mins > 0 do fmt.sbprintf(&b, "%dm", mins)
		if secs > 0 || (days == 0 && hrs == 0 && mins == 0 && ms == 0) {
			if ms > 0 do fmt.sbprintf(&b, "%d.%03ds", secs, ms)
			else do fmt.sbprintf(&b, "%ds", secs)
		} else if ms > 0 {
			fmt.sbprintf(&b, "%dms", ms)
		}
		return loki.vm_string(vm, strings.to_string(b))
	})

	loki.vm_bind(vm, "time.__date_weekday", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.int_value(i64(weekday_of(a[0].i, a[1].i, a[2].i)))
	})
	loki.vm_bind(vm, "time.__date_doy", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if d, err := datetime.components_to_date(a[0].i, a[1].i, a[2].i); err == .None {
			if doy, derr := datetime.day_number(d); derr == .None do return loki.int_value(i64(doy))
		}
		return loki.int_value(0)
	})
	loki.vm_bind(vm, "time.__is_leap_year", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.bool_value(datetime.is_leap_year(a[0].i))
	})
	loki.vm_bind(vm, "time.__days_in_month", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if n, err := datetime.last_day_of_month(a[0].i, i8(a[1].i)); err == .None {
			return loki.int_value(i64(n))
		}
		return loki.int_value(0)
	})
	loki.vm_bind(vm, "time.__date_add_days", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		d, err := datetime.components_to_date(a[0].i, a[1].i, a[2].i)
		if err != .None do return make_date(vm, a[0].i, a[1].i, a[2].i)
		if res, aerr := datetime.add_days_to_date(d, a[3].i); aerr == .None {
			return make_date(vm, res.year, i64(res.month), i64(res.day))
		}
		return make_date(vm, a[0].i, a[1].i, a[2].i)
	})
	loki.vm_bind(vm, "time.__date_diff_days", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		d1, e1 := datetime.components_to_date(a[0].i, a[1].i, a[2].i)
		d2, e2 := datetime.components_to_date(a[3].i, a[4].i, a[5].i)
		if e1 != .None || e2 != .None do return loki.int_value(0)
		o1, oe1 := datetime.date_to_ordinal(d1)
		o2, oe2 := datetime.date_to_ordinal(d2)
		if oe1 != .None || oe2 != .None do return loki.int_value(0)
		return loki.int_value(i64(o1) - i64(o2))
	})
	loki.vm_bind(vm, "time.__date_iso", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, fmt.tprintf("%04d-%02d-%02d", a[0].i, a[1].i, a[2].i))
	})
	loki.vm_bind(vm, "time.__date_locale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, os_format_date(a[0].i, a[1].i, a[2].i, Date_Style(a[3].i), loki.as_string(a[4])))
	})
	loki.vm_bind(vm, "time.__time_iso", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		if a[3].i > 0 {
			return loki.vm_string(vm, fmt.tprintf("%02d:%02d:%02d.%03d", a[0].i, a[1].i, a[2].i, a[3].i / 1_000_000))
		}
		return loki.vm_string(vm, fmt.tprintf("%02d:%02d:%02d", a[0].i, a[1].i, a[2].i))
	})
	loki.vm_bind(vm, "time.__time_locale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		return loki.vm_string(vm, os_format_time(a[0].i, a[1].i, a[2].i, a[3].i, Time_Style(a[4].i), loki.as_string(a[5]), loki.as_string(a[6])))
	})
	loki.vm_bind(vm, "time.__dt_unix", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t, ok := dt_to_instant(a[0])
		if !ok do return loki.int_value(0)
		return loki.int_value(time.to_unix_seconds(t))
	})
	loki.vm_bind(vm, "time.__dt_unix_ms", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t, ok := dt_to_instant(a[0])
		if !ok do return loki.int_value(0)
		return loki.int_value(time.to_unix_nanoseconds(t) / 1_000_000)
	})
	loki.vm_bind(vm, "time.__dt_to_utc", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t, ok := dt_to_instant(a[0])
		if !ok do return make_datetime_from_instant(vm, {}, TZ_Spec{is_utc = true, name = "UTC"})
		return make_datetime_from_instant(vm, t, TZ_Spec{is_utc = true, name = "UTC"})
	})
	loki.vm_bind(vm, "time.__dt_in_zone", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t, ok := dt_to_instant(a[0])
		if !ok do return loki.vm_fail(vm, .Invalid, "time: invalid datetime")
		tz := loki.as_string(a[1])
		spec, zok := resolve_tz(tz)
		if !zok do return loki.vm_fail(vm, .NotFound, "time: unknown timezone \"%s\"", tz)
		return make_datetime_from_instant(vm, t, spec)
	})
	loki.vm_bind(vm, "time.__dt_add", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t, ok := dt_to_instant(a[0])
		if !ok { loki.vm_retain(vm, a[0]); return a[0] }
		t2 := time.time_add(t, time.Duration(a[1].i))
		tz_name := dt_field_s(a[0], "tz_name")
		spec, zok := resolve_tz(tz_name)
		if !zok {
			spec = TZ_Spec{is_fixed = true, fixed_seconds = dt_field_i(a[0], "offset_seconds"), name = tz_name}
		}
		return make_datetime_from_instant(vm, t2, spec)
	})
	loki.vm_bind(vm, "time.__dt_diff", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		t1, ok1 := dt_to_instant(a[0])
		t2, ok2 := dt_to_instant(a[1])
		if !ok1 || !ok2 do return loki.int_value(0)
		return loki.int_value(t1._nsec - t2._nsec)
	})
	loki.vm_bind(vm, "time.__dt_iso", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		v := a[0]
		y, mo, d := dt_field_i(v, "year"), dt_field_i(v, "month"), dt_field_i(v, "day")
		h, mi, s, nano := dt_field_i(v, "hour"), dt_field_i(v, "minute"), dt_field_i(v, "second"), dt_field_i(v, "nano")
		off := dt_field_i(v, "offset_seconds")
		tz_s := "Z" if off == 0 else format_offset(off, true)
		if nano > 0 {
			return loki.vm_string(vm, fmt.tprintf("%04d-%02d-%02dT%02d:%02d:%02d.%03d%s", y, mo, d, h, mi, s, nano / 1_000_000, tz_s))
		}
		return loki.vm_string(vm, fmt.tprintf("%04d-%02d-%02dT%02d:%02d:%02d%s", y, mo, d, h, mi, s, tz_s))
	})
	loki.vm_bind(vm, "time.__dt_locale", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		v := a[0]
		dstyle, tstyle, locale := Date_Style(a[1].i), Time_Style(a[2].i), loki.as_string(a[3])
		ds := os_format_date(dt_field_i(v, "year"), dt_field_i(v, "month"), dt_field_i(v, "day"), dstyle, locale)
		ts := os_format_time(dt_field_i(v, "hour"), dt_field_i(v, "minute"), dt_field_i(v, "second"), dt_field_i(v, "nano"), tstyle, dt_field_s(v, "tz_abbr"), locale)
		return loki.vm_string(vm, fmt.tprintf("%s %s", ds, ts))
	})
	loki.vm_bind(vm, "time.__format_parts", proc(vm: ^loki.VM, a: []loki.Value) -> loki.Value {
		s := format_tokens(a[0].i, a[1].i, a[2].i, a[3].i, a[4].i, a[5].i, a[6].i, a[7].i, loki.as_string(a[8]), loki.as_string(a[9]), loki.as_string(a[10]))
		return loki.vm_string(vm, s)
	})
}
