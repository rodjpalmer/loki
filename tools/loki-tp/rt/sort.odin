// sort()
//
// Part of the runtime that loki-tp copies into the programs it writes: all of
// it below the marker line. To check it by itself:
//     odin check tools/loki-tp/rt -no-entry-point
package rt

import "core:slice"

//---
_loki_slice_sort :: proc(s: Loki_Slice($T)) {
	slice.stable_sort(_loki_items(s))
}

// Stable merge sort with the script's less(a, b).
_loki_slice_sort_cmp :: proc(s: Loki_Slice($T), $W: typeid, cmp: $F) {
	arr := _loki_items(s)
	n := len(arr)
	if n <= 1 do return
	tmp := make([]T, n)
	for width := 1; width < n; width *= 2 {
		for left := 0; left < n; left += 2 * width {
			mid := min(left + width, n)
			right := min(left + 2 * width, n)
			i, j, k := left, mid, left
			for i < mid && j < right {
				if cmp.call(cmp.env, W(arr[j]), W(arr[i])) {
					tmp[k] = arr[j]; j += 1
				} else {
					tmp[k] = arr[i]; i += 1
				}
				k += 1
			}
			for i < mid { tmp[k] = arr[i]; i += 1; k += 1 }
			for j < right { tmp[k] = arr[j]; j += 1; k += 1 }
			copy(arr[left:right], tmp[left:right])
		}
	}
	delete(tmp)
}
