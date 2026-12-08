# Plugin Installer Builder

Turns VST3 and Audio Unit plugin builds into installers for macOS and Windows, from a Mac; the
Windows `.exe` can also be built on Windows, in Git Bash. The `.dmg` and `.exe` hold the plugins and
a JUCE installer app (`installer/`) that installs or removes them, asking for admin rights when
needed. A `.pkg` is also supported.

## Use

```bash
cp -R YourPlugin.vst3 YourPlugin.component packaging/input/macOS/   # empty these first between plugins
cp -R YourPlugin.vst3 packaging/input/Windows/                      # the Windows build
./build.sh --dmg                                                    # unsigned, for testing
source .env && ./build.sh --dmg --notarize                          # signed and notarised, to ship
./build.sh --exe                                                    # Windows installer (unsigned)
```

Output goes to `packaging/output/<Product-Name>-<version>-macOS.dmg` and `-Windows.exe`. A Mac build gets that plain
name only once notarised and stapled; otherwise it ends in `-unsigned` or `-not-notarized`. The .exe
always has the plain name. The name, version and
bundle ID are read from the plugin bundles, so change them in the plugin's CMake. The bundle ID must be
`com.<vendor>.<name>` in lower case with no spaces, e.g. `com.acme.reverb`: JUCE's default has capitals, so set
`BUNDLE_ID`. A Windows build is given that ID, and building both installers stops if the Mac build's differs.

The installer app comes from this repo's latest successful Installer CI run on `main`, unless you
point the build at your own (see Settings). If `installer/` has changed since that run, or its files
have expired (after 30 days), `build.sh` starts a new run and waits for it. Push installer changes
first: CI builds what's on GitHub. Every build needs the app, `--pkg` included: its commands read the
plugin bundles and write the `.exe`. For debugging, `<app>/Contents/MacOS/<name> --help` lists them.

```bash
./build.sh --pkg [--notarize]   # .pkg; notarising needs a Developer ID Installer certificate
./build.sh --help               # all options, and how to run each stage on its own
```

### A build from the plugin's CI

```bash
./build.sh --plugin Acme-Reverb --dmg --exe   # in place of copying into packaging/input/
```

`--plugin <repo>` packages the build that repo's own CI made of its `main`. Nothing is built here. It waits for
a run still going, and stops if the run failed or there is none. The repo, under the same GitHub owner as this
one, needs:

- a workflow file named `ci.yml` that runs for the commit on `main`;
- on success, the files `<Anything>-macOS.tar.gz` (the `.vst3` and `.component` at its top level) and
  `<Anything>-Windows.tar.gz` (the `.vst3`), each uploaded as it is, not zipped.

GitHub keeps those files for as long as the workflow says. Once they have expired, run the plugin's CI again.

## Settings

Unsigned `--dmg`, `--pkg` and `--exe` builds need no settings. Everything else is below.

**For `--notarize`**, in `.env` (copy `.env.example`, uncomment what you use, then `source .env`):

| Setting | Needed for | Example |
|---|---|---|
| `SIGNING_IDENTITY_APP` | `--dmg --notarize`, `--pkg --notarize` | `Developer ID Application: Acme Audio Ltd (AB12CD34EF)` |
| `SIGNING_IDENTITY_INSTALLER` | `--pkg --notarize` only | `Developer ID Installer: Acme Audio Ltd (AB12CD34EF)` |
| `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD` | notarisation login, option 1 | `dev@acme-audio.com`, `AB12CD34EF`, `abcd-efgh-ijkl-mnop` |
| `KEYCHAIN_PROFILE` | notarisation login, option 2 (instead of option 1) | `acme-notary` |

**For `--publish`**, also in `.env`:

| Setting | What it is | Example |
|---|---|---|
| `MOONBASE_ENDPOINT` | your Moonbase account's address | `https://acme.moonbase.sh` |
| `MOONBASE_API_KEY` | an API key with the Products permission, from Account settings > Developer | `mb_...` |
| `MOONBASE_PRODUCTS` | each plugin's bundle ID and its Moonbase product ID, as `id=product` with no spaces, one plugin from the next by a space | `com.acme.reverb=acme-reverb com.acme.delay=acme-delay` |

