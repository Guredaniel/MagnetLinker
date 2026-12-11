# Contributing

Thanks for helping improve MagnetLinker.

## Before opening an issue

- Search existing issues to avoid duplicates.
- For bugs, include your operating system, Python version (when running from source), steps to reproduce, and any relevant error message.
- Do not include passwords, private URLs, IP addresses, or files from MagnetLinker's application data directory.

## Development setup

The active app targets macOS 27 or newer on Apple silicon and uses Swift 6.4 or newer.

## Tests

Run the Swift tests and formatter from the repository root:

```bash
swift test
swift format lint --strict --recursive Sources tests Package.swift
```

To build the app bundle locally:

```bash
bash scripts/build_macos_app.sh
```

## Project layout

- Application code: `Sources/`
- App artwork: `Resources/`
- Swift tests: `tests/`
- Archived Python implementation: `archive/python/`
- Project documentation: `docs/`
- Build scripts: `scripts/`

## Pull requests

- Keep changes focused and explain the user-visible behavior they change.
- Update documentation when setup or behavior changes.
- Run the relevant tests and report the result. If a test cannot run on your platform, say so.
- Do not commit virtual environments, build output, credentials, or local application settings.
