# std - the Loki standard collection

Reusable modules, imported with the `std:` prefix:

```c
import "std:strings";
import "std:vec2";
import t "std:timer";     // reached as t.every(...)
```

| module    | what's in it |
|-----------|--------------|
| `strings` | `repeat`, `pad_left`, `pad_right`, `pad_int`, `starts_with`, `ends_with`, `contains`, `find_from`, `trim`, `split`, `join`, `replace` |
| `vec2`    | `Vec2` with `add`, `sub`, `scale`, `dot`, `length`, `angle`, `normalized`, `str`; `of`, `zero`, `from_angle`, `distance`, `lerp` |
| `timer`   | `Timer` with `tick`, `reset`, `progress`, `remaining`; `every`, `after` |

Built-ins such as `sqrt`, `clamp`, `char_count` and `upper` need no import:
they are part of every module.

## Your own collections

Any folder of `.loki` files can be a collection. The `loki` runner takes
`-collection:name=dir`; a host calls `loki.vm_add_collection(vm, "name", "dir")`.
Then `import "name:module";` loads `dir/module.loki`. Subfolders work too:
`import "name:ai/pathfinding";` is reached as `pathfinding.`.