**Optional overrides**, set in front of a single command rather than in `.env`, so they don't stick:

| Setting | Use with | What it does |
|---|---|---|
| `INSTALLER_APP` | any build on a Mac | Uses this installer app instead of CI's, e.g. your own build of `installer/` |
| `INSTALLER_EXE` | `--exe` | The same for Windows |

```bash
INSTALLER_APP=installer/build-release/PluginInstaller_artefacts/Release/Acme-Installer.app ./build.sh --dmg
```

`INSTALLER_BRAND_DIR` isn't one of these: it's a CMake option for building the installer app, see
Rebranding.

## Release on Moonbase

```bash
source .env && ./build.sh --plugin Acme-Reverb --dmg --exe --notarize --publish --notes NOTES.md
```

`--publish` uploads the installers as a release of the plugin's version that customers can't see yet.
Check it in Moonbase and publish it there, which is what offers the update to every customer.

- A Mac installer is uploaded only once notarized: its stapled ticket is checked, so it is uploaded from a Mac.
  The `.exe` goes up unsigned.
- The plugin's version must be `MAJOR.MINOR.PATCH`, like `1.2.0`.
- A version that already has a release is refused: raise the plugin's version.
- To build each platform on its own, upload the first with `--publish` and the second with `--publish --add`,
  which adds to the release already there. Customers get an added installer at once if that release is published.
- If the upload fails, the installers are kept and the command to upload them again is printed.
- `--notes <file>` is the release notes.
- It runs Moonbase's own CLI through `npx`, at the version pinned in `lib/common.sh`.

## Verify a release

```bash
xcrun stapler validate packaging/output/<file>.dmg
spctl -a -vv -t open --context context:primary-signature packaging/output/<file>.dmg
```

Expect `accepted` and `source=Notarized Developer ID`.

## Rebranding

The installer app's look comes from a brand folder built into it, `installer/brand/` by default.
Everything is optional; anything missing falls back to a neutral dark look.

| File | Used for | Without it |
|---|---|---|
| `brand.json` | company name, colours, fonts | neutral defaults |
| `logo.svg` | window logo, and the app icon if there's no `icon.svg`; give it `width="1024" height="1024"` | vendor name only |
| `icon.svg` | app icon: a 1024 canvas with an 824 rounded square in the middle, as macOS expects | `logo.svg`, else the OS default |
| `fonts/` | the font files `brand.json` names (variable fonts work) | system font |

`brand.json` keys:

- `company`: names the app `<company>-Installer`, ID `com.<company>.installer` in lower case (default `Plugin`)
- `colours`, each `#rrggbb`: `background`, `panel` (left panel), `line`, `text`, `mutedText`,
  `accent` (buttons, tick boxes), `onAccent` (text and ticks on the accent, default white),
  `accentText` (category, links), `highlight` ("Update from")
- `fonts`: `body` and `heading` file names in `fonts/`, plus `bodyBold` if `body` isn't a variable font

To use your own brand, put it in another folder and point the build at it, so `installer/brand/`
stays untouched. For CI, add the same variable to `cacheVariables` in `installer/CMakePresets.json`.

```bash
cd installer
cmake --preset release -DINSTALLER_BRAND_DIR=/path/to/your-brand
cmake --build --preset release
```


## Requirements

- Xcode Command Line Tools and `gh`, signed in (`gh auth login`)
- To build the `.exe` on Windows instead: Git Bash and `gh`, signed in
- CMake 3.25+, only to build `installer/` yourself
- Node.js 20+, only for `--publish`
- Universal (`x86_64` + `arm64`) plugin binaries; the build refuses anything else
- A Developer ID Application certificate, for `--notarize`
- For `--dmg`, Python 3.10+ (`brew install python`; Apple's is too old). The first build installs
  `dmgbuild`, which lays out the DMG window, into `dmg/.venv/`
