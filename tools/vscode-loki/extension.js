"use strict";

const vscode = require("vscode");
const cp = require("child_process");
const fs = require("fs");
const path = require("path");

const IS_WIN = process.platform === "win32";
const LOKI_EXE_NAME = IS_WIN ? "loki.exe" : "loki";
const LOKI_TP_EXE_NAME = IS_WIN ? "loki-tp.exe" : "loki-tp";
const DOC_SELECTOR = [{ language: "loki" }, { language: "lasm" }];

const BUILTIN_MODULES = [
  "loki:io", "loki:json", "loki:pack", "loki:toml", "loki:uuid", "loki:tokens",
  "loki:vector", "loki:math", "loki:stats", "loki:texture", "loki:compress",
  "loki:encode", "loki:regex", "loki:argparse", "loki:app", "loki:asm",
  "loki:csg", "loki:fs", "loki:markdown", "loki:net", "loki:http",
  "loki:nats", "loki:redis", "loki:mqtt", "loki:sys", "loki:term",
  "loki:vm", "loki:time", "loki:ui", "loki:ui_themes", "loki:themes",
  "loki:data", "loki:audio", "loki:ui_sdl",
  "sdl:sdl3", "sdl:audio", "sdl:gpu", "sdl:g3d", "sdl:effects",
  "sdl:textures", "sdl:input", "sdl:gamepad", "sdl:desktop", "sdl:files"
];

// VM opcode reference for .lasm hover and completion (matches loki/program.odin).
const LASM_OPCODES = {
  nop: ["", "No operation"],
  const: ["<lit|fn Name>", "-> v  (push constant, retains ref)"],
  const_val: ["<lit>", "-> v  (push non-ref constant, no retain)"],
  push_nil: ["", "-> null"],
  pop: ["", "v ->"],
  dup: ["[1|2]", "Duplicate top 1 or 2 stack values"],
  load_local: ["<slot>", "-> v  (retains ref)"],
  load_local_val: ["<slot>", "-> v  (non-ref, no retain)"],
  store_local: ["<slot>", "v ->  (releases previous ref)"],
  store_local_val: ["<slot>", "v ->  (non-ref, no release)"],
  inc_local_i: ["<slot> <delta>", "int local[a] += b"],
  take_local: ["<slot>", "-> v  (moves out, sets slot to null)"],
  clear_local: ["<slot>", "Release ref and set slot to null"],
  load_global: ["<global>", "-> v"],
  store_global: ["<global>", "v ->"],
  field: ["<Type.f|#idx>", "s -> s.field"],
  set_field: ["<Type.f|#idx>", "s v ->  (s.field = v)"],
  set_val_field: ["<Type.f|#idx>", "s v -> s'  (CoW value struct field write)"],
  copy_struct: ["", "s -> s'  (shallow copy, null-checked)"],
  index: ["", "s i -> s[i]"],
  set_index: ["", "s i v ->  (s[i] = v)"],
  set_val_index: ["", "s i v -> s'  (CoW fixed array write)"],
  index_local: ["<slot> [prim]", "i -> local[a][i]"],
  set_index_local: ["<slot> [prim]", "i v ->  (local[a][i] = v)"],
  str_index: ["", "s i -> int byte"],
  slice: ["[lo] [hi]", "s [lo] [hi] -> view  (bit0 lo | bit1 hi)"],
  len: ["", "s -> int"],
  add_i: ["", "a b -> a + b  (i64)"],
  sub_i: ["", "a b -> a - b  (i64)"],
  mul_i: ["", "a b -> a * b  (i64)"],
  div_i: ["", "a b -> a / b  (i64)"],
  mod_i: ["", "a b -> a % b  (i64)"],
  and_i: ["", "a b -> a & b"],
  or_i: ["", "a b -> a | b"],
  xor_i: ["", "a b -> a ^ b"],
  shl_i: ["", "a b -> a << b"],
  shr_i: ["", "a b -> a >> b  (signed)"],
  div_u: ["", "a b -> a / b  (u64)"],
  mod_u: ["", "a b -> a % b  (u64)"],
  shr_u: ["", "a b -> a >> b  (unsigned)"],
  add_f: ["", "a b -> a + b  (f64)"],
  sub_f: ["", "a b -> a - b  (f64)"],
  mul_f: ["", "a b -> a * b  (f64)"],
  div_f: ["", "a b -> a / b  (f64)"],
  mod_f: ["", "a b -> a % b  (f64)"],
  neg_i: ["", "a -> -a  (i64)"],
  neg_f: ["", "a -> -a  (f64)"],
  not: ["", "b -> !b"],
  bnot: ["", "a -> ~a"],
  eq_i: ["", "a b -> a == b  (int)"],
  ne_i: ["", "a b -> a != b  (int)"],
  lt_i: ["", "a b -> a < b  (i64)"],
  le_i: ["", "a b -> a <= b  (i64)"],
  gt_i: ["", "a b -> a > b  (i64)"],
  ge_i: ["", "a b -> a >= b  (i64)"],
  lt_u: ["", "a b -> a < b  (u64)"],
  le_u: ["", "a b -> a <= b  (u64)"],
  gt_u: ["", "a b -> a > b  (u64)"],
  ge_u: ["", "a b -> a >= b  (u64)"],
  eq_f: ["", "a b -> a == b  (float)"],
  ne_f: ["", "a b -> a != b  (float)"],
  lt_f: ["", "a b -> a < b  (float)"],
  le_f: ["", "a b -> a <= b  (float)"],
  gt_f: ["", "a b -> a > b  (float)"],
  ge_f: ["", "a b -> a >= b  (float)"],
  eq_b: ["", "a b -> a == b  (bool)"],
  ne_b: ["", "a b -> a != b  (bool)"],
  eq_ref: ["", "a b -> a == b  (identity)"],
  ne_ref: ["", "a b -> a != b  (identity)"],
  eq_val: ["", "a b -> a == b  (structural value equality)"],
  ne_val: ["", "a b -> a != b  (structural value inequality)"],
  cmp_s: ["==|!=|<|<=|>|>=", "a b -> bool  (string comparison)"],
  concat: ["", "a b -> a + b  (string concat)"],
  i2f: ["[depth]", "Convert signed int at depth to float"],
  u2f: ["[depth]", "Convert unsigned int at depth to float"],
  f2i: ["", "f -> int  (signed)"],
  f2u: ["", "f -> uint  (unsigned)"],
  b2i: ["", "b -> int  (0 or 1)"],
  narrow: ["<Scalar_Kind>", "Mask/sign-extend/round scalar and tag Value_Kind"],
  jmp: ["@label", "Unconditional jump"],
  jmp_false: ["@label", "b ->  (jump if false)"],
  jmp_true: ["@label", "b ->  (jump if true)"],
  call: ["<fn> <argc>", "args... -> result"],
  call_method: ["<Type.m> <argc>", "recv args... -> result"],
  call_iface: ["<name> <argc>", "recv args... -> result"],
  ret: ["", "v ->  (return top of stack)"],
  ret_void: ["", "Return void"],
  missing_ret: ["", "Trap: reached end of non-void function"],
  jmp_ok: ["@label", "v -> v  (jump if v is not an error result)"],
  to_err: ["", "Error -> error result"],
  from_err: ["", "error result -> Error"],
  mark: ["<slot>", "Record current stack depth in slot"],
  drop_to: ["<slot|frame>", "Release values above mark or frame base"],
  make_struct: ["<Type>", "fields... -> struct/class instance"],
  make_array: ["<T[]> <count>", "elems... -> slice"],
  make_fixed_array: ["<T[N]> <count>", "elems... -> fixed array (rest zeroed)"],
  make_slice: ["<T[]>", "n -> zeroed slice of length n"],
  fixed_to_slice: ["<T[]> [lo] [hi]", "arr [lo] [hi] -> T[]"],
  zero: ["<Type>", "-> zero value of type"],
  init_check: ["<global> @label", "Jump if global already initialized (hot reload)"],
  enum_str: ["<Enum>", "i -> member name string"],
  enum_text: ["<Enum>", "i -> member description string"],
  box: ["<Enum>", "i -> i that keeps its type in an Any (or rune)"],
  rune_str: ["", "r -> UTF-8 string"],
  str_next: ["<cursor_slot>", "s -> byte_idx rune true | false"],
  str_next_char: ["<cursor_slot>", "s -> byte_idx char true | false"],
  glob_match: ["\"pat\" <slot> <count> [ci]", "s -> bool  (captures stored in slots)"],
  print: ["<argc>", "args... ->  (print values)"],
  format: ["<argc>", "fmt args... -> string"],
  assert: ["[msg]", "cond [msg] ->"],
  to_str: ["", "v -> string"],
  to_bin: ["", "string|int[] -> binary"],
  type_of: ["", "v -> Type  (null for null)"],
  own_slice: ["<T[]>", "s -> s  (ensures typed backing array)"],
  clone: ["", "v -> shallow copy"],
  collect: ["", "-> int  (GC objects freed)"],
  iface_field: ["<name>", "v -> field"],
  iface_set_field: ["<name>", "v x ->"],
  is: ["<Type>", "v -> bool"],
  cast: ["<Type>", "v -> v  (runtime checked cast)"],
  slice_push: ["<T[]>", "s v -> s'"],
  slice_pop: ["", "s -> s' v"],
  slice_clear: ["", "s -> s'"],
  slice_remove: ["<T[]>", "s i -> s'"],
  slice_sort: ["[cmp]", "s [cmp] ->"],
  make_map: ["<map[K]V> <pairs>", "k v ... -> m"],
  map_get: ["", "m k -> v  (zero if missing)"],
  map_get_or: ["", "m k d -> v  (d if missing)"],
  map_set: ["", "m k v ->"],
  map_has: ["", "m k -> bool"],
  map_remove: ["", "m k -> bool"],
  map_clear: ["", "m ->"],
  map_keys: ["<K[]>", "m -> K[]"],
  map_values: ["<V[]>", "m -> V[]"],
  map_next: ["<cursor_slot>", "m -> k v true | false"],
  call_value: ["<argc>", "fn args... -> result"],
  call_field: ["<Type.f|#idx> <argc> [self]", "s args... -> result"],
  make_bound: ["<Type.m>", "recv -> bound fn"],
  make_bound_iface: ["<name>", "recv -> bound iface method"],
  make_closure: ["<fn> <captures>", "caps... -> closure fn"],
  load_capture: ["<idx>", "-> captured value"],
  spawn: ["", "fn state -> MessageQueue"],
  queue_send: ["", "q v -> bool"],
  queue_recv: ["[nowait]", "q -> Any"],
  queue_pending: ["", "q -> int"],
  queue_close: ["", "q ->"],
  queue_closed: ["", "q -> bool"],
  run_query: ["<idx> <packed>", "Unsupported in .lasm (needs Query_Plan AST)"]
};

