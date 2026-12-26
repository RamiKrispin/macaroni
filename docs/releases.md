# Build and verify Macaroni

## Local development

Use a recent macOS Swift toolchain and the Apple Command Line Tools. Run `./bootstrap.sh profiles` to compile the current source, validate the embedded starters and list them. The local entry point builds in a private temporary directory. It never updates its checkout. During compilation, the build script uses a temporary virtual overlay if it detects duplicate SwiftBridging module maps left by a Command Line Tools upgrade. No installed compiler files are modified.

The release carries the YAML reader, schema, workflow starters and terminal resources inside one universal binary. The outer Bash file contains that payload and its expected checksum. There is no runtime Swift compiler, YAML package, archive extraction or separate profile download. One verified download therefore pins the parser and resources together. The saved launcher also checks its companion binary before each run. Keep both files owner-only.

## Package without publishing

From the project root, build in a new ignored directory. Leave any existing `dist/` release untouched. The installer works from a read-only checkout.

```bash
scripts/release.sh "$PWD/dist-foreground-rc"
(cd dist-foreground-rc && /usr/bin/shasum -a 256 -c SHA256SUMS)
/usr/bin/python3 -I -B tests/packaged.py dist-foreground-rc
```

The builder refuses an existing destination. For another build, choose a fresh directory, then compare the two installers with `cmp`. For a temporary build outside the checkout, use the following.

```bash
out=$(mktemp -d /private/tmp/macaroni-build.XXXXXXXX)
scripts/release.sh "$out/release"
(cd "$out/release" && /usr/bin/shasum -a 256 -c SHA256SUMS)
/bin/bash "$out/release/bootstrap.sh" profiles
```

The builder compiles arm64 and x86_64, combines them using lipo, validates bundled starters and writes `bootstrap.sh` plus `SHA256SUMS`. Only local files are produced. Repeatability is tested by comparing two builds with the same toolchain and sources. Different SDKs or compilers can change binary output. The package is not notarized. Honor platform security checks and review the source and build provenance before trusting a release.

To test initialization without touching a real user setup, use a temporary home.

```bash
sandbox=$(mktemp -d /private/tmp/macaroni-home.XXXXXXXX)
HOME="$sandbox" /bin/bash "$out/release/bootstrap.sh" init --only packages.uv
HOME="$sandbox" /bin/bash "$sandbox/.local/share/macaroni/bootstrap.sh" validate "$sandbox/.config/macaroni/setup.yaml"
```

Changing HOME alone does not isolate system installers or preferences. Use the test harness or a disposable VM for apply tests.

## Generate the fresh-Mac command

The foreground terminal fix is local. Do not reuse the public v0.0.1 URL for this build. After reviewing the build and choosing an actual public GitHub release, supply the real repository slug and immutable version tag to the command generator. Its inputs are the slug, a tag in the form `v1.2.3` and the exact reviewed release file. For example, with those shell variables already set, run the following.

```bash
scripts/command.sh "$REPOSITORY" "$TAG" "$out/release/bootstrap.sh"
```

This prints a single copyable curl and Bash command. It does not contact GitHub or publish assets. The command will work only after the matching file is hosted as `bootstrap.sh` under the selected release. A private repository needs authenticated access or a separately distributed trusted asset. Never paste tokens into the generated command.

Distribute the pinned command and checksum through a trusted channel. A checksum obtained from the same compromised source as a download offers no independent protection. The command disables curl configuration, limits requests and redirects to HTTPS, stages a nonempty file in a private temporary directory, verifies the SHA-256 digest, then runs Bash with terminal input intact. It removes staging files on exit. Failures stop before executing the download.

Prefix the command with `MACARONI_INSPECT=1` and a space for a verified preview of the shell wrapper. It stops before the encoded Mach-O payload. Review the matching Swift sources and independently reproduce the build to audit the native portion. For normal use, omit that prefix. Optional init flags go after the last `macaroni-init` argument. No checkout, fork or GitHub account is required for public assets.

The Homebrew installer is separately pinned to a [reviewed source revision](https://github.com/Homebrew/install/blob/6e00322e1cb8d4a9f048a35857771ab8a3f4eb00/install.sh) and checked before an approved installation. Review its source and update its digest together with its commit ID in `src/Packages.swift` when intentionally changing versions. The Homebrew packages themselves follow the available package catalog.

## Validation

```bash
tests/run.sh
tests/run.sh --release
```

The suite uses system Python 3 for unittest, Swift for the helper and system Ruby for Brewfile syntax. It creates temporary homes and checks the marker required by the test-only binary. External effects use stubs. Git identity checks use synthetic values in a disposable HOME. If chezmoi is available, tests use a real private source, destination and state file. Otherwise the two relevant integration tests are skipped. To test a separately verified binary without installation, set `TEST_CHEZMOI` to its absolute path.

The interactive tests require access to a controlling pseudo-terminal and `/dev/tty`. They run a nested inert reader with a synthetic marker and check echo, cancellation, failure recovery and continued setup. The test binary accepts only the digest of `tests/installer.sh` for its installer fixture. The production build accepts only the pinned Homebrew installer. The PTY belongs to the test harness. In production, interactive children directly inherit the foreground process group and terminal via `posix_spawn`. Captured probes still use Foundation with disconnected stdin. These tests never exercise real administrator authentication.

The release suite also performs two independent builds and simulates curl locally, including failed transfers, digest failures, inspect mode and tampered payloads. The packaged smoke test uses separate temporary homes for the default and Docker-excluded configurations. It checks that repeat initialization and preview preserve edits and leave a read-only checkout unchanged. It never contacts a live release. Before distribution, use disposable macOS machines on both architectures to check fresh startup, Command Line Tools, actual package availability, first-launch approvals, SSH and GitHub enrollment, GUI settings and full recovery.
