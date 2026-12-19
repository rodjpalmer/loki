#+build windows
package loki_time

import "core:fmt"
import "core:strings"
import "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	GetUserDefaultLocaleName :: proc(lpLocaleName: [^]u16, cchLocaleName: i32) -> i32 ---
	GetDateFormatEx :: proc(
		lpLocaleName: [^]u16,
		dwFlags: u32,
		lpDate: ^windows.SYSTEMTIME,
		lpFormat: [^]u16,
		lpDateStr: [^]u16,
		cchDate: i32,
		lpCalendar: [^]u16,
	) -> i32 ---
	GetTimeFormatEx :: proc(
		lpLocaleName: [^]u16,
		dwFlags: u32,
		lpTime: ^windows.SYSTEMTIME,
		lpFormat: [^]u16,
		lpTimeStr: [^]u16,
		cchTime: i32,
	) -> i32 ---
	GetLocaleInfoEx :: proc(
		lpLocaleName: [^]u16,
		LCType: u32,
		lpLCData: [^]u16,
		cchData: i32,
	) -> i32 ---
}

@(private) DATE_SHORTDATE        :: u32(0x00000001)
@(private) DATE_LONGDATE         :: u32(0x00000002)
@(private) TIME_NOSECONDS        :: u32(0x00000002)
@(private) LOCALE_SMONTHNAME1    :: u32(0x00000038)
@(private) LOCALE_SABBREVMONTH1  :: u32(0x00000044)
@(private) LOCALE_SDAYNAME1      :: u32(0x0000002A) // Monday .. Sunday = +6
@(private) LOCALE_SABBREVDAY1    :: u32(0x00000031) // Mon .. Sun = +6
@(private) LOCALE_STIMEFORMAT    :: u32(0x00001003)

@(private)
locale_wstr :: proc(locale: string) -> [^]u16 {
	if locale == "" do return nil // LOCALE_NAME_USER_DEFAULT
	// Normalize POSIX underscore form (e.g. "en_US") to BCP-47 hyphen form ("en-US")
	norm, _ := strings.replace_all(locale, "_", "-", context.temp_allocator)
	return raw_data(windows.utf8_to_utf16(norm, context.temp_allocator))
}

@(private)
os_system_locale :: proc() -> string {
	buf: [128]u16
	n := GetUserDefaultLocaleName(&buf[0], i32(len(buf)))
	if n <= 1 do return "en-US"
	s, err := windows.utf16_to_utf8(buf[:n - 1], context.temp_allocator)
	if err != nil || s == "" do return "en-US"
	return s
}

@(private)
os_locale_info :: proc(locale: string, lctype: u32) -> (string, bool) {
	loc := locale_wstr(locale)
	buf: [128]u16
	n := GetLocaleInfoEx(loc, lctype, &buf[0], i32(len(buf)))
	if n <= 1 do return "", false
	s, err := windows.utf16_to_utf8(buf[:n - 1], context.temp_allocator)
	if err != nil do return "", false
	return s, true
}

@(private)
os_month_names :: proc(locale: string, abbrev: bool) -> [12]string {
	out: [12]string
	base := LOCALE_SABBREVMONTH1 if abbrev else LOCALE_SMONTHNAME1
	for i in 0 ..< 12 {
		if s, ok := os_locale_info(locale, base + u32(i)); ok {
			out[i] = s
		} else {
			out[i] = ENGLISH_MONTHS_SHORT[i] if abbrev else ENGLISH_MONTHS_LONG[i]
		}
	}
	return out
}

@(private)
os_weekday_names :: proc(locale: string, abbrev: bool) -> [7]string {
	out: [7]string
	// Windows LOCALE_SDAYNAME1..7 is Monday..Sunday; Loki Weekday is Sunday(0)..Saturday(6).
	base := LOCALE_SABBREVDAY1 if abbrev else LOCALE_SDAYNAME1
	for wd in 0 ..< 7 {
		win_idx := u32(6) if wd == 0 else u32(wd - 1)
		if s, ok := os_locale_info(locale, base + win_idx); ok {
			out[wd] = s
		} else {
			out[wd] = ENGLISH_WEEKDAYS_SHORT[wd] if abbrev else ENGLISH_WEEKDAYS_LONG[wd]
		}
	}
	return out
}