const LOKI_KEYWORDS = [
  "class", "struct", "with", "interface", "enum", "const", "defer", "yield",
  "try", "catch", "switch", "switch!", "case", "default", "if", "else",
  "for", "in", "while", "break", "continue", "return", "import", "extern",
  "spawn", "signature", "alias", "test", "true", "false", "null", "is",
  "void", "int", "float", "bool", "string", "binary", "rune", "Any", "Type",
  "MessageQueue", "Error", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64",
  "f32", "f64", "map", "from", "where", "join", "left", "on", "derive",
  "group", "aggregate", "distinct", "by", "order", "asc", "desc", "skip",
  "take", "select", "union", "intersect", "except", "to_batch", "as",
  "like", "ilike", "sizeof", "from_bytes", "type_of", "find_type", "items_of", "keys_of"
];

let outputChannel;
let statusBar;
let diagnostics;
let missingBinaryWarned = false;
let missingTpWarned = false;
let lokiTerminal;

// uri.toString() -> { symbols, version, timestamp }
const symbolCache = new Map();
// uri.toString() -> { timer, cts }
const pendingChecks = new Map();
// virtual uri.toString() -> text
const virtualDocs = new Map();
let virtualEmitter;
let codeLensEmitter;

// ---------------------------------------------------------------------------
// Path & Binary Resolution (Workspace-Trust aware)
// ---------------------------------------------------------------------------

function normPath(p) {
  let s = path.resolve(p).replace(/\\/g, "/");
  if (IS_WIN) s = s.toLowerCase();
  return s;
}

function getWorkspaceFolder(docUri) {
  if (docUri && docUri.scheme === "file") {
    const wf = vscode.workspace.getWorkspaceFolder(docUri);
    if (wf) return wf.uri.fsPath;
  }
  const folders = vscode.workspace.workspaceFolders;
  return folders && folders.length > 0 ? folders[0].uri.fsPath : undefined;
}

function getConfig(docUri) {
  return vscode.workspace.getConfiguration("loki", docUri);
}

function getTrustedSetting(cfg, key, fallback) {
  if (vscode.workspace.isTrusted) {
    return cfg.get(key, fallback);
  }
  const info = cfg.inspect(key);
  if (info && info.globalValue !== undefined) return info.globalValue;
  return fallback;
}

function resolveBinary(docUri, configKey, exeName) {
  const cfg = getConfig(docUri);
  const configured = (getTrustedSetting(cfg, configKey, "") || "").trim();
  if (configured) {
    return { exe: configured, source: "setting" };
  }
  if (vscode.workspace.isTrusted) {
    const ws = getWorkspaceFolder(docUri);
    if (ws) {
      const candidate = path.join(ws, "bin", exeName);
      if (fs.existsSync(candidate)) {
        return { exe: candidate, source: "workspace" };
      }
    }
    return { exe: exeName.replace(/\.exe$/i, ""), source: "path" };
  }
  // Untrusted workspace: never execute workspace-local bin/loki.
  const ws = getWorkspaceFolder(docUri);
  if (ws && fs.existsSync(path.join(ws, "bin", exeName))) {
    return { exe: null, source: "untrusted" };
  }
  return { exe: exeName.replace(/\.exe$/i, ""), source: "path" };
}

function getCollectionsArgs(docUri) {
  if (!vscode.workspace.isTrusted) return [];
  const cfg = getConfig(docUri);
  const cols = cfg.get("collections", {});
  const args = [];
  if (cols && typeof cols === "object") {
    for (const [name, dir] of Object.entries(cols)) {
      if (name && typeof dir === "string" && dir.trim()) {
        args.push(`-collection:${name}=${dir}`);
      }
    }
  }
  return args;
}

function findStdDir(docUri) {
  const ws = getWorkspaceFolder(docUri);
  if (ws) {
    const p = path.join(ws, "std");
    if (fs.existsSync(p) && fs.statSync(p).isDirectory()) return p;
  }
  const resolved = resolveBinary(docUri, "path", LOKI_EXE_NAME);
  if (resolved.exe && path.isAbsolute(resolved.exe)) {
    const exeDir = path.dirname(resolved.exe);
    for (const rel of ["std", path.join("..", "std")]) {
      const cand = path.join(exeDir, rel);
      if (fs.existsSync(cand) && fs.statSync(cand).isDirectory()) return cand;
    }
  }
  return undefined;
}

function docVirtualPath(doc) {
  if (doc.uri.scheme === "file") return doc.uri.fsPath;
  const ext = doc.languageId === "lasm" ? ".lasm" : ".loki";
  const base = path.basename(doc.fileName || `untitled${ext}`);
  return base.endsWith(ext) ? base : `${base}${ext}`;
}

function logLine(msg) {
  if (outputChannel) outputChannel.appendLine(msg);
}

function notifyMissingBinary(isTp) {
  if (isTp) {
    if (missingTpWarned) return;
    missingTpWarned = true;
    vscode.window
      .showWarningMessage(
        "Loki: could not find `loki-tp`. Set `loki.tpPath` in Settings or add `loki-tp` to your PATH.",
        "Open Settings"
      )
      .then((choice) => {
        if (choice === "Open Settings") {
          vscode.commands.executeCommand("workbench.action.openSettings", "loki.tpPath");
        }
      });
    return;
  }
  if (missingBinaryWarned) return;
  missingBinaryWarned = true;
  vscode.window
    .showWarningMessage(
      "Loki: could not find `loki`. Build `bin/loki`, add it to PATH, or set `loki.path` in Settings.",
      "Open Settings"
    )
    .then((choice) => {
      if (choice === "Open Settings") {
        vscode.commands.executeCommand("workbench.action.openSettings", "loki.path");
      }
    });
}

function spawnLoki(docUri, args, opts = {}) {
  const { stdin, timeoutMs = 10000, token, useTp = false } = opts;
  const resolved = resolveBinary(
    docUri,
    useTp ? "tpPath" : "path",
    useTp ? LOKI_TP_EXE_NAME : LOKI_EXE_NAME
  );
  if (!resolved.exe) {
    if (resolved.source === "untrusted") {
      updateStatusUntrusted();
    }
    return Promise.resolve({ code: -1, stdout: "", stderr: "", untrusted: true });
  }

  const cwd =
    (docUri && docUri.scheme === "file" && vscode.workspace.getWorkspaceFolder(docUri)?.uri.fsPath) ||
    getWorkspaceFolder(docUri) ||
    (docUri && docUri.scheme === "file" ? path.dirname(docUri.fsPath) : undefined);

  return new Promise((resolve) => {
    let stdout = "";
    let stderr = "";
    let finished = false;
    let timer;
    let cancelSub;

    let child;
    try {
      child = cp.spawn(resolved.exe, args, { cwd, windowsHide: true });
    } catch (err) {
      if (err && err.code === "ENOENT") notifyMissingBinary(useTp);
      resolve({ code: -1, stdout: "", stderr: String(err), error: err });
      return;
    }

    const done = (result) => {
      if (finished) return;
      finished = true;
      if (timer) clearTimeout(timer);
      if (cancelSub) cancelSub.dispose();
      resolve(result);
    };

    if (timeoutMs > 0) {
      timer = setTimeout(() => {
        try { child.kill(); } catch (_) {}
        done({ code: -1, stdout, stderr, timedOut: true });
      }, timeoutMs);
    }

    if (token) {
      if (token.isCancellationRequested) {
        try { child.kill(); } catch (_) {}
        done({ code: -1, stdout: "", stderr: "", cancelled: true });
        return;
      }
      cancelSub = token.onCancellationRequested(() => {
        try { child.kill(); } catch (_) {}
        done({ code: -1, stdout, stderr, cancelled: true });
      });
    }

    child.stdout.setEncoding("utf8");
    child.stderr.setEncoding("utf8");
    child.stdout.on("data", (d) => { stdout += d; });
    child.stderr.on("data", (d) => { stderr += d; });

    child.on("error", (err) => {
      if (err && err.code === "ENOENT") notifyMissingBinary(useTp);
      done({ code: -1, stdout, stderr: stderr || String(err), error: err });
    });

    child.on("close", (code) => {
      done({ code: code ?? -1, stdout, stderr });
    });

    if (stdin !== undefined) {
      child.stdin.on("error", () => {});
      child.stdin.end(stdin, "utf8");
    } else if (child.stdin) {
      child.stdin.end();
    }
  });
}

