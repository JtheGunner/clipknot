# CI runners

ClipKnot's workflows run on GitHub-hosted runners and on local self-hosted runners. This page says
which job runs where and how the local runners are set up.

## Which job runs where

| Workflow | Pull requests from this repository | Everything else | Why |
| --- | --- | --- | --- |
| [`ci.yml`](../.github/workflows/ci.yml) | Local macOS runners **and** `macos-15` (GitHub-hosted) | `macos-15` (GitHub-hosted): fork pull requests and pushes to `main` | Builds and tests the Swift package, so it needs macOS. |
| [`docs-drift.yml`](../.github/workflows/docs-drift.yml) | Local Linux runner | `ubuntu-latest` (GitHub-hosted): fork pull requests | Needs only Go and git. |
| [`release.yml`](../.github/workflows/release.yml) | `macos-15` (GitHub-hosted), always | | Signs `ClipKnot.app` with the release identity and publishes it. It uses the signing secrets and runs on a clean runner for every release. |

## Local runners

Both kinds are registered for this repository. A workflow selects them by label.

| Runners | Names | Labels | Select with |
| --- | --- | --- | --- |
| Linux container, 3 replicas | `dev-worker-tp-…` | `self-hosted`, `Linux`, `X64`, `local`, `laptop`, `docker`, `debian` | `[self-hosted, local, debian]` |
| macOS, 3 runners | `Mac-Studio-1`, `Mac-Studio-2`, `Mac-Studio-3` | `self-hosted`, `macOS`, `ARM64` | `[self-hosted, macOS]` |

`self-hosted`, the operating system and the architecture are set by the runner itself. The other
labels of the Linux runner come from `RUNNER_LABELS` below.

### Linux runner

The runner registers itself for this repository and takes one job at a time. Each replica is
ephemeral: after a single job it deregisters and the container restarts as a fresh runner, so no
workspace or tool cache survives between jobs.

```yaml
runner-clipknot:
  image: myoung34/github-runner:latest
  restart: unless-stopped
  deploy:
    replicas: 3
  environment:
    REPO_URL: "https://github.com/JtheGunner/clipknot"
    ACCESS_TOKEN: ${GITHUB_PAT_CLIPKNOT}
    RANDOM_RUNNER_SUFFIX: "true"
    RUNNER_NAME_PREFIX: "dev-worker-tp"
    RUNNER_LABELS: "local,laptop,docker,debian"
    EPHEMERAL: "true"
    DISABLE_AUTO_UPDATE: "true"
    RUNNER_WORKDIR: /tmp/runner
  volumes:
    - /var/run/docker.sock:/var/run/docker.sock
  tmpfs:
    - /tmp/runner:size=4g,exec
    - /opt/hostedtoolcache:exec
```

`GITHUB_PAT_CLIPKNOT` is read from the environment of the host and never committed. It is a
fine-grained personal access token limited to this repository with the repository permission
**Administration: Read and write**, which the runner needs to register itself.

`DISABLE_AUTO_UPDATE` is set, so the runner version only changes when the image is updated. Pull a
newer image regularly.

### macOS runners

The macOS runners run directly on a Mac, one launchd service per runner. They are not ephemeral:
they stay registered between jobs, so the workspace and the Homebrew state persist.

