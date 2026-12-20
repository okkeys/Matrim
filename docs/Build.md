# Build Matrim Studio

Install Xcode Command Line Tools and Python 3.13. Run this from the project root:

```sh
./build-app
```

The script installs the pinned dependencies in a virtual environment, runs the tests, and writes the app to `build/Matrim Studio.app`. Use `./build-app --install` to copy it to `~/Applications` after saving and quitting the running app. The installer keeps a backup of the previous app.

## Package a release

Extract a native install-only archive from [python-build-standalone](https://github.com/astral-sh/python-build-standalone). Use the freshly extracted Python, not one rewritten by a package manager for your home directory. Follow the runtime pins in [the source packaging script](../Software/Native/release-sources.py) so the app and its dependency source match.

```sh
./build-app --release /path/to/standalone/bin/python3
python3 Software/Native/release-sources.py build/release-source
python3 Software/Native/release-sources.py build/release-source --dependencies
```

The app and its native dependencies target the architecture of the supplied Python. Use the Intel Python archive to make an Intel build on Apple silicon with Rosetta.

The app archive is written under `build/releases/` with Python included. Build once on each architecture, then merge the two apps into one Universal ZIP:

```sh
Software/Native/universal-app "arm64/Matrim Studio.app" "x86_64/Matrim Studio.app" build/Matrim-Studio-0.5.0-macOS-universal.zip
```

The dependency archive includes the pinned Python runtime component sources. The apps are ad hoc signed and not notarized. Distribute the app, project source, dependency source, and their checksums together. [Credits and licenses](Third-party.md)

GitHub checks builds on pushes and pull requests. It does not publish releases.