// ---------------------------------------------------------------------------
// Status Bar
// ---------------------------------------------------------------------------

function updateStatusUntrusted() {
  if (!statusBar) return;
  statusBar.text = "$(shield) Loki (untrusted)";
  statusBar.tooltip = "Workspace is untrusted: syntax highlighting & snippets only. Trust workspace or set user-level loki.path.";
  statusBar.backgroundColor = undefined;
  statusBar.show();
}

function updateStatusBusy() {
  if (!statusBar) return;
  statusBar.text = "$(loading~spin) Loki";
  statusBar.tooltip = "Checking Loki file...";
  statusBar.backgroundColor = undefined;
  statusBar.show();
}

function updateStatusFromDiagnostics(doc) {
  if (!statusBar) return;
  if (!doc || (doc.languageId !== "loki" && doc.languageId !== "lasm")) {
    statusBar.hide();
    return;
  }
  const diags = diagnostics.get(doc.uri) || [];
  let errs = 0;
  let warns = 0;
  for (const d of diags) {
    if (d.severity === vscode.DiagnosticSeverity.Error) errs += 1;
    else if (d.severity === vscode.DiagnosticSeverity.Warning) warns += 1;
  }
  if (errs > 0) {
    statusBar.text = `$(error) Loki ${errs}${warns ? ` $(warning) ${warns}` : ""}`;
    statusBar.tooltip = `${errs} error(s), ${warns} warning(s) — click to show Loki output`;
    statusBar.backgroundColor = new vscode.ThemeColor("statusBarItem.errorBackground");
  } else if (warns > 0) {
    statusBar.text = `$(warning) Loki ${warns}`;
    statusBar.tooltip = `${warns} warning(s) — click to show Loki output`;
    statusBar.backgroundColor = new vscode.ThemeColor("statusBarItem.warningBackground");
  } else {
    statusBar.text = "$(check) Loki";
    statusBar.tooltip = "Loki OK — click to show Loki output";
    statusBar.backgroundColor = undefined;
  }
  statusBar.show();
}

// ---------------------------------------------------------------------------
// Diagnostic Parsing
// ---------------------------------------------------------------------------

function makeRange(line1, col1) {
  const ln = Math.max(0, (line1 || 1) - 1);
  const col = Math.max(0, (col1 || 1) - 1);
  return new vscode.Range(ln, col, ln, col + 1);
}

function findFnLine(doc, fnName) {
  const escaped = fnName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const re = new RegExp(`^\\s*fn\\s+${escaped}\\b`);
  for (let i = 0; i < doc.lineCount; i += 1) {
    if (re.test(doc.lineAt(i).text)) return i;
  }
  return 0;
}

function parseDiagnostics(text, doc) {
  const map = new Map();
  const add = (uri, diag) => {
    const key = uri.toString();
    if (!map.has(key)) map.set(key, { uri, list: [] });
    map.get(key).list.push(diag);
  };

  const docNorm = doc.uri.scheme === "file" ? normPath(doc.uri.fsPath) : "";
  const vpathNorm = normPath(docVirtualPath(doc));
  const cwd = getWorkspaceFolder(doc.uri) || (doc.uri.scheme === "file" ? path.dirname(doc.uri.fsPath) : undefined);

  const resolveFileUri = (rawFile) => {
    if (!rawFile || rawFile === "input" || rawFile === "stdin.loki" || rawFile === "untitled.loki" || rawFile === "untitled.lasm") {
      return doc.uri;
    }
    if (doc.uri.scheme !== "file") return doc.uri;
    const candidate = path.isAbsolute(rawFile) ? rawFile : (cwd ? path.resolve(cwd, rawFile) : rawFile);
    const cn = normPath(candidate);
    if (cn === docNorm || cn === vpathNorm) return doc.uri;
    if (fs.existsSync(candidate)) return vscode.Uri.file(candidate);
    return doc.uri;
  };

  const lines = (text || "").split(/\r?\n/);
  for (const raw of lines) {
    const line = raw.trim();
    if (!line || line.startsWith("ok:") || line.startsWith("called from ")) continue;

    let m = line.match(/^loki:\s*input:\s*(\d+):(\d+):\s*(.+)$/);
    if (m) {
      const d = new vscode.Diagnostic(makeRange(+m[1], +m[2]), m[3], vscode.DiagnosticSeverity.Error);
      d.source = "loki";
      add(doc.uri, d);
      continue;
    }

    m = line.match(/^note:\s+((?:[A-Za-z]:)?[^:\r\n]+):(\d+):\s*(.+)$/);
    if (m) {
      const d = new vscode.Diagnostic(makeRange(+m[2], 1), m[3], vscode.DiagnosticSeverity.Information);
      d.source = "loki";
      add(resolveFileUri(m[1]), d);
      continue;
    }

    m = line.match(/^note:\s+(meta\.toml\b.*)$/);
    if (m) {
      const d = new vscode.Diagnostic(makeRange(1, 1), m[1], vscode.DiagnosticSeverity.Information);
      d.source = "loki";
      add(doc.uri, d);
      continue;
    }

    m = line.match(/^((?:[A-Za-z]:)?[^:\r\n]+):(\d+)(?::(\d+))?:\s*(warning:\s*)?(.+)$/);
    if (m) {
      const sev = m[4] ? vscode.DiagnosticSeverity.Warning : vscode.DiagnosticSeverity.Error;
      const col = m[3] ? +m[3] : 1;
      const d = new vscode.Diagnostic(makeRange(+m[2], col), m[5], sev);
      d.source = "loki";
      add(resolveFileUri(m[1]), d);
      continue;
    }

    // Verifier message without line number: "<fn> (ip N): msg"
    m = line.match(/^(\S+)\s+\(ip\s+\d+\):\s*(.+)$/);
    if (m) {
      const ln = findFnLine(doc, m[1]);
      const d = new vscode.Diagnostic(new vscode.Range(ln, 0, ln, 1), `${m[1]}: ${m[2]}`, vscode.DiagnosticSeverity.Error);
      d.source = "lasm";
      add(doc.uri, d);
      continue;
    }

    if (line.startsWith("loki:")) {
      const d = new vscode.Diagnostic(makeRange(1, 1), line.replace(/^loki:\s*/, ""), vscode.DiagnosticSeverity.Error);
      d.source = "loki";
      add(doc.uri, d);
    }
  }

  return map;
}

// Track which URIs received diagnostics from a given root doc so we can clear stale cross-file entries.
const ownedDiagUris = new Map();

function applyDiagnostics(doc, parsedMap) {
  const key = doc.uri.toString();
  const prev = ownedDiagUris.get(key) || new Set();
  const next = new Set();

  for (const [, entry] of parsedMap.entries()) {
    const ukey = entry.uri.toString();
    next.add(ukey);
    diagnostics.set(entry.uri, entry.list);
  }
  for (const ukey of prev) {
    if (!next.has(ukey)) {
      diagnostics.delete(vscode.Uri.parse(ukey));
    }
  }
  if (!parsedMap.has(key)) {
    diagnostics.delete(doc.uri);
  }
  ownedDiagUris.set(key, next);
  updateStatusFromDiagnostics(vscode.window.activeTextEditor?.document);
}

// ---------------------------------------------------------------------------
// Check & Symbol Refresh
// ---------------------------------------------------------------------------

async function runCheckAndSymbols(doc, options = {}) {
  if (!doc || (doc.languageId !== "loki" && doc.languageId !== "lasm")) return;
  const key = doc.uri.toString();
  const prev = pendingChecks.get(key);
  if (prev) {
    if (prev.timer) clearTimeout(prev.timer);
    if (prev.cts) prev.cts.cancel();
  }

  const cts = new vscode.CancellationTokenSource();
  pendingChecks.set(key, { timer: null, cts });

  if (options.showBusy) updateStatusBusy();
  const vpath = docVirtualPath(doc);
  const colArgs = getCollectionsArgs(doc.uri);
  const src = doc.getText();

  const checkRes = await spawnLoki(
    doc.uri,
    [...colArgs, "-check", "-stdin", vpath],
    { stdin: src, timeoutMs: 10000, token: cts.token }
  );

  if (checkRes.cancelled || checkRes.untrusted) {
    if (pendingChecks.get(key)?.cts === cts) pendingChecks.delete(key);
    return;
  }

  const combined = [checkRes.stdout, checkRes.stderr].filter(Boolean).join("\n");
  const parsed = parseDiagnostics(combined, doc);
  applyDiagnostics(doc, parsed);

  // Refresh compiled symbols only when check succeeded (keep last-good symbols on errors).
  if (checkRes.code === 0) {
    const symRes = await spawnLoki(
      doc.uri,
      [...colArgs, "-symbols", "-stdin", vpath],
      { stdin: src, timeoutMs: 10000, token: cts.token }
    );
    if (!symRes.cancelled && symRes.code === 0 && symRes.stdout) {
      try {
        const syms = JSON.parse(symRes.stdout);
        symbolCache.set(key, { symbols: syms, version: doc.version, timestamp: Date.now() });
        if (codeLensEmitter) codeLensEmitter.fire();
      } catch (err) {
        logLine(`loki -symbols JSON parse error: ${err}`);
      }
    }
  } else {
    if (codeLensEmitter) codeLensEmitter.fire();
  }

  if (pendingChecks.get(key)?.cts === cts) {
    pendingChecks.delete(key);
  }
  return checkRes.code === 0;
}

