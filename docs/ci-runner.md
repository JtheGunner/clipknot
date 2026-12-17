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
