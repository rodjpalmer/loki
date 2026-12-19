#+build !windows
package loki_time

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"

@(private)
os_system_locale :: proc() -> string {
	for key in ([]string{"LC_TIME", "LC_ALL", "LANG"}) {
		if v, ok := os.lookup_env(key, context.temp_allocator); ok && v != "" && v != "C" && v != "POSIX" {
			// Strip ".UTF-8" suffix and normalize "_" -> "-"
			s := v
			if dot := strings.index_byte(s, '.'); dot >= 0 do s = s[:dot]
			if at := strings.index_byte(s, '@'); at >= 0 do s = s[:at]
			norm, _ := strings.replace_all(s, "_", "-", context.temp_allocator)
			return norm
		}
	}
	return "en-US"
}

@(private)
os_month_names :: proc(locale: string, abbrev: bool) -> [12]string {
	_ = locale
	return ENGLISH_MONTHS_SHORT if abbrev else ENGLISH_MONTHS_LONG
}

@(private)
os_weekday_names :: proc(locale: string, abbrev: bool) -> [7]string {
	_ = locale
	return ENGLISH_WEEKDAYS_SHORT if abbrev else ENGLISH_WEEKDAYS_LONG
}

@(private)
os_uses_24h :: proc(locale: string) -> bool {
	loc := locale if locale != "" else os_system_locale()
	if strings.has_prefix(loc, "en-US") || strings.has_prefix(loc, "en_US") do return false
	return true
}

@(private)
os_format_date :: proc(year, month, day: i64, style: Date_Style, locale: string) -> string {
	_ = c.int(0)
	months_l := os_month_names(locale, false)
	months_s := os_month_names(locale, true)
	wds := os_weekday_names(locale, false)
	m := clamp(month, 1, 12) - 1
	switch style {
	case .Short:
		return fmt.tprintf("%04d-%02d-%02d", year, month, day)
	case .Medium:
		return fmt.tprintf("%s %d, %04d", months_s[m], day, year)
	case .Long:
		return fmt.tprintf("%s %d, %04d", months_l[m], day, year)
	case .Full:
		wd := weekday_of(year, month, day)
		return fmt.tprintf("%s, %s %d, %04d", wds[wd], months_l[m], day, year)
	}
	return fmt.tprintf("%04d-%02d-%02d", year, month, day)
}

@(private)
os_format_time :: proc(hour, minute, second, nano: i64, style: Time_Style, tz_abbr: string, locale: string) -> string {
	_ = nano
	use24 := os_uses_24h(locale)
	base: string
	if use24 {
		base = fmt.tprintf("%02d:%02d", hour, minute) if style == .Short else fmt.tprintf("%02d:%02d:%02d", hour, minute, second)
	} else {
		h12 := hour % 12
		if h12 == 0 do h12 = 12
		ampm := "AM" if hour < 12 else "PM"
		base = fmt.tprintf("%d:%02d %s", h12, minute, ampm) if style == .Short else fmt.tprintf("%d:%02d:%02d %s", h12, minute, second, ampm)
	}
	if style == .Long && tz_abbr != "" {
		return fmt.tprintf("%s %s", base, tz_abbr)
	}
	return base
}