function scheduleCheck(doc, delayMs) {
  if (!doc || (doc.languageId !== "loki" && doc.languageId !== "lasm")) return;
  const key = doc.uri.toString();
  const prev = pendingChecks.get(key);
  if (prev) {
    if (prev.timer) clearTimeout(prev.timer);
    if (prev.cts) prev.cts.cancel();
  }
  const timer = setTimeout(() => {
    runCheckAndSymbols(doc);
  }, delayMs);
  pendingChecks.set(key, { timer, cts: null });
}

function getSymbols(doc) {
  return symbolCache.get(doc.uri.toString())?.symbols;
}

// ---------------------------------------------------------------------------
// Document Helpers (Regex fallback, type inference, qualifier lookup)
// ---------------------------------------------------------------------------

function sameFile(a, doc) {
  if (!a) return true;
  if (doc.uri.scheme !== "file") return a === docVirtualPath(doc);
  const an = normPath(a);
  const dn = normPath(doc.uri.fsPath);
  if (an === dn) return true;
  const cwd = getWorkspaceFolder(doc.uri);
  if (cwd && !path.isAbsolute(a)) {
    return normPath(path.resolve(cwd, a)) === dn;
  }
  return path.basename(an) === path.basename(dn) && !path.isAbsolute(a);
}

function realPathForSymbol(symFile, symbols, doc) {
  if (!symFile) return undefined;
  if (symbols && Array.isArray(symbols.files)) {
    for (const f of symbols.files) {
      if (f.path === symFile && f.realPath && fs.existsSync(f.realPath)) {
        return f.realPath;
      }
    }
  }
  if (path.isAbsolute(symFile) && fs.existsSync(symFile)) return symFile;
  const cwd = getWorkspaceFolder(doc.uri);
  if (cwd) {
    const p = path.resolve(cwd, symFile);
    if (fs.existsSync(p)) return p;
  }
  if (doc.uri.scheme === "file") {
    const p = path.resolve(path.dirname(doc.uri.fsPath), symFile);
    if (fs.existsSync(p)) return p;
  }
  return undefined;
}

function resolveImportPath(spec, doc, symbols) {
  if (symbols && Array.isArray(symbols.modules)) {
    const needle = spec.replace(/\\/g, "/");
    for (const m of symbols.modules) {
      if (m.virtual || !m.realPath) continue;
      const mp = (m.path || "").replace(/\\/g, "/");
      if (mp === needle || mp.endsWith("/" + needle) || mp.endsWith("/" + needle + ".loki")) {
        if (fs.existsSync(m.realPath)) return m.realPath;
      }
    }
  }
  if (spec.startsWith("std:")) {
    const stdDir = findStdDir(doc.uri);
    if (stdDir) {
      const rel = spec.slice(4);
      const cand = path.join(stdDir, rel.endsWith(".loki") ? rel : `${rel}.loki`);
      if (fs.existsSync(cand)) return cand;
    }
  } else if (spec.includes(":") && vscode.workspace.isTrusted) {
    const idx = spec.indexOf(":");
    const col = spec.slice(0, idx);
    const rel = spec.slice(idx + 1);
    const cols = getConfig(doc.uri).get("collections", {});
    if (cols && typeof cols[col] === "string") {
      const cand = path.join(cols[col], rel.endsWith(".loki") ? rel : `${rel}.loki`);
      if (fs.existsSync(cand)) return cand;
    }
  } else if (doc.uri.scheme === "file") {
    const base = path.dirname(doc.uri.fsPath);
    const cand = path.resolve(base, spec.endsWith(".loki") ? spec : `${spec}.loki`);
    if (fs.existsSync(cand)) return cand;
    if (fs.existsSync(path.resolve(base, spec))) return path.resolve(base, spec);
  }
  return undefined;
}

function getQualifiedAt(doc, pos) {
  const line = doc.lineAt(pos.line).text;
  const wordRange = doc.getWordRangeAtPosition(pos, /[A-Za-z_]\w*/);
  if (!wordRange) return null;
  const word = doc.getText(wordRange);
  const before = line.slice(0, wordRange.start.character);
  const qm = before.match(/([A-Za-z_]\w*)\.\s*$/);
  return { qualifier: qm ? qm[1] : null, word, range: wordRange };
}

function inferVarTypeInDoc(doc, varName, symbols) {
  const esc = varName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const typedDecl = new RegExp(`\\b([A-Za-z_][\\w.]*)(?:<[^>]+>)?\\s+${esc}\\b`);
  const walrusDecl = new RegExp(`\\b${esc}\\s*:=\\s*([A-Za-z_][\\w.]*)(?:<[^>]+>)?\\s*\\{`);
  for (let i = 0; i < doc.lineCount; i += 1) {
    const text = doc.lineAt(i).text;
    let m = text.match(typedDecl);
    if (m && !LOKI_KEYWORDS.includes(m[1])) {
      return resolveTypeName(m[1], symbols);
    }
    m = text.match(walrusDecl);
    if (m) {
      return resolveTypeName(m[1], symbols);
    }
  }
  if (symbols && Array.isArray(symbols.globals)) {
    const g = symbols.globals.find((x) => x.shortName === varName && !x.module);
    if (g) return resolveTypeName(g.type, symbols);
  }
  return null;
}

function resolveTypeName(name, symbols) {
  if (!symbols || !Array.isArray(symbols.types) || !name) return null;
  const base = name.replace(/<.*$/, "").replace(/\[\]$/, "").replace(/!$/, "");
  let found = symbols.types.find((t) => t.name === base);
  if (found) return found;
  const dot = base.indexOf(".");
  if (dot > 0 && symbols.aliases) {
    const alias = base.slice(0, dot);
    const rest = base.slice(dot + 1);
    const target = symbols.aliases[alias];
    if (target) {
      found = symbols.types.find((t) => t.module === target && t.shortName === rest);
      if (found) return found;
    }
  }
  return symbols.types.find((t) => t.shortName === base && !t.module) || null;
}

function findStdModules(docUri) {
  const stdDir = findStdDir(docUri);
  if (!stdDir) return [];
  const results = [];
  const walk = (dir, prefix) => {
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch (_) { return; }
    for (const e of entries) {
      if (e.name.startsWith(".")) continue;
      const full = path.join(dir, e.name);
      if (e.isDirectory()) {
        walk(full, prefix ? `${prefix}/${e.name}` : e.name);
      } else if (e.isFile() && e.name.endsWith(".loki")) {
        const stem = e.name.slice(0, -5);
        results.push(`std:${prefix ? `${prefix}/${stem}` : stem}`);
      }
    }
  };
  walk(stdDir, "");
  return results.sort();
}

