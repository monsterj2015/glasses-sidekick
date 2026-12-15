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

## 4. Find your Team ID

A free Apple ID has a 10-character Team ID, but Apple doesn't show it on a web page for free accounts. It appears in the Sideloadly log from step 2.7. Once you have it, store it as a GitHub Actions secret so it never lands in a tracked file. This command prompts for the value:

```powershell
gh secret set APPLE_TEAM_ID
```

Paste the Team ID and press Enter. The next CI build writes it into the app's `MWDAT > TeamID` setting.

## Limits of free signing

- The app stops opening after 7 days until it is re-signed.
- 3 sideloaded apps at a time, 10 new App IDs per 7 days.
- Some entitlements may be unavailable to a free account. See [DAT_NOTES.md section 13](DAT_NOTES.md#13-things-tied-to-the-signing-team).
