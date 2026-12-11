# MagnetLinker

MagnetLinker is a native macOS menu bar companion for [qBittorrent](https://www.qbittorrent.org/), written in Swift and SwiftUI. It watches your clipboard for magnet links and helps route downloads to the right movie or series directory. It also supports adding `.torrent` files.

| Platform | Build |
| --- | --- |
| macOS | [![Build MagnetLinker (macOS)](https://github.com/Guredaniel/MagnetLinker/actions/workflows/build-macos.yml/badge.svg)](https://github.com/Guredaniel/MagnetLinker/actions/workflows/build-macos.yml) |

## Features

- Detect magnet links copied to the clipboard and prompt for a content type.
- Choose movie or series download directories.
- Remember content-type choices for a configurable period.
- Send magnet links or `.torrent` files to qBittorrent.
- Identify torrents already present in qBittorrent before adding them again.
- Retry a submission after a qBittorrent network failure.
- Explain qBittorrent save-path rejections using the configured path.
- Assign the `radarr` category to movies and `tv-sonarr` to series for Arr import workflows.
- Configure clipboard monitoring, download paths, qBittorrent connection details, and saved site links.
- Receive macOS notifications for app status updates.
- Use a native macOS menu bar interface and SwiftUI settings window.

## Requirements

- macOS 27 or newer, on Apple silicon.
- Swift 6.3 or newer to build from source.
- qBittorrent with its Web UI enabled and reachable from this computer.

## Get the app

Published versions are listed on the [Releases page](https://github.com/Guredaniel/MagnetLinker/releases). Version tags publish generated release notes; macOS builds are available as temporary GitHub Actions artifacts.

If a release does not include a download, you can get a temporary macOS build from GitHub Actions:

1. Open the [Actions](https://github.com/Guredaniel/MagnetLinker/actions) page and select a successful macOS build.
2. Download the `MagnetLinker-macOS` artifact from the run's **Artifacts** section. You must be signed in to GitHub to download workflow artifacts.
3. Open `MagnetLinker.dmg` and move the app to your preferred location.

Actions artifacts are temporary workflow outputs, not signed installers or permanent releases. They may expire according to GitHub's artifact-retention settings.

### Publish a release

Push a version tag beginning with `v` to create a GitHub Release with automatically generated notes. This workflow does not build or attach downloads:

```bash
git tag v1.5.0
git push origin v1.5.0
```

Use a new tag for each release. You can tag the current commit even when there are no new code changes; GitHub will still publish a release for that tag.

## Run from source

### macOS

In Terminal, from the repository root:

```bash
bash scripts/build_macos_app.sh
open dist/MagnetLinker.app
```

The Swift app targets macOS 27 and later on Apple silicon. Its build does not use Python or PyInstaller.

## First run

1. Launch MagnetLinker and open **Settings**.
2. Under **qBittorrent**, enter the Web UI address, save the credentials to Keychain, and select **Test Connection**.
3. Under **Directories**, load categories from qBittorrent, select the movie and series categories, and choose whether to use each category's save path or a custom path.
4. Under **General**, enable clipboard monitoring. Allow pasteboard access when macOS asks; if access is blocked, set MagnetLinker to **Allow** in **System Settings > Privacy & Security > Pasteboard**.
5. Copy a magnet link. MagnetLinker will ask whether it is a movie or series, then send it to qBittorrent. Enable **Launch at login** if desired.

If the connection test fails, check that qBittorrent's Web UI is enabled and reachable at the configured host and port. The app reports common causes such as an unreachable host, timeout, or HTTPS certificate problem.

## Configure qBittorrent

1. In qBittorrent, enable the Web UI and make sure it is reachable from the computer running MagnetLinker.
2. Launch MagnetLinker and open **Settings**.
3. Enter the qBittorrent Web UI URL and credentials.
4. Enter your qBittorrent credentials, then use **Test Connection** to verify the connection.
5. Choose whether clipboard monitoring is enabled and adjust the behavior to suit your workflow.
6. In Settings > Directories, load qBittorrent categories and select the categories for movies and series (defaults: `radarr` and `tv-sonarr`). Set each save-path option to either use the selected qBittorrent category's path or override it with a custom path. Configure Radarr's qBittorrent download client to use the movie category and Sonarr's to use the series category.

Use the URL and paths appropriate to your qBittorrent setup; the defaults may not match your computer or network. Local HTTP connections are allowed for LAN servers. Use HTTPS for remote qBittorrent servers and secure the Web UI appropriately.

MagnetLinker checks qBittorrent for an existing torrent before adding it and offers a retry after network failures. Save paths live on the qBittorrent machine; the Web API does not provide a safe way to inspect an arbitrary directory in advance, so qBittorrent validates the path when a torrent is submitted and MagnetLinker reports a rejection.

## Build

The macOS workflow builds and uploads the Swift app and DMG:

- [macOS workflow](.github/workflows/build-macos.yml)

The former Python implementation is preserved under [`archive/python/`](archive/python/) and is not part of the active macOS app.

## Tests

Run the Swift tests from the repository root:

```bash
swift test
```

The macOS GitHub Actions workflow runs the tests before packaging.

## Project layout

```text
Sources/                    Swift app and shared app logic
tests/                      Swift core and app integration tests
Resources/                  macOS app artwork
archive/python/             Archived Python app, tests, and build files
docs/                       Project documentation
scripts/                    Local build helpers
.github/workflows/          macOS build and release automation
```

## Settings and credentials

The Swift macOS app stores settings in:

`~/Library/Application Support/MagnetLinker/settings.json`

qBittorrent credentials are stored in the user's Keychain using the existing MagnetLinker service and account identifiers. When Keychain credentials are absent, the app imports credentials from the prior encrypted credential/key files, verifies them, stores them in Keychain, and removes those files after successful migration. The app reads and updates the existing settings file format. Do not share the application data directory or include it in bug reports.

macOS notifications require permission. If notifications are disabled, enable them in **System Settings > Notifications** for MagnetLinker.

## Contributing

Bug reports, feature ideas, and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request, and use the available issue templates when reporting a bug or proposing a feature.

## License

No license is currently included in this repository. Unless a license is added, the code is not explicitly granted for reuse or redistribution.