function regexOutlineFallback(doc) {
  const items = [];
  const isLasm = doc.languageId === "lasm";
  for (let i = 0; i < doc.lineCount; i += 1) {
    const text = doc.lineAt(i).text;
    const range = new vscode.Range(i, 0, i, text.length);
    let m;
    if (isLasm) {
      if ((m = text.match(/^\s*fn\s+([A-Za-z_][\w.]*)/))) {
        items.push(new vscode.DocumentSymbol(m[1], "", vscode.SymbolKind.Function, range, range));
      } else if ((m = text.match(/^\s*(struct|class|interface|enum)\s+([A-Za-z_][\w.]*)/))) {
        const kind = m[1] === "enum" ? vscode.SymbolKind.Enum : m[1] === "interface" ? vscode.SymbolKind.Interface : vscode.SymbolKind.Struct;
        items.push(new vscode.DocumentSymbol(m[2], m[1], kind, range, range));
      } else if ((m = text.match(/^\s*test\s+"([^"]*)"/))) {
        items.push(new vscode.DocumentSymbol(`test "${m[1]}"`, "", vscode.SymbolKind.Event, range, range));
      } else if ((m = text.match(/^\s*global\s+(?:const\s+)?\S+\s+([A-Za-z_][\w.]*)/))) {
        items.push(new vscode.DocumentSymbol(m[1], "global", vscode.SymbolKind.Variable, range, range));
      }
    } else {
      if ((m = text.match(/^\s*(struct|class|interface|enum)\s+([A-Za-z_]\w*)/))) {
        const kind = m[1] === "enum" ? vscode.SymbolKind.Enum : m[1] === "interface" ? vscode.SymbolKind.Interface : vscode.SymbolKind.Struct;
        items.push(new vscode.DocumentSymbol(m[2], m[1], kind, range, range));
      } else if ((m = text.match(/^\s*test\s+"([^"]*)"/))) {
        items.push(new vscode.DocumentSymbol(`test "${m[1]}"`, "", vscode.SymbolKind.Event, range, range));
      } else if ((m = text.match(/^(?:[A-Za-z_][\w.<>\[\],!?\s]*?)\s+([A-Za-z_]\w*)\s*\([^;]*\)\s*(?:\{|$)/))) {
        if (!LOKI_KEYWORDS.includes(m[1])) {
          items.push(new vscode.DocumentSymbol(m[1], "", vscode.SymbolKind.Function, range, range));
        }
      }
    }
  }
  return items;
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------

class LokiFormattingProvider {
  async provideDocumentFormattingEdits(doc, _options, token) {
    const cfg = getConfig(doc.uri);
    const timeoutMs = cfg.get("formatTimeoutMs", 5000);
    const src = doc.getText();
    const res = await spawnLoki(doc.uri, ["-format", "-"], { stdin: src, timeoutMs, token });
    if (res.cancelled || res.untrusted) return [];
    if (res.code !== 0) {
      const parsed = parseDiagnostics(res.stderr || res.stdout, doc);
      if (parsed.size > 0) applyDiagnostics(doc, parsed);
      const firstLine = (res.stderr || "format failed").split(/\r?\n/)[0];
      vscode.window.setStatusBarMessage(`Loki format: ${firstLine}`, 4000);
      return [];
    }
    if (res.stdout === src) return [];
    const lastLine = Math.max(0, doc.lineCount - 1);
    const fullRange = new vscode.Range(0, 0, lastLine, doc.lineAt(lastLine).text.length);
    return [vscode.TextEdit.replace(fullRange, res.stdout)];
  }
}

class LokiDocumentSymbolProvider {
  provideDocumentSymbols(doc) {
    const syms = getSymbols(doc);
    if (!syms) return regexOutlineFallback(doc);

    const out = [];
    const safeRange = (ln) => {
      const i = Math.min(Math.max(0, (ln || 1) - 1), Math.max(0, doc.lineCount - 1));
      const len = doc.lineAt(i).text.length;
      return new vscode.Range(i, 0, i, len);
    };

    for (const t of syms.types || []) {
      if (t.isPrelude || !sameFile(t.file, doc) || !t.line) continue;
      const kind =
        t.kind === "enum" ? vscode.SymbolKind.Enum :
        t.kind === "interface" ? vscode.SymbolKind.Interface :
        t.kind === "class" ? vscode.SymbolKind.Class :
        vscode.SymbolKind.Struct;
      const r = safeRange(t.line);
      const ds = new vscode.DocumentSymbol(t.shortName || t.name, t.kind, kind, r, r);
      for (const f of t.fields || []) {
        ds.children.push(new vscode.DocumentSymbol(f.name, f.type, vscode.SymbolKind.Field, r, r));
      }
      for (const m of t.methods || []) {
        const mr = m.line ? safeRange(m.line) : r;
        ds.children.push(new vscode.DocumentSymbol(m.name, m.ret, vscode.SymbolKind.Method, mr, mr));
      }
      for (const ev of t.enumValues || []) {
        ds.children.push(new vscode.DocumentSymbol(ev.name, String(ev.value), vscode.SymbolKind.EnumMember, r, r));
      }
      out.push(ds);
    }

    for (const f of syms.funcs || []) {
      if (f.isPrelude || f.isNative || !sameFile(f.file, doc) || !f.line) continue;
      const r = safeRange(f.line);
      const detail = f.jit ? "⚡ JIT" : "";
      out.push(new vscode.DocumentSymbol(f.shortName || f.name, detail, vscode.SymbolKind.Function, r, r));
    }

    for (const g of syms.globals || []) {
      if (g.isPrelude || !sameFile(g.file, doc) || !g.line) continue;
      const r = safeRange(g.line);
      const kind = g.isConst ? vscode.SymbolKind.Constant : vscode.SymbolKind.Variable;
      out.push(new vscode.DocumentSymbol(g.shortName || g.name, g.type, kind, r, r));
    }

    for (const t of syms.tests || []) {
      if (!sameFile(t.file, doc) || !t.line) continue;
      const r = safeRange(t.line);
      out.push(new vscode.DocumentSymbol(`test "${t.name}"`, "", vscode.SymbolKind.Event, r, r));
    }

    return out.length > 0 ? out : regexOutlineFallback(doc);
  }
}

class LokiHoverProvider {
  provideHover(doc, pos) {
    const q = getQualifiedAt(doc, pos);
    if (!q) return null;

    if (doc.languageId === "lasm") {
      const op = LASM_OPCODES[q.word];
      if (op) {
        const md = new vscode.MarkdownString();
        md.appendCodeblock(`${q.word}${op[0] ? " " + op[0] : ""}`, "lasm");
        md.appendMarkdown(op[1]);
        return new vscode.Hover(md, q.range);
      }
    }

    const syms = getSymbols(doc);
    if (!syms) return null;

    const jitNote = (item) => {
      if (item.isNative) return "\n\n*Host native function*";
      if (item.jit) return "\n\n⚡ **JIT compiled**";
      if (item.jitWhy) return `\n\nInterpreted: \`${item.jitWhy}\``;
      return "";
    };

    const formatType = (t) => {
      const md = new vscode.MarkdownString();
      const layoutTag = t.kind === "struct" ? ` · ${t.layout}${t.byteSize ? ` · ${t.byteSize}B` : ""}` :
                        t.kind === "class" ? " · heap ref" : "";
      md.appendCodeblock(`${t.kind} ${t.name}${layoutTag}`, "loki");
      if (t.enumValues && t.enumValues.length > 0) {
        const preview = t.enumValues.slice(0, 12).map((e) => `${e.name} = ${e.value}`).join(", ");
        md.appendMarkdown(`Values: \`${preview}\`${t.enumValues.length > 12 ? ", ..." : ""}`);
      } else {
        if (t.fields && t.fields.length > 0) {
          const preview = t.fields.slice(0, 8).map((f) => `${f.type} ${f.name}`).join("; ");
          md.appendMarkdown(`Fields: \`${preview}\`${t.fields.length > 8 ? "; ..." : ""}\n\n`);
        }
        if (t.methods && t.methods.length > 0) {
          const preview = t.methods.slice(0, 8).map((m) => m.name).join(", ");
          md.appendMarkdown(`Methods: \`${preview}\`${t.methods.length > 8 ? ", ..." : ""}`);
        }
      }
      return new vscode.Hover(md, q.range);
    };

    const formatFunc = (f) => {
      const md = new vscode.MarkdownString();
      md.appendCodeblock(f.signature, "loki");
      if (f.module) md.appendMarkdown(`Module: \`${f.module}\``);
      md.appendMarkdown(jitNote(f));
      return new vscode.Hover(md, q.range);
    };

    // Qualified lookup: mod.sym, Type.method, Enum.Member, var.field/method
    if (q.qualifier) {
      const aliasTarget = syms.aliases ? syms.aliases[q.qualifier] : undefined;
      if (aliasTarget !== undefined) {
        const fn = (syms.funcs || []).find((f) => f.module === aliasTarget && f.shortName === q.word);
        if (fn) return formatFunc(fn);
        const ty = (syms.types || []).find((t) => t.module === aliasTarget && t.shortName === q.word);
        if (ty) return formatType(ty);
        const gl = (syms.globals || []).find((g) => g.module === aliasTarget && g.shortName === q.word);
        if (gl) {
          const md = new vscode.MarkdownString();
          md.appendCodeblock(`${gl.isConst ? "const " : ""}${gl.type} ${gl.name}`, "loki");
          return new vscode.Hover(md, q.range);
        }
      }

      const qType = resolveTypeName(q.qualifier, syms) || inferVarTypeInDoc(doc, q.qualifier, syms);
      if (qType) {
        const ev = (qType.enumValues || []).find((e) => e.name === q.word);
        if (ev) {
          const md = new vscode.MarkdownString();
          md.appendCodeblock(`${qType.name}.${ev.name} = ${ev.value} "${ev.description}"`, "loki");
          return new vscode.Hover(md, q.range);
        }
        const fld = (qType.fields || []).find((f) => f.name === q.word);
        if (fld) {
          const md = new vscode.MarkdownString();
          md.appendCodeblock(`${fld.type} ${qType.shortName}.${fld.name}`, "loki");
          return new vscode.Hover(md, q.range);
        }
        const meth = (qType.methods || []).find((m) => m.name === q.word);
        if (meth) {
          const md = new vscode.MarkdownString();
          md.appendCodeblock(meth.signature, "loki");
          md.appendMarkdown(`Method of \`${qType.name}\`` + jitNote(meth));
          return new vscode.Hover(md, q.range);
        }
      }
    }

    // Unqualified lookup
    const fn = (syms.funcs || []).find((f) => f.shortName === q.word && (!f.module || f.isPrelude)) ||
               (syms.funcs || []).find((f) => f.name === q.word);
    if (fn) return formatFunc(fn);

    const ty = resolveTypeName(q.word, syms);
    if (ty) return formatType(ty);

    const gl = (syms.globals || []).find((g) => g.shortName === q.word && (!g.module || g.isPrelude));
    if (gl) {
      const md = new vscode.MarkdownString();
      md.appendCodeblock(`${gl.isConst ? "const " : ""}${gl.type} ${gl.name}`, "loki");
      return new vscode.Hover(md, q.range);
    }

    return null;
  }
}

class LokiDefinitionProvider {
  provideDefinition(doc, pos) {
    const lineText = doc.lineAt(pos.line).text;
    const syms = getSymbols(doc);

    // Clicking inside import "..."
    const impMatch = lineText.match(/^\s*import\s+(?:[A-Za-z_]\w*\s+)?"([^"]+)"/);
    if (impMatch) {
      const real = resolveImportPath(impMatch[1], doc, syms);
      if (real) return new vscode.Location(vscode.Uri.file(real), new vscode.Position(0, 0));
      return null;
    }

    if (!syms) return null;
    const q = getQualifiedAt(doc, pos);
    if (!q) return null;

    const toLoc = (item) => {
      if (!item || !item.line || !item.file) return null;
      const real = realPathForSymbol(item.file, syms, doc);
      if (!real) return null;
      return new vscode.Location(vscode.Uri.file(real), new vscode.Position(Math.max(0, item.line - 1), 0));
    };

    if (q.qualifier) {
      const aliasTarget = syms.aliases ? syms.aliases[q.qualifier] : undefined;
      if (aliasTarget !== undefined) {
        const fn = (syms.funcs || []).find((f) => f.module === aliasTarget && f.shortName === q.word);
        if (fn) return toLoc(fn);
        const ty = (syms.types || []).find((t) => t.module === aliasTarget && t.shortName === q.word);
        if (ty) return toLoc(ty);
        const gl = (syms.globals || []).find((g) => g.module === aliasTarget && g.shortName === q.word);
        if (gl) return toLoc(gl);
      }

      const qType = resolveTypeName(q.qualifier, syms) || inferVarTypeInDoc(doc, q.qualifier, syms);
      if (qType) {
        const meth = (qType.methods || []).find((m) => m.name === q.word);
        if (meth && meth.line) return toLoc({ file: meth.file || qType.file, line: meth.line });
        return toLoc(qType);
      }
    }

    const fn = (syms.funcs || []).find((f) => f.shortName === q.word && !f.module) ||
               (syms.funcs || []).find((f) => f.name === q.word);
    if (fn) return toLoc(fn);

    const ty = resolveTypeName(q.word, syms);
    if (ty) return toLoc(ty);

    const gl = (syms.globals || []).find((g) => g.shortName === q.word && !g.module);
    if (gl) return toLoc(gl);

    return null;
  }
}

class LokiCompletionProvider {
  provideCompletionItems(doc, pos) {
    const linePrefix = doc.lineAt(pos.line).text.slice(0, pos.character);

    // .lasm completions
    if (doc.languageId === "lasm") {
      if (/@\w*$/.test(linePrefix)) {
        const labels = new Set();
        for (let i = 0; i < doc.lineCount; i += 1) {
          const m = doc.lineAt(i).text.match(/@([A-Za-z_]\w*):/);
          if (m) labels.add(m[1]);
        }
        return [...labels].map((name) => new vscode.CompletionItem(`@${name}`, vscode.CompletionItemKind.Reference));
      }
      const items = [];
      for (const [op, [args, desc]] of Object.entries(LASM_OPCODES)) {
        const ci = new vscode.CompletionItem(op, vscode.CompletionItemKind.Function);
        ci.detail = args ? `${op} ${args}` : op;
        ci.documentation = desc;
        items.push(ci);
      }
      for (const d of [".file", ".line"]) {
        const ci = new vscode.CompletionItem(d, vscode.CompletionItemKind.Keyword);
        items.push(ci);
      }
      for (const kw of ["extern", "fn", "struct", "class", "enum", "interface", "global", "const", "test", "local", "captures", "this"]) {
        items.push(new vscode.CompletionItem(kw, vscode.CompletionItemKind.Keyword));
      }
      return items;
    }

    // import "..." completion
    if (/^\s*import\s+(?:[A-Za-z_]\w*\s+)?"[^"]*$/.test(linePrefix)) {
      const specs = [...BUILTIN_MODULES, ...findStdModules(doc.uri)];
      return specs.map((s) => {
        const ci = new vscode.CompletionItem(s, vscode.CompletionItemKind.Module);
        ci.insertText = s;
        return ci;
      });
    }

    const syms = getSymbols(doc);
    // Member / module completion after qualifier.
    const dotMatch = linePrefix.match(/([A-Za-z_]\w*)\.\w*$/);
    if (dotMatch && syms) {
      const qual = dotMatch[1];
      const items = [];

      const aliasTarget = syms.aliases ? syms.aliases[qual] : undefined;
      if (aliasTarget !== undefined) {
        for (const f of syms.funcs || []) {
          if (f.module !== aliasTarget) continue;
          const ci = new vscode.CompletionItem(f.shortName, vscode.CompletionItemKind.Function);
          ci.detail = f.signature;
          ci.insertText = makeFuncSnippet(f.shortName, f.params);
          items.push(ci);
        }
        for (const t of syms.types || []) {
          if (t.module !== aliasTarget) continue;
          const kind = t.kind === "enum" ? vscode.CompletionItemKind.Enum : vscode.CompletionItemKind.Struct;
          const ci = new vscode.CompletionItem(t.shortName, kind);
          ci.detail = t.kind;
          items.push(ci);
        }
        for (const g of syms.globals || []) {
          if (g.module !== aliasTarget) continue;
          const ci = new vscode.CompletionItem(g.shortName, g.isConst ? vscode.CompletionItemKind.Constant : vscode.CompletionItemKind.Variable);
          ci.detail = g.type;
          items.push(ci);
        }
        return items;
      }

      const qType = resolveTypeName(qual, syms) || inferVarTypeInDoc(doc, qual, syms);
      if (qType) {
        for (const ev of qType.enumValues || []) {
          const ci = new vscode.CompletionItem(ev.name, vscode.CompletionItemKind.EnumMember);
          ci.detail = `= ${ev.value} "${ev.description}"`;
          items.push(ci);
        }
        if ((qType.enumValues || []).length > 0) {
          const parts = qual === qType.name || qType.name.endsWith("." + qual)
            ? [["values", `${qType.name}[]`], ["names", "string[]"], ["descriptions", "string[]"], ["from_name", `${qType.name}!`], ["from_value", `${qType.name}!`]]
            : [["name", "string"], ["value", "int"], ["description", "string"]];
          for (const [name, detail] of parts) {
            const ci = new vscode.CompletionItem(name, vscode.CompletionItemKind.Property);
            ci.detail = detail;
            items.push(ci);
          }
        }
        for (const fld of qType.fields || []) {
          const ci = new vscode.CompletionItem(fld.name, vscode.CompletionItemKind.Field);
          ci.detail = fld.type;
          items.push(ci);
        }
        for (const meth of qType.methods || []) {
          const ci = new vscode.CompletionItem(meth.name, vscode.CompletionItemKind.Method);
          ci.detail = meth.signature;
          const nonRecv = (meth.params || []).filter((p) => p.name !== "this");
          ci.insertText = makeFuncSnippet(meth.name, nonRecv);
          items.push(ci);
        }
        return items;
      }
    }

    // General .loki completions
    const items = [];
    for (const kw of LOKI_KEYWORDS) {
      items.push(new vscode.CompletionItem(kw, vscode.CompletionItemKind.Keyword));
    }
    if (syms) {
      for (const alias of Object.keys(syms.aliases || {})) {
        items.push(new vscode.CompletionItem(alias, vscode.CompletionItemKind.Module));
      }
      for (const f of syms.funcs || []) {
        if (f.module && !f.isPrelude) continue;
        const ci = new vscode.CompletionItem(f.shortName, vscode.CompletionItemKind.Function);
        ci.detail = f.signature;
        ci.insertText = makeFuncSnippet(f.shortName, f.params);
        items.push(ci);
      }
      for (const t of syms.types || []) {
        if (t.module && !t.isPrelude) continue;
        const kind = t.kind === "enum" ? vscode.CompletionItemKind.Enum : vscode.CompletionItemKind.Struct;
        const ci = new vscode.CompletionItem(t.shortName, kind);
        ci.detail = t.kind;
        items.push(ci);
      }
      for (const g of syms.globals || []) {
        if (g.module && !g.isPrelude) continue;
        const ci = new vscode.CompletionItem(g.shortName, g.isConst ? vscode.CompletionItemKind.Constant : vscode.CompletionItemKind.Variable);
        ci.detail = g.type;
        items.push(ci);
      }
    }
    return items;
  }
}

