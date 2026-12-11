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

**For `./upload.sh`**, also in `.env`:

| Setting | Needed for | What it is | Example |
|---|---|---|---|
| `MOONBASE_ENDPOINT` | `--moonbase` | your Moonbase account's address | `https://acme.moonbase.sh` |
| `MOONBASE_API_KEY` | `--moonbase` | an API key with the Products permission, from Account settings > Developer | `mb_...` |
| `MOONBASE_PRODUCTS` | `--moonbase` | each plugin's bundle ID and its Moonbase product ID, as `id=product` with no spaces, one plugin from the next by a space | `com.acme.reverb=acme-reverb com.acme.delay=acme-delay` |
| `S3_INSTALLERS` | `--s3` | where installers go: each lands in `macOS/` or `Windows/` under it | `s3://acme-files/plugins` |
| `S3_DEMOS` | `--demo` | where a web demo's folder goes | `s3://acme-files/demos` |
| `S3_CLOUDFRONT` | optional | the ID of a CloudFront distribution in front of the bucket | `E1ABCDEFGHIJKL` |

Signing in to AWS is the `aws` CLI's own and is never in `.env`.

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

## Upload a release

```bash
source .env
./build.sh --plugin Acme-Reverb --dmg --exe --notarize
./upload.sh --moonbase --s3 --demo --dry-run   # shows what would go where
./upload.sh --moonbase --s3 --demo
```

`upload.sh` uploads the installers `build.sh` built last, to each place its flags name, Moonbase first.
Everything is checked before anything is uploaded. If one place fails it stops there, so no place gets a build
another refused, and prints the command that carries on.

- A Mac installer is uploaded only once notarized: its stapled ticket is checked, so it is uploaded from a Mac.
  The `.exe` goes up unsigned.
- `./upload.sh --help` lists the options.

### Moonbase

`--moonbase` uploads the installers as a release of the plugin's version that customers can't see yet.
Check it in Moonbase and publish it there, which is what offers the update to every customer.

- The plugin's version must be `MAJOR.MINOR.PATCH`, like `1.2.0`.
- A version that already has a release is refused: raise the plugin's version, or pass `--add`.
- `--add` adds to the release already there, as when each platform is built on its own. An installer with the
  same name replaces the one there. Customers get it at once if that release is published.
- `--notes <file>` is the release notes.
- It runs Moonbase's own CLI through `npx`, at the version pinned in `lib/common.sh`.

### S3

`--s3` copies each installer, under its own name, to `macOS/` or `Windows/` in `S3_INSTALLERS`. A file already
there is replaced.

`--demo` copies the plugin's web demo to `S3_DEMOS`, for a build made with `--plugin`. It takes the demo that
repo's own CI made of the commit the installers were built from, so the repo needs:

- a workflow file named `wasm.yml` that runs for the commit on `main`;
- on success, one upload: the demo's folder, under the name it has in `S3_DEMOS`.

Files already there are replaced, and none are removed.

With `S3_CLOUDFRONT` set, the distribution is told to drop its copies of what was just uploaded (an
invalidation), so a replaced file shows at once. It takes each file's path to be its key in the bucket. If that
step fails the upload still stands, and the command to run it again is printed.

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
- Node.js 20+, only for `./upload.sh --moonbase`
- The AWS CLI, signed in, only for `./upload.sh --s3` and `--demo`
- Universal (`x86_64` + `arm64`) plugin binaries; the build refuses anything else
- A Developer ID Application certificate, for `--notarize`
- For `--dmg`, Python 3.10+ (`brew install python`; Apple's is too old). The first build installs
  `dmgbuild`, which lays out the DMG window, into `dmg/.venv/`