A job from `ci.yml` needs the Swift toolchain and [Homebrew](https://brew.sh) on the machine: it
installs `swift-format` with `brew` and builds and tests with `swift`. The runner service must have
Homebrew on its `PATH`. The tests also create and delete items in the Keychain of the user that runs
the service.

Two settings decide whether the job passes:

| Setting | Requirement | Failure otherwise |
| --- | --- | --- |
| Runner package | Use the `arm64` package on Apple silicon. | The `x64` package runs under Rosetta, and `swift build` fails with `xcrun: error: unable to load libxcrun ... missing compatible architecture`, because the Command Line Tools have no x86_64 slice. |
| `SessionCreate` in the service plist | Remove it. | `svc.sh install` writes `SessionCreate` into `~/Library/LaunchAgents/actions.runner.<owner>-<repo>.<name>.plist`. It starts the runner in a new security session without access to the login Keychain, so every Keychain test fails with `-25308` (`errSecInteractionNotAllowed`), even when the Keychain is unlocked. |

Install the runner as the user that stays logged in, then fix the plist. Run `svc.sh` without
`sudo`, so the service is a LaunchAgent in the `gui/<uid>` domain:

```sh
cd ~/Github/runner-1   # the runner directory
./svc.sh install && ./svc.sh start

plist=~/Library/LaunchAgents/actions.runner.JtheGunner-clipknot.Mac-Studio-1.plist
launchctl bootout gui/$(id -u) "$plist"
/usr/libexec/PlistBuddy -c "Delete :SessionCreate" "$plist"
launchctl bootstrap gui/$(id -u) "$plist"
```

Running `svc.sh install` again writes `SessionCreate` back, so repeat the fix after a reinstall. The
login Keychain must be unlocked, so the user needs to be logged in, for example through automatic
login.

### Text recognition when several jobs run at once

The macOS runners share one Mac and one user. `ImageTextTests.swift` reads a rendered image with the
real Vision framework, and Vision compiles its models for the Neural Engine on first use. It keeps
the result in a cache per program name, so the tests of all jobs share this one:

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
be deleted. Do this only while no other test run and no job is active on the Mac: the collision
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

### Stalls in the debug test run

`ci.yml` runs the tests twice: a debug build in parallel and a release build with `--no-parallel`.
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
| `repeatedOpenersStayLinear` | 658–660 s | not recorded |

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
  failed. The script server now skips a client that left before its turn, and the test waits longer
  in debug builds (676f59c).
- [49994830158](https://github.com/JtheGunner/clipknot/actions/runs/49994830158), release step:
  `SecretDetectorFormTests.staysFastOnLargeInput` exceeded its limit. The release run is serial, so
  the stall is not the reason. Values that start with a dollar sign are now judged without a search
  (380be5a).

**Consequence for tests.** Only the release run enforces time limits. Compare a measured duration
with `PerformanceBudget.limit(_:)`, or with `enforcedLimit(_:)` in `ClipKnotCommandLineTests`; in a
debug build both return a whole day. The debug run still checks that the test ends with the right
result. For the time a test waits for an event, use `PerformanceBudget.waitSeconds(_:)`.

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
> second pool thread, so the test never ends. It also keeps `VisionTestLock`, which blocks the tests
> of every other job on the Mac.

**Possible follow-up.** With `--no-parallel` the debug step would report real durations, and no test
would wait for another one. On this Mac the run then takes about three times as long as in parallel;
the effect on the hosted runner is not measured. A limit on the number of parallel tests keeps
part of the speed, but the variable for it is experimental.

## Pull requests from forks

This repository is public, so anyone can open a pull request from a fork. The workflows select the
runner from where the pull request comes from. For `docs-drift.yml`:

```yaml
runs-on: ${{ github.event.pull_request.head.repo.full_name == github.repository && fromJSON('["self-hosted","local","debian"]') || 'ubuntu-latest' }}
```

`ci.yml` also runs for pushes to `main`, which have no pull request, so it checks the event too. It
builds pull requests from this repository twice, with a matrix of check names:

| Check | Pull requests from this repository | Fork pull requests and pushes to `main` |
| --- | --- | --- |
| `build-test` | Local macOS runners | `macos-15` |
| `build-test-macos-15` | `macos-15` | Does not run |

```yaml
check: ${{ fromJSON(github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name == github.repository && '["build-test","build-test-macos-15"]' || '["build-test"]') }}
runs-on: ${{ matrix.check == 'build-test' && github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name == github.repository && fromJSON('["self-hosted","macOS"]') || 'macos-15' }}
```

The local runners and `macos-15` have different Swift compilers. Pushes to `main` build only on
`macos-15`, so the second run shows before the merge what that older compiler rejects. The ruleset of
`main` requires `build-test`; renaming that check needs the ruleset changed too.

Only pull requests from this repository run on the local runners. Everything else runs only on
GitHub-hosted runners, so code from outside never runs on the local machines.

> [!WARNING]
> The Linux runner container mounts the Docker socket of the host. A job on it can start containers
> with access to the host, which is effectively root access. The macOS runners run jobs as the
> user that owns the runner service. Never run untrusted code on either.

## Adding a job

1. If the job runs on Linux, use the `docs-drift.yml` expression. If it needs macOS, use the `ci.yml`
   `runs-on` expression without the `matrix.check` condition. For a workflow that never runs for
   fork pull requests (for example `push` to `main`), the label set alone is enough.
2. Keep jobs that use secrets, such as signing keys or tokens, on a GitHub-hosted runner.
3. Add the job to the table at the top of this page.

Never give a job that runs for fork pull requests a self-hosted label.

## When a runner is offline

A job that asks for a local runner waits in the queue until one comes online. This happens when the
laptop is off, the containers are stopped or the Macs are asleep. A workflow expression cannot tell
whether a runner is online, so there is no automatic fallback. To run a stuck pull request anyway,
change its `runs-on` to the GitHub-hosted runner in that pull request.
