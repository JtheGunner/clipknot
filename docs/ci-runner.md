# CI runners

ClipKnot's workflows run on GitHub-hosted runners. Pushes to `main` and pull requests from branches of
this repository can be tested in a virtual machine on the maintainer's Mac instead. This page says
which job runs where, why there are no self-hosted runners here, and what to know about the test runs.

## Which job runs where

| Workflow | Runs for | Runner | Why |
| --- | --- | --- | --- |
| [`ci.yml`](../.github/workflows/ci.yml): `test-debug`, `test-release`, `lint-bundle` | Pushes to `main` and pull requests that the local VM does not test | `macos-15` | Build, test and bundle the Swift package, so they need macOS. |
| [`ci.yml`](../.github/workflows/ci.yml): `build-test` | Pull requests and pushes to `main` | `ubuntu-latest` | Only checks that the jobs that had to run passed. |
| [`ci.yml`](../.github/workflows/ci.yml): `route`, `local-vm` | Pull requests and pushes to `main`; `local-vm` only when the local VM tests them | `ubuntu-latest` | Choose the route, start the run in the local VM and wait for it. |
| [`docs-drift.yml`](../.github/workflows/docs-drift.yml) | Pull requests | `ubuntu-latest` | Needs only Go and git. |
| [`release.yml`](../.github/workflows/release.yml) | Releases | `macos-15` | Signs `ClipKnot.app` with the release identity and publishes it. |

Every job starts on a clean machine that is deleted afterwards. Standard GitHub-hosted runners are
free for public repositories.

