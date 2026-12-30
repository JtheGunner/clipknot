# Robot for the end-to-end checklist

A robot is to take over [`manual-e2e-checklist.md`](manual-e2e-checklist.md) before each release. This
page holds the groundwork: which steps it can check, how, and how long the checks take by hand today.
The robot itself does not exist yet.

## Classification of the steps

[`e2e-steps.tsv`](e2e-steps.tsv) has one row for each of the 374 steps.

| Verdict | Steps | Share |
| --- | --- | --- |
| Automatic, confidence high | 217 | 58.2 % |
| Automatic, confidence low | 108 | 29.0 % |
| By hand | 48 | 12.9 % |

The target is 70 %, which is 262 steps. The steps with high confidence alone do not reach it: at least
45 of the 109 others have to work too. The classification is a forecast made from the checklist and the
code, without a Mac. Only a real run shows whether a step can be checked; change the verdict then.

A step is `auto` only if the robot can check all of it. If a part is left for a person, the step counts
as `hand` and the basis says what the robot can still cover.

| Column | Meaning |
| --- | --- |
| `id` | Section and number, for example `1b-16`. An ID stays with its step: a new step gets the next free number of its section, and the number of a removed step is not used again |
| `text_hash` | Ties the row to the text of the step |
| `verdict` | `auto` or `hand` |
| `confidence` | `high`: reading controls, data, files or key presses is enough, with TextEdit as the target of a paste, and Finder, Safari or the Dock only to bring something to the front. `low`: depends on another app, a system setting, a notification, the colours or pixels of a screenshot, text recognition, exact timing or a prepared state of the machine, and has to be proven first |
| `environment` | `sandbox`: the app from `scripts/sandbox.sh`. `sandbox-ax`: the same with the Accessibility permission for ClipKnot. `testuser`: a normal bundle under a disposable user, because the sandbox has no Keychain, login item or key reading. `release`: a build with the release identity |
| `variants` | `all`: German and English, each light and dark. `lang`: both languages. `look`: light and dark. `once`: neither matters |
| `macos` | `any`, or the first version the step applies to, such as `15.4+` |
| `basis` | `auto`: what is measured. `hand`: why a person is needed |
| `outdated` | Wording in the checklist that no longer matches the app |

The confidence of `sandbox-ax` steps assumes that the permission is there. `scripts/sandbox.sh` signs ad
hoc, so macOS drops the grant with every build. The robot needs a machine that keeps it, for example
with a fixed signing identity.

Steps that a person judges by eye are turned into measurements: contrast ratios, colour distances,
frames, or text recognised on a screenshot. The basis of each step names the measure.

### Check it

```bash
./scripts/e2e-steps.py            # every step classified? exits with 1 if not
./scripts/e2e-steps.py summary    # totals, steps left for a person, outdated wording
```

After a change to the checklist the check names each new or changed step with its hash. Read the step
again, then add or correct its row. Do not only replace the hash.

## Time by hand

Nobody has measured how long the checklist takes. Without that number the saving cannot be shown, so
measure before the robot replaces anything. Either run the whole checklist, or this fixed part of it:
sections 1e, 3, 5c, 6a and 10 (54 steps, 14 %). Multiplying the time of the part by 6.9 gives a rough
estimate for all steps. It is rough because these sections need no real vault and no re-login.

Run it in one language and one appearance, as today. Start the clock when the app is ready and note
interruptions separately.

| Date | macOS | ClipKnot | Part | Language, appearance | Minutes | Steps not done |
| --- | --- | --- | --- | --- | --- | --- |
| | | | | | | |
