package loki

// ---------------------------------------------------------------------------
// loki:argparse — Python-style CLI argument parser (pure Loki, zero DLLs)
// ---------------------------------------------------------------------------
//
// Embedded in-memory module registered by vm_create(), so every script (in
// loki.exe, loki-cli.exe, or any host) can `import "loki:argparse";` with
// zero external files or DLLs.

ARGPARSE_MODULE :: `
// loki:argparse — Python-style command-line argument parser.
//
//     import "loki:argparse";
//     import "loki:sys";
//
//     int! main() {
//         auto p = argparse.parser("mytool", "Process game assets", "1.0.0");
//         p.flag("verbose", "v", "Enable verbose logging");
//         p.int_option("jobs", "j", 4, "Worker thread count");
//         p.option("format", "f", "json", "Output format", false, ["json", "pack"]);
//         p.positional("input", "Input file path");
//
//         auto args = try p.parse(sys.args());
//         if (args.help_requested || args.version_requested) {
//             print(args.help_text);
//             return 0;
//         }
//         print(args.get_string("input"), args.get_int("jobs"), args.get_bool("verbose"));
//         return 0;
//     }

enum ArgKind { Flag, Count, Str, Int, Float, Multi }

class OptionSpec {
    string name;
    string short_opt;
    ArgKind kind;
    string help;
    string def_str;
    int def_int;
    float def_float;
    bool required;
    string[] choices;
    string metavar;
}

class PosSpec {
    string name;
    string help;
    bool required;
    bool variadic;
    string def_str;
    string[] choices;
}

class Parsed {
    bool help_requested;
    bool version_requested;
    string help_text;
    string command;
    Parsed sub;

    map[string]bool present;
    map[string]bool bools;
    map[string]string strings;
    map[string]int ints;
    map[string]float floats;
    map[string]string[] lists;

    bool has(string name) { return present.has(name); }
    bool get_bool(string name) { return bools.get(name, false); }
    string get_string(string name) { return strings.get(name, ""); }
    int get_int(string name) { return ints.get(name, 0); }
    float get_float(string name) { return floats.get(name, 0.0); }
    string[] get_list(string name) {
        if (lists.has(name)) return lists[name];
        return [];
    }
}

class Parser {
    string prog;
    string description;
    string version;
    OptionSpec[] options;
    PosSpec[] positionals;
    Parser[] subcommands;

    void flag(string name, string short_opt = "", string help = "") {
        options.push(OptionSpec{
            .name = name, .short_opt = short_opt, .kind = .Flag, .help = help
        });
    }

    void count(string name, string short_opt = "", string help = "") {
        options.push(OptionSpec{
            .name = name, .short_opt = short_opt, .kind = .Count, .help = help
        });
    }

    void option(string name, string short_opt = "", string def_val = "", string help = "", bool required = false, string[] choices = [], string metavar = "") {
        options.push(OptionSpec{
            .name = name, .short_opt = short_opt, .kind = .Str,
            .help = help, .def_str = def_val, .required = required,
            .choices = choices, .metavar = metavar
        });
    }

    void int_option(string name, string short_opt = "", int def_val = 0, string help = "", bool required = false, string metavar = "") {
        options.push(OptionSpec{
            .name = name, .short_opt = short_opt, .kind = .Int,
            .help = help, .def_int = def_val, .required = required, .metavar = metavar
        });
    }

    void float_option(string name, string short_opt = "", float def_val = 0.0, string help = "", bool required = false, string metavar = "") {
        options.push(OptionSpec{
            .name = name, .short_opt = short_opt, .kind = .Float,
            .help = help, .def_float = def_val, .required = required, .metavar = metavar
        });
    }

    void multi_option(string name, string short_opt = "", string help = "", string metavar = "") {
        options.push(OptionSpec{
            .name = name, .short_opt = short_opt, .kind = .Multi,
            .help = help, .metavar = metavar
        });
    }

    void positional(string name, string help = "", bool required = true, string def_val = "", string[] choices = []) {
        positionals.push(PosSpec{
            .name = name, .help = help, .required = required,
            .variadic = false, .def_str = def_val, .choices = choices
        });
    }

    void rest(string name, string help = "", bool required = false) {
        positionals.push(PosSpec{
            .name = name, .help = help, .required = required, .variadic = true
        });
    }

    Parser subcommand(string name, string desc = "") {
        Parser sub = Parser{
            .prog = format("{} {}", prog, name),
            .description = desc
        };
        subcommands.push(sub);
        return sub;
    }

    string format_usage() {
        string u = format("usage: {}", prog);
        if (options.len > 0 || version.len > 0) u += " [options]";
        for (PosSpec pos : positionals) {
            if (pos.variadic) {
                u += pos.required ? format(" <{}...>", pos.name) : format(" [{}...]", pos.name);
            } else {
                u += pos.required ? format(" <{}>", pos.name) : format(" [{}]", pos.name);
            }
        }
        if (subcommands.len > 0) {
            string names = "";
            for (int i : 0..subcommands.len) {
                if (i > 0) names += "|";
                names += __sub_name(subcommands[i].prog);
            }
            u += format(" <{}> ...", names);
        }
        return u;
    }

    string format_help() {
        string out = format_usage() + "\n";
        if (description.len > 0) out += "\n" + description + "\n";

        if (positionals.len > 0) {
            out += "\npositional arguments:\n";
            for (PosSpec pos : positionals) {
                string left = pos.variadic ? pos.name + "..." : pos.name;
                string desc = pos.help;
                if (pos.choices.len > 0) desc += format(" (choices: {})", __join_csv(pos.choices));
                if (!pos.required && !pos.variadic && pos.def_str.len > 0) desc += format(" [default: {}]", pos.def_str);
                out += __help_row(left, desc);
            }
        }

        if (subcommands.len > 0) {
            out += "\ncommands:\n";
            for (Parser sub : subcommands) {
                out += __help_row(__sub_name(sub.prog), sub.description);
            }
        }

        out += "\noptions:\n";
        out += __help_row("-h, --help", "show this help message and exit");
        if (version.len > 0) {
            out += __help_row("-V, --version", "show program version and exit");
        }
        for (OptionSpec opt : options) {
            string left = "";
            if (opt.short_opt.len > 0) left += "-" + opt.short_opt + ", ";
            left += "--" + opt.name;
            if (opt.kind != .Flag && opt.kind != .Count) {
                string mv = opt.metavar.len > 0 ? opt.metavar : upper(opt.name);
                left += " " + mv;
            }
            string desc = opt.help;
            if (opt.choices.len > 0) desc += format(" (choices: {})", __join_csv(opt.choices));
            if (opt.required) {
                desc += " [required]";
            } else if (opt.kind == .Str && opt.def_str.len > 0) {
                desc += format(" [default: {}]", opt.def_str);
            } else if (opt.kind == .Int && opt.def_int != 0) {
                desc += format(" [default: {}]", opt.def_int);
            } else if (opt.kind == .Float && opt.def_float != 0.0) {
                desc += format(" [default: {}]", opt.def_float);
            }
            out += __help_row(left, desc);
        }
        return out;
    }

    OptionSpec find_long(string name) {
        for (OptionSpec o : options) {
            if (o.name == name) return o;
        }
        return null;
    }

    OptionSpec find_short(string s) {
        for (OptionSpec o : options) {
            if (o.short_opt == s) return o;
        }
        return null;
    }

    Parser find_sub(string name) {
        for (Parser sub : subcommands) {
            if (__sub_name(sub.prog) == name) return sub;
        }
        return null;
    }

    void! apply_value(Parsed res, OptionSpec opt, string raw) {
        switch! (opt.kind) {
            case .Flag:
                res.present[opt.name] = true;
                res.bools[opt.name] = true;
            case .Count:
                res.present[opt.name] = true;
                res.ints[opt.name] = res.ints.get(opt.name, 0) + 1;
            case .Str:
                if (opt.choices.len > 0 && !__in_choices(raw, opt.choices)) {
                    return error(.Invalid, format("invalid value '{}' for --{} (choose from: {})", raw, opt.name, __join_csv(opt.choices)));
                }
                res.present[opt.name] = true;
                res.strings[opt.name] = raw;
            case .Int:
                int v = parse_int(raw) catch (e) {
                    return error(.Invalid, format("option --{} expects an integer, got '{}'", opt.name, raw));
                };
                res.present[opt.name] = true;
                res.ints[opt.name] = v;
            case .Float:
                float v = parse_float(raw) catch (e) {
                    return error(.Invalid, format("option --{} expects a number, got '{}'", opt.name, raw));
                };
                res.present[opt.name] = true;
                res.floats[opt.name] = v;
            case .Multi:
                res.present[opt.name] = true;
                string[] cur = res.lists.has(opt.name) ? res.lists[opt.name] : [];
                cur.push(raw);
                res.lists[opt.name] = cur;
        }
    }

    Parsed! parse(string[] argv) {
        Parsed res = Parsed{};
        // Populate defaults first
        for (OptionSpec opt : options) {
            switch! (opt.kind) {
                case .Flag:  res.bools[opt.name] = false;
                case .Count: res.ints[opt.name] = 0;
                case .Str:   res.strings[opt.name] = opt.def_str;
                case .Int:   res.ints[opt.name] = opt.def_int;
                case .Float: res.floats[opt.name] = opt.def_float;
                case .Multi: res.lists[opt.name] = [];
            }
        }

        string[] pos_vals;
        bool after_ddash = false;
        int i = 0;
        while (i < argv.len) {
            string tok = argv[i];
            if (!after_ddash && tok == "--") {
                after_ddash = true;
                i++;
                continue;
            }
            if (!after_ddash && (tok == "-h" || tok == "--help")) {
                res.help_requested = true;
                res.help_text = format_help();
                return res;
            }
            if (!after_ddash && version.len > 0 && (tok == "-V" || tok == "--version")) {
                res.version_requested = true;
                res.help_text = format("{} {}", prog, version);
                return res;
            }
            if (!after_ddash && tok.len > 2 && tok[0:2] == "--") {
                string body = tok[2:];
                int eq = str_find(body, "=");
                string name = eq >= 0 ? body[0:eq] : body;
                string inline_val = eq >= 0 ? body[eq + 1:] : "";
                bool has_inline = eq >= 0;

                // Support --no-<flag> negation for boolean flags
                if (!has_inline && name.len > 3 && name[0:3] == "no-") {
                    OptionSpec neg = find_long(name[3:]);
                    if (neg != null && neg.kind == .Flag) {
                        res.present[neg.name] = true;
                        res.bools[neg.name] = false;
                        i++;
                        continue;
                    }
                }

                OptionSpec opt = find_long(name);
                if (opt == null) {
                    return error(.Invalid, format("unknown option '--{}'\n{}", name, format_usage()));
                }
                if (opt.kind == .Flag || opt.kind == .Count) {
                    if (has_inline) {
                        return error(.Invalid, format("option '--{}' does not take a value", name));
                    }
                    try apply_value(res, opt, "");
                    i++;
                } else {
                    string val = inline_val;
                    if (!has_inline) {
                        if (i + 1 >= argv.len) {
                            return error(.Invalid, format("option '--{}' requires a value", name));
                        }
                        i++;
                        val = argv[i];
                    }
                    try apply_value(res, opt, val);
                    i++;
                }
                continue;
            }
            if (!after_ddash && tok.len >= 2 && tok[0:1] == "-") {
                // Short option(s): -v, -vvv, -vf, -o file, -ofile
                string chars_str = tok[1:];
                int k = 0;
                while (k < chars_str.len) {
                    string ch = chars_str[k:k + 1];
                    OptionSpec opt = find_short(ch);
                    if (opt == null) {
                        return error(.Invalid, format("unknown option '-{}'\n{}", ch, format_usage()));
                    }
                    if (opt.kind == .Flag || opt.kind == .Count) {
                        try apply_value(res, opt, "");
                        k++;
                    } else {
                        string val = "";
                        if (k + 1 < chars_str.len) {
                            val = chars_str[k + 1:];
                        } else {
                            if (i + 1 >= argv.len) {
                                return error(.Invalid, format("option '-{}' requires a value", ch));
                            }
                            i++;
                            val = argv[i];
                        }
                        try apply_value(res, opt, val);
                        break;
                    }
                }
                i++;
                continue;
            }

            // If subcommands are defined and all parent positionals are satisfied, dispatch subcommand
            if (subcommands.len > 0 && pos_vals.len >= positionals.len) {
                Parser sub = find_sub(tok);
                if (sub == null) {
                    return error(.Invalid, format("unknown command '{}'\n{}", tok, format_usage()));
                }
                res.command = tok;
                Parsed sub_res = try sub.parse(argv[i + 1:]);
                res.sub = sub_res;
                if (sub_res.help_requested) {
                    res.help_requested = true;
                    res.help_text = sub_res.help_text;
                }
                if (sub_res.version_requested) {
                    res.version_requested = true;
                    res.help_text = sub_res.help_text;
                }
                // Help needs nothing else to be right. Otherwise the parent's own
                // options and positionals are checked and bound below.
                if (res.help_requested || res.version_requested) return res;
                break;
            }

            pos_vals.push(tok);
            i++;
        }

        // Validate required options
        for (OptionSpec opt : options) {
            if (opt.required && !res.present.has(opt.name)) {
                return error(.Invalid, format("missing required option '--{}'\n{}", opt.name, format_usage()));
            }
        }

        // Bind positional arguments
        int pi = 0;
        for (PosSpec pos : positionals) {
            if (pos.variadic) {
                string[] tail;
                while (pi < pos_vals.len) {
                    tail.push(pos_vals[pi]);
                    pi++;
                }
                if (pos.required && tail.len == 0) {
                    return error(.Invalid, format("missing required argument '{}'\n{}", pos.name, format_usage()));
                }
                if (tail.len > 0) res.present[pos.name] = true;
                res.lists[pos.name] = tail;
            } else if (pi < pos_vals.len) {
                string v = pos_vals[pi];
                if (pos.choices.len > 0 && !__in_choices(v, pos.choices)) {
                    return error(.Invalid, format("invalid value '{}' for {} (choose from: {})", v, pos.name, __join_csv(pos.choices)));
                }
                res.present[pos.name] = true;
                res.strings[pos.name] = v;
                pi++;
            } else if (pos.required) {
                return error(.Invalid, format("missing required argument '{}'\n{}", pos.name, format_usage()));
            } else {
                res.strings[pos.name] = pos.def_str;
            }
        }

        if (pi < pos_vals.len) {
            return error(.Invalid, format("unexpected argument '{}'\n{}", pos_vals[pi], format_usage()));
        }
        if (subcommands.len > 0 && res.command.len == 0) {
            return error(.Invalid, format("missing command\n{}", format_usage()));
        }
        return res;
    }
}

Parser parser(string prog, string description = "", string version = "") {
    return Parser{ .prog = prog, .description = description, .version = version };
}

string __sub_name(string full) {
    int sp = str_find(full, " ");
    while (sp >= 0) {
        full = full[sp + 1:];
        sp = str_find(full, " ");
    }
    return full;
}

string __join_csv(string[] items) {
    string s = "";
    for (int i : 0..items.len) {
        if (i > 0) s += ", ";
        s += items[i];
    }
    return s;
}

bool __in_choices(string val, string[] choices) {
    for (string c : choices) {
        if (c == val) return true;
    }
    return false;
}

string __help_row(string left, string desc) {
    string pad = "  " + left;
    int col = 26;
    if (pad.len >= col) {
        return pad + "\n" + "                          " + desc + "\n";
    }
    while (pad.len < col) pad += " ";
    return pad + desc + "\n";
}
`

@(private)
register_argparse :: proc(vm: ^VM) {
	vm_add_module(vm, "loki:argparse", ARGPARSE_MODULE)
}
