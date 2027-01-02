# CI runners

ClipKnot's workflows run on GitHub-hosted runners. The macOS checks of `main` and of pull requests from
branches of this repository can run on faster, paid machines from
[Bitrise](https://bitrise.io/platform/build-hub) or [Namespace](https://namespace.so) instead. This page
says which job runs where, how outside code is kept away from the paid runners, and what to know about
the test runs.

## Which job runs where

| Workflow | Runs for | Runner | Why |
| --- | --- | --- | --- |
| [`ci.yml`](../.github/workflows/ci.yml): `test-debug`, `test-release`, `lint-bundle` | Pull requests and pushes to `main` | `macos-15`, `bitrise-runner-macos-sequoia-arm64` or `namespace-profile-macos-sequoia-arm64` (see [below](#macos-jobs-on-paid-runners)) | Build, test and bundle the Swift package, so they need macOS. |
| [`ci.yml`](../.github/workflows/ci.yml): `test-portable` | Pull requests and pushes to `main`, whenever the macOS jobs run | `ubuntu-latest` | Tests [`portable/`](../portable), the part of safe paste that needs no macOS framework. |
| [`ci.yml`](../.github/workflows/ci.yml): `route`, `build-test` | Pull requests and pushes to `main` | `ubuntu-latest` | Choose the macOS runner, and check that all jobs passed. |
| [`docs-drift.yml`](../.github/workflows/docs-drift.yml) | Pull requests | `ubuntu-latest` | Needs only Go and git. |
| [`release.yml`](../.github/workflows/release.yml) | Releases | `macos-15` | Signs `ClipKnot.app` with the release identity and publishes it. The signing secrets stay on GitHub-hosted runners. |

Every GitHub-hosted job starts on a clean machine that is deleted afterwards. Standard GitHub-hosted
runners are free for public repositories.

The three macOS jobs of `ci.yml` start at the same time, so a run takes as long as the slowest one
when enough runners are free. GitHub runs at most
[five macOS jobs at once](https://docs.github.com/en/actions/reference/limits) for the whole account.
A new push to a pull request cancels its previous run.

The ruleset of `main` requires the check `build-test`, which is the name of the last job in `ci.yml`. It
fails unless `route`, all three macOS jobs and `test-portable` passed, or `route` left all four out (see
[below](#runs-without-the-macos-jobs)). Renaming the job needs the ruleset changed too.
`./scripts/test-ci-workflow.sh` runs the code of `route` and `build-test` with every case they have to
handle; `lint-bundle` runs it too.

### Runs without the macOS jobs

[`scripts/ci-scope.sh`](../scripts/ci-scope.sh) tells `route` whether a run needs the macOS jobs. It
leaves them out in two cases, and the summary of the run names the reason:

- **Documentation only:** the pull request to `main` or the push to `main` changes nothing but Markdown files in
  the main directory, `docs/`, `.gitignore` and `.github/FUNDING.yml`. No macOS job may read
  one of these files. If that changes, take the file out of the list in the script.
- **Already tested:** the push to `main` is a merged pull request that always had `main` as its target.
  Its last commit belongs to no other pull request, contained the previous state of `main` and has the
  same content as the new one, and all macOS jobs and `test-portable` passed on it.

In every other case they run, also when GitHub does not answer a question. A pull request to another
branch always runs them: its green check would stay valid after a change of the target to `main`. So a green run on `main`
does not always mean that the jobs ran on this commit. Start a full run by hand when you need one, for
example [before a release](releasing.md#publishing-a-version):

```sh
gh workflow run ci.yml --ref main
```

This works on `main` only. On another branch the run fails, because its result would also count for the
pull request of that branch, whose merge with `main` it did not test.

Running a finished run again repeats its decision and does not give a full run.

## macOS jobs on paid runners

The macOS jobs use a paid runner when all of these are true. Otherwise they use `macos-15`:

- The repository variable `USE_BITRISE` or `USE_NAMESPACE` is `true`. Bitrise wins when both are.
- The run belongs to a push to `main`, was started by hand, or belongs to a pull request from a branch of
  this repository, not from a fork.
- Dependabot did not open the pull request. Once its change is merged, the push to `main` counts.

Pushes to `main` use them too, because GitHub often has no free Mac. It cancels a job that waits about
15 minutes for one, and the run turns red although the code is fine.

The login keychain of the Namespace machines is locked, so tests that store a key would fail with error
`-25308`. `./scripts/ci-keychain.sh` therefore gives the test jobs an unlocked keychain of their own, on
every runner. It refuses to run outside GitHub Actions, because it replaces the default keychain.

Every macOS job prints its processor, cores and memory in the step "Show the machine", so that runs on
different machines can be compared.

Paid runners are billed by the minute. Each macOS job therefore stops after 30 minutes. The plans also
limit how much runs at once, so a job can wait for another one to end.

When a provider does not start the jobs, switch it off, then cancel the run and start all of its jobs
again. With both variables off, the jobs use the free runners:

```sh
gh variable set USE_BITRISE --body false
gh variable set USE_NAMESPACE --body false
gh run cancel <run-id>
gh run watch <run-id>   # GitHub starts a run again only after it has ended
gh run rerun <run-id>
```

Do not add `--failed` here: it keeps the result of the `route` job, so the run waits for the same
provider again.

### Bitrise

The jobs use the machine pool `macos-sequoia-arm64` of Bitrise Build Hub. It needs these settings:

| Setting | Value | Why |
| --- | --- | --- |
| Repository | `clipknot` | In a personal GitHub account, a pool serves a single repository. |
| Image | `osx-sequoia-16` | The only image with Xcode 16.4. Bitrise no longer updates it and [removes it on 15 September 2027](https://bitrise.io/stacks/stack_reports/osx-xcode-16.4.x). |
| Machine type | M6 Large (6 vCPU, 14 GB) | The [price](https://bitrise.io/pricing) depends on the size. |
| Maximum capacity | 3 | One machine for each macOS job of a run. |
| Use Bitrise for GitHub Actions caching | Off | `ci.yml` uses no cache. |

The name of the pool is part of its label and cannot be changed later. Xcode has another path in this
image than on the other runners, so `route` also chooses `DEVELOPER_DIR`.

### Namespace

The jobs use the profile `macos-sequoia-arm64`. It needs these settings in the dashboard:

| Setting | Value | Why |
| --- | --- | --- |
| macOS version | Sequoia (15) | The same major version as `macos-15`. |
| Packaged Xcodes | An image with Xcode 16.4 | `ci.yml` selects this version by its path, see [The compiler in CI](#the-compiler-in-ci). |
| Resources | 6 vCPU, 14 GB | The [price](https://namespace.so/pricing) depends on the size. |
| Cache Volumes | Off | All runs of a profile [share the cache](https://namespace.so/docs/reference/github-actions/runner-configuration), so one branch could change what another one builds with. |
| Access level | Restricted | The jobs need no other service of Namespace. |

To compare two sizes or processors, change only that setting of the profile and start all jobs of the
same run again.

## Code from outside and self-hosted runners

This repository is public, so anyone can open a pull request from a fork. A pull request runs the
workflow files it contains, and a fork can change them. For GitHub, the machines of Bitrise and Namespace
are self-hosted runners of this repository. The condition in `route` therefore only chooses the runner
for unchanged workflows. It does not keep outside code away: a fork can write the label of a paid
runner into `runs-on`.

This protects the runners:

- Workflow runs of all external contributors need an approval (Settings > Actions > General). This is
  the only barrier in front of the paid runners. Read every change below `.github/` before you
  approve a run, and do not approve one that changes `runs-on`.
- The default `GITHUB_TOKEN` is read-only, and fork pull requests get no secrets.
- The runners have no shared cache, and the Namespace profile has no access to other services there.

An approved run with a changed label could use paid minutes and run its code on a machine of the
provider. It could not reach a machine of the maintainer, because none is registered. Keep it that
way: do not register your own computer as a runner for this repository.

List the registered runners with the command below. It needs admin rights on the repository. Every
entry should be a runner of Bitrise or Namespace:

```sh
gh api repos/JtheGunner/clipknot/actions/runners --jq '.runners[].name'
```

## The compiler in CI

CI uses the Swift version in `.swift-version`. `ci.yml` selects the Xcode that contains it, and
`./scripts/check-compiler.sh` fails when the compiler is another one. To change the version, change
`.swift-version`, the Xcode paths in `ci.yml` and `release.yml`, and the images of the Bitrise pool and
the Namespace profile together, then check the limits on counted work: another compiler can count a
little differently.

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

`test-release.sh` starts the suites in its list `slowest` first, so that none of them runs alone at the
end. When another suite becomes one of the slowest, add it there.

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
`expectLinearGrowth` compares the processor time of two sizes until the result is clear, see
"Counted work".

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
processor time of both sizes.

A virtual machine books the pauses that its host makes as processor time. A short measurement often fits
between two pauses while a longer one never does, so even the fastest of many runs can show growth that
is not there. The comparison therefore sets one run of the double size against two runs of the single
size, which take equally long when the work is linear, and the two take turns in going first. A round is
above the limit when the double size takes at least 1.5 times as long; growth with the square gives 2.
The majority of the rounds decides, however far each of them is above or below, so a few long stalls of
the machine change nothing. The rounds go on until those below the limit lead by eleven or those above
it by 22, or until they would take 20 seconds at the fastest time of the double size. Growth needs the
larger lead, because a busy host pauses the machine for very different times. They can push more than
two of five rounds of linear work above the limit, and a lead of eleven then comes about by chance now
and then. Three rounds are enough when both sides take about equally long in all of them, at most 1.15
times as long as the other. This can only pass a comparison, never fail it. If every run of the double
size takes five seconds or longer, it counts as a hang, and three rounds on one side decide. Work of 20
ms or less is not compared. When a count is already over its limit, the times are not measured.

The result is statistical, and it can be wrong on a machine that stands still for about a third of the
time or more. This table shows simulated machines that run and pause in turns. Each value is the highest
share of wrong results among nine lengths of work from 15 to 300 ms per single size, with 1,000
comparisons for each length. `theDocumentedErrorRatesAreRight` in `ProcessorTimeTests` checks them:

| Runs for about | Pauses for about | Linear work fails | Quadratic work passes |
| --- | --- | --- | --- |
| 1 s | 200 ms | 0 % | 0 % |
| 500 ms | 150 ms | 0 % | 0 % |
| 300 ms | 150 ms | 1.1 % | 0 % |
| 1 s | 500 ms | 0.4 % | 1.3 % |
| 150 ms | 150 ms | 0 % | 0.4 % |
| 150 ms | 300 ms | 0 % | 6.2 % |
| 1 s | 1 s | 3.8 % | 13.7 % |
| 150 ms | 1 s | 1.0 % | 22.8 % |
| 150 ms | 3 s | 9.8 % | 36.5 % |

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

1. Use `ubuntu-latest`. If the job needs macOS, give it `needs: route`,
   `if: needs.route.outputs.macos == 'true'`, `runs-on: ${{ needs.route.outputs.runner }}`, a
   `timeout-minutes` and the `env` entry
   `DEVELOPER_DIR: ${{ needs.route.outputs.developer-dir }}`, like the other macOS jobs. Without that
   entry, the job uses the default Xcode of the image. Never use another self-hosted label.
2. Give the job only the permissions it needs.
3. Pin every action to a full commit SHA with the version as a comment, and use the same version as
   the other workflows: `uses: actions/checkout@<sha> # vX.Y.Z`. A tag can be moved to other code.
4. In `ci.yml`, add the job to the `needs` list of `build-test`. Otherwise its failure does not block
   a merge. Add a job that `route` can leave out to the list of checks in `./scripts/ci-scope.sh` too.
5. Add the commands of such a job to `./scripts/ci-checks.sh` as well. It runs all checks side by side
   on one machine.
6. Add the job to `./scripts/test-ci-workflow.sh` and to the table at the top of this page.

## When a job does not start

For a job that waits for a paid runner, see [above](#macos-jobs-on-paid-runners). GitHub can run out of free macOS runners. The job then waits, or it ends before its first step. Run
it again with `gh run rerun <run-id> --failed`.