function makeFuncSnippet(name, params) {
  if (!params || params.length === 0) return new vscode.SnippetString(`${name}()`);
  const parts = params.map((p, i) => `\${${i + 1}:${p.name || p.type}}`);
  return new vscode.SnippetString(`${name}(${parts.join(", ")})`);
}

class LokiSignatureHelpProvider {
  provideSignatureHelp(doc, pos) {
    const syms = getSymbols(doc);
    if (!syms) return null;

    const text = doc.getText(new vscode.Range(new vscode.Position(Math.max(0, pos.line - 5), 0), pos));
    // Walk backwards to find enclosing unclosed '(' and count top-level commas.
    let depth = 0;
    let commas = 0;
    let openIdx = -1;
    let inStr = null;
    for (let i = text.length - 1; i >= 0; i -= 1) {
      const ch = text[i];
      if (inStr) {
        if (ch === inStr && text[i - 1] !== "\\") inStr = null;
        continue;
      }
      if (ch === "\"" || ch === "'" || ch === "`") { inStr = ch; continue; }
      if (ch === ")" || ch === "]") { depth += 1; continue; }
      if (ch === "(" || ch === "[") {
        if (depth === 0 && ch === "(") { openIdx = i; break; }
        depth -= 1;
        continue;
      }
      if (ch === "," && depth === 0) commas += 1;
    }
    if (openIdx < 0) return null;

    const before = text.slice(0, openIdx).trimEnd();
    const callMatch = before.match(/(?:([A-Za-z_]\w*)\.)?([A-Za-z_]\w*)$/);
    if (!callMatch) return null;
    const [, qual, name] = callMatch;

    let fn = null;
    let isMethod = false;
    if (qual) {
      const aliasTarget = syms.aliases ? syms.aliases[qual] : undefined;
      if (aliasTarget !== undefined) {
        fn = (syms.funcs || []).find((f) => f.module === aliasTarget && f.shortName === name);
      }
      if (!fn) {
        const qType = resolveTypeName(qual, syms) || inferVarTypeInDoc(doc, qual, syms);
        if (qType) {
          fn = (qType.methods || []).find((m) => m.name === name);
          isMethod = true;
        }
      }
    } else {
      fn = (syms.funcs || []).find((f) => f.shortName === name && (!f.module || f.isPrelude));
    }
    if (!fn) return null;

    const params = isMethod ? (fn.params || []).filter((p) => p.name !== "this") : (fn.params || []);
    const sig = new vscode.SignatureInformation(fn.signature);
    sig.parameters = params.map((p) => new vscode.ParameterInformation(`${p.type}${p.name ? " " + p.name : ""}`));

    const help = new vscode.SignatureHelp();
    help.signatures = [sig];
    help.activeSignature = 0;
    help.activeParameter = Math.min(commas, Math.max(0, params.length - 1));
    return help;
  }
}

