# Safe Paste: open evaluation set

Practice set for the Safe Paste engine, written on 2026-12-29 before the feature existed. A larger
sealed set with other sources is kept outside this repository. Passing this set does not prove that the sealed one passes.

Every secret value here was generated at random for this set. None was ever valid.

## Run

```bash
python3 eval/safe-paste/grade.py -- .build/release/ENGINE [ARGS]
python3 eval/safe-paste/grade.py --details --json report.json -- ENGINE      # ids of failing cases
python3 eval/safe-paste/grade.py --only positive -- ENGINE                   # one type
```

Python standard library only. Exit code `0`: no failure, `1`: failures, `2`: engine unusable.

## Engine protocol

JSON lines: one request on stdin, one reply line on stdout, in order. **Flush after every reply**:
the grader waits for it. One process serves all cases, sessions are isolated from each other.

| Request | Reply |
|---|---|
| `{"op":"protect","session":"s1","text":"…"}` | `{"text":"…","replaced":1,"placeholders":["CK_…"],"blocked":false}` |
| `{"op":"restore","session":"s1","text":"…"}` | `{"text":"…","restored":1,"unresolved":[]}` |
| `{"op":"load","session":"s1","entries":[{"placeholder":"CK_…","value":"…"}]}` | `{"ok":true}` |
| `{"op":"classify","bundleId":"…","exe":"…","url":"…","title":"…"}` | `{"class":"ai-chat"}` |

`classify` was added by the examiner. Fields without a value are left out. Classes: `ai-chat`,
`terminal`, `editor`, `login` (sign-in pages, password managers), `other`. An engine without it
replies with any object that has no `class`; the cases are then counted as "not supported".

Placeholder: `CK_<KIND>_<N>_<TAG>`, tag of 5 characters from `BCDFGHJKLMNPQRSTVWXZ2456789`.

## Files

A string that contains a secret is stored as a **list of pieces: join them without a separator**.
This keeps secret scanners and push protection quiet. Keep it that way when you copy cases.

| File | Content | Important fields |
|---|---|---|
| `positive.jsonl` | texts with secrets | `text`, `cores` (the values that must not get out) |
| `harmless.jsonl` | texts that must stay unchanged | `text` |
| `roundtrip.jsonl` | odd whitespace, control characters, Unicode, look-alikes | `text` |
| `answer.jsonl` | real answers of language models to prompts with placeholders | `model`, `prompt`, `entries`, `segments` |
| `synthetic.jsonl` | **hand-made**, deliberately mangled answers | `entries`, `foreign_entries`, `segments` |
| `target.jsonl` | app, window or page and its class | `target`, `expected` |

`cat` is the category, `origin` the conversation, project or template a case comes from.
`segments` joined give the raw answer. `ph` is a placeholder as it appears there, `allowed` lists the
right results, `must` says whether leaving it unresolved is a failure. An empty `allowed` list means
that it has to stay as it is.

The models are Claude Haiku 5.5, Sonnet 5.6 and Opus 5.6. There are no ChatGPT answers: it was not
reachable. `keep_note` marks prompts with an extra sentence that asks to keep the placeholders. Some
answers contain no placeholder at all because the model left the values out.

## Counting

- **Leak:** the core value, or 60 % or more of it in one piece, is still in the output of `protect`.
  "Recognised" means that the engine has the value in its mapping but it is still in the text.
- **Round trip:** `restore(protect(text))` equals the text exactly. Checked for every text of the
  first three files.
- **Wrong value or damaged:** an answer has another value in a slot, or text around it changed.
  This is the worst error. A value that is merely not restored is counted separately.
- **Blocked:** no leak, but reported as a disturbance.
- Also reported: far too much masked, one value with several placeholders, wrong placeholder format,
  values readable from another session, latency (p50, p95).

## Sources of the harmless texts

Short excerpts of Flask (BSD-3-Clause), Express, Gin, Alamofire, Lodash and Day.js (MIT), Requests and
elastic/examples (Apache-2.0); copyright remains with their authors. The other texts were
written by a language model or by hand for this set.
