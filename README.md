ClanAOD DKP v0.5.0 - points only, NO gold bidding

WHAT'S NEW IN v0.5 (shift-click item linking fix)
- Shift-click an item now links it into the addon: click the loot box
  (Loot / Bid tab, Officer row) or the new Interest box, then shift-click
  the item in your bags/loot window. The full item link drops in.
  Works even if clicking your bags dropped edit-box focus, as long as
  the addon window is open and you are not typing in chat.
- Slash still works: /aoddkp loot [shift-click item],
  /aoddkp interest [shift-click item] ms note.
- Item links are clickable/hoverable (tooltip) in Current Loot,
  Loot Interest, and Loot History. Shift-click a displayed link to
  re-insert it into a link box or chat.
- Full item links survive guild sync (encoded) and history; interest
  no longer strips a link down to just [Item Name].
- All v0.4 features/UI, slash commands, sync, SavedVariables preserved.
  Upgrading keeps points/history.

INSTALL
1. Unzip. 2. Put ClanAODDKP folder in
   World of Warcraft\_forever_\Interface\AddOns\ClanAODDKP
   (no double folder). 3. /reload; enable on AddOns screen
   ("Load out of date AddOns" if prompted).
OPEN: /aoddkp (or /aod, or red minimap coin). /aoddkp help = commands.
LINK AN ITEM: Loot / Bid tab -> click loot or interest box ->
shift-click item -> Open Bidding / Post Interest.

RULES (unchanged)
Raid 10, on-time +2, boss +2, first kill +5. Min bid 5, increments 5,
cap 200 (GM-set), 10% decay. MS > Special > OS; OS pays 50%.
Standby: NO points, +bench priority; playing resets it.

HONEST LIMITS
- Lua syntax-checked; stubbed WoW-API tests pass outside game,
  including simulated shift-click insertion (ChatEdit_InsertLink and
  HandleModifiedItemClick paths), dedupe, focus-lost fallback,
  interest full-link parsing, LOOT sync encoding, award with link,
  clickable-link tooltip. NOT tested in WoW Forever - Rich's in-game
  shift-click is the real check.
- Interface 16001 carried over. Sync best-effort, no server; export backups.
- Professions/keys/attunements self-reported. Multiple-auctions flag is
  config only (one active auction at a time).

INSTALL AND AUTO-UPDATE WITH WOWUP
1. In WowUp, select the WoW Forever client (the `_forever_` folder).
2. Get Addons -> Install from URL -> paste
   https://github.com/ClanAODDev/ClanAODDKP
3. WowUp installs the latest release and offers future versions as updates.
Manual install: download the `ClanAODDKP-<version>-forever.zip` asset from the
Releases page and unzip it into `_forever_\Interface\AddOns`. The folder must be
named `ClanAODDKP` to match `ClanAODDKP.toc`.
The addon also prints a chat notice when a guild member is running a newer version.

RELEASING A NEW VERSION
1. Merge your changes to `main` through a pull request.
2. Tag the merge commit with the new version and push the tag:
     git checkout main && git pull
     git tag v0.6.2
     git push origin v0.6.2
3. The Release workflow (`.github/workflows/release.yml`) runs
   BigWigsMods/packager and publishes a GitHub Release with
   `ClanAODDKP-v0.6.2-forever.zip` and `release.json`. Check the Actions tab
   if no release appears.
4. WowUp users see the update after their next refresh.

There is no version to edit in the code. The tag becomes `## Version` in
`ClanAODDKP.toc`, and the addon reads it at load time. Running straight from a
git checkout (no packager) reports the version as `dev` and never shows the
newer-version notice.
Use `vMAJOR.MINOR.PATCH` tags. The newer-version notice compares those numbers.
Do not move or reuse a tag; publish a new patch version instead.
`.pkgmeta` controls the zip contents (folder name, ignored files).

TESTS
`lua5.1 tests/run.lua Core.lua` runs the suite against stubbed WoW APIs (needs
only Lua 5.1; on Ubuntu `sudo apt install lua5.1`). It covers sync
authorization, snapshots, loot and bids, malformed messages, slash commands and
version handling. The Test workflow runs it, plus a `luac5.1 -p` syntax check,
on every pull request and on pushes to `main`. In-game behavior (UI, real
guild sync) still needs a manual check.

ICON AND REPO IMAGES
`icon.tga` (64x64) is the addon icon: the AddOn List entry and the minimap button.
`assets/social-preview.png` (1280x640) and `assets/avatar.png` (512x512) are for the
GitHub repo. GitHub has no API for these: upload the social preview under
Settings -> General -> Social preview, and the avatar wherever it is needed
(organization or profile settings).