class LokiDocumentLinkProvider {
  provideDocumentLinks(doc) {
    const syms = getSymbols(doc);
    const links = [];
    for (let i = 0; i < doc.lineCount; i += 1) {
      const text = doc.lineAt(i).text;
      const m = text.match(/^(\s*import\s+(?:[A-Za-z_]\w*\s+)?")([^"]+)(")/);
      if (!m) continue;
      const real = resolveImportPath(m[2], doc, syms);
      if (!real) continue;
      const start = m[1].length;
      const end = start + m[2].length;
      links.push(new vscode.DocumentLink(new vscode.Range(i, start, i, end), vscode.Uri.file(real)));
    }
    return links;
  }
}

class LokiCodeLensProvider {
  provideCodeLenses(doc) {
    const cfg = getConfig(doc.uri);
    const showTest = cfg.get("showTestCodeLens", true);
    const showRun = cfg.get("showRunCodeLens", true);
    const showJit = cfg.get("showJitCodeLens", true);
    const lenses = [];

    for (let i = 0; i < doc.lineCount; i += 1) {
      const text = doc.lineAt(i).text;
      const range = new vscode.Range(i, 0, i, 0);
      if (showTest && /^\s*test\s+"[^"]*"/.test(text)) {
        lenses.push(new vscode.CodeLens(range, {
          title: "$(play) Run Tests",
          command: "loki.runTests",
          arguments: [doc.uri]
        }));
      }
      if (showRun) {
        if (doc.languageId === "loki" && /^(?:void|int|bool|void!|int!|bool!)\s+(main|frame)\s*\(/.test(text)) {
          lenses.push(new vscode.CodeLens(range, {
            title: "$(play) Run",
            command: "loki.runFile",
            arguments: [doc.uri]
          }));
          lenses.push(new vscode.CodeLens(range, {
            title: "$(shield) Bastion",
            command: "loki.runBastion",
            arguments: [doc.uri]
          }));
        } else if (doc.languageId === "lasm" && /^\s*fn\s+main\s*\(/.test(text)) {
          lenses.push(new vscode.CodeLens(range, {
            title: "$(play) Run",
            command: "loki.runFile",
            arguments: [doc.uri]
          }));
        }
      }
    }

    if (showJit && doc.languageId === "loki") {
      const syms = getSymbols(doc);
      if (syms) {
        for (const f of syms.funcs || []) {
          if (f.isPrelude || f.isNative || !sameFile(f.file, doc) || !f.line) continue;
          const ln = Math.min(Math.max(0, f.line - 1), Math.max(0, doc.lineCount - 1));
          const r = new vscode.Range(ln, 0, ln, 0);
          lenses.push(new vscode.CodeLens(r, {
            title: f.jit ? "$(zap) JIT" : "Interpreted",
            tooltip: f.jit ? "Click to inspect bytecode & JIT status" : (f.jitWhy || "Click to inspect bytecode"),
            command: "loki.disassembleFunction",
            arguments: [doc.uri, f.name]
          }));
          lenses.push(new vscode.CodeLens(r, {
            title: ".lasm",
            tooltip: "Disassemble function to .lasm",
            command: "loki.disassembleAsm",
            arguments: [doc.uri, f.name]
          }));
        }
      }
    }

    return lenses;
  }
}

class LokiVirtualContentProvider {
  provideTextDocumentContent(uri) {
    return virtualDocs.get(uri.toString()) || "";
  }
}

class LokiTaskProvider {
  provideTasks() {
    const editor = vscode.window.activeTextEditor;
    const ws = getWorkspaceFolder(editor?.document?.uri);
    if (!ws) return [];
    const exe = resolveBinary(editor?.document?.uri, "path", LOKI_EXE_NAME).exe || "loki";
    const file = editor?.document?.uri?.scheme === "file" ? editor.document.uri.fsPath : undefined;

    const makeTask = (label, args, group) => {
      const def = { type: "loki", command: label };
      const exec = new vscode.ProcessExecution(exe, args, { cwd: ws });
      const task = new vscode.Task(def, vscode.TaskScope.Workspace, label, "loki", exec, "$loki");
      if (group) task.group = group;
      return task;
    };

    const tasks = [
      makeTask("format workspace", ["-format"], vscode.TaskGroup.Build),
      makeTask("format:check workspace", ["-format:check"], vscode.TaskGroup.Test)
    ];
    if (file && (file.endsWith(".loki") || file.endsWith(".lasm"))) {
      tasks.unshift(
        makeTask("run active file", [file], vscode.TaskGroup.Build),
        makeTask("test active file", ["-test", file], vscode.TaskGroup.Test),
        makeTask("check active file", ["-check", file], vscode.TaskGroup.Build),
        makeTask("bundle active folder", ["-bundle", path.dirname(file)], vscode.TaskGroup.Build)
      );
    }
    return tasks;
  }
  resolveTask() {
    return undefined;
  }
}

// ---------------------------------------------------------------------------
// Terminal & Commands
// ---------------------------------------------------------------------------

function quoteForShell(s) {
  if (!s) return '""';
  if (/^[A-Za-z0-9_./:\\-]+$/.test(s)) return s;
  return `"${s.replace(/"/g, '\\"')}"`;
}

function runInTerminal(docUri, args, useTp = false) {
  const resolved = resolveBinary(
    docUri,
    useTp ? "tpPath" : "path",
    useTp ? LOKI_TP_EXE_NAME : LOKI_EXE_NAME
  );
  if (!resolved.exe) {
    notifyMissingBinary(useTp);
    return;
  }
  if (!lokiTerminal || lokiTerminal.exitStatus !== undefined) {
    lokiTerminal = vscode.window.createTerminal({ name: "Loki" });
  }
  const cmd = [resolved.exe, ...args].map(quoteForShell).join(" ");
  lokiTerminal.show(true);
  lokiTerminal.sendText(cmd, true);
}

async function ensureSaved(doc) {
  if (doc && doc.isDirty && doc.uri.scheme === "file") {
    await doc.save();
  }
}

function targetDoc(uriArg) {
  if (uriArg instanceof vscode.Uri) {
    const open = vscode.workspace.textDocuments.find((d) => d.uri.toString() === uriArg.toString());
    if (open) return open;
  }
  return vscode.window.activeTextEditor?.document;
}

async function pickFunctionName(doc, explicitName) {
  if (explicitName) return explicitName;
  const syms = getSymbols(doc);
  const candidates = [];
  if (syms) {
    for (const f of syms.funcs || []) {
      if (!f.isNative) candidates.push({ label: f.name, description: f.jit ? "⚡ JIT" : "interpreted" });
    }
    for (const t of syms.types || []) {
      for (const m of t.methods || []) {
        candidates.push({ label: `${t.name}.${m.name}`, description: m.jit ? "⚡ JIT" : "interpreted" });
      }
    }
  }
  const editor = vscode.window.activeTextEditor;
  if (editor && editor.document === doc) {
    const wr = doc.getWordRangeAtPosition(editor.selection.active, /[A-Za-z_]\w*/);
    if (wr) {
      const w = doc.getText(wr);
      if (candidates.some((c) => c.label === w)) return w;
    }
  }
  if (candidates.length === 0) {
    return vscode.window.showInputBox({ prompt: "Function name to disassemble" });
  }
  const picked = await vscode.window.showQuickPick(candidates, { placeHolder: "Select a function" });
  return picked?.label;
}

function registerCommands(context) {
  const reg = (id, fn) => context.subscriptions.push(vscode.commands.registerCommand(id, fn));

  reg("loki.showOutput", () => outputChannel.show(true));

  reg("loki.runFile", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (!doc || doc.uri.scheme !== "file") return;
    await ensureSaved(doc);
    runInTerminal(doc.uri, [...getCollectionsArgs(doc.uri), doc.uri.fsPath]);
  });

  reg("loki.runTests", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (!doc || doc.uri.scheme !== "file") return;
    await ensureSaved(doc);
    runInTerminal(doc.uri, [...getCollectionsArgs(doc.uri), "-test", doc.uri.fsPath]);
  });

