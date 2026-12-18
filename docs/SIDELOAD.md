# Getting a build onto the iPhone (Windows, no Mac)

GitHub Actions builds an **unsigned** `.ipa`. Sideloadly signs it on this PC with a free Apple ID and installs it over USB. Free signing lasts 7 days; after that, repeat steps 2 and 3 with the same file or a newer build.

## 1. Download the build

Build artifacts expire after 3 days. If the last build is older, start a new one first with `gh workflow run ios.yml`, then `gh run watch`.

```powershell
cd $HOME\glasses-sidekick
Remove-Item builds\*.ipa -ErrorAction SilentlyContinue
gh run download --name Sidekick-unsigned-ipa --dir builds
Get-ChildItem builds
```

You should see `builds\Sidekick-unsigned.ipa` and `builds\Sidekick-unsigned-nowidget.ipa`. The `builds\` folder is gitignored.

There is also `builds\Sidekick-entitled.ipa`. It exists for one trial only (does free signing keep the Hotspot Configuration entitlement? see PROGRESS.md, "Waiting on Collan") and is not the build to use day to day.

Use the first one. It includes a small widget extension that draws the Lock Screen card, which free signing has to sign as a second app (`com.collan.sidekick.widget`, a second App ID). If Sideloadly fails with an error that mentions the extension, a plug-in or an App ID, use the `nowidget` file instead: it is the same app without the Lock Screen card.

If PowerShell says `gh` isn't recognized, open a new PowerShell window, or replace `gh` with `& "$env:ProgramFiles\GitHub CLI\gh.exe"`.

## 2. Sign and install with Sideloadly

1. Plug the iPhone into the PC, unlock it and tap **Trust** if asked.
2. Open Sideloadly. The iPhone should appear under **iDevice**. If it doesn't, check that iTunes and iCloud are the versions from Apple's website, not the Microsoft Store ones.
3. Drag `builds\Sidekick-unsigned.ipa` onto the IPA box.
4. Enter your Apple ID under **Apple account**.
5. Open **Advanced options** and check the **Bundle ID** field. It must be exactly `com.collan.sidekick`. If Sideloadly has added a suffix, type the exact ID in. This ID is the one registered with Meta, and keeping it fixed also avoids using up the free account's limit of 10 new App IDs per 7 days.
6. Click **Start** and enter your Apple ID password, plus the two-factor code if asked.
7. Watch the log at the bottom. Copy the whole log into a text file when it finishes: it shows your **Team ID** and which **entitlements** the app was signed with, and both matter for the next step of the project.

## 3. Trust the app on the iPhone

1. iPhone: **Settings > General > VPN & Device Management**, tap your Apple ID under Developer App, tap **Trust**.
2. iOS 16 and later also need **Settings > Privacy & Security > Developer Mode** turned on, followed by a restart. This is Apple's Developer Mode, separate from the one in the Meta AI app.

## 4. Find your bundle ID and Team ID

Open Sidekick > Status. The card that says "Signature expires in …" shows:

- **Bundle ID**: the one the phone really runs. Sideloadly may have changed it, so use this one, not the one you typed, wherever Meta asks for a bundle ID.
- **Team ID**: your free Apple ID's 10-character team, read from the signing profile Sideloadly put in the app. Apple doesn't show it on a web page for free accounts.
- **Variant**: Developer Mode (the ordinary build) or Release channel.

The app also sends both IDs to the PC log at launch (`app identity`).

The ordinary build doesn't need the Team ID: Developer Mode doesn't check it. Only the release-channel variant below carries it.

## 5. The release-channel variant (only if Developer Mode isn't enough)

"Hey Meta, start Sidekick" may need Sidekick to come from a version on Meta's Beta channel rather than Developer Mode (DAT_NOTES section 10). The release-channel variant is the same app with four Meta settings filled in. It is built only when you ask for it, never on a push.

What changes compared with the ordinary build:

| Setting (`MWDAT` in Info.plist) | Ordinary build (Developer Mode) | Release-channel variant |
|---|---|---|
| `MetaAppID` | empty | your project's App ID (secret `META_APP_ID`) |
| `ClientToken` | empty | your project's client token (secret `CLIENT_TOKEN`) |
| `TeamID` | empty | your Team ID (secret `APPLE_TEAM_ID`) |
| `AppLinkURLScheme` (Meta AI's way back to the app) | `sidekick://` | `https://monsterj2015.github.io/glasses-sidekick/meta/` |

Everything else is identical, and the bundle ID stays the same, so installing one over the other keeps Sidekick's data.

Once, store the three secrets. Run each line in your own PowerShell window; each one asks for the value, so it never appears on screen or in a file. The App ID and client token are in the Developer Center under your project's integration details.

```powershell
gh secret set META_APP_ID
gh secret set CLIENT_TOKEN
gh secret set APPLE_TEAM_ID
```

Build and download it:

```powershell
gh workflow run ios.yml -f release_channel=true
gh run watch
gh run download --name Sidekick-release-ipa --dir builds
```

The release `.ipa` is deleted after **one day**: artifacts of a public repo can be downloaded by any signed-in GitHub user, and this one contains the client token. The token is meant to ship inside apps (DAT_NOTES section 16), but there is no reason to leave it lying around. Sideload `builds\Sidekick-release.ipa` exactly as in step 2, with the same Apple ID and bundle ID. Status should then say **Variant: Release channel**.

In the Meta AI app, the release variant registers through the Beta channel, not Developer Mode. Meta AI calls it back through the web address above. That page opens in Safari, which asks to open Sidekick; tap **Open**, or the page's **Open Sidekick** button.

**Switching back:** download the ordinary build (step 1) and sideload `builds\Sidekick-unsigned.ipa` over it, as in step 2. Status should say **Variant: Developer Mode**. If Meta AI still lists Sidekick from the Beta channel, remove it there, then connect again in Developer Mode. The secrets can stay; only a release-channel run uses them.

## Limits of free signing

- The app stops opening after 7 days until it is re-signed.
- 3 sideloaded apps at a time, 10 new App IDs per 7 days.
- Some entitlements may be unavailable to a free account. See [DAT_NOTES.md section 13](DAT_NOTES.md#13-things-tied-to-the-signing-team).
