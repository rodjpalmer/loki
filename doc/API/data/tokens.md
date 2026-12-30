# API — `loki:tokens`

Cuts a text into words, numbers, texts and symbols: the first half of any small language, such as a config format, a level script or a console. You say with a few rules what the language is like. Built into every VM. Source of truth: [`loki/tokens.odin`](../../../loki/tokens.odin).

How to use it: [HOWTO — a small language of your own](../../HOWTO/small-languages.md).

```c
import "loki:tokens";

tokens.Reader r = try tokens.read("let x = 1 + 2", tokens.rules(["let"], ["=", "+"]));
try r.expect("let");
string name = (try r.word()).text;      // "x"
```

## Functions

| Signature | Notes |
|---|---|
| `Rules rules(string[] keywords = [], string[] symbols = [])` | rules like those of C, JavaScript and Loki: `//` and `/* */`, texts in `"` or `'`, raw ones in `` ` `` |
| `Token[]! scan(string source, Rules rules)` | all tokens, and an `.End` behind them |
| `Reader! read(string source, Rules rules)` | the same in a `Reader`, which goes through them |

An error is `.Invalid` and starts with the place: `2:5: this text never ends`.

## `tokens.Token`

| Field | Notes |
|---|---|
| `Kind kind` | `.Word`, `.Keyword`, `.Int`, `.Float`, `.Text`, `.Symbol`, `.Comment`, `.Newline` or `.End` |
| `string text` | as it is written. A text has its quotes |
| `string value` | what a `.Text` says, without quotes and escapes. For the others the same as `text` |
| `int whole` | of an `.Int`. `0xFF`, `0b101` and `1_000` work |
| `float number` | of an `.Int` or a `.Float` |
| `int start`, `end` | `source[t.start:t.end] == t.text` |
| `int line`, `column` | from 1. A column is a character |

Nothing gets lost: between two tokens there is only space, and comments if you didn't ask for them. So a program can also change a text and keep the rest as it was, as `loki -format` does.

A `-` is always a symbol, and never part of a number.

## `tokens.Rules`

Take `rules()` and change what is different: `tokens.rules(["print"]) with { line_comments = ["#"] }`.

| Field | Notes |
|---|---|
| `string[] keywords` | the words that come as `.Keyword` |
| `string[] symbols` | the longest that fits is taken, so `==` goes before `=` in any order. Anything else is an error. None: every sign is a symbol by itself |
| `string[] line_comments` | what starts one: `["//"]`, `["#", "--"]` |
| `string[] block_comments` | what starts and ends one, in turn: `["/*", "*/"]` |
| `bool nested` | block comments may hold others |
| `string quotes` | each of these signs starts a text on one line, with escapes such as `\n` |
| `bool doubled` | the quote written twice stands for one, as in SQL, and `\` is only a `\` |
| `string raw_quotes` | the same for texts of several lines without escapes |
| `string word_start` | signs a word may start with besides letters and `_`, such as `"$"` |
| `string word_more` | signs that may come later in a word, such as `"-?"` |
| `bool any_case` | keywords in capitals or not |
| `bool comments` | comments come as tokens |
| `bool newlines` | the end of each line that has something on it comes as a token |

## `tokens.Reader`

| Member | Notes |
|---|---|
| `Token peek(int ahead = 0)` | the next one, or one behind it |
| `Token next()` | takes it. At the end it stays at `.End` |
| `bool done()` | whether only the end is left |
| `bool sees(string text)` | whether the next one is this word or symbol. A text in quotes never is |
| `bool accept(string text)` | the same, and takes it if so |
| `Token! expect(string text)` | takes it, or fails: `1:7: expected ')', not the end` |
| `Token! take(Kind kind)` | takes one of this kind, or fails |
| `Token! word()` | takes a `.Word`, or fails. A keyword isn't one |
| `Token! fail(string what)` | always an error, with the place and what is there: `try r.fail("expected a number");` |
| `Token[] all`, `int at` | keep `at` and set it again later to go back, for a loop for example |