  reg("loki.runBastion", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (!doc || doc.uri.scheme !== "file") return;
    await ensureSaved(doc);
    runInTerminal(doc.uri, [...getCollectionsArgs(doc.uri), "-bastion", doc.uri.fsPath]);
  });

  reg("loki.checkFile", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (!doc) return;
    const ok = await runCheckAndSymbols(doc, { showBusy: true });
    if (!ok) {
      vscode.commands.executeCommand("workbench.actions.view.problems");
    } else {
      vscode.window.setStatusBarMessage("Loki: check passed", 3000);
    }
  });

  reg("loki.formatFile", async () => {
    await vscode.commands.executeCommand("editor.action.formatDocument");
  });

  reg("loki.formatWorkspace", async () => {
    const ws = getWorkspaceFolder(vscode.window.activeTextEditor?.document?.uri);
    if (!ws) return;
    const res = await spawnLoki(undefined, ["-format", ws], { timeoutMs: 30000 });
    outputChannel.clear();
    outputChannel.appendLine(res.stdout || res.stderr || "Done.");
    outputChannel.show(true);
  });

  reg("loki.disassembleFunction", async (uriArg, fnNameArg) => {
    const doc = targetDoc(uriArg);
    if (!doc) return;
    const fnName = await pickFunctionName(doc, fnNameArg);
    if (!fnName) return;
    const vpath = docVirtualPath(doc);
    const res = await spawnLoki(
      doc.uri,
      [...getCollectionsArgs(doc.uri), `-dis:${fnName}`, "-stdin", vpath],
      { stdin: doc.getText(), timeoutMs: 10000 }
    );
    const content = res.code === 0 ? res.stdout : (res.stderr || res.stdout || "Disassembly failed.");
    const vuri = vscode.Uri.parse(`loki-dis:${encodeURIComponent(fnName)}.dis.txt`);
    virtualDocs.set(vuri.toString(), content);
    virtualEmitter.fire(vuri);
    const vdoc = await vscode.workspace.openTextDocument(vuri);
    await vscode.window.showTextDocument(vdoc, vscode.ViewColumn.Beside, true);
  });

  reg("loki.disassembleAsm", async (uriArg, fnNameArg) => {
    const doc = targetDoc(uriArg);
    if (!doc) return;
    const vpath = docVirtualPath(doc);
    const flag = fnNameArg ? `-dis-asm:${fnNameArg}` : "-dis-asm";
    const res = await spawnLoki(
      doc.uri,
      [...getCollectionsArgs(doc.uri), flag, "-stdin", vpath],
      { stdin: doc.getText(), timeoutMs: 10000 }
    );
    if (res.code !== 0) {
      vscode.window.showErrorMessage(`Loki -dis-asm failed: ${(res.stderr || "").split(/\r?\n/)[0]}`);
      return;
    }
    const label = fnNameArg ? `${fnNameArg}.lasm` : `${path.basename(vpath, ".loki")}.lasm`;
    const vuri = vscode.Uri.parse(`loki-lasm:${encodeURIComponent(label)}`);
    virtualDocs.set(vuri.toString(), res.stdout);
    virtualEmitter.fire(vuri);
    const vdoc = await vscode.workspace.openTextDocument(vuri);
    await vscode.languages.setTextDocumentLanguage(vdoc, "lasm");
    await vscode.window.showTextDocument(vdoc, vscode.ViewColumn.Beside, true);
  });

  reg("loki.openRepl", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (doc && doc.uri.scheme === "file" && doc.languageId === "loki") {
      await ensureSaved(doc);
      runInTerminal(doc.uri, [...getCollectionsArgs(doc.uri), "-i", doc.uri.fsPath]);
    } else {
      runInTerminal(undefined, ["-i"]);
    }
  });

  reg("loki.bundleProject", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (!doc || doc.uri.scheme !== "file") return;
    await ensureSaved(doc);
    const folder = path.dirname(doc.uri.fsPath);
    const hasMeta = fs.existsSync(path.join(folder, "meta.toml"));
    runInTerminal(doc.uri, [...getCollectionsArgs(doc.uri), "-bundle", hasMeta ? folder : doc.uri.fsPath]);
  });

  reg("loki.initProject", async () => {
    const ws = getWorkspaceFolder(vscode.window.activeTextEditor?.document?.uri);
    if (!ws) {
      vscode.window.showWarningMessage("Open a workspace folder first to initialize a Loki project.");
      return;
    }
    const name = await vscode.window.showInputBox({ prompt: "New Loki project name or relative path", placeHolder: "critter" });
    if (!name) return;
    const template = await vscode.window.showQuickPick(
      [
        { label: "CLI program", game: false },
        { label: "SDL game", game: true }
      ],
      { placeHolder: "Choose project template" }
    );
    if (!template) return;
    const args = ["-init", ...(template.game ? ["-game"] : []), name];
    const res = await spawnLoki(undefined, args, { timeoutMs: 10000 });
    if (res.code !== 0) {
      vscode.window.showErrorMessage(`Loki -init failed: ${res.stderr || res.stdout}`);
      return;
    }
    const stem = path.basename(name);
    const entry = path.join(ws, name, `${stem}.loki`);
    if (fs.existsSync(entry)) {
      const d = await vscode.workspace.openTextDocument(entry);
      await vscode.window.showTextDocument(d);
    }
  });

  reg("loki.transpileCheck", async (uriArg) => {
    const doc = targetDoc(uriArg);
    if (!doc || doc.uri.scheme !== "file") return;
    await ensureSaved(doc);
    runInTerminal(doc.uri, [doc.uri.fsPath], true);
  });
}

// ---------------------------------------------------------------------------
// Activation / Deactivation
// ---------------------------------------------------------------------------

function activate(context) {
  outputChannel = vscode.window.createOutputChannel("Loki");
  diagnostics = vscode.languages.createDiagnosticCollection("loki");
  statusBar = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 50);
  statusBar.command = "loki.showOutput";
  virtualEmitter = new vscode.EventEmitter();
  codeLensEmitter = new vscode.EventEmitter();

  const virtualProvider = new LokiVirtualContentProvider();
  virtualProvider.onDidChange = virtualEmitter.event;

  const lensProvider = new LokiCodeLensProvider();
  lensProvider.onDidChangeCodeLenses = codeLensEmitter.event;

  context.subscriptions.push(
    outputChannel,
    diagnostics,
    statusBar,
    virtualEmitter,
    codeLensEmitter,
    vscode.workspace.registerTextDocumentContentProvider("loki-dis", virtualProvider),
    vscode.workspace.registerTextDocumentContentProvider("loki-lasm", virtualProvider),
    vscode.languages.registerDocumentFormattingEditProvider({ language: "loki" }, new LokiFormattingProvider()),
    vscode.languages.registerDocumentSymbolProvider(DOC_SELECTOR, new LokiDocumentSymbolProvider()),
    vscode.languages.registerHoverProvider(DOC_SELECTOR, new LokiHoverProvider()),
    vscode.languages.registerDefinitionProvider(DOC_SELECTOR, new LokiDefinitionProvider()),
    vscode.languages.registerCompletionItemProvider(DOC_SELECTOR, new LokiCompletionProvider(), ".", "\"", "@"),
    vscode.languages.registerSignatureHelpProvider({ language: "loki" }, new LokiSignatureHelpProvider(), "(", ","),
    vscode.languages.registerDocumentLinkProvider({ language: "loki" }, new LokiDocumentLinkProvider()),
    vscode.languages.registerCodeLensProvider(DOC_SELECTOR, lensProvider),
    vscode.tasks.registerTaskProvider("loki", new LokiTaskProvider())
  );

  registerCommands(context);

  // Events
  context.subscriptions.push(
    vscode.workspace.onDidOpenTextDocument((doc) => {
      if (doc.languageId === "loki" || doc.languageId === "lasm") {
        runCheckAndSymbols(doc);
      }
    }),
    vscode.workspace.onDidSaveTextDocument((doc) => {
      if (doc.languageId !== "loki" && doc.languageId !== "lasm") return;
      if (getConfig(doc.uri).get("checkOnSave", true)) {
        runCheckAndSymbols(doc);
      }
    }),
    vscode.workspace.onDidChangeTextDocument((ev) => {
      const doc = ev.document;
      if (doc.languageId !== "loki" && doc.languageId !== "lasm") return;
      if (ev.contentChanges.length === 0) return;
      const cfg = getConfig(doc.uri);
      if (cfg.get("checkOnType", true)) {
        scheduleCheck(doc, Math.max(150, cfg.get("checkDebounceMs", 450)));
      }
    }),
    vscode.workspace.onDidCloseTextDocument((doc) => {
      const key = doc.uri.toString();
      const prev = pendingChecks.get(key);
      if (prev) {
        if (prev.timer) clearTimeout(prev.timer);
        if (prev.cts) prev.cts.cancel();
        pendingChecks.delete(key);
      }
      symbolCache.delete(key);
      const owned = ownedDiagUris.get(key);
      if (owned) {
        for (const u of owned) diagnostics.delete(vscode.Uri.parse(u));
        ownedDiagUris.delete(key);
      }
      diagnostics.delete(doc.uri);
    }),
    vscode.window.onDidChangeActiveTextEditor((editor) => {
      updateStatusFromDiagnostics(editor?.document);
    }),
    vscode.workspace.onDidGrantWorkspaceTrust(() => {
      const doc = vscode.window.activeTextEditor?.document;
      if (doc && (doc.languageId === "loki" || doc.languageId === "lasm")) {
        runCheckAndSymbols(doc);
      }
    })
  );

  // Check already-open active editor on activation
  const active = vscode.window.activeTextEditor?.document;
  if (active && (active.languageId === "loki" || active.languageId === "lasm")) {
    runCheckAndSymbols(active);
  }
}

function deactivate() {
  for (const prev of pendingChecks.values()) {
    if (prev.timer) clearTimeout(prev.timer);
    if (prev.cts) prev.cts.cancel();
  }
  pendingChecks.clear();
  virtualDocs.clear();
}

module.exports = { activate, deactivate };