@(private)
os_uses_24h :: proc(locale: string) -> bool {
	if tf, ok := os_locale_info(locale, LOCALE_STIMEFORMAT); ok {
		return strings.contains_rune(tf, 'H')
	}
	return false
}

@(private)
make_systime :: proc(year, month, day, hour, minute, second, nano: i64) -> windows.SYSTEMTIME {
	return windows.SYSTEMTIME{
		year         = u16(clamp(year, 1601, 9999)),
		month        = u16(clamp(month, 1, 12)),
		day_of_week  = u16(weekday_of(year, month, day)),
		day          = u16(clamp(day, 1, 31)),
		hour         = u16(clamp(hour, 0, 23)),
		minute       = u16(clamp(minute, 0, 59)),
		second       = u16(clamp(second, 0, 59)),
		milliseconds = u16(clamp(nano / 1_000_000, 0, 999)),
	}
}

@(private)
os_format_date :: proc(year, month, day: i64, style: Date_Style, locale: string) -> string {
	// Win32 SYSTEMTIME requires year >= 1601; fall back to ISO outside that range.
	if year < 1601 || year > 9999 {
		return fmt.tprintf("%04d-%02d-%02d", year, month, day)
	}
	st := make_systime(year, month, day, 0, 0, 0, 0)
	loc := locale_wstr(locale)
	buf: [256]u16
	n: i32
	switch style {
	case .Short:
		n = GetDateFormatEx(loc, DATE_SHORTDATE, &st, nil, &buf[0], i32(len(buf)), nil)
	case .Medium:
		// Medium style: abbreviated month + day + year via locale-aware picture
		months := os_month_names(locale, true)
		return fmt.tprintf("%s %d, %04d", months[clamp(month, 1, 12) - 1], day, year)
	case .Long:
		n = GetDateFormatEx(loc, DATE_LONGDATE, &st, nil, &buf[0], i32(len(buf)), nil)
	case .Full:
		n = GetDateFormatEx(loc, DATE_LONGDATE, &st, nil, &buf[0], i32(len(buf)), nil)
	}
	if n > 1 {
		if s, err := windows.utf16_to_utf8(buf[:n - 1], context.temp_allocator); err == nil {
			if style == .Full {
				// Ensure weekday is present for Full style
				wd := weekday_of(year, month, day)
				wds := os_weekday_names(locale, false)
				if !strings.contains(s, wds[wd]) {
					return fmt.tprintf("%s, %s", wds[wd], s)
				}
			}
			return s
		}
	}
	return fmt.tprintf("%04d-%02d-%02d", year, month, day)
}

@(private)
os_format_time :: proc(hour, minute, second, nano: i64, style: Time_Style, tz_abbr: string, locale: string) -> string {
	st := make_systime(2000, 1, 1, hour, minute, second, nano)
	loc := locale_wstr(locale)
	buf: [128]u16
	flags: u32 = TIME_NOSECONDS if style == .Short else 0
	n := GetTimeFormatEx(loc, flags, &st, nil, &buf[0], i32(len(buf)))
	base := ""
	if n > 1 {
		if s, err := windows.utf16_to_utf8(buf[:n - 1], context.temp_allocator); err == nil {
			base = s
		}
	}
	if base == "" {
		base = fmt.tprintf("%02d:%02d", hour, minute) if style == .Short else fmt.tprintf("%02d:%02d:%02d", hour, minute, second)
	}
	if style == .Long && tz_abbr != "" {
		return fmt.tprintf("%s %s", base, tz_abbr)
	}
	return base
}