The three macOS jobs of `ci.yml` run at the same time, so a run takes as long as the slowest one.
GitHub runs at most
[five macOS jobs at once](https://docs.github.com/en/actions/reference/limits) for the whole
account, so further jobs wait when several pull requests are active. A new push to a pull request
cancels its previous run. A new commit on `main` does the same only when the local VM is used, so then
the newest commit is tested and an older run can end as cancelled. Start only the newest run of `main`
again: an older one would cancel it and then fail, because the VM accepts only the tip of a branch.

The ruleset of `main` requires the check `build-test`, which is the name of the last job in
`ci.yml`. It fails unless `local-vm` passed, or all three macOS jobs did when the local VM was not
used. Renaming the job needs the ruleset changed too.

## Test runs in the local VM

Hosted macOS runners are slow and sometimes start late. `scripts/run-mac-ci.sh` therefore starts the
same checks in the private repository `mac-ci`, whose runner creates a fresh VM with macOS 15 and
Xcode 16.4 for every run and deletes it afterwards. It tests the tip of the branch merged with
`main`, also when the pull request has another base. Branch names may contain only letters, digits
and `._/-`.

This happens only when all of these are true. Otherwise the three hosted jobs run:

- The repository variable `USE_LOCAL_VM` is `true`.
- The run belongs to a push to `main`, or to a pull request from a branch of this repository, not
  from a fork.
- Dependabot did not open the pull request.

The secret `MAC_CI_TOKEN` is a fine-grained token that may only read and write the Actions of
`mac-ci`. When the Mac is off, the job waits until it times out. Switch to the hosted runners, then
cancel the run and start all of its jobs again:

```sh
gh variable set USE_LOCAL_VM --body false
gh run cancel <run-id>
gh run watch <run-id>   # GitHub starts a run again only after it has ended
gh run rerun <run-id>
```

Do not add `--failed` here: it keeps the result of the `route` job, so the run waits for the Mac again.
The request in `mac-ci` stays queued and runs when the Mac is back, unless you cancel it there too.

The checks are listed twice: in `ci.yml` and in `./scripts/ci-checks.sh`. Change both. The script runs
all of them side by side on one machine and prints one result per check. `projects/clipknot.sh` of
`mac-ci` only calls it.

## No self-hosted runners

This repository is public, so anyone can open a pull request from a fork. A pull request runs the
workflow files it contains, and a fork can change them. A condition in `runs-on` therefore does not
keep code from outside away from a self-hosted runner: the pull request can remove the condition or
add a workflow that asks for the runner by its label.

What protects a machine is that it is not registered:

- Do not register a self-hosted runner for this repository. Without one, a job that asks for a
  self-hosted label waits in the queue and never starts.
- Workflow runs of all external contributors need an approval (Settings > Actions > General). This
  is a second barrier. Read every change below `.github/` before you approve a run.
- The default `GITHUB_TOKEN` is read-only, and fork pull requests get no secrets.

List the registered runners with the command below. It needs admin rights on the repository, and the
list should be empty:

```sh
gh api repos/JtheGunner/clipknot/actions/runners --jq '.runners[].name'
```

## The compiler in CI

CI uses the Swift version in `.swift-version`. `ci.yml` selects the Xcode that contains it, and
`./scripts/check-compiler.sh` fails when the compiler is another one. To change the version, change
`.swift-version`, `DEVELOPER_DIR` in `ci.yml` and `release.yml`, and the VM image together, then check the limits on
counted work: another compiler can count a little differently.

This version can be older than the one on your Mac. Code that builds locally may fail in CI.
The other way round, an error that only a newer compiler reports shows up locally and not in CI. Run
`swift build` and `./scripts/test.sh` on your Mac before you open a pull request.

## Test runs

### Text recognition when several test runs overlap

This concerns test runs on your own Mac, for example in several worktrees at once.
`ImageTextTests.swift` reads a rendered image with the real Vision framework, and Vision compiles
its models for the Neural Engine on first use. It keeps the result in a cache per program name, so
all test runs of a user share this one:

```text
~/Library/Caches/swiftpm-testing-helper/com.apple.e5rt.e5bundlecache/<macOS build>/
```

When the cache is empty and several test processes fill it at the same time, Vision fails in most of
them with one of these errors. The message does not point to the cache:

- `.e5rtError("e5rt_execution_stream_operation_create_precompiled_compute_operation_with_options call failed", 13)`
- `.unknownError`
- `.nilError`

Measured on macOS 27.3 (26C62) with three processes started together, counting failed processes:

| Cache | Failed |
| --- | --- |
| Shared and empty | 34 of 39 |
| Shared and filled | 0 of 15 |
| Empty, but a separate one per process | 0 of 24 |
| Shared and empty, one process at a time behind a lock | 0 of 18 |

After an `e5rtError`, every further attempt in the same process failed as well, so a retry does not
help. Such a collision also makes macOS compile the models again for the next run of the same
program, even when that run has a filled cache in another directory. So one collision sets up the
next one. Other causes for an empty cache are possible but not known.

The tests deal with it in two steps (`VisionTestSupport.swift`):

1. `VisionTestLock` lets one test process of a user at a time use Vision. Take it in every test that
   calls the real `VisionTextRecognizer` to read an image.
2. If Vision still reports `e5rtError` or `unknownError`, the test records a known issue. The run
   passes, and the log says `passed … with 1 known issue`: no text was checked in that run. Wrong or
   missing text and every other error, including `.nilError`, still fail the test.

To reproduce the failure, replace `try await VisionTestLock.acquire()` in `aLargeCleanWordIsRead`
with `nil as VisionTestLock?`, build with `swift build --build-tests` and start three test processes
with an empty cache. `CFFIXED_USER_HOME` moves the cache to a temporary directory, so nothing has to
be deleted. Do this only while no other test run is active on the Mac: the collision
makes their next recognition compile the models again. The paths are for a full Xcode:

```sh
developer="$(xcode-select -p)"
helper="$developer/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
platform="$developer/Platforms/MacOSX.platform/Developer"
bundle=.build/debug/ClipKnotCoreTests.xctest/Contents/MacOS/ClipKnotCoreTests
export CFFIXED_USER_HOME="$(mktemp -d)"
export DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks" DYLD_LIBRARY_PATH="$platform/usr/lib"
for _ in 1 2 3; do
  "$helper" --test-bundle-path "$bundle" --filter aLargeCleanWordIsRead "$bundle" \
    --testing-library swift-testing &
done
wait
```

Use a new directory for every round; the cache is filled after the first success.

### The optimized debug run

CI starts the debug run with `./scripts/test-debug.sh`. It is the debug configuration with every test
and every input, but the compiler optimizes (`-O`), and `-assert-config Debug` keeps the assertions
and the debug checks of the standard library. Without `-O`, generic code of the standard library makes
the tests with large texts take most of the time: on an M4 Max the core tests need 1,240 s of
processor time instead of 310 s, and 259 s instead of 45 s until they end. What this run cannot find
is a fault that shows only in code without optimization, which is never shipped. A plain
`./scripts/test.sh` on your Mac still tests that code.

`test-debug.sh` and `test-release.sh` split the tests over several processes that run side by side
(`scripts/test-processes.sh`). The tests of the keyboard focus and of the search in the toolbar mostly
wait for windows and must run one after the other within a process, so they get processes of their own.
Every test that no filter names runs in the last process of its target. The run fails if a filter
matches no test, if a test target of `Package.swift` has no process, or if a test uses XCTest, which
these processes do not run. So a new or renamed test cannot get lost.

### Stalls in the debug test run

The tests run twice: in a debug build with parallel tests, and in a release build. When these figures
were taken, the debug build was not optimized and the release build used `--no-parallel`.
In the parallel run, tests that need milliseconds report minutes. Figures from the hosted `macos-15`
runner, pushes to `main`:

| Run | Debug step, parallel | Release step, `--no-parallel` |
| --- | --- | --- |
| [50089706351](https://github.com/JtheGunner/clipknot/actions/runs/50089706351) | 665 s, 2348 tests | 293 s |
| [50068087574](https://github.com/JtheGunner/clipknot/actions/runs/50068087574) | 667 s, 2344 tests | 260 s |

In the debug step, most tests report nearly the same duration, whatever they do: the median is 285 s
in the first run and 301 s in the second. A second, smaller group reports about 400–500 s, and a
small one, with tests such as `PasteCoordinatorTests` and `BitwardenCLITests`, 535–550 s. Single
tests compared with the release step:

| Test | Debug step, parallel | Release step, `--no-parallel` |
| --- | --- | --- |
| `actionFailsAtOnceWhenTheDatabaseCannotBeOpened` | 291–301 s | 0.001 s |
| `hostileHTMLOfTheSizeLimitIsVettedQuickly` | 285–301 s | 6 s |
| `adversarialLargeInputsTerminate` | 590–640 s | 39–46 s |
| `repeatedOpenersStayLinear` | 658–660 s | 2 s |

**Cause.** swift-testing starts nearly all tests of a bundle at once, and they share the few threads
of Swift's cooperative pool. A synchronous test keeps its thread until it returns, so every other
started test waits in the queue, also each time it resumes after an `await`. The reported duration
includes that wait. The first assumption was that only a few long compute tests cause it:
`adversarialLargeInputsTerminate`, `adversarialMegabyteInputsTerminate` and
`repeatedOpenersStayLinear`. The measurements confirm only part of that: these tests make the wait
longer, but it stays without them.

Measured with the debug build on an M4 Max (16 logical cores, macOS 27.3, Swift 6.4.4). Other work
ran on the Mac: the load average was between 3.7 and 12.4 at the start of the runs. "Total" adds up
the four test bundles; "median" is the median of the durations that the tests report.

| Debug run | Runs | Total | CPU time, user + system | Median | `actionFailsAtOnce…` | `hostileHTML…` |
| --- | --- | --- | --- | --- | --- | --- |
| Parallel | 4 | 115–118 s | 463–509 s + 96–130 s | 21–27 s | 23–27 s | 23–27 s |
| Parallel, without the compute tests | 2 | 54–58 s | 210 s + 110–118 s | 20 s | 20 s | 20 s |
| `--no-parallel` | 2 | 339–353 s | 295–308 s + 7 s | under 0.01 s | 0.001 s | 5 s |
| Parallel, one pool thread | 3 | 322–330 s | 299–307 s + 7 s | 135–140 s | 142–174 s | 136–140 s |
| Parallel, one pool thread, without the compute tests | 1 | 129 s | 112 s + 6 s | 101 s | 101 s | 101 s |
| Parallel, at most 3 tests at a time | 1 | 143 s | 335 s + 8 s | 14 s | 18 s | 49 s |

- With one pool thread, the run needs as much CPU time as with `--no-parallel`, but the median rises
  from milliseconds to more than two minutes. The pattern is the one from CI: most tests report
  nearly the same duration, and the median is a bit less than half of the total (41–43 % here,
  43–45 % on CI).
- The wait is outside the measured code. For each of the 8 inputs of
  `hostileHTMLOfTheSizeLimitIsVettedQuickly`, the measured block took 0.2–1.7 s, and the CPU time of
  its thread differed by less than 5 ms, while the test reported 23 s. The measured block of
  `actionFailsAtOnceWhenTheDatabaseCannotBeOpened` contains an `await` and took 6.6 s instead of
  1 ms.
- The high system time of the parallel runs has a second cause: a sample of the process shows most
  pool threads waiting for the mutex of SQLite's allocator (`sqlite3Malloc`), because many tests open
  a database at the same time. With at most 3 tests at a time it disappears.

Not confirmed: the local runs do not reproduce the absolute times from CI. The hosted runner has
fewer and slower cores than this Mac, and one pool thread is only a stand-in for that. The
measurements also do not explain why the measured block of
`hostileHTMLOfTheSizeLimitIsVettedQuickly` once exceeded its limit on CI: it has no `await`, so only
a thread that gets no CPU time would slow it down.

Two failed runs had causes of their own, which have been addressed since:

- [49998467846](https://github.com/JtheGunner/clipknot/actions/runs/49998467846), debug step: the
  test process ended with signal 13 (`SIGPIPE`), and `stalledReaderIsDroppedWhileTheReplyIsSent`
  failed. The script server now skips a client that left before its turn (676f59c).
- [49994830158](https://github.com/JtheGunner/clipknot/actions/runs/49994830158), release step:
  `SecretDetectorFormTests.staysFastOnLargeInput` exceeded its limit. The release run is serial, so
  the stall is not the reason. Values that start with a dollar sign are now judged without a search
  (380be5a).

**Consequence for tests.** No test compares an elapsed time with an upper limit to show that code is
fast enough. Such a test counts work instead, see below. A test that waits for an event waits for that
event itself, with a time limit only so that a hang ends. Times are still compared in two cases: a lower
limit shows that a timeout did not fire early, which a busy machine cannot turn red, and
`expectLinearGrowth` compares the processor time of two sizes, which it turns red only if it slows
down the larger size in every one of 25 rounds. After three rounds it stops earlier when the larger
size takes five seconds or longer, about ten times the slowest of these tests today.

To repeat the measurements, build once and run one variant at a time:

```sh
swift build --build-tests
heavy="adversarialLargeInputsTerminate|adversarialMegabyteInputsTerminate|repeatedOpenersStayLinear"

/usr/bin/time -l ./scripts/test.sh --skip-build                  # parallel
/usr/bin/time -l ./scripts/test.sh --skip-build --skip "$heavy"  # without the compute tests
/usr/bin/time -l ./scripts/test.sh --skip-build --no-parallel

# One thread per priority in the cooperative pool
LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 /usr/bin/time -l ./scripts/test.sh --skip-build \
  --skip aLargeCleanWordIsRead
LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 /usr/bin/time -l ./scripts/test.sh --skip-build \
  --skip "aLargeCleanWordIsRead|$heavy"

# At most 3 tests at a time
SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=3 /usr/bin/time -l ./scripts/test.sh --skip-build
```

> [!WARNING]
> With one pool thread, always skip `aLargeCleanWordIsRead`. Vision waits for work that needs a
> second pool thread, so the test never ends. It also keeps `VisionTestLock`, which blocks every
> other test run on the Mac.

**Possible follow-up.** With `--no-parallel` the debug step would report real durations, and no test
would wait for another one. On this Mac the run then takes about three times as long as in parallel;
the effect on the hosted runner is not measured. A limit on the number of parallel tests keeps
part of the speed, but the variable for it is experimental.

### Counted work

A time limit fails now and then on a busy machine, without any change to the code. So the tests count
what the code does. The count is the same on a fast and on a slow machine, and a rule that works
through the rest of the text at every position still shows: twice the text then costs four times the
work.

| Helper | Counts | Enforced in |
| --- | --- | --- |
| `WorkMeter.expectWork(atMost:)` | Executed code regions, steps of regular expressions and allocated memory | `./scripts/test-release.sh` |
| `WorkMeter.expectLinearGrowth(from:to:)` | The same for a text and for twice that text. Each part may grow 2.6 times at most | `./scripts/test-release.sh` |
| `SQLiteStepCounter` | Steps of SQLite and pages read | Every run |

The code regions come from the counters that the compiler adds for code coverage
(`-profile-generate -profile-coverage-mapping`). They belong to the whole process. So
`test-release.sh` gives every suite that uses `WorkMeter` a process of its own, runs its tests one
after the other, and starts the processes side by side. It finds these suites by itself. In a debug
run, the same tests check only that the code ends with the right result. In a release build without
the script they fail, because nothing would enforce their limits.

The code that reads the counters and adds up the allocations is written in C
(`Tests/ClipKnotWorkCounter`), because C code has no such counters. Otherwise the meter would count
itself, and so would every allocation of a system thread.

These counters do not see work inside the standard library and Foundation, such as a search through
a string. Copies show in the allocated memory. For the rest, `expectLinearGrowth` also compares the
processor time of both sizes. It repeats the comparison until the fastest runs show linear growth,
and fails when 25 rounds do not: other work on the machine can only slow a round down. A size that
takes five seconds or longer counts as a hang and gets three rounds.

To add such a test, start with the limit `WorkCount()`. The failure prints the counts; use about three
times each of them. Each kind of work has its own limit, because in a sum the largest would hide the
others. When a change makes a count exceed its limit, find out what the extra work is before you
change the limit. Run single suites with:

```sh
./scripts/test-release.sh SnippetMarkdownTests SecretDetectorFormTests
```

## The end of a test process

Swift Testing ends the process on a thread of its own, and SQLCipher then cleans up. If the main
thread releases a SwiftUI view with an open database after that, the process crashes although all
tests passed. `Tests/ClipKnotTestExit` therefore stops the main thread before SQLCipher cleans up. It
works by being linked: give it as a dependency to a test target that shows views.

## Adding a job

1. Use `ubuntu-latest`, or `macos-15` if the job needs macOS. Never use a self-hosted label.
2. Give the job only the permissions it needs.
3. Pin every action to a full commit SHA with the version as a comment, and use the same version as
   the other workflows: `uses: actions/checkout@<sha> # vX.Y.Z`. A tag can be moved to other code.
4. In `ci.yml`, add the job to the `needs` list of `build-test`. Otherwise its failure does not block
   a merge.
5. If the VM runs the same checks, give the job `needs: route` and
   `if: needs.route.outputs.local-vm == 'false'`, like the other macOS jobs. `build-test` ignores the
   result of such a job when the local VM is used. A job that must also run then needs its own rule in
   the check of `build-test`.
6. Add the commands of such a job to `./scripts/ci-checks.sh` as well.
7. Add the job to the table at the top of this page.

## When a job does not start

GitHub can run out of free macOS runners. The job then waits, or it ends before its first step. Run
it again with `gh run rerun <run-id> --failed`.
